import 'package:currency_pro/core/ads/ads_service.dart';
import 'package:currency_pro/core/analytics/analytics_page.dart';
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

  test('custom_ads sends every sheet parameter', () {
    AppAnalytics.currentScreen = 'converter';
    AppAnalytics.adShownEvent(format: 'interstitial', placement: 'back_to_home');
    expect(names(), contains('custom_ads'));
    expect(names(), isNot(contains('xz')));
    expect(names(), isNot(contains('ad_shown')));
    expect(names(), isNot(contains('d_impression')));
    expect(names(), isNot(contains('custom_ad_event')));
    final Map<String, Object>? p = paramsOf('custom_ads');
    expect(p?['placement'], 'back_to_home');
    expect(p?['ad_status'], 'shown');
    expect(p?['ad_format'], 'interstitial');
    expect(p?['screen_name'], 'home_dashboard');
    expect(p?['feature_category'], 'general_navigation');
    expect(p?['ad_network'], 'admob');
    expect(p?['error_code'], 'none');
  });

  test('custom_ads not_ready uses no_fill', () {
    AppAnalytics.adNotReady(format: 'rewarded', placement: 'hide_ads');
    expect(paramsOf('custom_ads')?['ad_status'], 'not_ready');
    expect(paramsOf('custom_ads')?['ad_format'], 'rewarded');
    expect(paramsOf('custom_ads')?['placement'], 'file_save_or_export');
    expect(paramsOf('custom_ads')?['error_code'], 'no_fill');
  });

  test('requested clicked and closed ads are not logged', () {
    AppAnalytics.adRequested(format: 'interstitial');
    AppAnalytics.adClicked(format: 'banner');
    AppAnalytics.adClosed(format: 'app_open');
    expect(names(), isEmpty);
  });

  test('custom_ads fires for banner native and app open impressions', () {
    AppAnalytics.adShownEvent(format: 'banner', placement: 'bottom');
    AppAnalytics.adShownEvent(format: 'native', placement: 'feed');
    AppAnalytics.adShownEvent(format: 'app_open', placement: 'app_open');
    expect(names(), <String>['custom_ads', 'custom_ads', 'custom_ads']);
    expect(paramsOf('custom_ads')?['ad_format'], 'app_open');
  });

  test('screen_view sends every sheet parameter', () {
    AppAnalytics.logScreenView(
      screenName: 'converter',
      entryMethod: 'home_card',
    );
    final Map<String, Object>? p = paramsOf('screen_view');
    expect(p?['screen_name'], 'home_dashboard');
    expect(p?['screen_class'], 'MainActivity');
    expect(p?['previous_screen'], 'none');
    expect(p?['entry_method'], 'home_card');
    expect(p?['feature_category'], 'general_navigation');
  });

  test('feature_start sends feature_category and source_screen in the tool flow', () {
    AppAnalytics.featureOpened('simulation', from: 'converter');
    expect(names(), <String>['feature_start']);
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
    expect(paramsOf('feature_start')?['source_screen'], 'home_dashboard');
    expect(paramsOf('feature_start')?.containsKey('feature_screen'), isFalse);
    expect(names(), isNot(contains('feature_step_progress')));
    expect(names(), isNot(contains('feature_complete')));
    expect(names(), isNot(contains('feature_opened')));
    expect(names(), isNot(contains('simulation_open')));
  });

  test('sheet screen names are the sample vocabulary', () {
    expect(AppAnalytics.sheetScreenName('splash'), 'splash_screen');
    expect(AppAnalytics.sheetScreenName('converter'), 'home_dashboard');
    expect(AppAnalytics.sheetScreenName('simulation'), 'simulation');
    expect(AppAnalytics.sheetScreenName('trend_chart'), 'trend_chart');
    expect(AppAnalytics.sheetScreenName('metals'), 'metals');
    expect(AppAnalytics.sheetScreenName('rate_list'), 'rate_list');
    expect(AppAnalytics.sheetScreenName('multi_currency'), 'multi_currency_converter');
    expect(AppAnalytics.sheetScreenName('onboarding_1'), 'onboarding_1');
    expect(AppAnalytics.sheetScreenName('onboarding_2'), 'onboarding_2');
    expect(AppAnalytics.sheetScreenName('trip_detail'), 'trip_detail');
    expect(AppAnalytics.sheetScreenName('premium'), 'paywall_screen');
    expect(AppAnalytics.sheetScreenName('settings'), 'settings_screen');
    expect(AppAnalytics.sheetScreenName('calculators'), 'calculator_hub_screen');
    expect(AppAnalytics.sheetScreenName('loan'), 'loan');
    expect(AppAnalytics.sheetScreenName('scientific'), 'scientific');
    expect(AppAnalytics.sheetScreenName('bmi'), 'bmi');
    expect(AppAnalytics.sheetScreenName('unit_length'), 'unit_length');
    expect(AppAnalytics.sheetScreenName('height'), 'height');
    expect(AppAnalytics.sheetScreenName('converters'), 'unit_converter_hub_screen');
    expect(AppAnalytics.sheetScreenName('vertical_tab_bar'), 'vertical_tab_bar');
    expect(AppAnalytics.sheetScreenName('currency_picker'), 'currency_picker');
    expect(AppAnalytics.isChooserScreen('currency_picker'), isTrue);
    expect(AppAnalytics.isChooserScreen('date_picker'), isTrue);
    expect(AppAnalytics.isChooserScreen('loan'), isFalse);
    expect(AppAnalytics.classForScreen('converter'), 'MainActivity');
    expect(AppAnalytics.classForScreen('premium'), 'PaywallDialog');
    expect(AppAnalytics.classForScreen('simulation'), 'EditorFragment');
    expect(AppAnalytics.categoryForScreen('converter'), 'general_navigation');
    expect(AppAnalytics.categoryForScreen('simulation'), 'currency_converter');
  });

  test('drawer select_content uses vertical_tab_bar', () {
    AppAnalytics.currentScreen = 'simulation';
    AppAnalytics.tap('drawer_settings');
    expect(paramsOf('select_content')?['screen_name'], 'vertical_tab_bar');
    expect(paramsOf('select_content')?['item_id'], 'btn_drawer_settings');
    expect(names(), isNot(contains('screen_view')));
  });

  test('unknown screen names fall back to the last real screen', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    AppAnalytics.currentScreen = 'unknown';
    AppAnalytics.tap('quick_swap');
    expect(paramsOf('select_content')?['screen_name'], isNot('unknown'));
    expect(paramsOf('select_content')?['screen_name'], 'home_dashboard');
    logged.clear();
    AppAnalytics.logScreenView(screenName: 'unknown');
    expect(names(), isNot(contains('screen_view')));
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
    expect(names(), isNot(contains('screen_view')));
    expect(names(), isNot(contains('feature_start')));
  });

  test('feature_start is only for actual tools', () {
    expect(AppAnalytics.isToolWorkflow('converter'), isFalse);
    expect(AppAnalytics.isToolWorkflow('calculators'), isFalse);
    expect(AppAnalytics.isToolWorkflow('converters'), isFalse);
    expect(AppAnalytics.isToolWorkflow('unit_converter_hub_screen'), isFalse);
    expect(AppAnalytics.isToolWorkflow('settings'), isFalse);
    expect(AppAnalytics.isToolWorkflow('premium'), isFalse);
    expect(AppAnalytics.isToolWorkflow('simulation'), isTrue);
    expect(AppAnalytics.isToolWorkflow('loan'), isTrue);
    expect(AppAnalytics.isToolWorkflow('unit_length'), isTrue);
    AppAnalytics.featureOpened('settings', from: 'converter');
    AppAnalytics.featureOpened('converter', from: 'splash');
    AppAnalytics.featureOpened('calculators', from: 'converter');
    expect(names(), isEmpty);
  });

  test('using the home converter starts the tool workflow', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    expect(names(), <String>['screen_view', 'feature_start']);
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
    expect(paramsOf('feature_start')?['source_screen'], 'home_dashboard');
    expect(paramsOf('feature_start')?.containsKey('feature_screen'), isFalse);
    logged.clear();
    AppAnalytics.amountEntered();
    expect(names(), <String>['feature_step_progress']);
    expect(paramsOf('feature_step_progress')?['feature_category'], 'currency_converter');
    expect(paramsOf('feature_step_progress')?['step_number'], 1);
    expect(paramsOf('feature_step_progress')?['step_name'], 'amount_entered');
    expect(names(), isNot(contains('feature_complete')));
    AppAnalytics.conversion(from: 'USD', to: 'PKR', amount: 1);
    expect(
      names(),
      <String>[
        'feature_step_progress',
        'feature_step_progress',
        'feature_complete',
      ],
    );
    expect(paramsOf('feature_complete')?['status'], 'success');
  });

  test('currency and unit picks do not start a tool', () {
    AppAnalytics.selectedCurrency(code: 'PKR', role: 'to');
    AppAnalytics.unit(category: 'length');
    expect(names(), isEmpty);
  });

  test('sidebar tool open is select_content then screen_exit then screen_view', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    AppAnalytics.tap('drawer_trend_chart');
    AppAnalytics.logScreenView(
      screenName: 'trend_chart',
      previousScreen: 'home_dashboard',
    );
    expect(
      names(),
      <String>['select_content', 'screen_exit', 'screen_view', 'feature_start'],
    );
    expect(paramsOf('select_content')?['screen_name'], 'vertical_tab_bar');
    expect(paramsOf('screen_view')?['screen_name'], 'trend_chart');
    expect(paramsOf('screen_exit')?['screen_name'], 'home_dashboard');
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
  });

  test('drawer tool use sends the feature trio with source_screen side_drawer', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    AppAnalytics.tap('drawer_simulation');
    AppAnalytics.logScreenView(
      screenName: 'simulation',
      previousScreen: 'home_dashboard',
    );
    expect(paramsOf('feature_start')?['source_screen'], 'side_drawer');
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
    logged.clear();
    AppAnalytics.amountEntered();
    expect(names(), <String>['feature_step_progress']);
    expect(paramsOf('feature_step_progress')?['step_name'], 'amount_entered');
    expect(names(), isNot(contains('feature_complete')));
    AppAnalytics.completeCurrentTool();
    expect(paramsOf('feature_complete')?['item_count'], 1);
  });

  test('hub card starts the tool before the screen change', () {
    AppAnalytics.logScreenView(screenName: 'calculators');
    logged.clear();
    AppAnalytics.tap('hub_loan');
    AppAnalytics.startToolFromCard('loan');
    AppAnalytics.logScreenView(
      screenName: 'loan',
      previousScreen: 'calculator_hub_screen',
    );
    expect(
      names(),
      <String>['select_content', 'screen_exit', 'screen_view', 'feature_start'],
    );
    expect(paramsOf('screen_view')?['screen_name'], 'loan');
    expect(paramsOf('screen_exit')?['screen_name'], 'calculator_hub_screen');
    expect(paramsOf('feature_start')?['feature_category'], 'calculator');
    expect(paramsOf('feature_start')?['source_screen'], 'calculator_hub_screen');
    expect(paramsOf('feature_start')?.containsKey('feature_screen'), isFalse);
    logged.clear();
    AppAnalytics.amountEntered();
    expect(names(), <String>['feature_step_progress']);
    expect(paramsOf('feature_step_progress')?['feature_category'], 'calculator');
    expect(paramsOf('feature_step_progress')?['step_number'], 1);
    expect(paramsOf('feature_step_progress')?['step_name'], 'loan_amount_entered');
    expect(names(), isNot(contains('feature_complete')));
    AppAnalytics.completeCurrentTool();
    expect(paramsOf('feature_complete')?['feature_category'], 'calculator');
  });

  test('drawer close does not replay the previous screen', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    ScreenTracker.onDrawerChanged(true);
    AppAnalytics.tap('drawer_trend_chart');
    AppAnalytics.logScreenView(
      screenName: 'trend_chart',
      previousScreen: 'home_dashboard',
    );
    ScreenTracker.onDrawerChanged(false);
    expect(names(), <String>[
      'select_content',
      'select_content',
      'screen_exit',
      'screen_view',
      'feature_start',
    ]);
    expect(paramsOf('screen_view')?['screen_name'], 'trend_chart');
    expect(names().where((String n) => n == 'screen_view').length, 1);
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
  });

  test('hub screens do not start a tool', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    AppAnalytics.tap('drawer_calculators');
    AppAnalytics.logScreenView(
      screenName: 'calculators',
      previousScreen: 'home_dashboard',
    );
    expect(names(), <String>['select_content', 'screen_exit', 'screen_view']);
    expect(paramsOf('screen_view')?['screen_name'], 'calculator_hub_screen');
    expect(names(), isNot(contains('feature_start')));
  });

  test('failed tool run fires the tool flow then app_error', () {
    AppAnalytics.ratesFailed(reason: 'timeout');
    expect(
      names(),
      <String>[
        'feature_start',
        'feature_complete',
        'app_error',
      ],
    );
    expect(paramsOf('feature_complete')?['status'], 'failed');
    expect(paramsOf('feature_complete')?['error_reason'], 'invalid_url');
    expect(paramsOf('app_error')?['error_code'], 'ERR_TIMEOUT');
  });

  test('feature_step_progress and feature_complete use sheet params', () {
    AppAnalytics.logScreenView(screenName: 'simulation');
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
    expect(paramsOf('feature_start')?['source_screen'], 'home_dashboard');
    expect(paramsOf('feature_start')?.containsKey('feature_screen'), isFalse);
    logged.clear();
    AppAnalytics.amountEntered();
    expect(names(), <String>['feature_step_progress']);
    expect(paramsOf('feature_step_progress')?['feature_category'], 'currency_converter');
    expect(paramsOf('feature_step_progress')?['step_number'], 1);
    expect(paramsOf('feature_step_progress')?['step_name'], 'amount_entered');
    AppAnalytics.selectedCurrency(code: 'EUR', role: 'to');
    expect(paramsOf('feature_step_progress')?['step_number'], 2);
    expect(paramsOf('feature_step_progress')?['step_name'], 'currency_selected');
    AppAnalytics.completeCurrentTool();
    final Map<String, Object>? done = paramsOf('feature_complete');
    expect(done?['feature_category'], 'currency_converter');
    expect(done?['status'], 'success');
    expect(done?['duration_sec'], isNotNull);
    expect(done?['error_reason'], 'none');
    expect(done?['data_size_mb'], 0);
    expect(done?['output_action'], 'none');
    expect(done?['data_types'], 'documents');
    expect(done?['item_count'], 1);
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

  test('screen_exit last_action is the last user action on that screen', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    AppAnalytics.tap('quick_swap');
    AppAnalytics.logScreenView(screenName: 'simulation');
    expect(paramsOf('screen_exit')?['screen_name'], 'home_dashboard');
    expect(paramsOf('screen_exit')?['last_action'], 'btn_quick_swap');
    expect(paramsOf('screen_view')?['screen_name'], 'simulation');
  });

  test('opening a feature logs feature_start before any step', () {
    AppAnalytics.logScreenView(screenName: 'loan');
    expect(names(), <String>['screen_view', 'feature_start']);
    expect(paramsOf('feature_start')?['feature_category'], 'calculator');
    logged.clear();
    AppAnalytics.amountEntered();
    expect(names(), <String>['feature_step_progress']);
    expect(paramsOf('feature_step_progress')?['step_name'], 'loan_amount_entered');
  });

  test('feature_step_progress uses the specific action name', () {
    AppAnalytics.logScreenView(screenName: 'age');
    logged.clear();
    AppAnalytics.featureStep('date_of_birth_selected');
    expect(paramsOf('feature_step_progress')?['step_name'], 'date_of_birth_selected');
    AppAnalytics.featureStep('name_entered');
    expect(paramsOf('feature_step_progress')?['step_name'], 'name_entered');
    expect(paramsOf('feature_step_progress')?['step_number'], 2);
  });

  test('chooser screens log screen_exit and screen_view without restarting the feature',
      () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    AppAnalytics.logScreenView(screenName: 'currency_picker');
    expect(names(), <String>['screen_exit', 'screen_view']);
    expect(paramsOf('screen_exit')?['screen_name'], 'home_dashboard');
    expect(paramsOf('screen_view')?['screen_name'], 'currency_picker');
    expect(names(), isNot(contains('feature_complete')));
    expect(names(), isNot(contains('feature_start')));
    logged.clear();
    AppAnalytics.logScreenView(
      screenName: 'converter',
      entryMethod: 'back_button',
    );
    expect(names(), <String>['screen_exit', 'screen_view']);
    expect(paramsOf('screen_exit')?['screen_name'], 'currency_picker');
    expect(paramsOf('screen_view')?['screen_name'], 'home_dashboard');
    expect(names(), isNot(contains('feature_start')));
    expect(names(), isNot(contains('feature_complete')));
  });

  test('same-screen options do not emit a new screen_view', () {
    AppAnalytics.logScreenView(screenName: 'simulation');
    logged.clear();
    AppAnalytics.tap('simulation_swap');
    AppAnalytics.selectedCurrency(code: 'GBP', role: 'from');
    AppAnalytics.amountEntered();
    expect(names(), isNot(contains('screen_view')));
    expect(names(), isNot(contains('screen_exit')));
    expect(names(), contains('select_content'));
    expect(names(), isNot(contains('feature_start')));
    expect(names(), contains('feature_step_progress'));
    expect(names(), isNot(contains('feature_complete')));
  });

  test('permission_event sends every sheet parameter', () {
    AppAnalytics.currentScreen = 'onboarding_4';
    AppAnalytics.notificationPromptShown(source: 'onboarding');
    final Map<String, Object>? p = paramsOf('permission_event');
    expect(p?['permission_type'], 'notifications');
    expect(p?['permission_status'], 'prompt_shown');
    expect(p?['screen_name'], 'onboarding_4');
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

  test('each tool keeps its own screen_name', () {
    AppAnalytics.logScreenView(screenName: 'converter');
    logged.clear();
    AppAnalytics.tap('drawer_simulation');
    AppAnalytics.logScreenView(screenName: 'simulation');
    expect(paramsOf('select_content')?['screen_name'], 'vertical_tab_bar');
    expect(paramsOf('screen_view')?['screen_name'], 'simulation');
    expect(paramsOf('screen_exit')?['screen_name'], 'home_dashboard');
    logged.clear();
    AppAnalytics.tap('drawer_rate_list');
    AppAnalytics.logScreenView(screenName: 'rate_list');
    expect(
      names(),
      <String>['select_content', 'screen_exit', 'screen_view', 'feature_start'],
    );
    expect(paramsOf('screen_view')?['screen_name'], 'rate_list');
    expect(paramsOf('screen_exit')?['screen_name'], 'simulation');
    logged.clear();
    AppAnalytics.tap('drawer_metals');
    AppAnalytics.logScreenView(screenName: 'metals');
    expect(paramsOf('screen_view')?['screen_name'], 'metals');
    logged.clear();
    AppAnalytics.tap('quick_swap');
    expect(paramsOf('select_content')?['screen_name'], 'metals');
    expect(paramsOf('select_content')?['screen_name'], isNot('tool_input_screen'));
  });

  test('staying on a screen does not emit idle screen_exit', () {
    AppAnalytics.logScreenView(screenName: 'multi_currency');
    logged.clear();
    AppAnalytics.minimizeApp();
    AppAnalytics.minimizeApp();
    AppAnalytics.logScreenExit(
      screenName: 'multi_currency_converter',
      exitType: 'app_minimized',
    );
    AppAnalytics.logScreenView(screenName: 'multi_currency');
    expect(names(), isEmpty);
  });

  test('select_content and screen_exit use the visible screen name', () {
    AppAnalytics.logScreenView(screenName: 'simulation');
    logged.clear();
    AppAnalytics.tap('simulation_swap');
    expect(paramsOf('select_content')?['screen_name'], 'simulation');
    expect(paramsOf('select_content')?['screen_name'], isNot('tool_input_screen'));
    logged.clear();
    AppAnalytics.tap('drawer_trend_chart');
    AppAnalytics.logScreenView(screenName: 'trend_chart');
    expect(paramsOf('select_content')?['screen_name'], 'vertical_tab_bar');
    expect(paramsOf('screen_exit')?['screen_name'], 'simulation');
    expect(paramsOf('screen_view')?['screen_name'], 'trend_chart');
    logged.clear();
    AppAnalytics.tap('chart_range', <String, Object>{'value': '1W'});
    expect(paramsOf('select_content')?['screen_name'], 'trend_chart');
  });

  test('onboarding continue is select_content then screen_exit then screen_view', () {
    AppAnalytics.logScreenView(screenName: 'onboarding_1');
    logged.clear();
    AppAnalytics.tap('onboarding_continue');
    AppAnalytics.logScreenView(screenName: 'onboarding_2');
    expect(names(), <String>['select_content', 'screen_exit', 'screen_view']);
    expect(paramsOf('select_content')?['screen_name'], 'onboarding_1');
    expect(paramsOf('screen_exit')?['screen_name'], 'onboarding_1');
    expect(paramsOf('screen_view')?['screen_name'], 'onboarding_2');
  });

  test('onboarding events match the sheet', () {
    AppAnalytics.onboardingStep(1);
    expect(names(), <String>['tutorial_begin', 'onboarding_step']);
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

  test('tutorial_begin from splash is not repeated on the first onboarding step', () {
    AppAnalytics.introShown();
    expect(names(), <String>['tutorial_begin']);
    logged.clear();
    AppAnalytics.onboardingStep(1);
    expect(names(), <String>['onboarding_step']);
    expect(paramsOf('onboarding_step')?['step_number'], 1);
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

  testWidgets('calculator hub sub screens log screen_exit and screen_view',
      (WidgetTester tester) async {
    ScreenTracker.launchOverlay = false;
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: <NavigatorObserver>[ScreenTracker.observer],
      initialRoute: Routes.calculators,
      routes: <String, WidgetBuilder>{
        Routes.calculators: (_) => const AnalyticsPage(
              name: 'calculators',
              child: Text('hub'),
            ),
        Routes.loan: (_) => const AnalyticsPage(
              name: 'loan',
              child: Text('loan'),
            ),
        Routes.scientific: (_) => const AnalyticsPage(
              name: 'scientific',
              child: Text('scientific'),
            ),
      },
    ));
    await tester.pumpAndSettle();
    logged.clear();
    AppAnalytics.tap('hub_loan');
    nav.currentState!.pushNamed(Routes.loan);
    await tester.pumpAndSettle();
    expect(
      names().where((String n) => n == 'screen_exit' || n == 'screen_view').toList(),
      <String>['screen_exit', 'screen_view'],
    );
    expect(paramsOf('screen_exit')?['screen_name'], 'calculator_hub_screen');
    expect(paramsOf('screen_exit')?['last_action'], 'btn_hub_loan');
    expect(paramsOf('screen_view')?['screen_name'], 'loan');
    logged.clear();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(paramsOf('screen_exit')?['screen_name'], 'loan');
    expect(paramsOf('screen_view')?['screen_name'], 'calculator_hub_screen');
    logged.clear();
    nav.currentState!.pushNamed(Routes.scientific);
    await tester.pumpAndSettle();
    expect(paramsOf('screen_exit')?['screen_name'], 'calculator_hub_screen');
    expect(paramsOf('screen_view')?['screen_name'], 'scientific');
  });

  testWidgets('unit converter sub screens log screen_exit and screen_view',
      (WidgetTester tester) async {
    ScreenTracker.launchOverlay = false;
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: <NavigatorObserver>[ScreenTracker.observer],
      initialRoute: Routes.converters,
      routes: <String, WidgetBuilder>{
        Routes.converters: (_) => const AnalyticsPage(
              name: 'converters',
              child: Text('units'),
            ),
      },
    ));
    await tester.pumpAndSettle();
    logged.clear();
    nav.currentState!.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/unit-length'),
        builder: (_) => const AnalyticsPage(
          name: 'unit_length',
          child: Text('length'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      names().where((String n) => n == 'screen_exit' || n == 'screen_view').toList(),
      <String>['screen_exit', 'screen_view'],
    );
    expect(paramsOf('screen_exit')?['screen_name'], 'unit_converter_hub_screen');
    expect(paramsOf('screen_view')?['screen_name'], 'unit_length');
    logged.clear();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(paramsOf('screen_exit')?['screen_name'], 'unit_length');
    expect(paramsOf('screen_view')?['screen_name'], 'unit_converter_hub_screen');
  });

  testWidgets('sidebar tool open starts the feature and tracks screens',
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
        Routes.settings: (_) => const Text('settings'),
      },
    ));
    logged.clear();
    ScreenTracker.onDrawerChanged(true);
    AppAnalytics.tap('drawer_multi_currency');
    nav.currentState!.pushNamed(Routes.multi);
    await tester.pumpAndSettle();
    ScreenTracker.onDrawerChanged(false);
    expect(
      names().where((String n) => n == 'select_content' || n == 'screen_exit' || n == 'screen_view').toList(),
      <String>['select_content', 'select_content', 'screen_exit', 'screen_view'],
    );
    expect(paramsOf('select_content')?['screen_name'], 'vertical_tab_bar');
    expect(names(), contains('feature_start'));
    expect(paramsOf('screen_view')?['screen_name'], 'multi_currency_converter');
    expect(paramsOf('feature_start')?['feature_category'], 'currency_converter');
    expect(names(), isNot(contains('multi_currency_open')));
    expect(names(), isNot(contains('screen_change')));
    logged.clear();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(paramsOf('screen_view')?['entry_method'], 'back_button');
    expect(paramsOf('screen_view')?['screen_name'], 'home_dashboard');
    expect(
      names().where((String n) => n == 'screen_exit').length,
      1,
    );
    expect(paramsOf('screen_exit')?['screen_name'], 'multi_currency_converter');
    expect(names(), contains('feature_start'));
    logged.clear();
    nav.currentState!.pushNamed(Routes.settings);
    await tester.pumpAndSettle();
    expect(names(), contains('screen_view'));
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
    expect(AdsService.canOfferColdStart(
      homeReady: true,
      alreadyOffered: false,
      muted: false,
      adsEnabled: true,
      firstInstall: true,
    ), isFalse);
  });
}
