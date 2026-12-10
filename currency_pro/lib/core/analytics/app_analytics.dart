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
  static String? activeFeatureScreen;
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
    activeFeatureScreen = null;
    onboardingStartedAt = null;
    onboardingStepAt = null;
    notificationRequestAttempt = 1;
  }

  static void onScreenView(String screenName) {
    previousScreen = lastScreen;
    previousAction = lastButtonClicked;
    lastScreen = screenName;
    lastButtonClicked = 'none';
    screenEnteredAt = DateTime.now();
  }

  static void onSelectContent(String itemId) {
    if (itemId.isEmpty || itemId == 'none') return;
    previousAction = lastButtonClicked;
    lastButtonClicked = itemId;
  }
}

/// Firebase Analytics events from the product sheet. Only those event names
/// and parameters are logged.
class AppAnalytics {
  const AppAnalytics._();

  static const String customAds = 'custom_ads';
  static const String xz = customAds;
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
  static const String verticalTabBar = 'vertical_tab_bar';

  /// Firebase reserved automatic events. The SDK logs these; do not logEvent.
  static const Set<String> automaticSdkEvents = <String>{
    'first_open',
    'session_start',
    'app_update',
    'os_update',
    'app_exception',
  };

  static const Set<String> sheetEventNames = <String>{
    customAds,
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
  static String? lastInstallationId;
  static bool _tutorialStarted = false;
  static bool _tutorialCompleted = false;
  static bool _firstOnboardingStepQueued = false;
  static bool _openedFromNotification = false;
  static bool _viewedAdOnScreen = false;
  static bool _amountStepLogged = false;
  static final Set<String> _onceSteps = <String>{};
  static bool _featureStarted = false;
  static bool _featureCompleted = false;
  static int _featureStepNumber = 0;
  static String? _lastFeatureStepName;
  static DateTime? _firstEventNotBefore;
  static String? _pendingToolScreen;
  static String? _toolSourceScreen;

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
      // Consent must be granted before collection starts. session_start is
      // automatic and is skipped forever if analytics_storage is still denied.
      try {
        await _analytics!.setConsent(
          adStorageConsentGranted: true,
          analyticsStorageConsentGranted: true,
          adPersonalizationSignalsConsentGranted: true,
          adUserDataConsentGranted: true,
        );
      } catch (e) {
        debugPrint('Analytics consent failed: $e');
      }
      await _analytics!.setAnalyticsCollectionEnabled(true);
      // session_start is reserved — never logEvent it. Native code expires
      // the previous session with a 1s timeout. Hold the first sheet event
      // until that window has passed so the SDK emits a real session_start.
      // Do not call setSessionTimeoutDuration from Dart: the iOS plugin
      // treats milliseconds as seconds and would set a 20-day timeout.
      _firstEventNotBefore =
          DateTime.now().add(const Duration(milliseconds: 1500));
      setSubscriptionUserProperties(tier: 'free', paying: false);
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
    await ensureCrashlyticsReady();
  }

