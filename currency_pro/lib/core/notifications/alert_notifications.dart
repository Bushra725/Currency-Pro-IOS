import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../core/analytics/app_analytics.dart';
import '../../core/utils/formatting.dart';
import '../../data/models/rate_alert.dart';
import 'notification_permission.dart';
import 'push_service.dart';

/// System notifications for rate alerts.
///
/// Until this existed, a hit target only produced an in-app SnackBar — so
/// nothing was delivered if the user was on another screen or the banner
/// never attached.
class AlertNotifications {
  AlertNotifications._();

  static const String channelId = 'rate_alerts';

  /// Channel for Firebase push messages (news, offers, rate updates). Also
  /// set as FCM's default channel in AndroidManifest.xml.
  static const String pushChannelId = 'general';
  static const String pushChannelName = 'News and updates';
  static const String pushChannelDescription =
      'Announcements and currency updates from CurrencyPro';
  static const String reminderChannelId = 'local_reminders';
  static const String reminderChannelName = 'Reminders';
  static const String reminderChannelDescription =
      'Daily currency, metals, and feature reminders';
  static const String offerChannelId = 'offers';
  static const String offerChannelName = 'Offers';
  static const String offerChannelDescription =
      'Occasional Premium reminders';
  static const String channelName = 'Rate alerts';
  static const String channelDescription =
      'Fires when a watched currency pair hits your target';
  static const String _icon = '@drawable/ic_stat_notify';
  static const String _fallbackIcon = '@mipmap/ic_launcher';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static bool _handledLaunch = false;
  static String _androidIcon = _icon;

  static FlutterLocalNotificationsPlugin get plugin => _plugin;
  static String get androidIcon => _androidIcon;
  static void Function(int? id)? onLocalOpened;

  static Future<void> initialize() async {
    if (_ready) return;
    try {
      await _bind(_icon);
    } catch (e) {
      debugPrint('Alert icon $_icon missing, falling back: $e');
      await _bind(_fallbackIcon);
    }

    final AndroidFlutterLocalNotificationsPlugin? androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        channelName,
        description: channelDescription,
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        pushChannelId,
        pushChannelName,
        description: pushChannelDescription,
        importance: Importance.high,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        reminderChannelId,
        reminderChannelName,
        description: reminderChannelDescription,
        importance: Importance.high,
      ),
    );
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        offerChannelId,
        offerChannelName,
        description: offerChannelDescription,
        importance: Importance.defaultImportance,
      ),
    );
    // Do NOT ask for permission here. initialize() runs at launch, and an
    // OS prompt at launch (a) made the onboarding "Allow" button pointless,
    // (b) was never tracked, and (c) on iOS competed with the App Tracking
    // prompt, which then got swallowed and delayed AdMob / App Open.
    // Permission is asked only via NotificationPermission.request().
    _ready = true;
    await _consumeLaunchNotification();
  }

  static Future<void> _consumeLaunchNotification() async {
    if (_handledLaunch) return;
    _handledLaunch = true;
    try {
      final NotificationAppLaunchDetails? launch =
          await _plugin.getNotificationAppLaunchDetails();
      final NotificationResponse? response = launch?.notificationResponse;
      if (launch?.didNotificationLaunchApp == true && response != null) {
        handleTap(response);
      }
    } catch (_) {}
  }

  static void handleTap(NotificationResponse response) {
    final String payload = response.payload ?? '';
    final String id = '${response.id ?? payload}';
    final bool action =
        response.actionId != null && response.actionId!.isNotEmpty;
    AppAnalytics.notificationEvent(
      action
          ? AppAnalytics.notificationActionClicked
          : AppAnalytics.notificationOpened,
      id: id.isEmpty ? 'local' : id,
      type: payload.startsWith('/') || payload.isEmpty ? 'local' : 'firebase',
      category: action ? 'action' : 'tap',
      targetScreen: payload,
      userAction: action ? response.actionId : 'tap',
    );
    AppAnalytics.markOpenedFromNotification();
    onLocalOpened?.call(response.id);
    PushService.instance.openRoute(response.payload);
  }

  static Future<void> _bind(String icon) async {
    _androidIcon = icon;
    await _plugin.initialize(
      onDidReceiveNotificationResponse: handleTap,
      InitializationSettings(
        android: AndroidInitializationSettings(icon),
        iOS: const DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
  }

  static Future<void> showFired(
    List<RateAlert> fired,
    double? Function(String from, String to) rateOf,
  ) async {
    if (fired.isEmpty) return;
    if (kIsWeb) return;
    try {
      await initialize();
    } catch (_) {
      return;
    }

    for (final RateAlert alert in fired) {
      final double? current = rateOf(alert.from, alert.to);
      final String rateText = current == null
          ? Fmt.smart(alert.targetRate, maxDecimals: 6)
          : Fmt.smart(current, maxDecimals: 6);
      final String targetText = Fmt.smart(alert.targetRate, maxDecimals: 6);
      final String verb =
          alert.direction == AlertDirection.above ? 'rose to' : 'fell to';
      try {
        await _plugin.show(
          alert.id.hashCode & 0x7fffffff,
          '${alert.from} → ${alert.to} target hit',
          '1 ${alert.from} $verb $rateText ${alert.to} (target $targetText)',
          NotificationDetails(
            android: AndroidNotificationDetails(
              channelId,
              channelName,
              channelDescription: channelDescription,
              importance: Importance.max,
              priority: Priority.high,
              icon: _androidIcon,
              playSound: true,
              enableVibration: true,
              ticker: 'Rate alert',
            ),
            iOS: const DarwinNotificationDetails(
              presentAlert: true,
              presentSound: true,
              presentBadge: true,
            ),
          ),
        );
        AppAnalytics.notificationEvent(
          AppAnalytics.notificationDisplayed,
          id: alert.id,
          type: 'local',
          category: 'rate_alert',
          title: '${alert.from} → ${alert.to} target hit',
          targetScreen: '/alerts',
          deliveryStatus: 'shown',
        );
      } catch (e) {
        AppAnalytics.notificationEvent(
          AppAnalytics.notificationDeliveryFailed,
          id: alert.id,
          type: 'local',
          category: 'rate_alert',
          deliveryStatus: 'display_error',
        );
      }
    }
  }

  /// Shows a Firebase push that arrived while the app was open (Android
  /// does not display those by itself). [route] opens when tapped.
  static Future<void> showPush({
    required int id,
    required String title,
    required String body,
    String? route,
  }) async {
    if (kIsWeb) return;
    try {
      await initialize();
      await _plugin.show(
        id & 0x7fffffff,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            pushChannelId,
            pushChannelName,
            channelDescription: pushChannelDescription,
            importance: Importance.high,
            priority: Priority.high,
            icon: _androidIcon,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentSound: true,
            presentBadge: true,
          ),
        ),
        payload: route,
      );
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDisplayed,
        id: '$id',
        type: 'firebase',
        category: 'push',
        title: title,
        targetScreen: route,
        deliveryStatus: 'shown',
      );
    } catch (e) {
      debugPrint('[Push] local display failed: $e');
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDeliveryFailed,
        id: '$id',
        type: 'firebase',
        category: 'push',
        deliveryStatus: 'display_error',
      );
    }
  }

  /// Ask the OS for permission and report whether we can post alerts.
  static Future<bool> ensurePermission() async {
    final bool granted =
        await NotificationPermission.request(source: 'rate_alert');
    try {
      await initialize();
    } catch (_) {}
    return granted;
  }
}
