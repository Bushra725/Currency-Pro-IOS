import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_in_app_messaging/firebase_in_app_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_config.dart';

/// Firebase Analytics + Crashlytics used on iOS and Android.
class AppAnalytics {
  const AppAnalytics._();

  static const String conversionPerformed = 'conversion_performed';
  static const String currencySelected = 'currency_selected';
  static const String currencySwapped = 'currency_swapped';
  static const String ratesLoadFailed = 'rates_load_failed';
  static const String ratesRefreshed = 'rates_refreshed';
  static const String rateChartViewed = 'rate_chart_viewed';
  static const String rateAlertCreated = 'rate_alert_created';
  static const String onboardingCompleted = 'onboarding_completed';
  static const String paywallViewed = 'paywall_viewed';
  static const String purchaseCompleted = 'purchase_completed';
  static const String purchaseRestored = 'purchase_restored';
  static const String appError = 'app_error';
  static const String screenOpened = 'screen_opened';
  static const String featureUsed = 'feature_used';
  static const String adShown = 'ad_shown';
  static const String adPaid = 'ad_paid';
  static const String adLoadFailed = 'ad_load_failed';
  static const String adShowFailed = 'ad_show_failed';
  static const String dImpression = 'd_impression';
  static const String customAdEvent = 'custom_ad_event';
  static const String adPlacementHomeScreenButton = 'HOME_SCREEN_BUTTON';
  static const String adNetworkAdmob = 'admob';
  /// Session ad count sent as `level_number` (no game levels in this app).
  static int adLevelNumber = 0;
  static const String rewardedAdCompleted = 'rewarded_ad_completed';
  static const String consentDenied = 'consent_denied';
  static const String featureOpenedEvent = 'feature_opened';
  static const String featureCompletedEvent = 'feature_completed';
  static const String proFeatureBlocked = 'pro_feature_blocked';
  static const String planSelected = 'plan_selected';
  static const String purchaseCancelled = 'purchase_cancelled';
  static const String restorePurchaseClicked = 'restore_purchase_clicked';
  static const String entitlementRevoked = 'entitlement_revoked';
  static const String themeChanged = 'theme_changed';
  static const String languageChanged = 'language_changed';
  static const String settingsChanged = 'settings_changed';
  static const String tripCreated = 'trip_created';
  static const String expenseAdded = 'expense_added';
  static const String clockAdded = 'clock_added';
  static const String unitConverted = 'unit_converted';
  static const String calculatorUsed = 'calculator_used';
  static const String simulationRun = 'simulation_run';
  static const String rateListApplied = 'rate_list_applied';
  static const String favoriteToggled = 'favorite_toggled';
  static const String remoteConfigLoaded = 'remote_config_loaded';
  static const String screenChange = 'screen_change';
  static const String userTap = 'user_tap';
  static const String purchaseStartedEvent = 'purchase_started';
  static const String purchaseFailedEvent = 'purchase_failed';

  // -- Feature-open events --------------------------------------------------
  // One dedicated event per screen so each shows up by name in Firebase →
  // Analytics → Events without registering a custom dimension first.
  // Keys are ScreenTracker / Routes.analyticsName() screen names.
  static const Map<String, String> screenOpenEvents = <String, String>{
    'converter': 'real_time_currency_open',
    'multi_currency': 'multi_currency_open',
    'trend_chart': 'trend_chart_open',
    'metals': 'dollar_bitcoin_rates_open',
    'rate_list': 'exchange_rate_list_open',
    'simulation': 'simulation_open',
    'rate_adjustment': 'rate_adjustment_open',
    'currency_profile': 'currency_profile_open',
    'rate_alerts': 'rate_alert_open',
    'travel_budget': 'travel_budget_open',
    'trip_detail': 'trip_detail_open',
    'calculators': 'calculator_hub_open',
    'converters': 'unit_converter_open',
    'tip_calculator': 'tip_calculator_open',
    'world_clock': 'world_clock_open',
    'scientific': 'scientific_calculator_open',
    'age': 'age_calculator_open',
    'date_diff': 'date_difference_open',
    'discount': 'discount_calculator_open',
    'bmi': 'bmi_calculator_open',
    'loan': 'loan_calculator_open',
    'percentage': 'percentage_calculator_open',
    'height': 'height_converter_open',
    'number_base': 'number_base_open',
    'premium': 'premium_open',
    'settings': 'settings_open',
    'theme': 'theme_screen_open',
    'language': 'language_screen_open',
    'about': 'about_open',
    'drawer': 'menu_open',
    'splash': 'splash_view',
  };

