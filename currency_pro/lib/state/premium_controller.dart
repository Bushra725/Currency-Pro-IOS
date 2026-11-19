import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/analytics/adjust_analytics.dart';
import '../core/analytics/app_analytics.dart';
import '../core/app_config.dart';
import '../core/utils/links.dart';
import '../data/services/prefs_service.dart';
import 'premium_billing.dart';

enum PremiumNotice {
  restored,
  nothing,
  failed,
  storeUnavailable,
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

  bool get isLifetime =>
      activeProductId == AppConfig.premiumLifetimeId && isPremium;

  Future<void> start() async {
    isPremium = _prefs.getBool(PrefsService.kPremium) ?? false;
    activeProductId = _prefs.getString(PrefsService.kPremiumProductId);
    notifyListeners();
    await reloadCatalog();
    notifyListeners();
    unawaited(refreshFromStore());
  }

  Future<void> reloadCatalog() async {
    try {
      final Map<String, String> store = await _billing.loadPrices();
      prices = <String, String>{
        ...AppConfig.premiumFallbackPrices,
        ...store,
      };
      storePrice = prices[AppConfig.premiumLifetimeId] ??
          prices[AppConfig.premiumYearlyId] ??
          prices[AppConfig.premiumMonthlyId];
    } catch (_) {
      prices = Map<String, String>.from(AppConfig.premiumFallbackPrices);
      storePrice = prices[AppConfig.premiumLifetimeId];
    }
    notifyListeners();
  }

  Future<void> refreshFromStore() async {
    try {
      await _billing.restore();
    } catch (e) {
      debugPrint('Premium refresh failed: $e');
    }
  }

  Future<void> buy([String? productId]) async {
    final String sku = productId ?? AppConfig.premiumLifetimeId;
    if (busy) return;
    if (isPremium && AppConfig.premiumRank(sku) <=
        AppConfig.premiumRank(activeProductId ?? '')) {
      return;
    }
    busy = true;
    notice = null;
    notifyListeners();
    final bool started;
    try {
      started = await _billing.buy(sku);
    } catch (_) {
      busy = false;
      notice = PremiumNotice.failed;
      notifyListeners();
      return;
    }
    if (!started && !isPremium) {
      busy = false;
      notice = PremiumNotice.storeUnavailable;
      notifyListeners();
    }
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
    switch (update.kind) {
      case PremiumUpdateKind.purchased:
        unawaited(_grant(update.productId, trackTrial: true));
        busy = false;
        if (update.cancelInStoreSku != null) {
          notice = PremiumNotice.cancelPreviousInStore;
          unawaited(
            openSubscriptionManagement(sku: update.cancelInStoreSku),
          );
        }
      case PremiumUpdateKind.restored:
        unawaited(_grant(update.productId, trackTrial: false));
        busy = false;
        if (notice != PremiumNotice.cancelPreviousInStore) {
          notice = PremiumNotice.restored;
        }
      case PremiumUpdateKind.expired:
        unawaited(_revoke());
        busy = false;
      case PremiumUpdateKind.pending:
        busy = true;
      case PremiumUpdateKind.failed:
        busy = false;
        notice = PremiumNotice.failed;
      case PremiumUpdateKind.canceled:
        busy = false;
    }
    notifyListeners();
  }

  Future<void> _grant(String productId, {required bool trackTrial}) async {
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
    if (trackTrial) {
      if (!wasPremium) AdjustAnalytics.trackStartTrial();
      AppAnalytics.purchase(productId: activeProductId!);
    }
    notifyListeners();
  }

  Future<void> _revoke() async {
    if (!isPremium && activeProductId == null) return;
    isPremium = false;
    activeProductId = null;
    await _prefs.setBool(PrefsService.kPremium, false);
    await _prefs.remove(PrefsService.kPremiumProductId);
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription.cancel();
    _billing.dispose();
    super.dispose();
  }
}
