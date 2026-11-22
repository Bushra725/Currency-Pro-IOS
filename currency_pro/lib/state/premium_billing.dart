import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// What the store said the last time we asked. Shown in the hidden
/// diagnostics sheet on the Premium screen (long-press the title) and
/// printed to the log with the `[IAP]` prefix.
class StoreDiagnostics {
  /// `isAvailable()` result. Null until the store has been asked.
  bool? available;

  /// Product ids the store returned.
  Set<String> found = <String>{};

  /// Product ids the store did not recognise (not created / not active).
  Set<String> missing = <String>{};

  /// Last catalog or purchase error reported by the store.
  String? lastError;

  /// Why the last `buy()` did not open the store sheet:
  /// `billing_unavailable`, `product_not_found`, `launch_failed`,
  /// `platform_<code>` or `error`.
  String? lastBuyFailure;

  DateTime? checkedAt;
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
  final StoreDiagnostics diagnostics = StoreDiagnostics();
  final StreamController<PremiumUpdate> _updates =
      StreamController<PremiumUpdate>.broadcast();
  final Map<String, ProductDetails> _products = <String, ProductDetails>{};
  final Map<String, PurchaseDetails> _active = <String, PurchaseDetails>{};
  StreamSubscription<List<PurchaseDetails>>? _purchases;
  bool _restoring = false;
  bool _restoreSawEntitlement = false;

  static bool get _android => !kIsWeb && Platform.isAndroid;

  /// App Store sandbox only. Google Play license testers are real
  /// entitlements and must not expire after 30 minutes.
  static bool get _iapTester => !_android && StoreEnvironment.isTester;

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
            fromTester: _iapTester,
          ));
        case PurchaseStatus.pending:
          _emit(PremiumUpdate(purchase.productID, PremiumUpdateKind.pending));
        case PurchaseStatus.canceled:
          _active.remove(purchase.productID);
          _emit(PremiumUpdate(purchase.productID, PremiumUpdateKind.canceled));
        case PurchaseStatus.error:
          {
            final IAPError? error = purchase.error;
            diagnostics.lastError = error == null
                ? 'purchase_error'
                : '${error.code}: ${error.message}';
            debugPrint(
              '[IAP] purchase error ${purchase.productID}: '
              '${diagnostics.lastError}',
            );
            _emit(PremiumUpdate(purchase.productID, PremiumUpdateKind.failed));
          }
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
      fromTester: _iapTester,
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
    diagnostics.checkedAt = DateTime.now();
    try {
      bool available = false;
      try {
        available = await _store.isAvailable();
      } catch (e) {
        debugPrint('[IAP] isAvailable threw: $e');
      }
      diagnostics.available = available;
      // Do not return here when isReady() is false. On Android that flag
      // can lag behind startConnection; queryProductDetails waits for it.
      final ProductDetailsResponse response =
          await _store.queryProductDetails(AppConfig.premiumProductIds);
      final IAPError? error = response.error;
      if (error != null) {
        diagnostics.lastError = '${error.code}: ${error.message}';
        debugPrint('[IAP] catalog error ${error.code}: ${error.message}');
      }
      diagnostics.missing = response.notFoundIDs.toSet();
      diagnostics.found = response.productDetails
          .map((ProductDetails product) => product.id)
          .toSet();
      if (response.notFoundIDs.isNotEmpty) {
        debugPrint('Premium products missing: ${response.notFoundIDs}');
      }
      for (final ProductDetails product in response.productDetails) {
        _products[product.id] = _preferProduct(_products[product.id], product);
        prices[product.id] = _products[product.id]!.price;
      }
      if (error == null && diagnostics.missing.isEmpty) {
        diagnostics.lastError = null;
      }
      debugPrint(
        '[IAP] available=true found=${diagnostics.found} '
        'missing=${diagnostics.missing}',
      );
    } catch (e) {
      diagnostics.lastError = 'catalog: $e';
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

  /// Play's billing connection often is not ready on the first call after
  /// launch, so availability and the catalog are retried a few times
  /// before giving up.
  static const int _buyAttempts = 5;
  static const Duration _buyRetryDelay = Duration(milliseconds: 1500);

  bool _failBuy(String productId, String reason) {
    diagnostics.lastBuyFailure = reason;
    debugPrint('[IAP] buy $productId failed: $reason');
    return false;
  }

  @override
  Future<bool> buy(String productId) async {
    diagnostics.lastBuyFailure = null;
    ProductDetails? product = _products[productId];
    for (int attempt = 0;
        product == null && attempt < _buyAttempts;
        attempt++) {
      if (attempt > 0) await Future<void>.delayed(_buyRetryDelay);
      await loadPrices();
      product = _products[productId];
    }
    diagnostics.available = diagnostics.available ?? product != null;
    if (product == null) {
      debugPrint(
        'Premium buy missing $productId. Store catalog empty or product '
        'not active.',
      );
      if (diagnostics.available == false) {
        return _failBuy(productId, 'billing_unavailable');
      }
      return _failBuy(productId, 'product_not_found');
    }
    await _syncOwnedPurchases(emit: false);
    final PurchaseParam param = _purchaseParam(product);
    try {
      final bool started =
          await _store.buyNonConsumable(purchaseParam: param);
      if (!started) return _failBuy(productId, 'launch_failed');
      debugPrint('[IAP] buy $productId: store sheet opened');
      return true;
    } on PlatformException catch (e) {
      diagnostics.lastError = '${e.code}: ${e.message}';
      debugPrint('Premium buy platform error: ${e.code} ${e.message}');
      return _failBuy(productId, 'platform_${e.code}');
    } catch (e) {
      diagnostics.lastError = '$e';
      debugPrint('Premium buy threw: $e');
      return _failBuy(productId, 'error');
    }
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
