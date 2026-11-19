import 'package:currency_pro/core/analytics/app_analytics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Firebase event names match the product analytics list', () {
    expect(AppAnalytics.conversionPerformed, 'conversion_performed');
    expect(AppAnalytics.currencySelected, 'currency_selected');
    expect(AppAnalytics.currencySwapped, 'currency_swapped');
    expect(AppAnalytics.ratesLoadFailed, 'rates_load_failed');
    expect(AppAnalytics.ratesRefreshed, 'rates_refreshed');
    expect(AppAnalytics.rateChartViewed, 'rate_chart_viewed');
    expect(AppAnalytics.rateAlertCreated, 'rate_alert_created');
    expect(AppAnalytics.onboardingCompleted, 'onboarding_completed');
    expect(AppAnalytics.paywallViewed, 'paywall_viewed');
    expect(AppAnalytics.purchaseCompleted, 'purchase_completed');
    expect(AppAnalytics.purchaseRestored, 'purchase_restored');
    expect(AppAnalytics.appError, 'app_error');
  });
}
