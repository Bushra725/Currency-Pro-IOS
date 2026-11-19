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
          return name.replaceAll('/', '');
        },
      );
      _crashlytics = FirebaseCrashlytics.instance;
      await _crashlytics!.setCrashlyticsCollectionEnabled(true);
    } catch (e) {
      debugPrint('Firebase Analytics init failed: $e');
    }
  }

  static void conversion({
    required String from,
    required String to,
    double? amount,
  }) {
    log(conversionPerformed, <String, Object>{
      'from_currency': from,
      'to_currency': to,
      if (amount != null) 'amount': amount,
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
