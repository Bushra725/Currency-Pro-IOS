import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/analytics/adjust_analytics.dart';
import '../core/analytics/app_analytics.dart';
import '../core/app_config.dart';
import '../core/utils/links.dart';
import '../core/utils/store_environment.dart';
import '../data/services/prefs_service.dart';
import 'premium_billing.dart';

enum PremiumNotice {
  restored,
  nothing,
  failed,
  storeUnavailable,
  productNotFound,
  cancelPreviousInStore,
}

/// Owns the premium flag and talks to the store sandbox.
class PremiumController extends ChangeNotifier {
  PremiumController(this._prefs, {PremiumBilling? billing})
      : _billing = billing ?? StorePremiumBilling() {
    _billing.attach();
    _subscription = _billing.updates.listen(_onUpdate);
  }

  final PrefsService _prefs;
  final PremiumBilling _billing;
  late final StreamSubscription<PremiumUpdate> _subscription;

  bool isPremium = false;
  bool busy = false;
  String? storePrice;
  String? activeProductId;
  PremiumNotice? notice;
  Map<String, String> prices = <String, String>{};
  DateTime? testerLifetimeEndsAt;
  Timer? _testerExpiry;
  Timer? _pendingTimeout;
  bool catalogFromStore = false;

  /// What the real store reported (null in tests with a fake store).
  StoreDiagnostics? get diagnostics {
    final PremiumBilling billing = _billing;
    return billing is StorePremiumBilling ? billing.diagnostics : null;
  }

  bool get isLifetime =>
      activeProductId == AppConfig.premiumLifetimeId && isPremium;

  bool get isTesterUnlock =>
      _prefs.getBool(PrefsService.kPremiumTester) ?? false;

  int get testerLifetimeMinutesLeft {
    final DateTime? end = testerLifetimeEndsAt;
    if (end == null) return 0;
    final int minutes = end.difference(DateTime.now()).inMinutes;
    return minutes < 0 ? 0 : minutes + 1;
  }

  Future<void> start({bool queryStore = true}) async {
    await StoreEnvironment.resolve();
    isPremium = _prefs.getBool(PrefsService.kPremium) ?? false;
    activeProductId = _prefs.getString(PrefsService.kPremiumProductId);
    _readTesterExpiry();
    AppAnalytics.setEntitlement(isPro: isPremium, productId: activeProductId);
    notifyListeners();
    await expireTesterLifetimeIfNeeded();
    if (queryStore) {
      await reloadCatalog();
      unawaited(refreshFromStore());
    }
    notifyListeners();
  }

  /// Loads Play / App Store products after [runApp], when the billing
  /// plugin has an Activity.
  Future<void> connectStore() async {
    await reloadCatalog();
    await refreshFromStore();
  }

  Future<void> reloadCatalog() async {
    try {
      final Map<String, String> store = await _billing.loadPrices();
      catalogFromStore = store.isNotEmpty;
      prices = <String, String>{
        ...AppConfig.premiumFallbackPrices,
        ...store,
      };
      storePrice = prices[AppConfig.premiumLifetimeId] ??
          prices[AppConfig.premiumYearlyId] ??
          prices[AppConfig.premiumMonthlyId];
    } catch (_) {
      catalogFromStore = false;
      prices = Map<String, String>.from(AppConfig.premiumFallbackPrices);
      storePrice = prices[AppConfig.premiumLifetimeId];
    }
    notifyListeners();
  }

  Future<void> refreshFromStore() async {
    await expireTesterLifetimeIfNeeded();
    try {
      await _billing.restore();
    } catch (e) {
      debugPrint('Premium refresh failed: $e');
    }
    AppAnalytics.setEntitlement(isPro: isPremium, productId: activeProductId);
  }

