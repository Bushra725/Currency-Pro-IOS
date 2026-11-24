import 'package:adjust_sdk/adjust.dart';
import 'package:adjust_sdk/adjust_ad_revenue.dart';
import 'package:adjust_sdk/adjust_config.dart';
import 'package:adjust_sdk/adjust_event.dart';
import 'package:flutter/foundation.dart';

import '../app_config.dart';

/// Adjust attribution for the Play / App Store builds.
///
/// Both stores use the same app token and `start_trial` / `ad_revenue_adjust`
/// events.
class AdjustAnalytics {
  const AdjustAnalytics._();

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  static String get appToken => _android
      ? AppConfig.androidAdjustAppToken
      : AppConfig.iosAdjustAppToken;

  static String get startTrialEvent => _android
      ? AppConfig.androidAdjustStartTrialEvent
      : AppConfig.iosAdjustStartTrialEvent;

  static String get adRevenueEvent => _android
      ? AppConfig.androidAdjustAdRevenueEvent
      : AppConfig.iosAdjustAdRevenueEvent;

  static Future<void> initialize() async {
    if (!_supported) return;
    try {
      final AdjustConfig config = AdjustConfig(
        appToken,
        kReleaseMode ? AdjustEnvironment.production : AdjustEnvironment.sandbox,
      );
      config.logLevel =
          kReleaseMode ? AdjustLogLevel.suppress : AdjustLogLevel.verbose;
      // Splash asks ATT after runApp. Wait so the first session can include IDFA.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        config.attConsentWaitingInterval = 30;
      }
      Adjust.initSdk(config);
    } catch (e) {
      debugPrint('Adjust init failed: $e');
    }
  }

  static void trackStartTrial() {
    _trackEvent(startTrialEvent);
  }

  /// Records AdMob paid impressions through both Adjust Ad Revenue and the
  /// dashboard `ad_revenue_adjust` event.
  static void trackAdRevenue({
    required num valueMicros,
    required String currencyCode,
    String? adUnitId,
    String? network,
  }) {
    if (!_supported) return;
    final double amount = valueMicros.toDouble() / 1000000.0;
    final String currency =
        currencyCode.isEmpty ? 'USD' : currencyCode.toUpperCase();
    try {
      final AdjustAdRevenue revenue = AdjustAdRevenue('admob_sdk');
      revenue.setRevenue(amount, currency);
      if (adUnitId != null && adUnitId.isNotEmpty) {
        revenue.adRevenueUnit = adUnitId;
      }
      if (network != null && network.isNotEmpty) {
        revenue.adRevenueNetwork = network;
      }
      Adjust.trackAdRevenue(revenue);
    } catch (e) {
      debugPrint('Adjust ad revenue failed: $e');
    }
    _trackEvent(adRevenueEvent, revenue: amount, currency: currency);
  }

  static void _trackEvent(
    String token, {
    double? revenue,
    String? currency,
  }) {
    if (!_supported || token.isEmpty) return;
    try {
      final AdjustEvent event = AdjustEvent(token);
      if (revenue != null && currency != null) {
        event.setRevenue(revenue, currency);
      }
      Adjust.trackEvent(event);
    } catch (e) {
      debugPrint('Adjust event $token failed: $e');
    }
  }
}
