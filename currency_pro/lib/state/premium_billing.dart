import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart'
    show InAppPurchasePlatform;

import '../core/app_config.dart';
import '../core/utils/store_environment.dart';
import 'play_subscription_offer.dart';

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
  /// `billing_unavailable`, `product_not_found`, `missing_offer_token`,
  /// `launch_failed`, `platform_<code>` or `error`.
  String? lastBuyFailure;

  /// Per-SKU Play notes, e.g. `subs token=yes`.
  Map<String, String> offerNotes = <String, String>{};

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

  /// Xcode debug / profile only. TestFlight `sandboxReceipt` is not an
  /// IAP tester — those purchases are live App Store products.
  static bool get _iapTester => !_android && StoreEnvironment.isIapTester;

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
      await _logSubscriptionCapability();
      // Lifetime is ProductType.inapp. Monthly/yearly are ProductType.subs.
      // Play's plugin queries every ID as both types in parallel; a failed
      // in-app query can wipe the subscription results. Query each type
      // separately through BillingClient so the native product cache keeps
      // the subscription ProductDetails that launchBillingFlow needs.
      if (_android) {
        await _queryAndroid(
          const <String>{AppConfig.premiumLifetimeId},
          ProductType.inapp,
        );
        await _queryAndroid(AppConfig.premiumSubscriptionIds, ProductType.subs);
        for (final String id in AppConfig.premiumSubscriptionIds) {
          if (!_products.containsKey(id)) {
            await _queryAndroid(<String>{id}, ProductType.subs);
          }
        }
        final Set<String> stillMissing = AppConfig.premiumSubscriptionIds
            .where((String id) => !_products.containsKey(id))
            .toSet();
        if (stillMissing.isNotEmpty) {
          await _queryAndroid(stillMissing, ProductType.inapp);
        }
      } else {
        await _queryCatalog(const <String>{AppConfig.premiumLifetimeId});
        await _queryCatalog(AppConfig.premiumSubscriptionIds);
        for (final String id in AppConfig.premiumSubscriptionIds) {
          if (!_products.containsKey(id)) {
            await _queryCatalog(<String>{id});
          }
        }
      }
      diagnostics.found = _products.keys.toSet();
      diagnostics.missing =
          AppConfig.premiumProductIds.difference(diagnostics.found);
      for (final MapEntry<String, ProductDetails> entry in _products.entries) {
        prices[entry.key] = entry.value.price;
      }
      if (diagnostics.missing.isEmpty) {
        diagnostics.lastError = null;
      }
      debugPrint(
        '[IAP] available=$available found=${diagnostics.found} '
        'missing=${diagnostics.missing} notes=${diagnostics.offerNotes}',
      );
    } catch (e) {
      diagnostics.lastError = 'catalog: $e';
      debugPrint('Premium catalog failed: $e');
    }
    return prices;
  }

  Future<void> _logSubscriptionCapability() async {
    if (!_android) return;
    try {
      final InAppPurchaseAndroidPlatformAddition android = _store
          .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
      final bool subs = await android.isFeatureSupported(
        BillingClientFeature.subscriptions,
      );
      debugPrint('[IAP] Play subscriptions feature=$subs');
      if (!subs) {
        diagnostics.lastError =
            'Play Store on this device does not support subscriptions';
      }
    } catch (e) {
      debugPrint('[IAP] isFeatureSupported threw: $e');
    }
  }

  Future<void> _queryCatalog(Set<String> ids) async {
    if (ids.isEmpty) return;
    try {
      final ProductDetailsResponse response =
          await _store.queryProductDetails(ids);
      final IAPError? error = response.error;
      if (error != null) {
        diagnostics.lastError = '${error.code}: ${error.message}';
        debugPrint('[IAP] catalog error ${diagnostics.lastError} ids=$ids');
      }
      if (response.notFoundIDs.isNotEmpty) {
        debugPrint('[IAP] not found in $ids → ${response.notFoundIDs}');
      }
      _rememberProducts(response.productDetails);
    } catch (e) {
      diagnostics.lastError = 'catalog: $e';
      debugPrint('[IAP] catalog threw for $ids: $e');
    }
  }

  Future<void> _queryAndroid(Set<String> ids, ProductType type) async {
    if (ids.isEmpty) return;
    final InAppPurchasePlatform platform = InAppPurchasePlatform.instance;
    if (platform is! InAppPurchaseAndroidPlatform) {
      await _queryCatalog(ids);
      return;
    }
    try {
      final ProductDetailsResponseWrapper response =
          await platform.billingClientManager.runWithClient(
        (BillingClient client) => client.queryProductDetails(
          productList: <ProductWrapper>[
            for (final String id in ids)
              ProductWrapper(productId: id, productType: type),
          ],
        ),
      );
      final BillingResponse code = response.billingResult.responseCode;
      final String unfetched = response.unfetchedProductList
          .map((UnfetchedProductWrapper item) => item.productId)
          .join(',');
      debugPrint(
        '[IAP] android $type ids=$ids code=$code '
        'found=${response.productDetailsList.map((ProductDetailsWrapper p) => '${p.productId}/${p.subscriptionOfferDetails?.length ?? 0}').toList()} '
        'unfetched=$unfetched msg=${response.billingResult.debugMessage}',
      );
      if (code != BillingResponse.ok && response.productDetailsList.isEmpty) {
        diagnostics.lastError =
            '$type: $code ${response.billingResult.debugMessage}';
      }
      final List<ProductDetails> expanded = <ProductDetails>[];
      for (final ProductDetailsWrapper wrapper
          in response.productDetailsList) {
        final List<SubscriptionOfferDetailsWrapper>? offers =
            wrapper.subscriptionOfferDetails;
        if (wrapper.productType == ProductType.subs &&
            (offers == null || offers.isEmpty)) {
          diagnostics.lastError =
              '${wrapper.productId}: Play returned no subscription offers. Activate an auto-renewing base plan.';
          diagnostics.offerNotes[wrapper.productId] = 'subs offers=0';
          debugPrint('[IAP] ${diagnostics.lastError}');
          continue;
        }
        expanded.addAll(
          GooglePlayProductDetails.fromProductDetails(wrapper),
        );
      }
      _rememberProducts(expanded);
    } catch (e) {
      diagnostics.lastError = 'catalog $type: $e';
      debugPrint('[IAP] android query $type threw: $e');
    }
  }

  void _rememberProducts(List<ProductDetails> products) {
    final Map<String, List<ProductDetails>> byId =
        <String, List<ProductDetails>>{};
    for (final ProductDetails product in products) {
      byId.putIfAbsent(product.id, () => <ProductDetails>[]).add(product);
    }
    for (final MapEntry<String, List<ProductDetails>> entry in byId.entries) {
      final ProductDetails chosen = _bestForId(entry.value);
      _products[entry.key] = chosen;
      final String? token = _offerTokenOf(chosen);
      final String type = chosen is GooglePlayProductDetails
          ? chosen.productDetails.productType.name
          : 'store';
      diagnostics.offerNotes[entry.key] =
          '$type token=${token == null || token.isEmpty ? 'no' : 'yes'}';
      debugPrint(
        '[IAP] loaded ${entry.key} price=${chosen.price} '
        '${diagnostics.offerNotes[entry.key]}',
      );
    }
  }

  /// Play returns one [ProductDetails] per subscription offer. Prefer the
  /// auto-renewing base plan (no [SubscriptionOfferDetailsWrapper.offerId]).
  ProductDetails _bestForId(List<ProductDetails> options) {
    if (options.length == 1) return options.first;
    final List<GooglePlayProductDetails> play = options
        .whereType<GooglePlayProductDetails>()
        .toList();
    if (play.isEmpty) return options.first;
    final SubscriptionOfferDetailsWrapper? picked = PlaySubscriptionOffer.pick(
      play.first.productDetails.subscriptionOfferDetails,
    );
    if (picked == null) return play.first;
    for (final GooglePlayProductDetails product in play) {
      if (product.offerToken == picked.offerIdToken) return product;
    }
    return play.first;
  }

  String? _offerTokenOf(ProductDetails? product) {
    if (product is! GooglePlayProductDetails) return null;
    final String? indexed = product.offerToken;
    if (indexed != null && indexed.isNotEmpty) return indexed;
    return PlaySubscriptionOffer.pick(
      product.productDetails.subscriptionOfferDetails,
    )?.offerIdToken;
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
    if (_android) {
      final ProductType type =
          AppConfig.premiumSubscriptionIds.contains(productId)
              ? ProductType.subs
              : ProductType.inapp;
      await _queryAndroid(<String>{productId}, type);
      if (!_products.containsKey(productId) &&
          AppConfig.premiumSubscriptionIds.contains(productId)) {
        await _queryAndroid(<String>{productId}, ProductType.inapp);
      }
    }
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
    final String? token = _offerTokenOf(product);
    final bool playSub = product is GooglePlayProductDetails &&
        product.productDetails.productType == ProductType.subs;
    if (playSub && (token == null || token.isEmpty)) {
      debugPrint('[IAP] buy $productId: subscription has no offer token');
      return _failBuy(productId, 'missing_offer_token');
    }
    await _syncOwnedPurchases(emit: false);
    return _launchBuy(product, token: token, allowReplace: true);
  }

  Future<bool> _launchBuy(
    ProductDetails product, {
    required String? token,
    required bool allowReplace,
  }) async {
    try {
      final PurchaseParam param = _purchaseParam(
        product,
        token: token,
        allowReplace: allowReplace,
      );
      final bool started =
          await _store.buyNonConsumable(purchaseParam: param);
      if (!started) return _failBuy(product.id, 'launch_failed');
      debugPrint('[IAP] buy ${product.id}: store sheet opened');
      return true;
    } on PlatformException catch (e) {
      diagnostics.lastError = '${e.code}: ${e.message}';
      debugPrint('Premium buy platform error: ${e.code} ${e.message}');
      if (allowReplace && _android) {
        debugPrint(
          '[IAP] buy ${product.id} ${e.code}, retry without replacement',
        );
        if (AppConfig.premiumSubscriptionIds.contains(product.id)) {
          await _queryAndroid(<String>{product.id}, ProductType.subs);
        }
        final ProductDetails refreshed = _products[product.id] ?? product;
        return _launchBuy(
          refreshed,
          token: _offerTokenOf(refreshed),
          allowReplace: false,
        );
      }
      return _failBuy(product.id, 'platform_${e.code}');
    } catch (e) {
      diagnostics.lastError = '$e';
      debugPrint('Premium buy threw: $e');
      return _failBuy(product.id, 'error');
    }
  }

  PurchaseParam _purchaseParam(
    ProductDetails product, {
    required String? token,
    required bool allowReplace,
  }) {
    if (!_android) {
      return PurchaseParam(productDetails: product);
    }
    final String? offerToken =
        token != null && token.isNotEmpty ? token : null;
    GooglePlayPurchaseDetails? oldSub;
    if (allowReplace && offerToken != null) {
      final GooglePlayPurchaseDetails? candidate =
          _playSubscriptionToReplace(product.id);
      if (candidate != null &&
          _products.containsKey(candidate.productID) &&
          candidate.verificationData.serverVerificationData.isNotEmpty) {
        oldSub = candidate;
      }
    }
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