  Future<void> expireTesterLifetimeIfNeeded({bool force = false}) async {
    if (!StoreEnvironment.isIapTester) {
      if (_prefs.getBool(PrefsService.kPremiumTester) ?? false) {
        testerLifetimeEndsAt = null;
        _testerExpiry?.cancel();
        await _prefs.remove(PrefsService.kPremiumTester);
        await _prefs.remove(PrefsService.kPremiumTesterEndsAt);
        await _prefs.remove(PrefsService.kPremiumTesterLifetimeDone);
      }
      return;
    }
    if (!isPremium || activeProductId != AppConfig.premiumLifetimeId) return;
    if (!(_prefs.getBool(PrefsService.kPremiumTester) ?? false)) return;
    final DateTime? end = testerLifetimeEndsAt;
    if (!force && (end == null || DateTime.now().isBefore(end))) {
      _scheduleTesterExpiry();
      return;
    }
    await _prefs.setBool(PrefsService.kPremiumTesterLifetimeDone, true);
    await _revoke();
  }

  Future<void> buy([String? productId]) async {
    final String sku = productId ?? AppConfig.premiumLifetimeId;
    if (busy) return;
    if (isPremium && sku == activeProductId) {
      return;
    }
    busy = true;
    notice = null;
    notifyListeners();
    final bool started;
    try {
      started = await _billing.buy(sku);
    } catch (e) {
      busy = false;
      notice = PremiumNotice.failed;
      AppAnalytics.purchaseFailed(productId: sku, reason: 'exception');
      notifyListeners();
      return;
    }
    if (started) {
      AppAnalytics.purchaseStarted(productId: sku);
      return;
    }
    // The store sheet never opened, so nothing will arrive on the purchase
    // stream. Always release the buttons, also when upgrading an existing
    // plan (previously `busy` stayed true forever in that case).
    busy = false;
    final String reason = diagnostics?.lastBuyFailure ?? 'store_unavailable';
    notice = switch (reason) {
      'product_not_found' => PremiumNotice.productNotFound,
      'missing_offer_token' => PremiumNotice.productNotFound,
      'billing_unavailable' => PremiumNotice.storeUnavailable,
      'store_unavailable' => PremiumNotice.storeUnavailable,
      _ => PremiumNotice.failed,
    };
    AppAnalytics.purchaseFailed(productId: sku, reason: reason);
    notifyListeners();
  }

