import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import '../core/app_config.dart';
import '../core/utils/store_environment.dart';

/// Outcome of a store purchase, with no receipt or token attached.
enum PremiumUpdateKind {
  purchased,
  restored,
  pending,
  failed,
  canceled,
  expired,
}

class PremiumUpdate {
  const PremiumUpdate(
    this.productId,
    this.kind, {
    this.cancelInStoreSku,
    this.fromTester = false,
  });

  final String productId;
  final PremiumUpdateKind kind;

  /// Previous Play/App Store subscription that must be cancelled in the
  /// store after a lifetime (non-consumable) purchase. Play cannot replace
  /// a subscription with a one-time product.
  final String? cancelInStoreSku;

  /// Sandbox / Xcode / debug purchase. Production App Store is always false.
  final bool fromTester;
}

/// Store access used by [PremiumController]. Tests supply a fake.
abstract class PremiumBilling {
  Stream<PremiumUpdate> get updates;

  void attach();

  /// Localized store price, or null when the product is not on sale yet.
  Future<String?> loadPrice(String productId);

  Future<Map<String, String>> loadPrices();

  /// Starts the store sheet. False when the store or product is unavailable.
  Future<bool> buy(String productId);

  Future<void> restore();

  void dispose();
}

/// Google Play and App Store billing. Sandbox and license-tester accounts
/// complete the same purchase path without a real charge.
class StorePremiumBilling implements PremiumBilling {
  StorePremiumBilling({InAppPurchase? store})
      : _store = store ?? InAppPurchase.instance;

  final InAppPurchase _store;
  final StreamController<PremiumUpdate> _updates =
      StreamController<PremiumUpdate>.broadcast();
  final Map<String, ProductDetails> _products = <String, ProductDetails>{};
  final Map<String, PurchaseDetails> _active = <String, PurchaseDetails>{};
  StreamSubscription<List<PurchaseDetails>>? _purchases;
  bool _restoring = false;
  bool _restoreSawEntitlement = false;

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<PremiumUpdate> get updates => _updates.stream;

  @override
  void attach() {
    _purchases ??= _store.purchaseStream.listen(
      _onPurchases,
      onError: (Object _) {
        _emit(const PremiumUpdate(
          AppConfig.premiumProductId,
          PremiumUpdateKind.failed,
        ));
      },
    );
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    String? cancelInStoreSku;
    bool purchasedNow = false;
    for (final PurchaseDetails purchase in purchases) {
      if (purchase.pendingCompletePurchase) {
        try {
          await _store.completePurchase(purchase);
        } catch (_) {}
      }
      if (!AppConfig.premiumProductIds.contains(purchase.productID)) continue;
      switch (purchase.status) {
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          if (purchase.productID == AppConfig.premiumLifetimeId &&
              purchase.status == PurchaseStatus.purchased) {
            cancelInStoreSku ??= _activeSubscriptionSku();
          }
          _active[purchase.productID] = purchase;
          if (_restoring) _restoreSawEntitlement = true;
          final bool isPurchase = purchase.status == PurchaseStatus.purchased;
          if (isPurchase) purchasedNow = true;
          _emit(PremiumUpdate(
            purchase.productID,
            isPurchase
                ? PremiumUpdateKind.purchased
                : PremiumUpdateKind.restored,
            cancelInStoreSku: cancelInStoreSku,
            fromTester: StoreEnvironment.isTester,
          ));
        case PurchaseStatus.pending:
          _emit(PremiumUpdate(purchase.productID, PremiumUpdateKind.pending));
        case PurchaseStatus.canceled:
          _active.remove(purchase.productID);
          _emit(PremiumUpdate(purchase.productID, PremiumUpdateKind.canceled));
        case PurchaseStatus.error:
          _emit(PremiumUpdate(purchase.productID, PremiumUpdateKind.failed));
      }
    }
    if (!purchasedNow) _emitBest();
  }

  String? _activeSubscriptionSku() {
    final String? best = AppConfig.bestPremiumProduct(
      _active.keys.where((String id) => id != AppConfig.premiumLifetimeId),
    );
    if (best == AppConfig.premiumMonthlyId ||
        best == AppConfig.premiumYearlyId) {
      return best;
    }
    return null;
  }

  void _emitBest() {
    final String? best = AppConfig.bestPremiumProduct(_active.keys);
    if (best == null) {
      if (_restoring && !_restoreSawEntitlement) {
        _emit(const PremiumUpdate('', PremiumUpdateKind.expired));
      }
      return;
    }
    _emit(PremiumUpdate(
      best,
      PremiumUpdateKind.restored,
      fromTester: StoreEnvironment.isTester,
    ));
  }

  void _emit(PremiumUpdate update) {
    if (!_updates.isClosed) _updates.add(update);
  }

