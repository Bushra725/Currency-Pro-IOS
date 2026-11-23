import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../analytics/app_analytics.dart';
import 'alert_notifications.dart';

/// Background / terminated-state handler. Must be a top-level function.
/// The OS already displays `notification` messages in the background, so
/// this only records that a message arrived.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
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
      }
    } catch (e) {
      debugPrint('[Push] start failed: $e');
    }
  }

  /// Called after the user allows notifications.
  Future<void> onPermissionGranted() async {
    if (!_supported) return;
    try {
      // On iOS this links the OS permission to FCM / APNs registration.
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      await _register();
    } catch (e) {
      debugPrint('[Push] register after permission failed: $e');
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

  Future<void> _register({String? languageCode}) async {
    if (_registered) return;
    final FirebaseMessaging fm = FirebaseMessaging.instance;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // FCM needs the APNs token first. It can take a moment after launch.
      String? apns;
      for (int i = 0; i < 10 && apns == null; i++) {
        apns = await fm.getAPNSToken();
        if (apns == null) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      if (apns == null) {
        debugPrint(
          '[Push] no APNs token. Check: Push Notifications capability in '
          'Xcode, APNs key uploaded in Firebase, real device (not simulator).',
        );
        return;
      }
    }
    final String? token = await fm.getToken();
    if (token == null) {
      debugPrint('[Push] no FCM token');
      return;
    }
    _registered = true;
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
    AppAnalytics.push(AppAnalytics.pushReceived, _params(message, 'foreground'));
    // iOS already shows it (presentation options above). Android does not
    // display FCM notifications while the app is open, so post it locally.
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final RemoteNotification? n = message.notification;
    final String? title = n?.title ?? message.data['title'] as String?;
    final String? body = n?.body ?? message.data['body'] as String?;
    if (title == null && body == null) return;
    unawaited(AlertNotifications.showPush(
      id: message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch,
      title: title ?? '',
      body: body ?? '',
      route: message.data['route'] as String?,
    ));
  }

  void _onOpened(RemoteMessage message) {
    debugPrint('[Push] opened ${message.messageId}');
    AppAnalytics.push(AppAnalytics.pushOpened, _params(message, 'tap'));
    openRoute(message.data['route'] as String?);
  }

  /// Opens [route] from a tapped notification (also used by local
  /// notifications). If the app is still on splash, waits until ready.
  void openRoute(String? route) {
    if (route == null || route.isEmpty || !route.startsWith('/')) return;
    final NavigatorState? nav = navigatorKey.currentState;
    if (nav == null) {
      _pendingRoute = route;
      return;
    }
    try {
      nav.pushNamed(route);
    } catch (e) {
      debugPrint('[Push] unknown route $route: $e');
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

  static String _topicSafe(String code) {
    final String lower = code.toLowerCase();
    final String cleaned = lower.replaceAll(RegExp(r'[^a-z0-9_\-.~%]'), '_');
    return cleaned.isEmpty ? 'system' : cleaned;
  }
}