  Future<void> restore() async {
    if (busy) return;
    busy = true;
    notice = null;
    notifyListeners();
    try {
      await _billing.restore();
    } catch (_) {
      busy = false;
      notice = PremiumNotice.failed;
      notifyListeners();
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    busy = false;
    if (isPremium) {
      notice ??= PremiumNotice.restored;
      AppAnalytics.restored(productId: activeProductId);
    } else {
      notice = PremiumNotice.nothing;
    }
    notifyListeners();
  }

  void _onUpdate(PremiumUpdate update) {
    if (update.kind != PremiumUpdateKind.pending) {
      _pendingTimeout?.cancel();
      _pendingTimeout = null;
    }
    switch (update.kind) {
      case PremiumUpdateKind.purchased:
        unawaited(_grant(
          update.productId,
          trackTrial: true,
          tester: update.fromTester && StoreEnvironment.isIapTester,
        ));
        busy = false;
        if (update.cancelInStoreSku != null) {
          notice = PremiumNotice.cancelPreviousInStore;
          unawaited(
            openSubscriptionManagement(sku: update.cancelInStoreSku),
          );
        }
      case PremiumUpdateKind.restored:
        if (_ignoreTesterLifetimeRestore(update.productId)) {
          busy = false;
          break;
        }
        unawaited(_grant(
          update.productId,
          trackTrial: false,
          tester: update.fromTester && StoreEnvironment.isIapTester,
        ));
        busy = false;
        if (notice != PremiumNotice.cancelPreviousInStore) {
          notice = PremiumNotice.restored;
        }
      case PremiumUpdateKind.expired:
        unawaited(_revoke());
        busy = false;
      case PremiumUpdateKind.pending:
        busy = true;
        // Slow payment methods (cash, carrier billing) can stay pending for
        // a long time. Don't keep the buttons locked while we wait.
        _pendingTimeout?.cancel();
        _pendingTimeout = Timer(const Duration(seconds: 60), () {
          if (!busy) return;
          busy = false;
          notifyListeners();
        });
      case PremiumUpdateKind.failed:
        busy = false;
        notice = PremiumNotice.failed;
        AppAnalytics.purchaseFailed(
          productId: update.productId,
          reason: diagnostics?.lastError ?? 'store_error',
        );
      case PremiumUpdateKind.canceled:
        busy = false;
        AppAnalytics.purchaseCanceled(productId: update.productId);
    }
    notifyListeners();
  }

  bool _ignoreTesterLifetimeRestore(String productId) {
    if (productId != AppConfig.premiumLifetimeId) return false;
    return _prefs.getBool(PrefsService.kPremiumTesterLifetimeDone) ?? false;
  }

  Future<void> _grant(
    String productId, {
    required bool trackTrial,
    bool tester = false,
  }) async {
    if (productId.isEmpty) return;
    final int incoming = AppConfig.premiumRank(productId);
    final int current = AppConfig.premiumRank(activeProductId ?? '');
    if (isPremium && incoming < current) return;
    final bool wasPremium = isPremium;
    isPremium = true;
    activeProductId = AppConfig.bestPremiumProduct(
          <String>[productId, if (activeProductId != null) activeProductId!],
        ) ??
        productId;
    await _prefs.setBool(PrefsService.kPremium, true);
    await _prefs.setString(PrefsService.kPremiumProductId, activeProductId!);
    if (tester && activeProductId == AppConfig.premiumLifetimeId) {
      final DateTime now = DateTime.now();
      DateTime? end = testerLifetimeEndsAt;
      if (end == null) {
        final int? endMs = _prefs.getInt(PrefsService.kPremiumTesterEndsAt);
        if (endMs != null) {
          end = DateTime.fromMillisecondsSinceEpoch(endMs);
        }
      }
      if (end == null || !now.isBefore(end)) {
        end = now.add(AppConfig.testerLifetime);
        await _prefs.setInt(
          PrefsService.kPremiumTesterEndsAt,
          end.millisecondsSinceEpoch,
        );
      }
      testerLifetimeEndsAt = end;
      await _prefs.setBool(PrefsService.kPremiumTester, true);
      await _prefs.remove(PrefsService.kPremiumTesterLifetimeDone);
      _scheduleTesterExpiry();
    } else if (!tester) {
      testerLifetimeEndsAt = null;
      _testerExpiry?.cancel();
      await _prefs.remove(PrefsService.kPremiumTester);
      await _prefs.remove(PrefsService.kPremiumTesterEndsAt);
      await _prefs.remove(PrefsService.kPremiumTesterLifetimeDone);
    }
    AppAnalytics.setEntitlement(isPro: true, productId: activeProductId);
    if (trackTrial) {
      if (!wasPremium) AdjustAnalytics.trackStartTrial();
      AppAnalytics.purchase(productId: activeProductId!);
    }
    notifyListeners();
  }

  Future<void> _revoke() async {
    if (!isPremium && activeProductId == null) return;
    final String? lost = activeProductId;
    isPremium = false;
    activeProductId = null;
    testerLifetimeEndsAt = null;
    _testerExpiry?.cancel();
    await _prefs.setBool(PrefsService.kPremium, false);
    await _prefs.remove(PrefsService.kPremiumProductId);
    AppAnalytics.entitlementLost(productId: lost);
    AppAnalytics.setEntitlement(isPro: false);
    notifyListeners();
  }

  void _readTesterExpiry() {
    final int? endMs = _prefs.getInt(PrefsService.kPremiumTesterEndsAt);
    testerLifetimeEndsAt = endMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(endMs);
  }

  void _scheduleTesterExpiry() {
    _testerExpiry?.cancel();
    final DateTime? end = testerLifetimeEndsAt;
    if (end == null) return;
    final Duration wait = end.difference(DateTime.now());
    _testerExpiry = Timer(
      wait.isNegative ? Duration.zero : wait,
      () => unawaited(expireTesterLifetimeIfNeeded(force: true)),
    );
  }

  @override
  void dispose() {
    _testerExpiry?.cancel();
    _pendingTimeout?.cancel();
    _subscription.cancel();
    _billing.dispose();
    super.dispose();
  }
}
