import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../analytics/app_analytics.dart';
import 'push_service.dart';

/// OS notification permission for rate alerts, local reminders, and FCM.
class NotificationPermission {
  const NotificationPermission._();

  static void Function({required bool granted, required String source})?
      onResolved;

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Shows the OS prompt (if it can still be shown) and returns whether
  /// notifications are allowed. [source] is `onboarding`, `settings` or
  /// `rate_alert`.
  static Future<bool> request({String source = 'unknown'}) async {
    if (!isSupported) return false;
    AppAnalytics.notificationPromptShown(source: source);
    bool granted;
    String resultStatus;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        // permission_handler often no-ops on this SPM iOS app, so the
        // Allow/Don't Allow sheet never appears. Firebase Messaging calls
        // UNUserNotificationCenter.requestAuthorization, which does.
        final NotificationSettings settings =
            await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          announcement: false,
          carPlay: false,
          criticalAlert: false,
          provisional: false,
        );
        granted = settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;
        resultStatus = switch (settings.authorizationStatus) {
          AuthorizationStatus.authorized => 'granted',
          AuthorizationStatus.provisional => 'granted',
          AuthorizationStatus.denied => 'denied',
          AuthorizationStatus.deniedPermanently => 'permanently_denied',
          AuthorizationStatus.notDetermined => 'denied',
        };
        debugPrint(
          '[Push] iOS notification prompt status='
          '${settings.authorizationStatus}',
        );
      } else {
        final PermissionStatus status = await Permission.notification.request();
        granted = status.isGranted || status.isLimited;
        resultStatus = granted
            ? 'granted'
            : status.isPermanentlyDenied
                ? 'permanently_denied'
                : 'denied';
      }
    } catch (e) {
      debugPrint('Notification permission request failed: $e');
      AppAnalytics.notificationResult(status: 'error', source: source);
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDeliveryFailed,
        id: 'permission',
        type: 'system',
        category: 'permission',
        deliveryStatus: 'error',
        extra: <String, Object>{'source': source},
      );
      return false;
    }
    AppAnalytics.notificationResult(status: resultStatus, source: source);
    onResolved?.call(granted: granted, source: source);
    if (granted) {
      await PushService.instance.onPermissionGranted();
    }
    return granted;
  }

  /// The user tapped "Not now" in onboarding: the OS prompt was never shown.
  static void declinedInApp({required String source}) {
    AppAnalytics.notificationResult(status: 'not_now', source: source);
  }

  static Future<bool> isGranted() async {
    if (!isSupported) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final NotificationSettings settings =
            await FirebaseMessaging.instance.getNotificationSettings();
        return settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;
      }
      final PermissionStatus status = await Permission.notification.status;
      return status.isGranted || status.isLimited;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isPermanentlyDenied() async {
    if (!isSupported) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final NotificationSettings settings =
            await FirebaseMessaging.instance.getNotificationSettings();
        return settings.authorizationStatus == AuthorizationStatus.denied ||
            settings.authorizationStatus == AuthorizationStatus.deniedPermanently;
      }
      return (await Permission.notification.status).isPermanentlyDenied;
    } catch (_) {
      return false;
    }
  }

  /// App details screen: notification channels, battery, OEM autostart.
  static Future<bool> openSystemSettings() => openAppSettings();
}
