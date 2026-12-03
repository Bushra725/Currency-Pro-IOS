import 'package:currency_pro/core/ads/ads_service.dart';
import 'package:currency_pro/core/analytics/app_analytics.dart';
import 'package:currency_pro/core/analytics/screen_tracker.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final List<MapEntry<String, Map<String, Object>?>> logged =
      <MapEntry<String, Map<String, Object>?>>[];

  setUp(() {
    logged.clear();
    AppAnalytics.resetForTest();
    AppAnalytics.onLog = (String name, Map<String, Object>? params) {
      logged.add(MapEntry<String, Map<String, Object>?>(name, params));
    };
  });

  tearDown(() => AppAnalytics.onLog = null);

  List<String> names() =>
      logged.map((MapEntry<String, Map<String, Object>?> e) => e.key).toList();

  Map<String, Object>? paramsOf(String event) {
    for (final MapEntry<String, Map<String, Object>?> e in logged.reversed) {
      if (e.key == event) return e.value;
    }
    return null;
  }

  test('xz sends every sheet parameter', () {
    AppAnalytics.currentScreen = 'converter';
    AppAnalytics.adShownEvent(format: 'interstitial', placement: 'back_to_home');
    expect(names(), contains('xz'));
    expect(names(), isNot(contains('ad_shown')));
    expect(names(), isNot(contains('d_impression')));
    expect(names(), isNot(contains('custom_ad_event')));
    final Map<String, Object>? p = paramsOf('xz');
    expect(p?['placement'], 'back_to_home');
    expect(p?['ad_status'], 'shown');
    expect(p?['ad_format'], 'interstitial');
    expect(p?['screen_name'], 'home_dashboard');
    expect(p?['feature_category'], 'currency_converter');
    expect(p?['ad_network'], 'admob');
    expect(p?['error_code'], 'none');
  });

  test('xz not_ready uses no_fill', () {
    AppAnalytics.adNotReady(format: 'rewarded', placement: 'hide_ads');
    expect(paramsOf('xz')?['ad_status'], 'not_ready');
    expect(paramsOf('xz')?['ad_format'], 'rewarded');
    expect(paramsOf('xz')?['placement'], 'file_save_or_export');
    expect(paramsOf('xz')?['error_code'], 'no_fill');
  });

  test('requested clicked and closed ads are not logged', () {
    AppAnalytics.adRequested(format: 'interstitial');
    AppAnalytics.adClicked(format: 'banner');
    AppAnalytics.adClosed(format: 'app_open');
    expect(names(), isEmpty);
  });

  test('screen_view sends every sheet parameter', () {
    AppAnalytics.logScreenView(
      screenName: 'converter',
      entryMethod: 'home_card',
    );
    final Map<String, Object>? p = paramsOf('screen_view');
    expect(p?['screen_name'], 'home_dashboard');
    expect(p?['screen_class'], 'ConverterPage');
    expect(p?['previous_screen'], 'none');
    expect(p?['entry_method'], 'home_card');
    expect(p?['feature_category'], 'currency_converter');
  });

  test('feature_start sends feature_category and source_screen', () {
    AppAnalytics.featureOpened('simulation', from: 'converter');
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
    expect(paramsOf('feature_start')?['source_screen'], 'home_dashboard');
    expect(names(), isNot(contains('feature_opened')));
    expect(names(), isNot(contains('simulation_open')));
  });

  test('select_content sends every sheet parameter', () {
    AppAnalytics.currentScreen = 'settings';
    AppAnalytics.tap('settings_open_theme');
    final Map<String, Object>? p = paramsOf('select_content');
    expect(p?['content_type'], 'button');
    expect(p?['item_id'], 'btn_settings_open_theme');
    expect(p?['screen_name'], 'settings_screen');
    expect(p?['feature_category'], 'general_navigation');
    expect(p?['selection_value'], 'none');
    expect(names(), isNot(contains('user_tap')));
  });

  test('feature_step_progress and feature_complete use sheet params', () {
    AppAnalytics.logFeatureStepProgress(
      featureCategory: 'currency_converter',
      stepNumber: 1,
      stepName: 'file_selected',
    );
    expect(paramsOf('feature_step_progress')?['step_number'], 1);
    expect(paramsOf('feature_step_progress')?['step_name'], 'file_selected');
    AppAnalytics.conversion(from: 'USD', to: 'PKR', amount: 1);
    final Map<String, Object>? done = paramsOf('feature_complete');
    expect(done?['feature_category'], 'currency_converter');
    expect(done?['status'], 'success');
    expect(done?.containsKey('duration_sec'), isTrue);
    expect(done?.containsKey('error_reason'), isTrue);
    expect(done?.containsKey('data_size_mb'), isTrue);
    expect(done?.containsKey('output_action'), isTrue);
    expect(done?.containsKey('data_types'), isTrue);
    expect(done?.containsKey('item_count'), isTrue);
    expect(names(), isNot(contains('conversion_performed')));
  });

  test('screen_exit sends every sheet parameter', () {
    AppAnalytics.logScreenExit(
      screenName: 'premium',
      exitType: 'back_pressed',
      timeSpentSec: 3,
      lastAction: 'btn_subscribe',
    );
    final Map<String, Object>? p = paramsOf('screen_exit');
    expect(p?['screen_name'], 'paywall_screen');
    expect(p?['exit_type'], 'back_pressed');
    expect(p?['time_spent_sec'], 3);
    expect(p?['last_action'], 'btn_subscribe');
  });

  test('permission_event sends every sheet parameter', () {
    AppAnalytics.notificationPromptShown(source: 'onboarding');
    final Map<String, Object>? p = paramsOf('permission_event');
    expect(p?['permission_type'], 'notifications');
    expect(p?['permission_status'], 'prompt_shown');
    expect(p?['screen_name'], 'onboarding_screen');
    expect(p?['feature_category'], 'general_navigation');
    expect(p?['trigger_source'], 'auto_on_launch');
    expect(p?['request_attempt'], 1);
    expect(p?['popup_type'], 'system_dialog');
    logged.clear();
    AppAnalytics.notificationResult(status: 'granted', source: 'onboarding');
    expect(paramsOf('permission_event')?['permission_status'], 'granted');
    expect(names(), isNot(contains('notification_permission')));
    expect(names(), isNot(contains('notification_permission_granted')));
  });

  test('onboarding events match the sheet', () {
    AppAnalytics.onboardingStep(1);
    expect(names(), containsAll(<String>['tutorial_begin', 'onboarding_step']));
    expect(paramsOf('tutorial_begin')?['onboarding_type'], 'first_launch_intro');
    expect(paramsOf('onboarding_step')?['step_number'], 1);
    expect(paramsOf('onboarding_step')?['step_name'], 'feature_intro_1');
    expect(paramsOf('onboarding_step')?['user_action'], 'viewed');
    expect(paramsOf('onboarding_step')?.containsKey('time_spent_sec'), isTrue);
    logged.clear();
    AppAnalytics.onboardingSkip(2);
    expect(paramsOf('onboarding_step')?['user_action'], 'skipped');
    expect(paramsOf('tutorial_complete')?['completion_type'], 'skipped_early');
    expect(
      paramsOf('tutorial_complete')?.containsKey('total_time_sec'),
      isTrue,
    );
  });

  test('subscription events match the sheet', () {
    AppAnalytics.paywallShown(source: 'settings');
    expect(paramsOf('view_promotion')?['promotion_name'], 'pro_paywall_v1');
    expect(paramsOf('view_promotion')?['creative_slot'], 'settings_banner');
    AppAnalytics.purchaseStarted(productId: 'currencypro_premium_monthly', value: 2.99, currency: 'USD');
    expect(paramsOf('begin_checkout')?['item_id'], 'pro_monthly');
    expect(paramsOf('begin_checkout')?['value'], 2.99);
    expect(paramsOf('begin_checkout')?['currency'], 'USD');
    AppAnalytics.purchase(
      productId: 'currencypro_premium_monthly',
      transactionId: 'GPA.3312-4589-1234',
      value: 2.99,
      currency: 'USD',
    );
    expect(paramsOf('purchase')?['transaction_id'], 'GPA.3312-4589-1234');
    expect(paramsOf('purchase')?['item_id'], 'pro_monthly');
    AppAnalytics.purchaseCanceled(productId: 'currencypro_premium_yearly');
    expect(paramsOf('subscription_event')?['sub_status'], 'checkout_cancelled');
    expect(paramsOf('subscription_event')?['plan_id'], 'pro_yearly');
    expect(paramsOf('subscription_event')?['billing_error_code'], 'user_canceled');
    expect(names(), isNot(contains('in_app_purchase')));
    expect(names(), isNot(contains('paywall_viewed')));
    expect(names(), isNot(contains('purchase_started')));
  });

  test('app_error sends breadcrumb fields', () {
    AppAnalytics.tap('btn_export');
    AppAnalytics.logScreenView(screenName: 'simulation');
    AppAnalytics.error('SocketTimeoutException at /Users/me/file', source: 'flutter');
    final Map<String, Object>? p = paramsOf('app_error');
    expect(p?['error_category'], isNotNull);
    expect(p?['error_code'], isNotNull);
    expect(p?['error_message'], isNot(contains('/Users/')));
    expect('${p?['error_message']}'.length, lessThanOrEqualTo(100));
    expect(p?['screen_name'], isNotNull);
    expect(p?['feature_category'], isNotNull);
    expect(p?['trigger_action'], isNotNull);
    expect(p?['previous_screen'], isNotNull);
    expect(p?['previous_action'], isNotNull);
    expect(p?['network_status'], isNotNull);
    expect(p?['is_fatal'], 'false');
  });

  testWidgets('navigation logs screen_view and feature_start, not old open events',
      (WidgetTester tester) async {
    ScreenTracker.launchOverlay = false;
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: <NavigatorObserver>[ScreenTracker()],
      initialRoute: Routes.home,
      routes: <String, WidgetBuilder>{
        Routes.home: (_) => const Text('home'),
        Routes.multi: (_) => const Text('multi'),
      },
    ));
    logged.clear();
    AppAnalytics.tap('drawer_multi_currency');
    nav.currentState!.pushNamed(Routes.multi);
    await tester.pumpAndSettle();
    expect(names(), contains('select_content'));
    expect(names(), contains('screen_view'));
    expect(names(), contains('feature_start'));
    expect(names(), isNot(contains('multi_currency_open')));
    expect(names(), isNot(contains('screen_change')));
    logged.clear();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(paramsOf('screen_view')?['entry_method'], 'back_button');
    expect(names(), isNot(contains('feature_start')));
  });

  test('remote config cooldown helpers still compile', () {
    expect(RemoteConfigService.defaults.containsKey('ads_enabled'), isTrue);
    expect(AdsService.canOfferColdStart(
      homeReady: true,
      alreadyOffered: false,
      muted: false,
      adsEnabled: true,
    ), isTrue);
  });
}