  @override
  Future<String?> loadPrice(String productId) async {
    final Map<String, String> prices = await loadPrices();
    return prices[productId];
  }

  @override
  Future<Map<String, String>> loadPrices() async {
    final Map<String, String> prices = <String, String>{};
    try {
      final bool available = await _store.isAvailable();
      if (!available) return prices;
      final ProductDetailsResponse response =
          await _store.queryProductDetails(AppConfig.premiumProductIds);
      if (response.notFoundIDs.isNotEmpty) {
        debugPrint('Premium products missing: ${response.notFoundIDs}');
      }
      for (final ProductDetails product in response.productDetails) {
        _products[product.id] = _preferProduct(_products[product.id], product);
        prices[product.id] = _products[product.id]!.price;
      }
    } catch (e) {
      debugPrint('Premium catalog failed: $e');
    }
    return prices;
  }

  ProductDetails _preferProduct(ProductDetails? existing, ProductDetails next) {
    if (existing == null) return next;
    if (next is GooglePlayProductDetails && next.offerToken != null) {
      if (existing is! GooglePlayProductDetails ||
          existing.offerToken == null) {
        return next;
      }
      final int nextIndex = next.subscriptionIndex ?? -1;
      final int existingIndex = existing.subscriptionIndex ?? -1;
      if (nextIndex >= existingIndex) return next;
    }
    return existing;
  }

  @override
  Future<bool> buy(String productId) async {
    ProductDetails? product = _products[productId];
    if (product == null) {
      await loadPrices();
      product = _products[productId];
    }
    if (product == null) return false;
    await _syncOwnedPurchases(emit: false);
    final PurchaseParam param = _purchaseParam(product);
    return _store.buyNonConsumable(purchaseParam: param);
  }

  PurchaseParam _purchaseParam(ProductDetails product) {
    if (!_android) {
      return PurchaseParam(productDetails: product);
    }
    final String? offerToken =
        product is GooglePlayProductDetails ? product.offerToken : null;
    final bool incomingIsSub = offerToken != null;
    final GooglePlayPurchaseDetails? oldSub = incomingIsSub
        ? _playSubscriptionToReplace(product.id)
        : null;
    return GooglePlayPurchaseParam(
      productDetails: product,
      offerToken: offerToken,
      changeSubscriptionParam: oldSub == null
          ? null
          : ChangeSubscriptionParam(
              oldPurchaseDetails: oldSub,
              replacementMode: ReplacementMode.withTimeProration,
            ),
    );
  }

  GooglePlayPurchaseDetails? _playSubscriptionToReplace(String incomingId) {
    GooglePlayPurchaseDetails? old;
    int oldRank = 0;
    for (final PurchaseDetails purchase in _active.values) {
      if (purchase.productID == incomingId) continue;
      if (purchase.productID == AppConfig.premiumLifetimeId) continue;
      if (purchase is! GooglePlayPurchaseDetails) continue;
      final int rank = AppConfig.premiumRank(purchase.productID);
      if (rank > oldRank) {
        oldRank = rank;
        old = purchase;
      }
    }
    return old;
  }

  Future<void> _syncOwnedPurchases({required bool emit}) async {
    if (_android) {
      try {
        final InAppPurchaseAndroidPlatformAddition android = _store
            .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
        final QueryPurchaseDetailsResponse response =
            await android.queryPastPurchases();
        if (response.error != null) {
          debugPrint('Premium query failed: ${response.error}');
          return;
        }
        _active.clear();
        for (final PurchaseDetails purchase in response.pastPurchases) {
          if (!AppConfig.premiumProductIds.contains(purchase.productID)) {
            continue;
          }
          if (purchase.status == PurchaseStatus.purchased ||
              purchase.status == PurchaseStatus.restored) {
            _active[purchase.productID] = purchase;
            _restoreSawEntitlement = true;
          }
        }
        if (emit) _emitBest();
      } catch (e) {
        debugPrint('Premium Android sync failed: $e');
      }
      return;
    }
    try {
      await _store.restorePurchases();
    } catch (e) {
      debugPrint('Premium restore failed: $e');
    }
  }

  @override
  Future<void> restore() async {
    await StoreEnvironment.resolve();
    _restoring = true;
    _restoreSawEntitlement = false;
    try {
      if (_android) {
        await _syncOwnedPurchases(emit: true);
        if (!_restoreSawEntitlement && _active.isEmpty) {
          _emit(const PremiumUpdate('', PremiumUpdateKind.expired));
        }
      } else {
        _active.clear();
        await _store.restorePurchases();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (!_restoreSawEntitlement) {
          _emit(const PremiumUpdate('', PremiumUpdateKind.expired));
        } else {
          _emitBest();
        }
      }
    } finally {
      _restoring = false;
    }
  }

  @override
  void dispose() {
    _purchases?.cancel();
    _updates.close();
  }
}