  static const String introScreenView = 'intro_screen_view';
  static const String onboardingStepView = 'onboarding_step_view';
  static const String onboardingSkipped = 'onboarding_skipped';
  static const String notificationPermission = 'notification_permission';
  static const String notificationPermissionRequested =
      'notification_permission_requested';
  static const String notificationPermissionGranted =
      'notification_permission_granted';
  static const String notificationPermissionDenied =
      'notification_permission_denied';
  static const String notificationAllowed = notificationPermissionGranted;
  static const String notificationDenied = notificationPermissionDenied;
  static const String notificationScheduled = 'notification_scheduled';
  static const String notificationReceived = 'notification_received';
  static const String notificationDisplayed = 'notification_displayed';
  static const String notificationShown = 'notification_shown';
  static const String notificationOpened = 'notification_opened';
  static const String notificationDismissed = 'notification_dismissed';
  static const String notificationActionClicked = 'notification_action_clicked';
  static const String notificationSettingsChanged =
      'notification_settings_changed';
  static const String notificationCancelled = 'notification_cancelled';
  static const String notificationDeliveryFailed =
      'notification_delivery_failed';
  static const String rateChartClick = 'rate_chart_click';
  static const String unitCategoryOpen = 'unit_category_open';
  static const String pushReceived = 'push_received';
  static const String pushOpened = 'push_opened';
  static const String pushTokenRegistered = 'push_token_registered';

  static FirebaseAnalytics? _analytics;
  static FirebaseCrashlytics? _crashlytics;
  static FirebaseAnalyticsObserver? navigatorObserver;

