import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_in_app_messaging/firebase_in_app_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_config.dart';

/// Last two UI actions, attached to [AppAnalytics.appError].
class AnalyticsBreadcrumbTracker {
  const AnalyticsBreadcrumbTracker._();

  static String lastScreen = 'none';
  static String lastButtonClicked = 'none';
  static String previousScreen = 'none';
  static String previousAction = 'none';
  static DateTime? screenEnteredAt;
  static DateTime? featureStartedAt;
  static String? activeFeature;
  static DateTime? onboardingStartedAt;
  static DateTime? onboardingStepAt;
  static int notificationRequestAttempt = 1;

  @visibleForTesting
  static void reset() {
    lastScreen = 'none';
    lastButtonClicked = 'none';
    previousScreen = 'none';
    previousAction = 'none';
    screenEnteredAt = null;
    featureStartedAt = null;
    activeFeature = null;
    onboardingStartedAt = null;
    onboardingStepAt = null;
    notificationRequestAttempt = 1;
  }

  static void onScreenView(String screenName) {
    previousScreen = lastScreen;
    lastScreen = screenName;
    screenEnteredAt = DateTime.now();
  }

  static void onSelectContent(String itemId) {
    previousAction = lastButtonClicked;
    lastButtonClicked = itemId;
  }
}

/// Firebase Analytics events from the product sheet. Only those event names
/// and parameters are logged.
class AppAnalytics {
  const AppAnalytics._();

  static const String xz = 'xz';
  static const String screenView = 'screen_view';
  static const String featureStart = 'feature_start';
  static const String selectContent = 'select_content';
  static const String featureStepProgress = 'feature_step_progress';
  static const String featureComplete = 'feature_complete';
  static const String screenExit = 'screen_exit';
  static const String permissionEvent = 'permission_event';
  static const String tutorialBegin = 'tutorial_begin';
  static const String onboardingStepEvent = 'onboarding_step';
  static const String tutorialComplete = 'tutorial_complete';
  static const String viewPromotion = 'view_promotion';
  static const String beginCheckout = 'begin_checkout';
  static const String purchaseEvent = 'purchase';
  static const String subscriptionEvent = 'subscription_event';
  static const String appErrorEvent = 'app_error';

  static const String subscriptionTier = 'subscription_tier';
  static const String isPayingUser = 'is_paying_user';
  static const String adPlacementHomeScreenButton = 'back_to_home';

  static const Set<String> sheetEventNames = <String>{
    xz,
    screenView,
    featureStart,
    selectContent,
    featureStepProgress,
    featureComplete,
    screenExit,
    permissionEvent,
    tutorialBegin,
    onboardingStepEvent,
    tutorialComplete,
    viewPromotion,
    beginCheckout,
    purchaseEvent,
    subscriptionEvent,
    appErrorEvent,
  };

