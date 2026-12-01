import 'dart:async';
import 'dart:convert';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../analytics/app_analytics.dart';
import 'alert_notifications.dart';

/// Background / terminated-state handler. Must be a top-level function.
/// The OS already displays `notification` messages in the background, so
/// this only records that a message arrived.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    final String id = message.messageId ?? 'none';
    await FirebaseAnalytics.instance.logEvent(
      name: AppAnalytics.notificationReceived,
      parameters: AppAnalytics.notifParams(
        id: id,
        type: 'firebase',
        category: 'push',
        deliveryStatus: 'background',
      ),
    );
  } catch (_) {}
  debugPrint('[Push] background message ${message.messageId}');
}

/// Firebase Cloud Messaging for Android and iOS.
///
/// * Registers the device token and subscribes to topics you can target
///   from Firebase Console → Messaging: `all_users`, `android` / `ios`,
///   and `lang_<code>` (e.g. `lang_en`, `lang_ur`).
/// * Shows pushes that arrive while the app is open (FCM only displays them
///   automatically when the app is in the background).
/// * Opens a screen when a push is tapped: send a data key
///   `route` = `/charts`, `/multi`, `/alerts`, `/premium`, ... (any route in
///   routes.dart).
/// * Analytics: `push_token_registered`, `push_received`, `push_opened`.
///
/// The OS permission prompt is NOT shown here; it is asked from onboarding /
/// settings via NotificationPermission.request(), which calls
/// [onPermissionGranted].
class PushService {
  PushService._();

  static final PushService instance = PushService._();

  /// Navigator used to open the `route` of a tapped push.
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  static const String topicAll = 'all_users';

  bool _started = false;
  bool _registered = false;
  String? _pendingRoute;
  String? _languageTopic;
  Timer? _retry;
  static String? lastFcmToken;
  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static String get _platformTopic =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  /// Call once after Firebase is initialized (main.dart).
  Future<void> start({required String languageCode}) async {
    if (!_supported || _started) return;
    _started = true;
    try {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      final FirebaseMessaging fm = FirebaseMessaging.instance;
      await fm.setAutoInitEnabled(true);
      // iOS: show banners for pushes that arrive while the app is open.
      await fm.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      _subs.add(FirebaseMessaging.onMessage.listen(_onForegroundMessage));
      _subs.add(FirebaseMessaging.onMessageOpenedApp.listen(_onOpened));
      _subs.add(fm.onTokenRefresh.listen((String token) {
        debugPrint('[Push] token refreshed');
        AppAnalytics.push(AppAnalytics.pushTokenRegistered, <String, Object>{
          'refresh': 'yes',
          'platform': _platformTopic,
        });
        if (!_registered) {
          unawaited(_register());
        }
      }));

      // App was launched by tapping a push while it was closed.
      final RemoteMessage? initial = await fm.getInitialMessage();
      if (initial != null) _onOpened(initial);

      // Already allowed (returning user, or Android < 13): register now.
      final NotificationSettings settings = await fm.getNotificationSettings();
      final AuthorizationStatus status = settings.authorizationStatus;
      if (status == AuthorizationStatus.authorized ||
          status == AuthorizationStatus.provisional) {
        await _register(languageCode: languageCode);
      } else {
        _languageTopic = 'lang_${_topicSafe(languageCode)}';
        debugPrint(
          '[Push] waiting for notification permission '
          '(status=$status). Allow in onboarding or iOS Settings.',
        );
      }
    } catch (e) {
      debugPrint('[Push] start failed: $e');
    }
  }