  /// Crashlytics is separate from Analytics so a method-channel miss on
  /// iOS (plugins register after the first frame) cannot leave crashes
  /// unrecorded. Call again after [runApp].
  static Future<void> ensureCrashlyticsReady() async {
    if (!_supported) return;
    if (Firebase.apps.isEmpty) return;
    try {
      final FirebaseCrashlytics crashlytics = FirebaseCrashlytics.instance;
      await crashlytics.setCrashlyticsCollectionEnabled(true);
      await crashlytics.setCustomKey('app_version', AppConfig.appVersion);
      await crashlytics.setCustomKey('build_number', '${AppConfig.buildNumber}');
      await crashlytics.setCustomKey(
        'platform',
        defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      );
      await crashlytics.sendUnsentReports();
      final bool crashed = await crashlytics.didCrashOnPreviousExecution();
      debugPrint('[Crashlytics] collection=on previousCrash=$crashed');
    } catch (e) {
      debugPrint('Crashlytics init failed: $e');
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
    final String format = xzFormat(adFormat);
    if (adStatus == 'shown') _viewedAdOnScreen = true;
    final String screen = screenName ?? sheetScreenName(currentScreen);
    log(customAds, <String, Object>{
      'placement': xzPlacement(placement),
      'ad_status': adStatus == 'shown' ? 'shown' : 'not_ready',
      'ad_format': format,
      'screen_name': screen,
      'feature_category': featureCategory ?? categoryForScreen(currentScreen),
      'ad_network': adNetwork == 'applovin_max' ? 'applovin_max' : 'admob',
      'error_code': errorCode == 'none' ? 'none' : 'no_fill',
    });
  }

  static String? _lastExitScreen;
  static DateTime? _lastExitAt;
  static Future<void> _sendChain = Future<void>.value();

  static void logScreenView({
    required String screenName,
    String? screenClass,
    String? previousScreen,
    String? entryMethod,
    String? featureCategory,
  }) {
    final String mapped = resolvedScreenName(screenName);
    if (mapped == 'unknown' || mapped.isEmpty) return;
    if (AnalyticsBreadcrumbTracker.lastScreen == mapped && mapped != 'none') {
      if (screenName != 'unknown' && screenName.isNotEmpty) {
        currentScreen = screenName;
      }
      return;
    }
    final bool destChooser = isChooserScreen(mapped);
    final bool fromChooser =
        isChooserScreen(AnalyticsBreadcrumbTracker.lastScreen);
    final int spent = _secondsSince(AnalyticsBreadcrumbTracker.screenEnteredAt);
    if (AnalyticsBreadcrumbTracker.lastScreen != 'none') {
      final String action = sheetLastAction(
        AnalyticsBreadcrumbTracker.lastButtonClicked,
      );
      if (!destChooser && !fromChooser) {
        if (_featureStarted && !_featureCompleted && _featureStepNumber > 0) {
          _finishOpenFeature();
        } else if (_featureStarted && !_featureCompleted) {
          _abandonOpenFeature();
        }
      }
      logScreenExit(
        screenName: AnalyticsBreadcrumbTracker.lastScreen,
        exitType: entryMethod == 'back_button' ? 'back_pressed' : 'task_abandoned',
        timeSpentSec: spent,
        lastAction: action,
      );
    }
    AnalyticsBreadcrumbTracker.onScreenView(mapped);
    _viewedAdOnScreen = false;
    if (!destChooser && !fromChooser) {
      _resetFeatureVisit();
    }
    currentScreen = screenName;
    String entry = entryMethod ?? 'home_card';
    if (_openedFromNotification) {
      _openedFromNotification = false;
      entry = 'deep_link';
    }
    if (entry != 'bottom_nav' &&
        entry != 'home_card' &&
        entry != 'back_button' &&
        entry != 'deep_link') {
      entry = 'home_card';
    }
    final String previous = AnalyticsBreadcrumbTracker.previousScreen == 'none'
        ? 'none'
        : (previousScreen ?? AnalyticsBreadcrumbTracker.previousScreen);
    log(screenView, <String, Object>{
      'screen_name': mapped,
      'screen_class': screenClass ?? classForScreen(screenName),
      'previous_screen': previous == 'none' ? 'none' : sheetScreenName(previous),
      'entry_method': entry,
      'feature_category': featureCategory ?? categoryForScreen(screenName),
    });
    _lastExitScreen = null;
    _lastExitAt = null;
    if (!destChooser) {
      _startFeatureForScreen(screenName);
    }
  }

  static void logFeatureStart({
    required String featureCategory,
    String? sourceScreen,
  }) {
    if (sourceScreen != null && sourceScreen.isNotEmpty) {
      _toolSourceScreen = sourceScreenFor(sourceScreen);
    }
    _beginFeatureIfNeeded(featureCategory: featureCategory);
  }

  static String _activeToolCategory() {
    return AnalyticsBreadcrumbTracker.activeFeature ??
        (isToolWorkflow(currentScreen)
            ? categoryForScreen(currentScreen)
            : 'currency_converter');
  }

  static void _resetFeatureVisit() {
    _featureStarted = false;
    _featureCompleted = false;
    _featureStepNumber = 0;
    _lastFeatureStepName = null;
    _amountStepLogged = false;
    _onceSteps.clear();
  }

  static void _startFeatureForScreen(String screen) {
    if (isChooserScreen(screen)) return;
    if (isToolWorkflow(screen)) {
      _beginFeatureIfNeeded(featureCategory: categoryForScreen(screen));
      return;
    }
    if (sheetScreenName(screen) == 'home_dashboard') {
      _beginFeatureIfNeeded(featureCategory: 'currency_converter');
    }
  }

  static void _abandonOpenFeature() {
    _featureStarted = false;
    _featureCompleted = false;
    _featureStepNumber = 0;
    _lastFeatureStepName = null;
    _amountStepLogged = false;
    _onceSteps.clear();
    AnalyticsBreadcrumbTracker.featureStartedAt = null;
    AnalyticsBreadcrumbTracker.activeFeature = null;
    AnalyticsBreadcrumbTracker.activeFeatureScreen = null;
  }

  static void _beginFeatureIfNeeded({String? featureCategory}) {
    if (_featureCompleted || _featureStarted) return;
    final String category = featureCategory ?? _activeToolCategory();
    if (category == 'general_navigation') return;
    if (!_toolCategories.contains(category)) return;
    final String screen = _pendingToolScreen ??
        AnalyticsBreadcrumbTracker.activeFeatureScreen ??
        visibleEventScreenName();
    final String source = sourceScreenFor(
      _toolSourceScreen ?? AnalyticsBreadcrumbTracker.previousScreen,
    );
    _featureStarted = true;
    _featureStepNumber = 0;
    _lastFeatureStepName = null;
    AnalyticsBreadcrumbTracker.activeFeature = category;
    AnalyticsBreadcrumbTracker.activeFeatureScreen =
        visibleEventScreenName(screen);
    AnalyticsBreadcrumbTracker.featureStartedAt = DateTime.now();
    log(featureStart, <String, Object>{
      'feature_category': category,
      'source_screen': source,
    });
    _pendingToolScreen = null;
    _toolSourceScreen = null;
  }

  static void _logFeatureStep(
    String stepName, {
    String? featureCategory,
    bool once = false,
  }) {
    if (_featureCompleted) return;
    if (once && _onceSteps.contains(stepName)) return;
    _beginFeatureIfNeeded(featureCategory: featureCategory);
    if (!_featureStarted) return;
    if (once) _onceSteps.add(stepName);
    if (stepName == 'amount_entered') _amountStepLogged = true;
    _lastFeatureStepName = stepName;
    _featureStepNumber += 1;
    if (AnalyticsBreadcrumbTracker.lastButtonClicked == 'none') {
      AnalyticsBreadcrumbTracker.onSelectContent(stepName);
    }
    log(featureStepProgress, <String, Object>{
      'feature_category':
          AnalyticsBreadcrumbTracker.activeFeature ?? _activeToolCategory(),
      'step_number': _featureStepNumber,
      'step_name': stepName,
    });
  }

  static void _finishOpenFeature({
    bool success = true,
    String outputAction = 'none',
    String? errorMessage,
  }) {
    if (_featureCompleted) return;
    final String category = _activeToolCategory();
    if (!_featureStarted) {
      if (success) return;
      _beginFeatureIfNeeded(featureCategory: category);
      if (!_featureStarted) return;
    }
    _featureCompleted = true;
    log(featureComplete, <String, Object>{
      'feature_category':
          AnalyticsBreadcrumbTracker.activeFeature ?? category,
      'status': success ? 'success' : 'failed',
      'duration_sec': _secondsSince(AnalyticsBreadcrumbTracker.featureStartedAt),
      'error_reason': success ? 'none' : 'invalid_url',
      'data_size_mb': 0.0,
      'output_action': success ? outputAction : 'none',
      'data_types': success ? 'documents' : 'none',
      'item_count': success ? 1 : 0,
    });
    AnalyticsBreadcrumbTracker.featureStartedAt = null;
    AnalyticsBreadcrumbTracker.activeFeature = null;
    AnalyticsBreadcrumbTracker.activeFeatureScreen = null;
    if (!success) {
      logAppError(
        errorCategory: 'network_error',
        errorCode: 'ERR_TIMEOUT',
        errorMessage: errorMessage ?? 'tool_failed',
        featureCategory: category,
        isFatal: false,
      );
    }
  }

  /// Remember the destination tool so feature_start on the next screen_view
  /// keeps the hub/drawer as source_screen.
  static void startToolFromCard(String screen) {
    if (!isToolWorkflow(screen)) return;
    _pendingToolScreen = sheetScreenName(screen);
    _toolSourceScreen = sourceScreenFor(currentScreen);
  }

  /// A named in-feature action such as `date_of_birth_selected`.
  static void featureStep(String stepName, {bool once = false}) {
    AnalyticsBreadcrumbTracker.onSelectContent(stepName);
    _logFeatureStep(stepName, once: once);
  }

  /// First amount / value entry on a tool screen.
  static void amountEntered([String? stepName]) {
    final String name = stepName ?? _amountStepName();
    AnalyticsBreadcrumbTracker.onSelectContent(name);
    _logFeatureStep(name, once: true);
  }

  /// Equals / save / run. Never used for currency, amount, or unit picks.
  static void completeCurrentTool({
    bool success = true,
    String outputAction = 'none',
    String? errorMessage,
  }) {
    if (!success) {
      _finishOpenFeature(success: false, errorMessage: errorMessage);
      return;
    }
    _logFeatureStep(
      outputAction == 'saved_to_device' ? 'saved' : 'converted',
    );
    _finishOpenFeature(outputAction: outputAction);
  }

  static void logSelectContent({
    required String contentType,
    required String itemId,
    String? screenName,
    String? featureCategory,
    String selectionValue = 'none',
  }) {
    AnalyticsBreadcrumbTracker.onSelectContent(itemId);
    final bool fromDrawer = _isVerticalTabBarAction(itemId: itemId);
    if (fromDrawer) {
      _toolSourceScreen = 'side_drawer';
    }
    final String screen = fromDrawer
        ? verticalTabBar
        : visibleEventScreenName(screenName);
    log(selectContent, <String, Object>{
      'content_type': contentType,
      'item_id': itemId,
      'screen_name': screen,
      'feature_category': featureCategory ??
          (fromDrawer ? 'general_navigation' : categoryForScreen(currentScreen)),
      'selection_value': selectionValue,
    });
    _maybeStepFromSelect(itemId);
  }

  static void logFeatureStepProgress({
    required String featureCategory,
    required int stepNumber,
    required String stepName,
  }) {
    _logFeatureStep(stepName, featureCategory: featureCategory);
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
      'data_size_mb': dataSizeMb.toDouble(),
      'output_action': outputAction,
      'data_types': dataTypes,
      'item_count': itemCount,
    });
    AnalyticsBreadcrumbTracker.featureStartedAt = null;
    AnalyticsBreadcrumbTracker.activeFeature = null;
    AnalyticsBreadcrumbTracker.activeFeatureScreen = null;
    _featureCompleted = true;
    _amountStepLogged = false;
  }

  static void logScreenExit({
    required String screenName,
    String exitType = 'back_pressed',
    int timeSpentSec = 0,
    String lastAction = 'none',
  }) {
    if (exitType == 'app_minimized') return;
    final String mapped = visibleEventScreenName(screenName);
    if (mapped == 'unknown' || mapped.isEmpty) return;
    if (_lastExitScreen == mapped) return;
    _lastExitScreen = mapped;
    _lastExitAt = DateTime.now();
    final String exit = exitType == 'back_pressed'
        ? 'back_pressed'
        : 'task_abandoned';
    log(screenExit, <String, Object>{
      'screen_name': mapped,
      'exit_type': exit,
      'time_spent_sec': timeSpentSec,
      'last_action': sheetLastAction(
        lastAction == 'none' || lastAction.isEmpty
            ? AnalyticsBreadcrumbTracker.lastButtonClicked
            : lastAction,
      ),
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
      screenName: screenNameForAction(button),
      selectionValue: extra == null || extra['value'] == null
          ? 'none'
          : _clip('${extra['value']}'),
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
    if (!isToolWorkflow(screen)) return;
    _pendingToolScreen = sheetScreenName(screen);
    _toolSourceScreen = sourceScreenFor(from);
    _beginFeatureIfNeeded(featureCategory: categoryForScreen(screen));
  }

  static void featureCompleted({
    required String feature,
    required String result,
  }) {
    _finishOpenFeature(
      success: result != 'failed' && result != 'cancelled',
      outputAction: result == 'success' ? 'saved_to_device' : 'none',
      errorMessage: result == 'failed' ? 'tool_failed' : null,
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
    _logFeatureStep('converted');
    _finishOpenFeature();
  }

  static void selectedCurrency({required String code, String? role}) {
    if (!_canTrackFeatureUse() && !_featureStarted) return;
    // picker_select already recorded this pick.
    if (_lastFeatureStepName == 'currency_selected') return;
    _logFeatureStep('currency_selected');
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
    if (!_featureCompleted) {
      _beginFeatureIfNeeded(featureCategory: 'currency_converter');
      _finishOpenFeature(
        success: false,
        errorMessage: reason ?? 'rates_load_failed',
      );
      return;
    }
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

  static void chartViewed({required String from, required String to}) {}

  static void alertCreated({required String from, required String to}) {
    _logFeatureStep('alert_saved', featureCategory: 'currency_converter');
    _finishOpenFeature(outputAction: 'saved_to_device');
  }

  static void onboardingDone() {
    logTutorialComplete(completionType: 'completed_all_steps');
  }

  static void onboardingStep(int step) {
    logTutorialBegin();
    void emitStep() {
      logOnboardingStep(
        stepNumber: step,
        stepName: _onboardingStepName(step),
        userAction: step == 1 ? 'viewed' : 'next_clicked',
      );
    }
    // tutorial_begin is a recommended event. DebugView groups same-second
    // events and can list it after custom onboarding_step. Hold the first
    // step until tutorial_begin has left the device.
    if (!_firstOnboardingStepQueued && _supported && _analytics != null) {
      _firstOnboardingStepQueued = true;
      _sendChain = _sendChain.then((_) async {
        emitStep();
      });
      return;
    }
    _firstOnboardingStepQueued = true;
    emitStep();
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

  static void rewardedCompleted({required String placement}) {}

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
      screenName: sheetScreenName(currentScreen),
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
      screenName: sheetScreenName(currentScreen),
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

  static void markOpenedFromNotification() {
    _openedFromNotification = true;
  }

  static void setNotificationPermission(bool granted) {}

  static void setProfile({String? theme, String? language}) {}

  static void feature(
    String feature, {
    required String action,
    Map<String, Object>? extra,
  }) {
    // UI clicks must use select_content via tap(). Opening a tool uses
    // feature_start from ScreenTracker. This leftover adapter is a no-op.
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
    _logFeatureStep('trip_created', featureCategory: 'travel_budget');
    _finishOpenFeature(outputAction: 'saved_to_device');
  }

  static void expense({required String category}) {
    _logFeatureStep('expense_added', featureCategory: 'travel_budget');
  }

  static void clock({required String city}) {
    logSelectContent(
      contentType: 'button',
      itemId: 'btn_add_clock',
      featureCategory: 'world_clock',
      selectionValue: city,
    );
    _logFeatureStep('city_selected', featureCategory: 'world_clock');
  }

  static void unit({required String category}) {
    if (!_canTrackFeatureUse() && !_featureStarted) return;
    _logFeatureStep('unit_selected', featureCategory: 'unit_converter');
  }

  static void calculator(String name) {}

  static void simulation({
    required String from,
    required String to,
    int? rangeDays,
    bool? success,
  }) {
    if (success == false) {
      _beginFeatureIfNeeded(featureCategory: 'currency_converter');
      _finishOpenFeature(
        success: false,
        errorMessage: 'simulation_failed',
      );
      return;
    }
    _logFeatureStep('simulation_run', featureCategory: 'currency_converter');
    _finishOpenFeature();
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
    if (!_supported || Firebase.apps.isEmpty) return;
    try {
      FirebaseCrashlytics.instance.recordFlutterFatalError(details);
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
    if (!_supported || Firebase.apps.isEmpty) return;
    try {
      FirebaseCrashlytics.instance.recordError(
        error,
        stack,
        fatal: fatal,
        reason: reason,
      );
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
    if (kReleaseMode) return;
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
    _lastExitScreen = null;
    _lastExitAt = null;
    _sendChain = Future<void>.value();
    _tutorialStarted = false;
    _tutorialCompleted = false;
    _firstOnboardingStepQueued = false;
    _openedFromNotification = false;
    _viewedAdOnScreen = false;
    _amountStepLogged = false;
    _onceSteps.clear();
    _featureStarted = false;
    _featureCompleted = false;
    _featureStepNumber = 0;
    _lastFeatureStepName = null;
    _firstEventNotBefore = null;
    _pendingToolScreen = null;
    _toolSourceScreen = null;
  }

  static void log(String name, [Map<String, Object>? parameters]) {
    if (automaticSdkEvents.contains(name)) {
      debugPrint('[Analytics] skipped reserved automatic event "$name"');
      return;
    }
    if (!sheetEventNames.contains(name)) {
      debugPrint('[Analytics] dropped non-sheet event "$name"');
      return;
    }
    final Map<String, Object> params = parameters ?? <String, Object>{};
    onLog?.call(name, params);
    if (!_supported) return;
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    // One FIFO queue so DebugView matches the sheet Cases 1–4.
    _sendChain = _sendChain.then((_) async {
      await _waitUntilSessionCanStart();
      await _send(analytics, name, params);
    });
  }

  static Future<void> _waitUntilSessionCanStart() async {
    final DateTime? until = _firstEventNotBefore;
    if (until == null) return;
    _firstEventNotBefore = null;
    final Duration wait = until.difference(DateTime.now());
    if (wait > Duration.zero) {
      await Future<void>.delayed(wait);
    }
  }

  static Future<void> _send(
    FirebaseAnalytics analytics,
    String name,
    Map<String, Object> params,
  ) async {
    try {
      // One SDK method for every sheet event so native logging cannot
      // reorder screen_view / select_content ahead of screen_exit.
      await analytics.logEvent(name: name, parameters: params);
      if (name == tutorialBegin) {
        // Next DebugView second so tutorial_begin cannot swap with
        // onboarding_step.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      } else if (name == featureStart) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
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

  static void minimizeApp({bool adsShowing = false}) {
    // Pausing the app, showing a system sheet, or presenting an ad is not
    // leaving the screen. screen_exit is only logged from a real navigation.
  }

  // -- Mapping --------------------------------------------------------------

  static bool _isVerticalTabBarAction({String? button, String? itemId}) {
    final String b = (button ?? '').toLowerCase();
    final String id = (itemId ?? '').toLowerCase();
    return b.startsWith('drawer_') || id.contains('btn_drawer_');
  }

  static bool _canTrackFeatureUse() {
    if (_featureStarted) return true;
    if (isToolWorkflow(currentScreen)) return true;
    return sheetScreenName(currentScreen) == 'home_dashboard';
  }

  static bool _isNavigationAction(String itemId) {
    final String id = itemId.toLowerCase();
    return id.contains('drawer') ||
        id.contains('btn_menu') ||
        id.contains('hub_') ||
        id.contains('open_') ||
        id.contains('keypad_multi') ||
        id.contains('quick_chart') ||
        id.contains('converter_menu') ||
        id.contains('settings') ||
        id.contains('premium') ||
        id.contains('onboarding');
  }

  static String? _stepNameForItem(String itemId) {
    final String id = itemId.toLowerCase();
    if (id.contains('swap')) return 'currency_swapped';
    if (id.contains('picker_select')) return 'currency_selected';
    if (id.contains('unit_select') || id.contains('unit_swap')) {
      return 'unit_selected';
    }
    return null;
  }

  static String _amountStepName() {
    final String screen = sheetScreenName(currentScreen);
    switch (screen) {
      case 'age':
        return 'date_of_birth_selected';
      case 'date_diff':
        return 'date_selected';
      case 'bmi':
        return 'measurement_entered';
      case 'loan':
        return 'loan_amount_entered';
      case 'discount':
        return 'price_entered';
      case 'tip_calculator':
        return 'bill_entered';
      case 'percentage':
      case 'number_base':
        return 'value_entered';
      case 'height':
        return 'height_entered';
      case 'scientific':
        return 'expression_entered';
      case 'travel_budget':
      case 'trip_create':
        return 'budget_entered';
      case 'trip_detail':
      case 'expense_sheet':
        return 'expense_amount_entered';
      case 'rate_alerts':
      case 'alert_create':
        return 'rate_entered';
      case 'home_dashboard':
      case 'simulation':
        return 'amount_entered';
      default:
        return 'value_entered';
    }
  }

  static void _maybeStepFromSelect(String itemId) {
    if (_isNavigationAction(itemId) ||
        _isVerticalTabBarAction(itemId: itemId)) {
      return;
    }
    if (!_canTrackFeatureUse()) return;
    final String? step = _stepNameForItem(itemId);
    if (step == null) return;
    _logFeatureStep(step);
  }

  static String screenNameForAction(String button) {
    if (_isVerticalTabBarAction(button: button, itemId: _itemIdFor(button))) {
      return verticalTabBar;
    }
    return visibleEventScreenName();
  }

  /// Canonical screen_name for select_content and screen_exit.
  static String visibleEventScreenName([String? raw]) {
    String mapped = resolvedScreenName(raw ?? currentScreen);
    if (mapped == 'tool_input_screen' ||
        mapped == 'unknown' ||
        mapped.isEmpty) {
      mapped = resolvedScreenName(currentScreen);
    }
    if (mapped == 'tool_input_screen' ||
        mapped == 'unknown' ||
        mapped.isEmpty) {
      final String last = AnalyticsBreadcrumbTracker.lastScreen;
      if (last != 'none' &&
          last != 'unknown' &&
          last != 'tool_input_screen' &&
          last.isNotEmpty) {
        return last;
      }
      return 'home_dashboard';
    }
    return mapped;
  }

  /// Never send `unknown` to Firebase. Fall back to the last real screen.
  static String resolvedScreenName([String? raw]) {
    final String value = (raw ?? currentScreen).trim();
    if (value == verticalTabBar) return verticalTabBar;
    if (value.isEmpty || value == 'unknown' || value == 'none') {
      if (currentScreen.isNotEmpty &&
          currentScreen != 'unknown' &&
          currentScreen != 'none' &&
          currentScreen != value) {
        return sheetScreenName(currentScreen);
      }
      final String last = AnalyticsBreadcrumbTracker.lastScreen;
      if (last != 'none' && last != 'unknown' && last.isNotEmpty) {
        return last;
      }
      return 'home_dashboard';
    }
    return sheetScreenName(value);
  }

  static String sheetScreenName(String internal) {
    switch (internal) {
      case 'none':
        return 'none';
      case 'unknown':
        return resolvedScreenName('unknown');
      case 'vertical_tab_bar':
        return verticalTabBar;
      case 'splash':
      case 'splash_screen':
        return 'splash_screen';
      case 'converter':
      case 'home_dashboard':
      case 'drawer':
        return 'home_dashboard';
      case 'premium':
      case 'paywall_screen':
      case 'onboarding_paywall':
        return 'paywall_screen';
      case 'settings':
      case 'settings_screen':
        return 'settings_screen';
      case 'theme':
      case 'theme_screen':
        return 'theme_screen';
      case 'language':
      case 'language_screen':
        return 'language_screen';
      case 'about':
      case 'about_screen':
        return 'about_screen';
      case 'onboarding_screen':
        return 'onboarding_1';
      case 'calculators':
      case 'calculator_hub_screen':
        return 'calculator_hub_screen';
      case 'converters':
      case 'unit_converter_hub_screen':
        return 'unit_converter_hub_screen';
      case 'multi_currency':
      case 'multi_currency_converter':
        return 'multi_currency_converter';
      case 'trip_detail':
        return 'trip_detail';
      case 'currency_picker':
        return 'currency_picker';
      case 'date_picker':
        return 'date_picker';
      case 'trip_date_range':
      case 'date_range_picker':
        return 'date_range_picker';
      case 'trip_create':
        return 'trip_create';
      case 'expense_sheet':
        return 'expense_sheet';
      case 'clock_picker':
        return 'clock_picker';
      case 'alert_create':
        return 'alert_create';
      case 'result_preview_screen':
        return 'result_preview_screen';
      default:
        return internal.replaceAll('-', '_').replaceAll('/', '');
    }
  }

  static String classForScreen(String internal) {
    final String screen = sheetScreenName(internal);
    switch (screen) {
      case 'paywall_screen':
        return 'PaywallDialog';
      case 'home_dashboard':
      case 'splash_screen':
      case 'settings_screen':
      case 'theme_screen':
      case 'language_screen':
      case 'about_screen':
      case 'calculator_hub_screen':
      case 'unit_converter_hub_screen':
      case 'vertical_tab_bar':
        return 'MainActivity';
      default:
        if (screen.startsWith('onboarding_')) return 'MainActivity';
        return 'EditorFragment';
    }
  }

  static String categoryForScreen(String screen) {
    const Set<String> navigation = <String>{
      'converter',
      'home_dashboard',
      'drawer',
      'vertical_tab_bar',
      'splash',
      'splash_screen',
      'premium',
      'paywall_screen',
      'settings',
      'settings_screen',
      'theme',
      'language',
      'about',
      'onboarding_1',
      'onboarding_2',
      'onboarding_3',
      'onboarding_4',
      'onboarding_screen',
      'calculators',
      'calculator_hub_screen',
      'converters',
      'unit_converter_hub_screen',
      'none',
      'unknown',
      'popup',
      'date_picker',
      'date_range_picker',
      'currency_picker',
      'trip_create',
      'trip_date_range',
      'expense_sheet',
      'clock_picker',
      'alert_create',
    };
    const Set<String> currency = <String>{
      'multi_currency',
      'multi_currency_converter',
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
      'height',
      'number_base',
      'unit_converter',
    };
    final String key = screen.endsWith('_screen')
        ? screen.substring(0, screen.length - 7)
        : screen;
    if (navigation.contains(key) || navigation.contains(screen)) {
      return 'general_navigation';
    }
    if (key.startsWith('unit_')) return 'unit_converter';
    if (currency.contains(key)) return 'currency_converter';
    if (travel.contains(key)) return 'travel_budget';
    if (calc.contains(key)) return 'calculator';
    if (units.contains(key)) return 'unit_converter';
    if (key == 'world_clock') return 'world_clock';
    if (screen == 'tool_input_screen') return 'currency_converter';
    return 'general_navigation';
  }

  static String sourceScreenFor(String? from) {
    final String button = AnalyticsBreadcrumbTracker.lastButtonClicked;
    if (_toolSourceScreen == 'side_drawer' ||
        button.contains('drawer') ||
        button.contains('btn_menu')) {
      return 'side_drawer';
    }
    final String mapped = sheetScreenName(from ?? currentScreen);
    if (mapped == verticalTabBar) return 'side_drawer';
    if (mapped == 'home_dashboard' ||
        mapped == 'splash_screen' ||
        mapped == 'none' ||
        mapped == 'unknown') {
      return 'home_dashboard';
    }
    return mapped;
  }

  static String sheetLastAction([String? raw]) {
    String value = (raw ?? '').trim();
    if (value.isEmpty || value.toLowerCase() == 'none') {
      value = AnalyticsBreadcrumbTracker.lastButtonClicked.trim();
    }
    if (value.isEmpty || value.toLowerCase() == 'none') {
      value = AnalyticsBreadcrumbTracker.previousAction.trim();
    }
    if (value.isEmpty || value.toLowerCase() == 'none') {
      return _viewedAdOnScreen ? 'viewed_ad' : 'none';
    }
    final String lower = value.toLowerCase();
    if (lower == 'clicked_export' ||
        lower.contains('export') ||
        lower.contains('share') ||
        lower.contains('save') ||
        lower.contains('csv') ||
        lower.contains('keypad_send') ||
        lower.contains('keypad_copy')) {
      return 'clicked_export';
    }
    if (lower == 'viewed_ad' || lower.contains('viewed_ad')) {
      return 'viewed_ad';
    }
    return _clip(lower.replaceAll(' ', '_'));
  }

  static const Set<String> _toolCategories = <String>{
    'currency_converter',
    'travel_budget',
    'calculator',
    'unit_converter',
    'world_clock',
  };

  static const Set<String> _toolScreens = <String>{
    'multi_currency',
    'multi_currency_converter',
    'trend_chart',
    'metals',
    'rate_list',
    'simulation',
    'rate_adjustment',
    'currency_profile',
    'rate_alerts',
    'travel_budget',
    'trip_detail',
    'world_clock',
    'tip_calculator',
    'scientific',
    'age',
    'date_diff',
    'discount',
    'bmi',
    'loan',
    'percentage',
    'height',
    'number_base',
  };

  static const Set<String> _chooserScreens = <String>{
    'currency_picker',
    'date_picker',
    'date_range_picker',
    'trip_date_range',
    'trip_create',
    'expense_sheet',
    'clock_picker',
    'alert_create',
  };

  /// Currency / date / content sheets. These are screens, not in-place options.
  static bool isChooserScreen(String screen) {
    final String key = sheetScreenName(screen);
    return _chooserScreens.contains(screen) || _chooserScreens.contains(key);
  }

  /// Actual tool/calculator/converter screens. Hubs, home, settings, and
  /// paywall are not tools.
  static bool isToolWorkflow(String screen) {
    final String key = screen.endsWith('_screen')
        ? screen.substring(0, screen.length - 7)
        : screen;
    if (key == 'unit_converter_hub' || key == 'calculator_hub') {
      return false;
    }
    if (key.startsWith('unit_')) return true;
    return _toolScreens.contains(key);
  }

  static bool isCoreTool(String screen) => isToolWorkflow(screen);

  static String xzPlacement(String? placement) {
    switch (placement) {
      case 'hide_ads':
      case 'file_save_or_export':
      case 'export':
      case 'share':
      case 'save':
        return 'file_save_or_export';
      default:
        return 'back_to_home';
    }
  }

  static String xzFormat(String format) {
    final String lower = format.toLowerCase();
    if (lower.contains('rewarded')) return 'rewarded';
    if (lower.contains('interstitial')) return 'interstitial';
    return lower;
  }

  static String xzError(String? code, String? message) {
    final String raw = (code ?? '').toLowerCase();
    final String reason = (message ?? '').toLowerCase();
    if (raw.isEmpty && (message == null || message.isEmpty)) return 'none';
    if (raw == '3' ||
        raw == 'no_fill' ||
        reason.contains('no fill') ||
        reason.contains('no_fill')) {
      return 'no_fill';
    }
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
    if (button.contains('hub') ||
        button.contains('card') ||
        button.contains('plan')) {
      return 'card';
    }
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
