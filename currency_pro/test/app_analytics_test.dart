import 'package:currency_pro/core/analytics/app_analytics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sheet event names are used exactly', () {
    expect(AppAnalytics.customAds, 'custom_ads');
    expect(AppAnalytics.xz, 'custom_ads');
    expect(AppAnalytics.screenView, 'screen_view');
    expect(AppAnalytics.featureStart, 'feature_start');
    expect(AppAnalytics.selectContent, 'select_content');
    expect(AppAnalytics.featureStepProgress, 'feature_step_progress');
    expect(AppAnalytics.featureComplete, 'feature_complete');
    expect(AppAnalytics.screenExit, 'screen_exit');
    expect(AppAnalytics.permissionEvent, 'permission_event');
    expect(AppAnalytics.tutorialBegin, 'tutorial_begin');
    expect(AppAnalytics.onboardingStepEvent, 'onboarding_step');
    expect(AppAnalytics.tutorialComplete, 'tutorial_complete');
    expect(AppAnalytics.viewPromotion, 'view_promotion');
    expect(AppAnalytics.beginCheckout, 'begin_checkout');
    expect(AppAnalytics.purchaseEvent, 'purchase');
    expect(AppAnalytics.subscriptionEvent, 'subscription_event');
    expect(AppAnalytics.appErrorEvent, 'app_error');
  });

  test('user property names match the sheet', () {
    expect(AppAnalytics.subscriptionTier, 'subscription_tier');
    expect(AppAnalytics.isPayingUser, 'is_paying_user');
  });

  test('reserved automatic events are not logged by the app', () {
    expect(
      AppAnalytics.automaticSdkEvents,
      <String>{
        'first_open',
        'session_start',
        'app_update',
        'os_update',
        'app_exception',
      },
    );
    final List<String> names = <String>[];
    AppAnalytics.onLog = (String name, Map<String, Object>? _) {
      names.add(name);
    };
    AppAnalytics.resetForTest();
    AppAnalytics.log('first_open');
    AppAnalytics.log('session_start');
    AppAnalytics.log('app_update');
    AppAnalytics.log('os_update');
    AppAnalytics.log('app_exception');
    AppAnalytics.onLog = null;
    expect(names, isEmpty);
    expect(AppAnalytics.sheetEventNames.contains('session_start'), isFalse);
  });

  test('non-sheet event names are dropped', () {
    final List<String> names = <String>[];
    AppAnalytics.onLog = (String name, Map<String, Object>? _) {
      names.add(name);
    };
    AppAnalytics.resetForTest();
    AppAnalytics.log('ad_shown');
    AppAnalytics.log('d_impression');
    AppAnalytics.log('custom_ad_event');
    AppAnalytics.log('user_tap');
    AppAnalytics.log('xz');
    AppAnalytics.log('custom_ads');
    AppAnalytics.onLog = null;
    expect(names, <String>['custom_ads']);
  });

  test('error_message is truncated and paths are stripped', () {
    final String long = 'x' * 150;
    expect(AppAnalytics.sanitizeErrorMessage(long).length, 100);
    expect(
      AppAnalytics.sanitizeErrorMessage(r'failed C:\Users\me\secret.txt boom'),
      contains('[path]'),
    );
    expect(
      AppAnalytics.sanitizeErrorMessage(r'failed C:\Users\me\secret.txt boom'),
      isNot(contains(r'C:\Users')),
    );
  });
}
