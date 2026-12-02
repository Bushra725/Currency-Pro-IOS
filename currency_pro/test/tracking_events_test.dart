import 'package:currency_pro/core/ads/ads_service.dart';
import 'package:currency_pro/core/analytics/app_analytics.dart';
import 'package:currency_pro/core/analytics/screen_tracker.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Checks that every event requested for 1.6.30 fires, with the right name
/// and parameters, without needing Firebase.
void main() {
  final List<MapEntry<String, Map<String, Object>?>> logged =
      <MapEntry<String, Map<String, Object>?>>[];

  setUp(() {
    logged.clear();
    AppAnalytics.adLevelNumber = 0;
    AppAnalytics.resetNotificationDedupeForTest();
    AppAnalytics.onLog = (String name, Map<String, Object>? params) {
      logged.add(MapEntry<String, Map<String, Object>?>(name, params));
    };
  });

  tearDown(() => AppAnalytics.onLog = null);

  List<String> names() => logged.map((MapEntry<String, Map<String, Object>?> e) => e.key).toList();

  Map<String, Object>? paramsOf(String event) {
    for (final MapEntry<String, Map<String, Object>?> e in logged.reversed) {
      if (e.key == event) return e.value;
    }
    return null;
  }

  group('requested feature-open events', () {
    // Item number from the request -> (route, event name).
    const Map<String, List<String>> requested = <String, List<String>>{
      '3 real-time currency': <String>[Routes.home, 'real_time_currency_open'],
      '4 multi currency': <String>[Routes.multi, 'multi_currency_open'],
      '6 trend chart': <String>[Routes.charts, 'trend_chart_open'],
      '7 dollar bitcoin': <String>[Routes.assets, 'dollar_bitcoin_rates_open'],
      '8 exchange rate list': <String>[Routes.rateList, 'exchange_rate_list_open'],
      '9 simulation': <String>[Routes.simulation, 'simulation_open'],
      '10 rate adjustment': <String>[Routes.adjustment, 'rate_adjustment_open'],
      '11 currency profile': <String>[Routes.profile, 'currency_profile_open'],
      '12 rate alert': <String>[Routes.alerts, 'rate_alert_open'],
      '13 travel budget': <String>[Routes.travel, 'travel_budget_open'],
      '14 calculator hub': <String>[Routes.calculators, 'calculator_hub_open'],
      '15 unit converter': <String>[Routes.converters, 'unit_converter_open'],
      '16 tip calculator': <String>[Routes.tip, 'tip_calculator_open'],
      '17 world clock': <String>[Routes.clock, 'world_clock_open'],
      '18 language screen': <String>[Routes.language, 'language_screen_open'],
      '19 theme screen': <String>[Routes.theme, 'theme_screen_open'],
    };

    for (final MapEntry<String, List<String>> item in requested.entries) {
      test('${item.key} -> ${item.value[1]}', () {
        final String screen = Routes.analyticsName(item.value[0]);
        AppAnalytics.featureOpened(screen, from: 'drawer');
        expect(names(), contains(item.value[1]));
        expect(paramsOf(item.value[1])?['from_screen'], 'drawer');
      });
    }

    test('every route in the app has an open event', () {
      for (final String route in Routes.table().keys) {
        final String screen = Routes.analyticsName(route);
        expect(
          AppAnalytics.screenOpenEvents.containsKey(screen),
          isTrue,
          reason: '$route ($screen) has no *_open event',
        );
      }
    });

    test('unit converter categories log unit_category_open', () {
      AppAnalytics.featureOpened('unit_length', from: 'converters');
      expect(paramsOf('unit_category_open')?['category'], 'length');
    });

    test('event names follow Firebase rules', () {
      final RegExp valid = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,39}$');
      final List<String> all = <String>[
        ...AppAnalytics.screenOpenEvents.values,
        AppAnalytics.introScreenView,
        AppAnalytics.onboardingStepView,
        AppAnalytics.onboardingSkipped,
        AppAnalytics.notificationPermission,
        AppAnalytics.notificationPermissionRequested,
        AppAnalytics.notificationPermissionGranted,
        AppAnalytics.notificationPermissionDenied,
        AppAnalytics.notificationScheduled,
        AppAnalytics.notificationReceived,
        AppAnalytics.notificationDisplayed,
        AppAnalytics.notificationShown,
        AppAnalytics.notificationOpened,
        AppAnalytics.notificationDismissed,
        AppAnalytics.notificationActionClicked,
        AppAnalytics.notificationSettingsChanged,
        AppAnalytics.notificationCancelled,
        AppAnalytics.notificationDeliveryFailed,
        AppAnalytics.featureOpenedEvent,
        AppAnalytics.featureCompletedEvent,
        AppAnalytics.proFeatureBlocked,
        AppAnalytics.adShown,
        AppAnalytics.dImpression,
        AppAnalytics.customAdEvent,
        AppAnalytics.adLoadFailed,
        AppAnalytics.adShowFailed,
        AppAnalytics.rewardedAdCompleted,
        AppAnalytics.consentDenied,
        AppAnalytics.planSelected,
        AppAnalytics.purchaseCancelled,
        AppAnalytics.restorePurchaseClicked,
        AppAnalytics.entitlementRevoked,
        AppAnalytics.rateChartClick,
        AppAnalytics.unitCategoryOpen,
        AppAnalytics.pushReceived,
        AppAnalytics.pushOpened,
        AppAnalytics.pushTokenRegistered,
        AppAnalytics.simulationRun,
        AppAnalytics.themeChanged,
        AppAnalytics.languageChanged,
      ];
      for (final String name in all) {
        expect(valid.hasMatch(name), isTrue, reason: name);
        expect(name.startsWith('firebase_'), isFalse, reason: name);
        expect(name.startsWith('google_'), isFalse, reason: name);
        expect(name.startsWith('ga_'), isFalse, reason: name);
      }
    });
  });

  group('screen tracker fires open events on navigation', () {
    testWidgets('push logs <feature>_open, back does not', (WidgetTester tester) async {
      ScreenTracker.launchOverlay = false;
      final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        navigatorObservers: <NavigatorObserver>[ScreenTracker()],
        initialRoute: Routes.home,
        routes: <String, WidgetBuilder>{
          Routes.home: (_) => const Text('home'),
          Routes.multi: (_) => const Text('multi'),
          Routes.charts: (_) => const Text('charts'),
        },
      ));
      logged.clear();

      AppAnalytics.tap('drawer_multi_currency');
      nav.currentState!.pushNamed(Routes.multi);
      await tester.pumpAndSettle();
      expect(names(), contains('multi_currency_open'));
      expect(paramsOf('multi_currency_open')?['source'], 'drawer_multi_currency');

      logged.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(names(), isNot(contains('real_time_currency_open')),
          reason: 'going back is not choosing the screen again');
      expect(names(), contains(AppAnalytics.screenChange));

      logged.clear();
      nav.currentState!.pushNamed(Routes.charts);
      await tester.pumpAndSettle();
      expect(names(), contains('trend_chart_open'));
    });
  });

  group('other requested events', () {
    test('1 first intro screen', () {
      AppAnalytics.onboardingStep(1);
      expect(names(), containsAll(<String>['intro_screen_view', 'onboarding_step_view']));
      expect(paramsOf('onboarding_step_view')?['step'], 1);
      logged.clear();
      AppAnalytics.onboardingStep(2);
      expect(names(), isNot(contains('intro_screen_view')));
    });

    test('2 notification allowed / denied', () {
      AppAnalytics.notificationResult(status: 'granted', source: 'onboarding');
      expect(
        names(),
        containsAll(<String>[
          'notification_permission',
          'notification_permission_granted',
        ]),
      );
      logged.clear();
      AppAnalytics.notificationResult(status: 'denied', source: 'settings');
      expect(
        names(),
        containsAll(<String>[
          'notification_permission',
          'notification_permission_denied',
        ]),
      );
      expect(paramsOf('notification_permission_denied')?['source'], 'settings');
      logged.clear();
      AppAnalytics.notificationResult(status: 'not_now', source: 'onboarding');
      expect(names(), contains('notification_permission_denied'));
      expect(paramsOf('notification_permission')?['status'], 'not_now');
    });

    test('notification permission requested carries source', () {
      AppAnalytics.notificationPromptShown(source: 'onboarding');
      expect(names(), contains('notification_permission_requested'));
      expect(paramsOf('notification_permission_requested')?['source'], 'onboarding');
      expect(
        paramsOf('notification_permission_requested')?['notification_type'],
        'system',
      );
    });

    test('notification lifecycle events include shared GA4 params', () {
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationScheduled,
        id: 'daily_rates',
        type: 'local',
        category: 'reminder',
        title: 'Check today\'s rates',
        campaign: 'daily',
        deliveryStatus: 'scheduled',
        targetScreen: '/home',
      );
      final Map<String, Object>? params = paramsOf('notification_scheduled');
      expect(params?['notification_id'], 'daily_rates');
      expect(params?['notification_type'], 'local');
      expect(params?['notification_category'], 'reminder');
      expect(params?['notification_title'], 'Check today\'s rates');
      expect(params?['notification_campaign'], 'daily');
      expect(params?['app_name'], 'CurrencyPro');
      expect(params?['app_version'], '1.6.30');
      expect(params?['delivery_status'], 'scheduled');
      expect(params?['target_screen'], '/home');
      expect(params?['device_os'], isNotNull);
      expect(params?['notification_timestamp'], isA<int>());
    });

    test('notification events are not double-counted for the same action', () {
      for (int i = 0; i < 3; i++) {
        AppAnalytics.notificationEvent(
          AppAnalytics.notificationOpened,
          id: 'push_1',
          type: 'firebase',
          category: 'push',
          userAction: 'tap',
        );
      }
      expect(
        logged.where((MapEntry<String, Map<String, Object>?> e) =>
            e.key == 'notification_opened').length,
        1,
      );
    });

    test('ads, purchases, and feature events use the spec names', () {
      AppAnalytics.featureOpened('converter', from: 'drawer');
      expect(paramsOf('feature_opened')?['feature_name'], 'converter');
      expect(names(), contains('real_time_currency_open'));

      AppAnalytics.featureCompleted(feature: 'converter', result: 'success');
      expect(paramsOf('feature_completed')?['result'], 'success');

      AppAnalytics.proBlocked('trip_export');
      expect(paramsOf('pro_feature_blocked')?['feature'], 'trip_export');

      AppAnalytics.adShownEvent(format: 'banner', placement: 'bottom');
      expect(paramsOf('ad_shown')?['placement'], 'bottom');
      expect(paramsOf('d_impression')?['ad_format'], 'banner');
      expect(paramsOf('d_impression')?['placement'], 'HOME_SCREEN_BUTTON');
      expect(paramsOf('d_impression')?['ad_status'], 'shown');
      expect(paramsOf('d_impression')?['ad_network'], 'admob');
      expect(paramsOf('d_impression')?['error_code'], 'none');
      expect(paramsOf('custom_ad_event')?['ad_status'], 'shown');
      AppAnalytics.adFailedToLoad(format: 'interstitial', code: '3');
      expect(names(), contains('ad_load_failed'));
      expect(paramsOf('custom_ad_event')?['ad_status'], 'failed');
      expect(paramsOf('custom_ad_event')?['error_code'], '3');
      AppAnalytics.adFailedToShow(format: 'app_open', code: '1');
      expect(names(), contains('ad_show_failed'));
      AppAnalytics.adRequested(format: 'interstitial');
      expect(paramsOf('d_impression')?['ad_status'], 'requested');
      AppAnalytics.adNotReady(format: 'rewarded');
      expect(paramsOf('custom_ad_event')?['ad_status'], 'not_ready');
      AppAnalytics.adClicked(format: 'banner');
      expect(paramsOf('d_impression')?['ad_status'], 'clicked');
      AppAnalytics.adClosed(format: 'app_open');
      expect(paramsOf('custom_ad_event')?['ad_status'], 'closed');
      expect(paramsOf('custom_ad_event')?['error_code'], 'none');
      AppAnalytics.rewardedCompleted(placement: 'hide_ads');
      expect(names(), contains('rewarded_ad_completed'));
      AppAnalytics.consentRejected();
      expect(names(), contains('consent_denied'));

      AppAnalytics.paywallShown(source: 'settings');
      expect(paramsOf('paywall_viewed')?['source'], 'settings');
      AppAnalytics.planPicked(plan: 'yearly', productId: 'sku');
      expect(paramsOf('plan_selected')?['plan'], 'yearly');
      AppAnalytics.purchaseCanceled(productId: 'sku');
      expect(names(), contains('purchase_cancelled'));
      AppAnalytics.restoreClicked();
      expect(names(), contains('restore_purchase_clicked'));
      AppAnalytics.entitlementLost(productId: 'sku');
      expect(names(), contains('entitlement_revoked'));
    });

    test('displayed notifications also log notification_shown with type', () {
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDisplayed,
        id: 'daily_currency',
        type: 'local',
        category: 'tips',
      );
      expect(names(), containsAll(<String>[
        'notification_displayed',
        'notification_shown',
      ]));
      expect(paramsOf('notification_shown')?['type'], 'local');
    });

    test('firebase vs local notification received stay independent', () {
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationReceived,
        id: 'msg_a',
        type: 'firebase',
        category: 'push',
        deliveryStatus: 'foreground',
      );
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDisplayed,
        id: 'msg_a',
        type: 'firebase',
        category: 'push',
        deliveryStatus: 'shown',
      );
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationCancelled,
        id: 'local_batch',
        type: 'local',
        category: 'reminder',
        userAction: 'disabled',
      );
      expect(
        names(),
        containsAll(<String>[
          'notification_received',
          'notification_displayed',
          'notification_cancelled',
        ]),
      );
    });

    test('5 rate chart click', () {
      AppAnalytics.rateChartClicked(from: 'USD', to: 'PKR');
      expect(paramsOf('rate_chart_click'), <String, Object>{
        'from_currency': 'USD',
        'to_currency': 'PKR',
      });
    });

    test('9 simulation run', () {
      AppAnalytics.simulation(from: 'USD', to: 'EUR', rangeDays: 30, success: true);
      expect(paramsOf('simulation_run')?['range_days'], 30);
      expect(paramsOf('simulation_run')?['success'], 'yes');
    });

    test('18 language selected / 19 theme selected', () {
      AppAnalytics.language('ur', name: 'اردو', englishName: 'Urdu');
      expect(paramsOf('language_changed')?['language'], 'ur');
      expect(paramsOf('language_changed')?['language_english'], 'Urdu');
      AppAnalytics.theme('ocean', name: 'Karachi Ocean');
      expect(paramsOf('theme_changed')?['theme'], 'ocean');
      expect(paramsOf('theme_changed')?['theme_name'], 'Karachi Ocean');
    });

    test('button taps carry the current screen', () {
      AppAnalytics.currentScreen = 'settings';
      AppAnalytics.tap('settings_open_theme');
      expect(paramsOf('user_tap')?['screen'], 'settings');
      expect(paramsOf('user_tap')?['button'], 'settings_open_theme');
    });
  });

  group('remote config cooldowns', () {
    test('defaults exist for every new key', () {
      const Map<String, Object> d = RemoteConfigService.defaults;
      expect(d['app_open_min_interval_sec'], 10);
      expect(d['app_open_min_background_sec'], 2);
      expect(d['app_open_resume_enabled'], isTrue);
      expect(d['interstitial_every_n_screens'], 1);
      expect(d['interstitial_after_app_open_sec'], 0);
      expect(d['interstitial_per_session'], 12);
      expect(d['rewarded_ad_free_minutes'], 60);
      expect(d['push_enabled'], isTrue);
    });

    test('pacing values are clamped to safe ranges', () {
      final RemoteConfigService rc = RemoteConfigService()
        ..interstitialCooldownMs = 1000
        ..interstitialEveryNScreens = 0
        ..rewardedAdFreeMinutes = 0
        ..appOpenMinIntervalSec = -5;
      expect(rc.interstitialGap, const Duration(milliseconds: 1000));
      expect(rc.interstitialEvery, 1);
      expect(rc.rewardedAdFree, const Duration(minutes: 1));
      expect(rc.appOpenGap, Duration.zero);
    });

    test('cooldownLeft counts down', () {
      expect(AdsService.cooldownLeft(null, const Duration(seconds: 60)), 0);
      final DateTime tenSecondsAgo =
          DateTime.now().subtract(const Duration(seconds: 10));
      final int left =
          AdsService.cooldownLeft(tenSecondsAgo, const Duration(seconds: 60));
      expect(left, inInclusiveRange(48, 50));
      final DateTime longAgo =
          DateTime.now().subtract(const Duration(minutes: 5));
      expect(AdsService.cooldownLeft(longAgo, const Duration(seconds: 60)), 0);
    });

    test('fullscreen ads never overlap', () {
      final DateTime now = DateTime(2026, 11, 23, 12);
      expect(
        AdsService.fullscreenWouldOverlap(
          showing: true,
          lastAt: null,
          now: now,
          gap: const Duration(seconds: 8),
        ),
        isTrue,
      );
      expect(
        AdsService.fullscreenWouldOverlap(
          showing: false,
          lastAt: now.subtract(const Duration(seconds: 3)),
          now: now,
          gap: const Duration(seconds: 8),
        ),
        isTrue,
      );
      expect(
        AdsService.fullscreenWouldOverlap(
          showing: false,
          lastAt: now.subtract(const Duration(seconds: 8)),
          now: now,
          gap: const Duration(seconds: 8),
        ),
        isFalse,
      );
      expect(
        AdsService.fullscreenWouldOverlap(
          showing: false,
          lastAt: null,
          now: now,
          gap: const Duration(seconds: 8),
        ),
        isFalse,
      );
    });

    test('cold start App Open is not held by a recent interstitial stamp', () {
      final DateTime now = DateTime(2026, 11, 25, 13);
      expect(
        AdsService.shouldHoldAppOpenForInterstitialGap(
          bypass: true,
          lastInterstitialAt: now.subtract(const Duration(seconds: 1)),
          now: now,
          gap: const Duration(seconds: 8),
        ),
        isFalse,
      );
      expect(
        AdsService.shouldHoldAppOpenForInterstitialGap(
          bypass: false,
          lastInterstitialAt: now.subtract(const Duration(seconds: 1)),
          now: now,
          gap: const Duration(seconds: 8),
        ),
        isTrue,
      );
    });

    test('cold start App Open waits until home is ready', () {
      expect(
        AdsService.canOfferColdStart(
          homeReady: false,
          alreadyOffered: false,
          muted: false,
          adsEnabled: true,
        ),
        isFalse,
      );
      expect(
        AdsService.canOfferColdStart(
          homeReady: true,
          alreadyOffered: false,
          muted: false,
          adsEnabled: true,
        ),
        isTrue,
      );
      expect(
        AdsService.canOfferColdStart(
          homeReady: true,
          alreadyOffered: true,
          muted: false,
          adsEnabled: true,
        ),
        isFalse,
      );
      expect(
        AdsService.canOfferColdStart(
          homeReady: true,
          alreadyOffered: false,
          muted: true,
          adsEnabled: true,
        ),
        isFalse,
      );
    });
  });
}