  /// Called after the user allows notifications.
  Future<void> onPermissionGranted() async {
    if (!_supported) return;
    try {
      await AlertNotifications.initialize();
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await AlertNotifications.plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }
      // On iOS this links the OS permission to FCM / APNs registration.
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      await _register();
    } catch (e) {
      debugPrint('[Push] register after permission failed: $e');
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDeliveryFailed,
        id: 'fcm_register',
        type: 'firebase',
        category: 'push',
        deliveryStatus: 'error',
      );
    }
  }

  /// Keep the language topic in sync with the app language.
  Future<void> setLanguage(String code) async {
    if (!_supported) return;
    final String topic = 'lang_${_topicSafe(code)}';
    final String? old = _languageTopic;
    _languageTopic = topic;
    if (!_registered || old == topic) return;
    try {
      final FirebaseMessaging fm = FirebaseMessaging.instance;
      if (old != null) await fm.unsubscribeFromTopic(old);
      await fm.subscribeToTopic(topic);
    } catch (e) {
      debugPrint('[Push] language topic failed: $e');
    }
  }

  /// Retry after returning from Settings / a late APNs callback.
  Future<void> retryIfNeeded() async {
    if (!_supported || !_started || _registered) return;
    final NotificationSettings settings =
        await FirebaseMessaging.instance.getNotificationSettings();
    if (settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional) {
      await _register();
    }
  }

  Future<String?> fcmToken() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final String? apns = await FirebaseMessaging.instance.getAPNSToken();
        if (apns == null) return lastFcmToken;
      }
      final String? token = await FirebaseMessaging.instance.getToken();
      if (token != null) lastFcmToken = token;
      return token ?? lastFcmToken;
    } catch (e) {
      debugPrint('[Push] token read failed: $e');
      return lastFcmToken;
    }
  }

  void _scheduleRetry() {
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 8), () {
      unawaited(_register());
    });
  }

  Future<void> _register({String? languageCode}) async {
    if (_registered) return;
    final FirebaseMessaging fm = FirebaseMessaging.instance;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // FCM needs the APNs token first. UIScene apps often deliver it
      // several seconds after launch.
      String? apns;
      for (int i = 0; i < 30 && apns == null; i++) {
        apns = await fm.getAPNSToken();
        if (apns == null) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      if (apns == null) {
        debugPrint(
          '[Push] no APNs token yet. Real device only; Push capability; '
          'APNs key on iOS Firebase project (dev + production).',
        );
        _scheduleRetry();
        return;
      }
      debugPrint('[Push] APNs token ready');
    }
    final String? token = await fm.getToken();
    if (token == null) {
      debugPrint('[Push] no FCM token');
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDeliveryFailed,
        id: 'fcm_token',
        type: 'firebase',
        category: 'push',
        deliveryStatus: 'no_token',
      );
      _scheduleRetry();
      return;
    }
    lastFcmToken = token;
    _registered = true;
    _retry?.cancel();
    _retry = null;
    // Copy this from the log to send a test push from Firebase Console →
    // Messaging → "Send test message".
    debugPrint('[Push] FCM token: $token');
    if (languageCode != null) {
      _languageTopic = 'lang_${_topicSafe(languageCode)}';
    }
    try {
      await fm.subscribeToTopic(topicAll);
      await fm.subscribeToTopic(_platformTopic);
      final String? lang = _languageTopic;
      if (lang != null) await fm.subscribeToTopic(lang);
    } catch (e) {
      debugPrint('[Push] topic subscribe failed: $e');
    }
    AppAnalytics.push(AppAnalytics.pushTokenRegistered, <String, Object>{
      'refresh': 'no',
      'platform': _platformTopic,
    });
  }

  void _onForegroundMessage(RemoteMessage message) {
    debugPrint('[Push] foreground message ${message.messageId}');
    final String id = message.messageId ?? 'none';
    final String? title = message.notification?.title ??
        message.data['title'] as String?;
    final String? route = message.data['route'] as String?;
    AppAnalytics.push(AppAnalytics.pushReceived, _params(message, 'foreground'));
    AppAnalytics.notificationEvent(
      AppAnalytics.notificationReceived,
      id: id,
      type: 'firebase',
      category: 'push',
      title: title,
      campaign: message.data['campaign'] as String? ??
          message.data['campaign_id'] as String?,
      targetScreen: route,
      deliveryStatus: 'foreground',
    );
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationDisplayed,
        id: id,
        type: 'firebase',
        category: 'push',
        title: title,
        targetScreen: route,
        deliveryStatus: 'foreground',
      );
      return;
    }
    final String? body = message.notification?.body ??
        message.data['body'] as String?;
    if (title == null && body == null) return;
    unawaited(AlertNotifications.showPush(
      id: message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch,
      title: title ?? '',
      body: body ?? '',
      route: route,
    ));
  }

  void _onOpened(RemoteMessage message) {
    debugPrint('[Push] opened ${message.messageId}');
    final String id = message.messageId ?? 'none';
    final String? route = message.data['route'] as String?;
    AppAnalytics.push(AppAnalytics.pushOpened, _params(message, 'tap'));
    AppAnalytics.notificationEvent(
      AppAnalytics.notificationOpened,
      id: id,
      type: 'firebase',
      category: 'push',
      title: message.notification?.title,
      campaign: message.data['campaign'] as String? ??
          message.data['campaign_id'] as String?,
      targetScreen: route,
      userAction: 'tap',
    );
    AppAnalytics.markOpenedFromNotification();
    openRoute(route);
  }

  /// Opens [route] from a tapped notification (also used by local
  /// notifications). If the app is still on splash, waits until ready.
  void openRoute(String? route) {
    String? path = _routeFromPayload(route);
    if (path == null || path.isEmpty || !path.startsWith('/')) return;
    final NavigatorState? nav = navigatorKey.currentState;
    if (nav == null) {
      _pendingRoute = path;
      return;
    }
    try {
      nav.pushNamed(path);
    } catch (e) {
      debugPrint('[Push] unknown route $path: $e');
    }
  }

  /// Called by the app once splash / onboarding are gone.
  void flushPendingRoute() {
    final String? route = _pendingRoute;
    _pendingRoute = null;
    if (route != null) openRoute(route);
  }

  Map<String, Object> _params(RemoteMessage message, String how) {
    final String campaign = (message.data['campaign'] as String?) ??
        (message.data['campaign_id'] as String?) ??
        'none';
    return <String, Object>{
      'how': how,
      'campaign': campaign.length > 100 ? campaign.substring(0, 100) : campaign,
      'has_route': message.data['route'] == null ? 'no' : 'yes',
      'message_id': (message.messageId ?? 'none').length > 100
          ? message.messageId!.substring(0, 100)
          : (message.messageId ?? 'none'),
    };
  }

  static String? _routeFromPayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    if (payload.startsWith('/')) return payload;
    if (!payload.startsWith('{')) return null;
    try {
      final Object? decoded = jsonDecode(payload);
      if (decoded is Map && decoded['route'] is String) {
        return decoded['route'] as String;
      }
    } catch (_) {}
    return null;
  }

  static String _topicSafe(String code) {
    final String lower = code.toLowerCase();
    final String cleaned = lower.replaceAll(RegExp(r'[^a-z0-9_\-.~%]'), '_');
    return cleaned.isEmpty ? 'system' : cleaned;
  }
}
