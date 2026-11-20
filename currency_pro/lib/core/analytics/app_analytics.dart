import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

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

  static FirebaseAnalytics? _analytics;
  static FirebaseCrashlytics? _crashlytics;
  static FirebaseAnalyticsObserver? navigatorObserver;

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
    } catch (e) {
      debugPrint('Firebase Analytics init failed: $e');
    }
  }

  static void screen(String name) {
    log(screenOpened, <String, Object>{'screen_name': name});
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    try {
      analytics.logScreenView(screenName: name, screenClass: name);
    } catch (e) {
      debugPrint('Analytics screen_view failed: $e');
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
  }

  static void onboardingDone() {
    log(onboardingCompleted);
  }

  static void paywallShown() {
    log(paywallViewed);
  }

  static void purchase({required String productId}) {
    log(purchaseCompleted, <String, Object>{
      'product_id': productId,
    });
  }

  static void restored({String? productId}) {
    log(purchaseRestored, <String, Object>{
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
    });
  }

  static void adImpression({
    required String format,
    String? adUnitId,
    num? valueMicros,
    String? currency,
  }) {
    if (valueMicros == null) {
      log(adShown, <String, Object>{
        'ad_format': format,
        if (adUnitId != null && adUnitId.isNotEmpty) 'ad_unit': adUnitId,
      });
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

  static void theme(String id) {
    log(themeChanged, <String, Object>{'theme': id});
  }

  static void language(String code) {
    log(languageChanged, <String, Object>{'language': code});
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
  }

  static void simulation({required String from, required String to}) {
    log(simulationRun, <String, Object>{
      'from_currency': from,
      'to_currency': to,
    });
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

  static void log(String name, [Map<String, Object>? parameters]) {
    if (!_supported) return;
    final FirebaseAnalytics? analytics = _analytics;
    if (analytics == null) return;
    try {
      analytics.logEvent(name: name, parameters: parameters);
    } catch (e) {
      debugPrint('Analytics $name failed: $e');
    }
  }

  static String _clip(String value) {
    if (value.length <= 100) return value;
    return value.substring(0, 100);
  }
}
