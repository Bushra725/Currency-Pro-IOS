import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../analytics/app_analytics.dart';
import 'push_service.dart';

/// Requests the OS notification permission used for rate alerts and push
/// notifications, and logs the user's answer to analytics.
class NotificationPermission {
  const NotificationPermission._();

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Shows the OS prompt (if it can still be shown) and returns whether
  /// notifications are allowed. [source] says where it was asked:
  /// `onboarding`, `settings` or `rate_alert`.
  ///
  /// Logs `notification_permission` plus `notification_allowed` or
  /// `notification_denied`, with `status` = granted / denied /
  /// permanently_denied.
  static Future<bool> request({String source = 'unknown'}) async {
    if (!isSupported) return false;
    PermissionStatus status;
    try {
      status = await Permission.notification.request();
    } catch (e) {
      debugPrint('Notification permission request failed: $e');
      AppAnalytics.notificationResult(status: 'error', source: source);
      return false;
    }
    final bool granted = status.isGranted || status.isLimited;
    AppAnalytics.notificationResult(
      status: granted
          ? 'granted'
          : status.isPermanentlyDenied
              ? 'permanently_denied'
              : 'denied',
      source: source,
    );
    if (granted) {
      // Register for push (FCM token, topics) now that we are allowed to.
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
    final PermissionStatus status = await Permission.notification.status;
    return status.isGranted || status.isLimited;
  }
}