  static FirebaseAnalytics? _analytics;
  static FirebaseCrashlytics? _crashlytics;
  static String? lastInstallationId;
  static bool _tutorialStarted = false;
  static bool _tutorialCompleted = false;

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
      _crashlytics = FirebaseCrashlytics.instance;
      await _crashlytics!.setCrashlyticsCollectionEnabled(true);
      try {
        await FirebaseInAppMessaging.instance
            .setAutomaticDataCollectionEnabled(true);
        await FirebaseInAppMessaging.instance.setMessagesSuppressed(false);
        lastInstallationId = await FirebaseInstallations.instance.getId();
      } catch (e) {
        debugPrint('In-App Messaging init failed: $e');
      }
    } catch (e) {
      debugPrint('Firebase Analytics init failed: $e');
    }
  }

  // -- Sheet events ---------------------------------------------------------

  static void logXz({
    required String placement,
    required String adStatus,
    required String adFormat,
    String? screenName,
    String? featureCategory,
    String adNetwork = 'admob',
    String errorCode = 'none',
  }) {
    final String screen = screenName ?? sheetScreenName(currentScreen);
    log(xz, <String, Object>{
      'placement': placement,
      'ad_status': adStatus,
      'ad_format': adFormat,
      'screen_name': screen,
      'feature_category': featureCategory ?? categoryForScreen(currentScreen),
      'ad_network': adNetwork,
      'error_code': errorCode,
    });
  }

  static void logScreenView({
    required String screenName,
    String? screenClass,
    String? previousScreen,
    String? entryMethod,
    String? featureCategory,
  }) {
    final String mapped = sheetScreenName(screenName);
    final int spent = _secondsSince(AnalyticsBreadcrumbTracker.screenEnteredAt);
    if (AnalyticsBreadcrumbTracker.lastScreen != 'none') {
      logScreenExit(
        screenName: AnalyticsBreadcrumbTracker.lastScreen,
        exitType: entryMethod == 'back_button' ? 'back_pressed' : 'task_abandoned',
        timeSpentSec: spent,
        lastAction: AnalyticsBreadcrumbTracker.lastButtonClicked,
      );
    }
    AnalyticsBreadcrumbTracker.onScreenView(mapped);
    currentScreen = screenName;
    log(screenView, <String, Object>{
      'screen_name': mapped,
      'screen_class': screenClass ?? classForScreen(screenName),
      'previous_screen': previousScreen ?? AnalyticsBreadcrumbTracker.previousScreen,
      'entry_method': entryMethod ?? 'home_card',
      'feature_category': featureCategory ?? categoryForScreen(screenName),
    });
  }

  static void logFeatureStart({
    required String featureCategory,
    String? sourceScreen,
  }) {
    AnalyticsBreadcrumbTracker.activeFeature = featureCategory;
    AnalyticsBreadcrumbTracker.featureStartedAt = DateTime.now();
    log(featureStart, <String, Object>{
      'feature_category': featureCategory,
      'source_screen': sourceScreen ??
          (AnalyticsBreadcrumbTracker.previousScreen == 'none'
              ? 'home_dashboard'
              : AnalyticsBreadcrumbTracker.previousScreen),
    });
  }

  static void logSelectContent({
    required String contentType,
    required String itemId,
    String? screenName,
    String? featureCategory,
    String selectionValue = 'none',
  }) {
    AnalyticsBreadcrumbTracker.onSelectContent(itemId);
    log(selectContent, <String, Object>{
      'content_type': contentType,
      'item_id': itemId,
      'screen_name': screenName ?? sheetScreenName(currentScreen),
      'feature_category': featureCategory ?? categoryForScreen(currentScreen),
      'selection_value': selectionValue,
    });
  }

  static void logFeatureStepProgress({
    required String featureCategory,
    required int stepNumber,
    required String stepName,
  }) {
    log(featureStepProgress, <String, Object>{
      'feature_category': featureCategory,
      'step_number': stepNumber,
      'step_name': stepName,
    });
  }

  static void logFeatureComplete({
    required String featureCategory,
    String status = 'success',
    int durationSec = 0,
    String errorReason = 'none',
    double dataSizeMb = 0,
    String outputAction = 'none',
    String dataTypes = 'none',
    int itemCount = 0,
  }) {
    final int elapsed = durationSec > 0
        ? durationSec
        : _secondsSince(AnalyticsBreadcrumbTracker.featureStartedAt);
    log(featureComplete, <String, Object>{
      'feature_category': featureCategory,
      'status': status,
      'duration_sec': elapsed,
      'error_reason': errorReason,
      'data_size_mb': dataSizeMb,
      'output_action': outputAction,
      'data_types': dataTypes,
      'item_count': itemCount,
    });
    AnalyticsBreadcrumbTracker.featureStartedAt = null;
    AnalyticsBreadcrumbTracker.activeFeature = null;
  }

  static void logScreenExit({
    required String screenName,
    String exitType = 'back_pressed',
    int timeSpentSec = 0,
    String lastAction = 'none',
  }) {
    log(screenExit, <String, Object>{
      'screen_name': sheetScreenName(screenName),
      'exit_type': exitType,
      'time_spent_sec': timeSpentSec,
      'last_action': lastAction,
    });
  }

  static void logPermissionEvent({
    required String permissionType,
    required String permissionStatus,
    String? screenName,
    String? featureCategory,
    String triggerSource = 'feature_click',
    int requestAttempt = 1,
    String popupType = 'system_dialog',
  }) {
    log(permissionEvent, <String, Object>{
      'permission_type': permissionType,
      'permission_status': permissionStatus,
      'screen_name': screenName ?? sheetScreenName(currentScreen),
      'feature_category': featureCategory ?? 'general_navigation',
      'trigger_source': triggerSource,
      'request_attempt': requestAttempt,
      'popup_type': popupType,
    });
  }

  static void logTutorialBegin({String onboardingType = 'first_launch_intro'}) {
    if (_tutorialStarted) return;
    _tutorialStarted = true;
    AnalyticsBreadcrumbTracker.onboardingStartedAt = DateTime.now();
    AnalyticsBreadcrumbTracker.onboardingStepAt = DateTime.now();
    log(tutorialBegin, <String, Object>{
      'onboarding_type': onboardingType,
    });
  }

  static void logOnboardingStep({
    required int stepNumber,
    required String stepName,
    required String userAction,
    int? timeSpentSec,
  }) {
    final int spent =
        timeSpentSec ?? _secondsSince(AnalyticsBreadcrumbTracker.onboardingStepAt);
    log(onboardingStepEvent, <String, Object>{
      'step_number': stepNumber,
      'step_name': stepName,
      'user_action': userAction,
      'time_spent_sec': spent,
    });
    AnalyticsBreadcrumbTracker.onboardingStepAt = DateTime.now();
  }

  static void logTutorialComplete({
    required String completionType,
    int? totalTimeSec,
  }) {
    if (_tutorialCompleted) return;
    _tutorialCompleted = true;
    log(tutorialComplete, <String, Object>{
      'completion_type': completionType,
      'total_time_sec': totalTimeSec ??
          _secondsSince(AnalyticsBreadcrumbTracker.onboardingStartedAt),
    });
  }

  static void logViewPromotion({
    required String promotionName,
    required String creativeSlot,
  }) {
    log(viewPromotion, <String, Object>{
      'promotion_name': promotionName,
      'creative_slot': creativeSlot,
    });
  }

  static void logBeginCheckout({
    required String itemId,
    required double value,
    required String currency,
  }) {
    log(beginCheckout, <String, Object>{
      'item_id': itemId,
      'value': value,
      'currency': currency,
    });
  }

  static void logPurchase({
    required String transactionId,
    required String itemId,
    required double value,
    required String currency,
  }) {
    log(purchaseEvent, <String, Object>{
      'transaction_id': transactionId,
      'item_id': itemId,
      'value': value,
      'currency': currency,
    });
  }

  static void logSubscriptionEvent({
    required String subStatus,
    required String planId,
    String offerType = 'standard_price',
    String? screenName,
    String billingErrorCode = 'none',
  }) {
    log(subscriptionEvent, <String, Object>{
      'sub_status': subStatus,
      'plan_id': planId,
      'offer_type': offerType,
      'screen_name': screenName ?? sheetScreenName(currentScreen),
      'billing_error_code': billingErrorCode,
    });
  }

  static void logAppError({
    required String errorCategory,
    required String errorCode,
    required String errorMessage,
    String? screenName,
    String? featureCategory,
    String triggerAction = 'none',
    String? previousScreen,
    String? previousAction,
    String networkStatus = 'wifi',
    bool isFatal = false,
  }) {
    log(appErrorEvent, <String, Object>{
      'error_category': errorCategory,
      'error_code': errorCode,
      'error_message': sanitizeErrorMessage(errorMessage),
      'screen_name': screenName ?? sheetScreenName(currentScreen),
      'feature_category': featureCategory ?? categoryForScreen(currentScreen),
      'trigger_action': triggerAction == 'none'
          ? AnalyticsBreadcrumbTracker.lastButtonClicked
          : triggerAction,
      'previous_screen': previousScreen ?? AnalyticsBreadcrumbTracker.previousScreen,
      'previous_action': previousAction ?? AnalyticsBreadcrumbTracker.previousAction,
      'network_status': networkStatus,
      'is_fatal': isFatal ? 'true' : 'false',
    });
  }

  static void setSubscriptionUserProperties({
    required String tier,
    required bool paying,
  }) {
    _userProperty(subscriptionTier, tier);
    _userProperty(isPayingUser, paying ? 'true' : 'false');
  }

  // -- Call-site adapters (old method names, sheet events only) ------------

  static String currentScreen = 'splash';

  static String recentTapSource() {
    final String id = AnalyticsBreadcrumbTracker.lastButtonClicked;
    return id == 'none' ? 'navigation' : id;
  }

  static void tap(String button, [Map<String, Object>? extra]) {
    logSelectContent(
      contentType: _contentTypeFor(button),
      itemId: _itemIdFor(button),
      selectionValue: extra == null ? 'none' : _clip('${extra['value'] ?? 'none'}'),
    );
  }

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

  static ValueChanged<T>? changed<T>(String button, ValueChanged<T>? callback) {
    if (callback == null) return null;
    return (T value) {
      logSelectContent(
        contentType: button.contains('toggle') || button.contains('switch')
            ? 'toggle'
            : button.contains('chip')
                ? 'chip'
                : 'button',
        itemId: _itemIdFor(button),
        selectionValue: _valueText(value),
      );
      callback(value);
    };
  }

  static void slid(String button, double value) {
    logSelectContent(
      contentType: 'button',
      itemId: _itemIdFor(button),
      selectionValue: _valueText(value),
    );
  }

  static void screen(String name, {String? entryMethod}) {
    logScreenView(
      screenName: name,
      entryMethod: entryMethod,
      previousScreen: AnalyticsBreadcrumbTracker.lastScreen,
    );
  }

  static void featureOpened(String screen, {required String from}) {
    final String category = categoryForScreen(screen);
    if (category == 'general_navigation') return;
    logFeatureStart(
      featureCategory: category,
      sourceScreen: sheetScreenName(from),
    );
  }

  static void featureCompleted({
    required String feature,
    required String result,
  }) {
    logFeatureComplete(
      featureCategory: categoryForScreen(feature),
      status: result == 'failed'
          ? 'failed'
          : result == 'cancelled'
              ? 'cancelled'
              : 'success',
      errorReason: result == 'failed' ? 'failed' : 'none',
      outputAction: result == 'success' ? 'saved_to_device' : 'none',
    );
  }

  static void proBlocked(String feature) {
    logSelectContent(
      contentType: 'button',
      itemId: 'btn_pro_gate',
      featureCategory: categoryForScreen(feature),
    );
    logViewPromotion(
      promotionName: 'pro_paywall_v1',
      creativeSlot: 'locked_feature_gate',
    );
  }

  static void conversion({
    required String from,
    required String to,
    double? amount,
    String? source,
  }) {
    logFeatureStepProgress(
      featureCategory: 'currency_converter',
      stepNumber: 1,
      stepName: 'file_selected',
    );
    logFeatureComplete(
      featureCategory: 'currency_converter',
      status: 'success',
      outputAction: 'none',
      dataTypes: 'documents',
      itemCount: 1,
    );
  }

  static void selectedCurrency({required String code, String? role}) {
    logSelectContent(
      contentType: 'chip',
      itemId: 'btn_currency_${role ?? 'from'}',
      featureCategory: 'currency_converter',
      selectionValue: code,
    );
  }

  static void swapped({required String from, required String to}) {
    logSelectContent(
      contentType: 'button',
      itemId: 'btn_swap_currency',
      featureCategory: 'currency_converter',
      selectionValue: '$from-$to',
    );
  }

  static void ratesFailed({String? reason}) {
    logAppError(
      errorCategory: 'network_error',
      errorCode: 'ERR_TIMEOUT',
      errorMessage: reason ?? 'rates_load_failed',
      featureCategory: 'currency_converter',
      networkStatus: 'offline',
      isFatal: false,
    );
  }

  static void ratesUpdated({String? provider}) {}

  static void chartViewed({required String from, required String to}) {
    logFeatureStepProgress(
      featureCategory: 'currency_converter',
      stepNumber: 2,
      stepName: 'quality_chosen',
    );
  }

  static void alertCreated({required String from, required String to}) {
    logFeatureComplete(
      featureCategory: 'currency_converter',
      status: 'success',
      outputAction: 'saved_to_device',
      dataTypes: 'documents',
      itemCount: 1,
    );
  }

  static void onboardingDone() {
    logTutorialComplete(completionType: 'completed_all_steps');
  }

  static void onboardingStep(int step) {
    logTutorialBegin();
    logOnboardingStep(
      stepNumber: step,
      stepName: _onboardingStepName(step),
      userAction: step == 1 ? 'viewed' : 'next_clicked',
    );
    if (step == 1) {
      logScreenView(
        screenName: 'onboarding_screen',
        screenClass: 'OnboardingPage',
        previousScreen: 'splash_screen',
        entryMethod: 'home_card',
        featureCategory: 'general_navigation',
      );
    }
  }

  static void onboardingSkip(int fromStep) {
    logOnboardingStep(
      stepNumber: fromStep,
      stepName: _onboardingStepName(fromStep),
      userAction: 'skipped',
    );
    logTutorialComplete(completionType: 'skipped_early');
  }

  static void introShown() {
    logTutorialBegin();
  }

  static void paywallShown({String source = 'unknown'}) {
    logViewPromotion(
      promotionName: source.contains('onboard')
          ? 'onboarding_paywall'
          : 'pro_paywall_v1',
      creativeSlot: source.contains('onboard')
          ? 'onboarding_flow'
          : source.contains('settings')
              ? 'settings_banner'
              : 'locked_feature_gate',
    );
  }

  static void planPicked({required String plan, required String productId}) {
    logSelectContent(
      contentType: 'card',
      itemId: 'btn_plan_${planIdOf(productId)}',
      screenName: 'paywall_screen',
      featureCategory: 'general_navigation',
      selectionValue: planIdOf(productId),
    );
  }

  static void restoreClicked() {
    logSelectContent(
      contentType: 'button',
      itemId: 'btn_restore_purchase',
      screenName: 'paywall_screen',
      featureCategory: 'general_navigation',
    );
  }

  static void purchaseCanceled({required String productId}) {
    logSubscriptionEvent(
      subStatus: 'checkout_cancelled',
      planId: planIdOf(productId),
      billingErrorCode: 'user_canceled',
    );
  }

  static void purchaseStarted({required String productId, double? value, String? currency}) {
    logBeginCheckout(
      itemId: planIdOf(productId),
      value: value ?? 0,
      currency: currency ?? 'USD',
    );
  }

  static void purchaseFailed({
    required String productId,
    required String reason,
  }) {
    logSubscriptionEvent(
      subStatus: 'payment_failed',
      planId: planIdOf(productId),
      billingErrorCode: _billingError(reason),
    );
    logAppError(
      errorCategory: 'billing_error',
      errorCode: _billingError(reason).toUpperCase(),
      errorMessage: reason,
      screenName: 'paywall_screen',
      featureCategory: 'general_navigation',
      triggerAction: 'btn_subscribe',
      isFatal: false,
    );
  }

  static void purchase({
    required String productId,
    String? transactionId,
    double? value,
    String? currency,
  }) {
    logPurchase(
      transactionId: transactionId ?? 'none',
      itemId: planIdOf(productId),
      value: value ?? 0,
      currency: currency ?? 'USD',
    );
    logSubscriptionEvent(
      subStatus: 'trial_started',
      planId: planIdOf(productId),
      offerType: 'standard_price',
    );
  }

  static void restored({String? productId}) {
    logSubscriptionEvent(
      subStatus: 'restored',
      planId: planIdOf(productId ?? ''),
    );
  }

  static void entitlementLost({String? productId}) {
    logSubscriptionEvent(
      subStatus: 'expired',
      planId: planIdOf(productId ?? ''),
    );
  }

  static void setEntitlement({required bool isPro, String? productId}) {
    final String tier;
    if (!isPro) {
      tier = 'free';
    } else if (productId == AppConfig.premiumMonthlyId) {
      tier = 'pro_monthly';
    } else if (productId == AppConfig.premiumYearlyId) {
      tier = 'pro_yearly';
    } else if (productId == AppConfig.premiumLifetimeId) {
      tier = 'pro_yearly';
    } else {
      tier = 'trial_active';
    }
    setSubscriptionUserProperties(tier: tier, paying: isPro);
  }

  static void adShownEvent({
    required String format,
    required String placement,
    String? adUnitId,
  }) {
    logXz(
      placement: xzPlacement(placement),
      adStatus: 'shown',
      adFormat: xzFormat(format),
      errorCode: 'none',
    );
  }

  static void adFailedToLoad({
    required String format,
    String? code,
    String? message,
  }) {
    logXz(
      placement: 'back_to_home',
      adStatus: 'not_ready',
      adFormat: xzFormat(format),
      errorCode: xzError(code, message),
    );
  }

  static void adFailedToShow({
    required String format,
    String? code,
    String? message,
  }) {
    logXz(
      placement: 'back_to_home',
      adStatus: 'not_ready',
      adFormat: xzFormat(format),
      errorCode: xzError(code, message),
    );
  }

  static void adRequested({required String format, String? placement}) {}

  static void adNotReady({required String format, String? placement}) {
    logXz(
      placement: xzPlacement(placement),
      adStatus: 'not_ready',
      adFormat: xzFormat(format),
      errorCode: 'no_fill',
    );
  }

  static void adClicked({required String format, String? placement}) {}

  static void adClosed({required String format, String? placement}) {}

  static void adImpression({
    required String format,
    String? adUnitId,
    num? valueMicros,
    String? currency,
    String? placement,
  }) {}

  static void rewardedCompleted({required String placement}) {
    logFeatureComplete(
      featureCategory: 'general_navigation',
      status: 'success',
      outputAction: 'none',
    );
  }

  static void consentRejected() {}

  static void setAdConsent(String status) {}

  static void notificationPromptShown({required String source}) {
    logPermissionEvent(
      permissionType: 'notifications',
      permissionStatus: 'prompt_shown',
      triggerSource: source == 'onboarding' ? 'auto_on_launch' : 'feature_click',
      requestAttempt: AnalyticsBreadcrumbTracker.notificationRequestAttempt,
      popupType: 'system_dialog',
      featureCategory: 'general_navigation',
      screenName: source == 'onboarding' ? 'onboarding_screen' : sheetScreenName(currentScreen),
    );
  }

  static void notificationResult({
    required String status,
    required String source,
  }) {
    final String mapped = switch (status) {
      'granted' => 'granted',
      'permanently_denied' => 'permanently_denied',
      'not_now' => 'denied',
      'error' => 'denied',
      _ => 'denied',
    };
    if (mapped == 'denied' || mapped == 'permanently_denied') {
      AnalyticsBreadcrumbTracker.notificationRequestAttempt = 2;
    }
    logPermissionEvent(
      permissionType: 'notifications',
      permissionStatus: mapped,
      triggerSource: source == 'onboarding' ? 'auto_on_launch' : 'feature_click',
      requestAttempt: AnalyticsBreadcrumbTracker.notificationRequestAttempt,
      popupType: mapped == 'permanently_denied'
          ? 'settings_redirect_popup'
          : 'system_dialog',
      featureCategory: 'general_navigation',
      screenName: source == 'onboarding' ? 'onboarding_screen' : sheetScreenName(currentScreen),
    );
  }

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
  }) {}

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
    return const <String, Object>{};
  }

  static void push(String event, Map<String, Object> params) {}

  static void markOpenedFromNotification() {}

  static void setNotificationPermission(bool granted) {}

  static void setProfile({String? theme, String? language}) {}

  static void feature(
    String feature, {
    required String action,
    Map<String, Object>? extra,
  }) {
    logSelectContent(
      contentType: 'button',
      itemId: _itemIdFor(feature),
      selectionValue: action,
    );
  }

  static void theme(String id, {String? name}) {
    logSelectContent(
      contentType: 'card',
      itemId: 'btn_theme',
      screenName: 'settings_screen',
      featureCategory: 'general_navigation',
      selectionValue: id,
    );
  }

  static void language(String code, {String? name, String? englishName}) {
    logSelectContent(
      contentType: 'chip',
      itemId: 'btn_language',
      screenName: 'settings_screen',
      featureCategory: 'general_navigation',
      selectionValue: code,
    );
  }

  static void setting(String key, String value) {
    logSelectContent(
      contentType: 'toggle',
      itemId: 'toggle_$key',
      featureCategory: 'general_navigation',
      selectionValue: value,
    );
  }

  static void trip({required String home, required String local}) {
    logFeatureComplete(
      featureCategory: 'travel_budget',
      status: 'success',
      outputAction: 'saved_to_device',
      dataTypes: 'documents',
      itemCount: 1,
    );
  }

  static void expense({required String category}) {
    logFeatureStepProgress(
      featureCategory: 'travel_budget',
      stepNumber: 2,
      stepName: 'processing_started',
    );
  }

  static void clock({required String city}) {
    logSelectContent(
      contentType: 'button',
      itemId: 'btn_add_clock',
      featureCategory: 'world_clock',
      selectionValue: city,
    );
  }

  static void unit({required String category}) {
    logFeatureComplete(
      featureCategory: 'unit_converter',
      status: 'success',
      outputAction: 'none',
      dataTypes: 'documents',
      itemCount: 1,
    );
  }

  static void calculator(String name) {
    logFeatureComplete(
      featureCategory: 'calculator',
      status: 'success',
      outputAction: 'none',
      dataTypes: 'documents',
      itemCount: 1,
    );
  }

  static void simulation({
    required String from,
    required String to,
    int? rangeDays,
    bool? success,
  }) {
    logFeatureStepProgress(
      featureCategory: 'currency_converter',
      stepNumber: 3,
      stepName: 'processing_started',
    );
    logFeatureComplete(
      featureCategory: 'currency_converter',
      status: success == false ? 'failed' : 'success',
      errorReason: success == false ? 'invalid_url' : 'none',
      outputAction: success == false ? 'none' : 'none',
      dataTypes: 'documents',
      itemCount: 1,
    );
  }

  static void rateList({required String base}) {
    logSelectContent(
      contentType: 'chip',
      itemId: 'btn_rate_list_base',
      featureCategory: 'currency_converter',
      selectionValue: base,
    );
  }

  static void favorite({required String code, required bool added}) {
    logSelectContent(
      contentType: 'toggle',
      itemId: 'toggle_favorite',
      featureCategory: 'currency_converter',
      selectionValue: added ? 'on' : 'off',
    );
  }

  static void remoteConfig({required bool maintenance, required int forceUpdate}) {}

  static void rateChartClicked({required String from, required String to}) {
    logSelectContent(
      contentType: 'button',
      itemId: 'btn_rate_chart',
      featureCategory: 'currency_converter',
      selectionValue: '$from-$to',
    );
  }

  static void error(Object error, {String? source, StackTrace? stack}) {
    logAppError(
      errorCategory: source == 'flutter' || source == 'platform'
          ? 'file_transfer_error'
          : 'network_error',
      errorCode: 'ERR_TIMEOUT',
      errorMessage: error.toString(),
      isFatal: source == 'platform',
    );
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
      crashlytics.recordError(error, stack, fatal: fatal, reason: reason);
    } catch (e) {
      debugPrint('Crashlytics record failed: $e');
    }
  }

  static Future<String?> installationId() async {
    try {
      final String fid = await FirebaseInstallations.instance.getId();
      lastInstallationId = fid;
      return fid;
    } catch (e) {
      debugPrint('Installation ID failed: $e');
      return lastInstallationId;
    }
  }

  static Future<void> pingDebugView() async {}

  static Future<void> triggerTestInAppMessage() async {
    try {
      await FirebaseInAppMessaging.instance
          .setAutomaticDataCollectionEnabled(true);
      await FirebaseInAppMessaging.instance.setMessagesSuppressed(false);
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
  }

  static Future<void> forceTestCrash() async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      const MethodChannel channel =
          MethodChannel('com.theoccess.currencypro/crashlytics');
      await channel.invokeMethod<void>('testCrash');
      return;
    }
    FirebaseCrashlytics.instance.crash();
  }

  @visibleForTesting
  static void Function(String name, Map<String, Object>? parameters)? onLog;

  @visibleForTesting
  static void resetForTest() {
    AnalyticsBreadcrumbTracker.reset();
    currentScreen = 'splash';
    _tutorialStarted = false;
    _tutorialCompleted = false;
  }

  static void log(String name, [Map<String, Object>? parameters]) {
    if (!sheetEventNames.contains(name)) {
      debugPrint('[Analytics] dropped non-sheet event "$name"');
      return;
    }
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

  static void minimizeApp() {
    if (AnalyticsBreadcrumbTracker.lastScreen == 'none') return;
    logScreenExit(
      screenName: AnalyticsBreadcrumbTracker.lastScreen,
      exitType: 'app_minimized',
      timeSpentSec: _secondsSince(AnalyticsBreadcrumbTracker.screenEnteredAt),
      lastAction: AnalyticsBreadcrumbTracker.lastButtonClicked,
    );
  }

  // -- Mapping --------------------------------------------------------------

  static String sheetScreenName(String internal) {
    switch (internal) {
      case 'splash':
      case 'splash_screen':
        return 'splash_screen';
      case 'converter':
      case 'home_dashboard':
      case 'drawer':
        return 'home_dashboard';
      case 'premium':
      case 'paywall_screen':
        return 'paywall_screen';
      case 'settings':
      case 'settings_screen':
        return 'settings_screen';
      case 'onboarding_1':
      case 'onboarding_2':
      case 'onboarding_3':
      case 'onboarding_4':
      case 'onboarding_screen':
        return 'onboarding_screen';
      default:
        if (internal.endsWith('_screen')) return internal;
        if (internal == 'none' || internal == 'unknown' || internal == 'popup') {
          return internal;
        }
        return '${internal}_screen';
    }
  }

  static String classForScreen(String internal) {
    switch (internal) {
      case 'splash':
        return 'SplashPage';
      case 'converter':
      case 'home_dashboard':
        return 'ConverterPage';
      case 'premium':
      case 'paywall_screen':
        return 'PaywallPage';
      case 'settings':
      case 'settings_screen':
        return 'SettingsPage';
      case 'onboarding_screen':
      case 'onboarding_1':
        return 'OnboardingPage';
      default:
        return 'MainActivity';
    }
  }

  static String categoryForScreen(String screen) {
    const Set<String> currency = <String>{
      'converter',
      'home_dashboard',
      'multi_currency',
      'trend_chart',
      'metals',
      'rate_list',
      'simulation',
      'rate_adjustment',
      'currency_profile',
      'rate_alerts',
      'currency_converter',
    };
    const Set<String> travel = <String>{
      'travel_budget',
      'trip_detail',
    };
    const Set<String> calc = <String>{
      'calculators',
      'scientific',
      'age',
      'date_diff',
      'discount',
      'bmi',
      'loan',
      'percentage',
      'tip_calculator',
      'calculator',
    };
    const Set<String> units = <String>{
      'converters',
      'height',
      'number_base',
      'unit_converter',
    };
    final String key = screen.endsWith('_screen')
        ? screen.substring(0, screen.length - 7)
        : screen;
    if (key.startsWith('unit_')) return 'unit_converter';
    if (currency.contains(key)) return 'currency_converter';
    if (travel.contains(key)) return 'travel_budget';
    if (calc.contains(key)) return 'calculator';
    if (units.contains(key)) return 'unit_converter';
    if (key == 'world_clock') return 'world_clock';
    return 'general_navigation';
  }

  static bool isCoreTool(String screen) =>
      categoryForScreen(screen) != 'general_navigation';

  static String xzPlacement(String? placement) {
    switch (placement) {
      case 'hide_ads':
        return 'file_save_or_export';
      case 'app_open':
        return 'back_to_home';
      default:
        return 'back_to_home';
    }
  }

  static String xzFormat(String format) {
    final String lower = format.toLowerCase();
    if (lower.contains('rewarded')) return 'rewarded';
    return 'interstitial';
  }

  static String xzError(String? code, String? message) {
    final String raw = (code ?? '').toLowerCase();
    final String reason = (message ?? '').toLowerCase();
    if (raw == '3' ||
        raw == 'no_fill' ||
        reason.contains('no fill') ||
        reason.contains('no_fill')) {
      return 'no_fill';
    }
    if (raw.isEmpty) return 'no_fill';
    return 'no_fill';
  }

  static String planIdOf(String productId) {
    if (productId == AppConfig.premiumMonthlyId) return 'pro_monthly';
    if (productId == AppConfig.premiumYearlyId) return 'pro_yearly';
    if (productId.contains('week')) return 'pro_weekly';
    if (productId.contains('month')) return 'pro_monthly';
    if (productId.contains('year')) return 'pro_yearly';
    return 'pro_yearly';
  }

  static String _billingError(String reason) {
    switch (reason) {
      case 'user_canceled':
      case 'cancelled':
        return 'user_canceled';
      case 'billing_unavailable':
      case 'store_unavailable':
        return 'billing_unavailable';
      case 'item_already_owned':
        return 'item_already_owned';
      default:
        return 'billing_unavailable';
    }
  }

  static String _onboardingStepName(int step) {
    switch (step) {
      case 1:
        return 'feature_intro_1';
      case 2:
        return 'feature_intro_2';
      case 3:
        return 'feature_intro_2';
      case 4:
        return 'permission_intro';
      default:
        return 'feature_intro_1';
    }
  }

  static String _contentTypeFor(String button) {
    if (button.contains('tab')) return 'bottom_tab';
    if (button.contains('toggle') || button.contains('switch')) return 'toggle';
    if (button.contains('chip')) return 'chip';
    if (button.contains('card') || button.contains('plan')) return 'card';
    return 'button';
  }

  static String _itemIdFor(String button) {
    if (button.startsWith('btn_') ||
        button.startsWith('tab_') ||
        button.startsWith('toggle_')) {
      return button;
    }
    return 'btn_$button';
  }

  static String _valueText(Object? value) {
    if (value == null) return 'none';
    if (value is bool) return value ? 'on' : 'off';
    if (value is double) {
      return value == value.roundToDouble()
          ? value.toStringAsFixed(0)
          : value.toStringAsFixed(2);
    }
    if (value is Enum) return value.name;
    return _clip(value.toString());
  }

  static int _secondsSince(DateTime? from) {
    if (from == null) return 0;
    final int sec = DateTime.now().difference(from).inSeconds;
    return sec < 0 ? 0 : sec;
  }

  @visibleForTesting
  static String sanitizeErrorMessage(String value) {
    String cleaned = value
        .replaceAll(RegExp(r'[A-Za-z]:\\[^\s]+'), '[path]')
        .replaceAll(RegExp(r'/Users/[^\s]+'), '[path]')
        .replaceAll(RegExp(r'/data/[^\s]+'), '[path]')
        .replaceAll(RegExp(r'/home/[^\s]+'), '[path]');
    return _clip(cleaned);
  }

  static String _clip(String value) {
    if (value.length <= 100) return value;
    return value.substring(0, 100);
  }
}