  /// Last Firebase Installation ID. Used to send an In-App Messaging test
  /// to this device from the Firebase console.
  static String? lastInstallationId;

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<void> initialize() async {
    if (!_supported) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _analytics = FirebaseAnalytics.instance;
      await _analytics!.setAnalyticsCollectionEnabled(true);
      await _analytics!.logAppOpen();
      navigatorObserver = FirebaseAnalyticsObserver(
        analytics: _analytics!,
        nameExtractor: (RouteSettings settings) {
          final String name = settings.name ?? '';
          if (name.isEmpty || name == '/') return 'converter';
          return name.replaceAll('/', '').replaceAll('-', '_');
        },
      );
      _crashlytics = FirebaseCrashlytics.instance;
      await _crashlytics!.setCrashlyticsCollectionEnabled(true);
      try {
        await FirebaseInAppMessaging.instance
            .setAutomaticDataCollectionEnabled(true);
        await FirebaseInAppMessaging.instance.setMessagesSuppressed(false);
        final String fid = await FirebaseInstallations.instance.getId();
        lastInstallationId = fid;
        debugPrint(
          '[Firebase/InAppMessaging] Starting InAppMessaging runtime '
          'with Firebase Installation ID $fid',
        );
        log('app_launch');
        await FirebaseInAppMessaging.instance.triggerEvent('app_launch');
        if (kDebugMode) {
          debugPrint(
            '[Firebase/InAppMessaging] debug build — publish a test '
            'campaign in Firebase In-App Messaging to mark this device',
          );
        }
      } catch (e) {
        debugPrint('In-App Messaging init failed: $e');
      }
    } catch (e) {
      debugPrint('Firebase Analytics init failed: $e');
    }
  }

  static String? _lastScreen;
  static DateTime? _lastScreenAt;

  static void screen(String name) {
    final DateTime now = DateTime.now();
    if (_lastScreen == name &&
        _lastScreenAt != null &&
        now.difference(_lastScreenAt!) < const Duration(milliseconds: 400)) {
      return;
    }
    _lastScreen = name;
    _lastScreenAt = now;
    log(screenOpened, <String, Object>{'screen_name': name});
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    try {
      analytics.logScreenView(screenName: name, screenClass: name);
    } catch (e) {
      debugPrint('Analytics screen_view failed: $e');
    }
  }

  /// The screen the user is looking at right now. Kept up to date by
  /// [ScreenTracker] (routes, dialogs, sheets, drawer, splash, onboarding)
  /// and attached to every `user_tap` event.
  static String currentScreen = 'app_start';

  /// Logs a `user_tap` event: which [button] was pressed and on which
  /// screen. [button] is a fixed English snake_case id, never a translated
  /// label, so reports read the same in every language.
  static String? _lastTapButton;
  static DateTime? _lastTapAt;

  /// The button pressed in the last 2 seconds, used as the `source` of the
  /// screen that opens next (drawer item, home quick action, menu...).
  static String recentTapSource() {
    final DateTime? at = _lastTapAt;
    if (at == null ||
        DateTime.now().difference(at) > const Duration(seconds: 2)) {
      return 'navigation';
    }
    return _lastTapButton ?? 'navigation';
  }

  /// Logs the dedicated `<feature>_open` event for [screen] (see
  /// [screenOpenEvents]). Unit converter categories (`unit_length`, ...)
  /// log `unit_category_open` with the category.
  static void featureOpened(String screen, {required String from}) {
    final Map<String, Object> params = <String, Object>{
      'from_screen': from,
      'source': recentTapSource(),
    };
    log(featureOpenedEvent, <String, Object>{
      ...params,
      'feature_name': screen,
    });
    final String? event = screenOpenEvents[screen];
    if (event != null) {
      log(event, params);
      return;
    }
    if (screen.startsWith('unit_') && screen.length > 5) {
      log(unitCategoryOpen, <String, Object>{
        ...params,
        'category': screen.substring(5),
      });
    }
  }

  static void featureCompleted({
    required String feature,
    required String result,
  }) {
    log(featureCompletedEvent, <String, Object>{
      'feature_name': feature,
      'result': result,
    });
  }

  static void proBlocked(String feature) {
    log(proFeatureBlocked, <String, Object>{'feature': feature});
  }

  /// First intro (onboarding) page is on screen.
  static void introShown() => log(introScreenView);

  static void onboardingStep(int step) {
    log(onboardingStepView, <String, Object>{'step': step});
    if (step == 1) introShown();
  }

  static void onboardingSkip(int fromStep) {
    log(onboardingSkipped, <String, Object>{'from_step': fromStep});
  }

  /// Result of the OS notification prompt. [status] is `granted`,
  /// `denied` or `permanently_denied`; [source] is where it was asked
  /// (`onboarding`, `settings`, `rate_alert`).
  static void notificationResult({
    required String status,
    required String source,
  }) {
    final Map<String, Object> params = notifParams(
      id: 'permission',
      type: 'system',
      category: 'permission',
      extra: <String, Object>{'status': status, 'source': source},
    );
    log(notificationPermission, params);
    log(
      status == 'granted'
          ? notificationPermissionGranted
          : notificationPermissionDenied,
      params,
    );
    _userProperty('notifications', status == 'granted' ? 'on' : 'off');
    _userProperty('perm_notifications', status == 'granted' ? 'on' : 'off');
  }

  static void notificationPromptShown({required String source}) {
    log(
      notificationPermissionRequested,
      notifParams(
        id: 'permission',
        type: 'system',
        category: 'permission',
        extra: <String, Object>{'source': source},
      ),
    );
  }

  /// Shared GA4 parameters for the notification lifecycle.
  static Map<String, Object> notifParams({
    required String id,
    required String type,
    required String category,
    String? title,
    String? campaign,
    String? deliveryStatus,
    String? userAction,
    String? targetScreen,
    Map<String, Object>? extra,
  }) {
    return <String, Object>{
      'notification_id': _clip(id),
      'notification_type': type,
      'notification_category': category,
      if (title != null && title.isNotEmpty) 'notification_title': _clip(title),
      'notification_campaign': _clip(campaign ?? 'none'),
      'app_name': AppConfig.appName,
      'notification_timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      if (deliveryStatus != null) 'delivery_status': deliveryStatus,
      if (userAction != null) 'user_action': userAction,
      if (targetScreen != null) 'target_screen': _clip(targetScreen),
      'device_os': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      'app_version': AppConfig.appVersion,
      ...?extra,
    };
  }

  static final Map<String, DateTime> _notifOnce = <String, DateTime>{};

  @visibleForTesting
  static void resetNotificationDedupeForTest() => _notifOnce.clear();

  /// Logs a notification lifecycle event once per [id] within 2 seconds so
  /// plugin + FCM callbacks cannot double-count the same tap.
  static void notificationEvent(
    String name, {
    required String id,
    required String type,
    required String category,
    String? title,
    String? campaign,
    String? deliveryStatus,
    String? userAction,
    String? targetScreen,
    Map<String, Object>? extra,
    Duration onceWithin = const Duration(seconds: 2),
  }) {
    final String key = '$name|$id|${userAction ?? ''}';
    final DateTime now = DateTime.now();
    final DateTime? prev = _notifOnce[key];
    if (prev != null && now.difference(prev) < onceWithin) {
      return;
    }
    _notifOnce[key] = now;
    if (_notifOnce.length > 80) {
      _notifOnce.remove(_notifOnce.keys.first);
    }
    final Map<String, Object> params = notifParams(
      id: id,
      type: type,
      category: category,
      title: title,
      campaign: campaign,
      deliveryStatus: deliveryStatus,
      userAction: userAction,
      targetScreen: targetScreen,
      extra: <String, Object>{
        'type': type,
        if (userAction != null) 'action': userAction,
        ...?extra,
      },
    );
    log(name, params);
    if (name == notificationDisplayed) {
      log(notificationShown, params);
    }
  }

  /// "Exchange chart" quick action on the Real-Time Currency screen.
  static void rateChartClicked({required String from, required String to}) {
    log(rateChartClick, <String, Object>{
      'from_currency': from,
      'to_currency': to,
    });
  }

  static void push(String event, Map<String, Object> params) {
    log(event, params);
  }

  static void tap(String button, [Map<String, Object>? extra]) {
    _lastTapButton = button;
    _lastTapAt = DateTime.now();
    log(userTap, <String, Object>{
      'button': button,
      'screen': currentScreen,
      ...?extra,
    });
  }

  /// Wraps a tap callback so the tap is logged first. Returns null when
  /// [callback] is null, so disabled buttons stay disabled.
  static VoidCallback? tapped(
    String button,
    VoidCallback? callback, [
    Map<String, Object>? extra,
  ]) {
    if (callback == null) return null;
    return () {
      tap(button, extra);
      callback();
    };
  }

  /// Wraps an `onChanged` / `onSelected` callback (switch, chip, menu,
  /// dropdown) so the new value is logged with the tap. Returns null when
  /// [callback] is null, so disabled controls stay disabled.
  static ValueChanged<T>? changed<T>(String button, ValueChanged<T>? callback) {
    if (callback == null) return null;
    return (T value) {
      tap(button, <String, Object>{'value': _valueText(value)});
      callback(value);
    };
  }

  /// Logs the final value of a slider once the user lets go.
  static void slid(String button, double value) {
    tap(button, <String, Object>{'value': _valueText(value)});
  }

  static String _valueText(Object? value) {
    if (value == null) return 'none';
    if (value is double) {
      return value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(2);
    }
    if (value is Enum) return value.name;
    return _clip(value.toString());
  }

  static void markOpenedFromNotification() {
    _userProperty('last_open_source', 'notification');
  }

  static void setProfile({String? theme, String? language}) {
    if (theme != null && theme.isNotEmpty) {
      _userProperty('selected_theme', theme);
    }
    if (language != null && language.isNotEmpty) {
      _userProperty('selected_language', language);
    }
  }

  static void feature(
    String feature, {
    required String action,
    Map<String, Object>? extra,
  }) {
    log(featureUsed, <String, Object>{
      'feature': feature,
      'action': action,
      ...?extra,
    });
  }

  static void conversion({
    required String from,
    required String to,
    double? amount,
    String? source,
  }) {
    log(conversionPerformed, <String, Object>{
      'from_currency': from,
      'to_currency': to,
      if (amount != null) 'amount': amount,
      if (source != null) 'source': source,
    });
    featureCompleted(feature: 'converter', result: 'success');
  }

  static void selectedCurrency({
    required String code,
    String? role,
  }) {
    log(currencySelected, <String, Object>{
      'currency': code,
      if (role != null) 'role': role,
    });
  }

  static void swapped({required String from, required String to}) {
    log(currencySwapped, <String, Object>{
      'from_currency': from,
      'to_currency': to,
    });
  }

  static void ratesFailed({String? reason}) {
    log(ratesLoadFailed, <String, Object>{
      if (reason != null && reason.isNotEmpty) 'reason': _clip(reason),
    });
  }

  static void ratesUpdated({String? provider}) {
    log(ratesRefreshed, <String, Object>{
      if (provider != null && provider.isNotEmpty) 'provider': provider,
    });
  }

  static void chartViewed({required String from, required String to}) {
    log(rateChartViewed, <String, Object>{
      'from_currency': from,
      'to_currency': to,
    });
  }

  static void alertCreated({required String from, required String to}) {
    log(rateAlertCreated, <String, Object>{
      'from_currency': from,
      'to_currency': to,
    });
    featureCompleted(feature: 'rate_alerts', result: 'success');
  }

  static void onboardingDone() {
    log(onboardingCompleted);
  }

  static void paywallShown({String source = 'unknown'}) {
    log(paywallViewed, <String, Object>{'source': source});
  }

  static void planPicked({required String plan, required String productId}) {
    log(planSelected, <String, Object>{
      'plan': plan,
      'product_id': productId,
    });
  }

  static void restoreClicked() {
    log(restorePurchaseClicked);
  }

  static void purchaseCanceled({required String productId}) {
    log(purchaseCancelled, <String, Object>{
      'product_id': productId.isEmpty ? 'unknown' : productId,
    });
  }

  static void entitlementLost({String? productId}) {
    log(entitlementRevoked, <String, Object>{
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
    });
  }

  static void setEntitlement({required bool isPro, String? productId}) {
    _userProperty('is_pro', isPro ? 'true' : 'false');
    _userProperty('plan_type', _planType(isPro: isPro, productId: productId));
  }

  static void setNotificationPermission(bool granted) {
    _userProperty('perm_notifications', granted ? 'on' : 'off');
  }

  static void setAdConsent(String status) {
    _userProperty('ad_consent_status', status);
  }

  static void setConversionsBucket(int count) {
    final String bucket;
    if (count <= 0) {
      bucket = '0';
    } else if (count <= 5) {
      bucket = '1_5';
    } else if (count <= 20) {
      bucket = '6_20';
    } else if (count <= 50) {
      bucket = '21_50';
    } else {
      bucket = '51_plus';
    }
    _userProperty('conversions_bucket', bucket);
  }

  static String _planType({required bool isPro, String? productId}) {
    if (!isPro) return 'none';
    if (productId == AppConfig.premiumMonthlyId) return 'monthly';
    if (productId == AppConfig.premiumYearlyId) return 'yearly';
    if (productId == AppConfig.premiumLifetimeId) return 'lifetime';
    return 'premium';
  }

  static void purchase({required String productId}) {
    log(purchaseCompleted, <String, Object>{
      'product_id': productId,
    });
  }

  /// The store's purchase sheet opened for [productId].
  static void purchaseStarted({required String productId}) {
    log(purchaseStartedEvent, <String, Object>{'product_id': productId});
  }

  /// A purchase did not complete. [reason] is a short code such as
  /// `product_not_found`, `billing_unavailable` or `user_canceled`.
  static void purchaseFailed({
    required String productId,
    required String reason,
  }) {
    log(purchaseFailedEvent, <String, Object>{
      'product_id': productId.isEmpty ? 'unknown' : productId,
      'reason': _clip(reason),
    });
  }

  static void restored({String? productId}) {
    log(purchaseRestored, <String, Object>{
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
    });
  }

  static void adShownEvent({
    required String format,
    required String placement,
    String? adUnitId,
  }) {
    log(adShown, <String, Object>{
      'ad_format': format,
      'placement': placement,
      if (adUnitId != null && adUnitId.isNotEmpty) 'ad_unit': adUnitId,
    });
    adLevelNumber++;
    logCustomAdEvent(
      format: format,
      status: 'shown',
      placement: placement,
      levelNumber: adLevelNumber,
    );
  }

  static void adFailedToLoad({
    required String format,
    String? code,
    String? message,
  }) {
    log(adLoadFailed, <String, Object>{
      'ad_format': format,
      if (code != null && code.isNotEmpty) 'error_code': _clip(code),
      if (message != null && message.isNotEmpty) 'reason': _clip(message),
    });
    logCustomAdEvent(
      format: format,
      status: 'failed',
      errorCode: code,
      message: message,
    );
  }

  static void adFailedToShow({
    required String format,
    String? code,
    String? message,
  }) {
    log(adShowFailed, <String, Object>{
      'ad_format': format,
      if (code != null && code.isNotEmpty) 'error_code': _clip(code),
      if (message != null && message.isNotEmpty) 'reason': _clip(message),
    });
    logCustomAdEvent(
      format: format,
      status: 'failed',
      errorCode: code,
      message: message,
    );
  }

  static void adRequested({required String format, String? placement}) {
    logCustomAdEvent(
      format: format,
      status: 'requested',
      placement: placement,
    );
  }

  static void adNotReady({required String format, String? placement}) {
    logCustomAdEvent(
      format: format,
      status: 'not_ready',
      placement: placement,
      errorCode: '0',
    );
  }

  static void adClicked({required String format, String? placement}) {
    logCustomAdEvent(
      format: format,
      status: 'clicked',
      placement: placement,
    );
  }

  static void adClosed({required String format, String? placement}) {
    logCustomAdEvent(
      format: format,
      status: 'closed',
      placement: placement,
    );
  }

  /// Fires both `d_impression` and `custom_ad_event` with the mediation
  /// parameters. `error_code` is `none` when the ad is shown / clicked /
  /// closed / requested.
  static void logCustomAdEvent({
    required String format,
    required String status,
    String? placement,
    String? errorCode,
    String? message,
    int? levelNumber,
  }) {
    final String fmt = _customAdFormat(format);
    final Map<String, Object> params = <String, Object>{
      'ad_format': fmt,
      'placement': placement == null || placement.isEmpty
          ? adPlacementHomeScreenButton
          : (placement == 'bottom' ||
                  placement == 'navigation' ||
                  placement == 'app_open' ||
                  placement == 'hide_ads' ||
                  placement == 'openMainScreen'
              ? adPlacementHomeScreenButton
              : placement),
      'screen_name': currentScreen,
      'ad_status': status,
      'level_number': levelNumber ?? adLevelNumber,
      'ad_network': adNetworkAdmob,
      'error_code': _customAdErrorCode(
        status: status,
        code: errorCode,
        message: message,
      ),
    };
    log(dImpression, params);
    log(customAdEvent, Map<String, Object>.from(params));
  }

  static String _customAdFormat(String format) {
    switch (format) {
      case 'rewarded_interstitial':
        return 'rewarded';
      case 'native':
        return 'banner';
      default:
        return format;
    }
  }

  static String _customAdErrorCode({
    required String status,
    String? code,
    String? message,
  }) {
    if (status == 'shown' ||
        status == 'clicked' ||
        status == 'closed' ||
        status == 'requested') {
      return 'none';
    }
    final String raw = (code ?? '').trim().toLowerCase();
    final String reason = (message ?? '').toLowerCase();
    if (raw == '3' || reason.contains('no fill') || reason.contains('no_fill')) {
      return raw == '3' ? '3' : 'no_fill';
    }
    if (raw == 'no_fill' || raw == 'nofill') return 'no_fill';
    return '0';
  }

  static void rewardedCompleted({required String placement}) {
    log(rewardedAdCompleted, <String, Object>{'placement': placement});
  }

  static void consentRejected() {
    log(consentDenied);
    setAdConsent('denied');
  }

  static void adImpression({
    required String format,
    String? adUnitId,
    num? valueMicros,
    String? currency,
    String? placement,
  }) {
    if (valueMicros == null) {
      adShownEvent(
        format: format,
        placement: placement ?? 'unknown',
        adUnitId: adUnitId,
      );
      return;
    }
    final double value = valueMicros.toDouble() / 1000000.0;
    log(adPaid, <String, Object>{
      'ad_format': format,
      'value': value,
      if (currency != null && currency.isNotEmpty) 'currency': currency,
      if (adUnitId != null && adUnitId.isNotEmpty) 'ad_unit': adUnitId,
    });
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    try {
      analytics.logAdImpression(
        adPlatform: 'AdMob',
        adFormat: format,
        adUnitName: adUnitId,
        value: value,
        currency: currency,
      );
    } catch (e) {
      debugPrint('Analytics ad_impression failed: $e');
    }
  }

  static void theme(String id, {String? name}) {
    log(themeChanged, <String, Object>{
      'theme': id,
      if (name != null && name.isNotEmpty) 'theme_name': name,
    });
    _userProperty('selected_theme', name ?? id);
  }

  static void language(String code, {String? name, String? englishName}) {
    log(languageChanged, <String, Object>{
      'language': code,
      if (name != null && name.isNotEmpty) 'language_name': name,
      if (englishName != null && englishName.isNotEmpty)
        'language_english': englishName,
    });
    _userProperty('selected_language', name ?? code);
  }

  static void setting(String key, String value) {
    log(settingsChanged, <String, Object>{
      'setting': key,
      'value': value,
    });
  }

  static void trip({required String home, required String local}) {
    log(tripCreated, <String, Object>{
      'home_currency': home,
      'local_currency': local,
    });
    featureCompleted(feature: 'travel_budget', result: 'success');
  }

  static void expense({required String category}) {
    log(expenseAdded, <String, Object>{'category': category});
  }

  static void clock({required String city}) {
    log(clockAdded, <String, Object>{'city': city});
  }

  static void unit({required String category}) {
    log(unitConverted, <String, Object>{'category': category});
  }

  static void calculator(String name) {
    log(calculatorUsed, <String, Object>{'calculator': name});
    featureCompleted(feature: name, result: 'success');
  }

  static void simulation({
    required String from,
    required String to,
    int? rangeDays,
    bool? success,
  }) {
    log(simulationRun, <String, Object>{
      'from_currency': from,
      'to_currency': to,
      if (rangeDays != null) 'range_days': rangeDays,
      if (success != null) 'success': success ? 'yes' : 'no',
    });
    featureCompleted(
      feature: 'simulation',
      result: success == false ? 'failed' : 'success',
    );
  }

  static void rateList({required String base}) {
    log(rateListApplied, <String, Object>{'base_currency': base});
  }

  static void favorite({required String code, required bool added}) {
    log(favoriteToggled, <String, Object>{
      'currency': code,
      'added': added ? 'true' : 'false',
    });
  }

  static void remoteConfig({required bool maintenance, required int forceUpdate}) {
    log(remoteConfigLoaded, <String, Object>{
      'maintenance': maintenance ? 'true' : 'false',
      'force_update': forceUpdate,
    });
  }

  static void error(Object error, {String? source, StackTrace? stack}) {
    log(appError, <String, Object>{
      'message': _clip(error.toString()),
      if (source != null) 'source': source,
    });
  }

  static void recordFlutterFatal(FlutterErrorDetails details) {
    final FirebaseCrashlytics? crashlytics = _crashlytics;
    if (crashlytics == null) return;
    try {
      crashlytics.recordFlutterFatalError(details);
    } catch (e) {
      debugPrint('Crashlytics flutter fatal failed: $e');
    }
  }

  static void recordCrash(
    Object error, {
    StackTrace? stack,
    bool fatal = false,
    String? reason,
  }) {
    if (!_supported) return;
    final FirebaseCrashlytics? crashlytics = _crashlytics;
    if (crashlytics == null) return;
    try {
      crashlytics.recordError(
        error,
        stack,
        fatal: fatal,
        reason: reason,
      );
    } catch (e) {
      debugPrint('Crashlytics record failed: $e');
    }
  }

  /// Official Crashlytics test crash. iOS uses native `fatalError` so the
  /// dSYM upload script can symbolicate. Android uses the Flutter plugin.
  /// Disconnect the debugger, tap Crash, then relaunch to send the report.
  static Future<String?> installationId() async {
    try {
      final String fid = await FirebaseInstallations.instance.getId();
      lastInstallationId = fid;
      debugPrint(
        '[Firebase/InAppMessaging] Installation ID $fid',
      );
      return fid;
    } catch (e) {
      debugPrint('Installation ID failed: $e');
      return lastInstallationId;
    }
  }

  static Future<void> pingDebugView() async {
    debugPrint('[Analytics] debugview_ping');
    log('debugview_ping', <String, Object>{
      'platform': defaultTargetPlatform.name,
      'build': AppConfig.buildNumber,
    });
  }

  static Future<void> triggerTestInAppMessage() async {
    debugPrint('[IAM] triggerEvent test_iam');
    try {
      await FirebaseInAppMessaging.instance
          .setAutomaticDataCollectionEnabled(true);
      await FirebaseInAppMessaging.instance.setMessagesSuppressed(false);
      log('test_iam');
      await FirebaseInAppMessaging.instance.triggerEvent('test_iam');
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        const MethodChannel channel =
            MethodChannel('com.theoccess.currencypro/ads');
        await channel.invokeMethod<void>('triggerInAppMessage', 'test_iam');
      }
    } catch (e) {
      debugPrint('IAM test trigger failed: $e');
    }
  }

  static Future<void> enableIosDebugView() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    const MethodChannel channel =
        MethodChannel('com.theoccess.currencypro/ads');
    await channel.invokeMethod<void>('enableDebugView');
    debugPrint(
      '[Analytics] iOS DebugView flags set. Relaunch once if events '
      'do not appear in Firebase DebugView.',
    );
  }

  static Future<void> forceTestCrash() async {
    debugPrint('[Crashlytics] forcing test crash');
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      const MethodChannel channel =
          MethodChannel('com.theoccess.currencypro/crashlytics');
      await channel.invokeMethod<void>('testCrash');
      return;
    }
    FirebaseCrashlytics.instance.crash();
  }

  /// Tests listen here to check which events fire (Firebase is not
  /// available in `flutter test`).
  @visibleForTesting
  static void Function(String name, Map<String, Object>? parameters)? onLog;

  static void log(String name, [Map<String, Object>? parameters]) {
    onLog?.call(name, parameters);
    if (!_supported) return;
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    try {
      analytics.logEvent(name: name, parameters: parameters);
    } catch (e) {
      debugPrint('Analytics $name failed: $e');
    }
  }

  static void _userProperty(String name, String value) {
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    try {
      analytics.setUserProperty(name: name, value: value);
    } catch (e) {
      debugPrint('Analytics user property $name failed: $e');
    }
  }

  static String _clip(String value) {
    if (value.length <= 100) return value;
    return value.substring(0, 100);
  }
}
