import 'package:currency_pro/core/analytics/adjust_analytics.dart';
import 'package:currency_pro/core/app_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Play Adjust tokens match the Android dashboard', () {
    expect(AppConfig.androidAdjustAppToken, '3xsqwfivifi8');
    expect(AppConfig.androidAdjustStartTrialEvent, '8vleqp');
    expect(AppConfig.androidAdjustAdRevenueEvent, 'h09t4e');
  });

  test('Android selects the Play Adjust tokens', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(AdjustAnalytics.appToken, AppConfig.androidAdjustAppToken);
    expect(AdjustAnalytics.startTrialEvent, AppConfig.androidAdjustStartTrialEvent);
    expect(AdjustAnalytics.adRevenueEvent, AppConfig.androidAdjustAdRevenueEvent);
  });
}
