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
    expect(AppAnalytics.screenOpened, 'screen_opened');
    expect(AppAnalytics.featureUsed, 'feature_used');
    expect(AppAnalytics.adShown, 'ad_shown');
    expect(AppAnalytics.dImpression, 'd_impression');
    expect(AppAnalytics.customAdEvent, 'custom_ad_event');
    expect(AppAnalytics.adPaid, 'ad_paid');
    expect(AppAnalytics.themeChanged, 'theme_changed');
    expect(AppAnalytics.languageChanged, 'language_changed');
    expect(AppAnalytics.settingsChanged, 'settings_changed');
    expect(AppAnalytics.tripCreated, 'trip_created');
    expect(AppAnalytics.expenseAdded, 'expense_added');
    expect(AppAnalytics.clockAdded, 'clock_added');
    expect(AppAnalytics.unitConverted, 'unit_converted');
    expect(AppAnalytics.calculatorUsed, 'calculator_used');
    expect(AppAnalytics.simulationRun, 'simulation_run');
    expect(AppAnalytics.rateListApplied, 'rate_list_applied');
    expect(AppAnalytics.favoriteToggled, 'favorite_toggled');
    expect(AppAnalytics.remoteConfigLoaded, 'remote_config_loaded');
    expect(AppAnalytics.screenChange, 'screen_change');
    expect(AppAnalytics.userTap, 'user_tap');
  });
}
