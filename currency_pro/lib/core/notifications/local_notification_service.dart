import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../data/services/prefs_service.dart';
import '../../routes.dart';
import '../analytics/app_analytics.dart';
import 'alert_notifications.dart';
import 'local_notification_catalog.dart';
import 'local_notification_planner.dart';
import 'notification_permission.dart';

/// Schedules hardcoded local reminders on Android and iOS.
///
/// Independent of Firebase Cloud Messaging. Uses the same in-app
/// notifications toggle as rate alerts. Rebuilt on every app open so:
/// * today's remaining reminders are cancelled (user is already here)
/// * feature discovery is skipped for screens the user already uses
/// * a 7-day gap yields a single welcome-back ping
class LocalNotificationService {
  LocalNotificationService._();

  static final LocalNotificationService instance = LocalNotificationService._();

  static const String _kFirstLaunch = 'local_notif_first_launch';
  static const String _kLastOpen = 'local_notif_last_open';
  static const String _kLastDelivered = 'local_notif_last_delivered';
  static const String _kScheduled = 'local_notif_scheduled';
  static const String _kUsage = 'local_notif_feature_usage';
  static const String _kIgnoreCounts = 'local_notif_ignore_counts';
  static const String _kOpenedPluginIds = 'local_notif_opened_ids';
  static const String _kConversionWeek = 'local_notif_conversion_week';
  static const String _kConversionCount = 'local_notif_conversion_count';
  static const String _kPermissionFailed = 'local_notif_permission_failed';
  static const String _kPaywallDismissed = 'local_notif_paywall_dismissed';

  static const String channelId = AlertNotifications.reminderChannelId;
  static const String channelName = AlertNotifications.reminderChannelName;
  static const String channelDescription =
      AlertNotifications.reminderChannelDescription;

  PrefsService? _prefs;
  bool _tzReady = false;
  int _tzMinutes = 0;
  bool _hasRateAlerts = false;
  bool _enabled = false;
  Timer? _dayRollover;

  void attach(PrefsService prefs) {
    _prefs = prefs;
    AlertNotifications.onLocalOpened = noteOpened;
    NotificationPermission.onResolved = ({
      required bool granted,
      required String source,
    }) {
      if (granted) {
        markPermissionFailed(false);
      } else if (source == 'rate_alert') {
        markPermissionFailed(true);
      }
    };
    _ensureFirstLaunch(DateTime.now());
  }

  void setHasRateAlerts(bool value) => _hasRateAlerts = value;

  void noteOpened(int? pluginId) {
    if (pluginId == null) return;
    final PrefsService? prefs = _prefs;
    if (prefs == null) return;
    final List<String> ids = prefs.getStringList(_kOpenedPluginIds);
    final String id = '$pluginId';
    if (!ids.contains(id)) ids.add(id);
    if (ids.length > 40) ids.removeRange(0, ids.length - 40);
    unawaited(prefs.setStringList(_kOpenedPluginIds, ids));
  }

  void markPaywallDismissed() {
    final PrefsService? prefs = _prefs;
    if (prefs == null) return;
    if (prefs.getBool(PrefsService.kPremium) ?? false) {
      unawaited(prefs.remove(_kPaywallDismissed));
      return;
    }
    unawaited(prefs.setBool(_kPaywallDismissed, true));
  }

  void markPermissionFailed(bool failed) {
    final PrefsService? prefs = _prefs;
    if (prefs == null) return;
    unawaited(prefs.setBool(_kPermissionFailed, failed));
  }

  void recordConversion() {
    final PrefsService? prefs = _prefs;
    if (prefs == null) return;
    final DateTime now = DateTime.now();
    final String week = _isoWeekKey(now);
    final String stored = prefs.getString(_kConversionWeek) ?? '';
    int count = prefs.getInt(_kConversionCount) ?? 0;
    if (stored != week) {
      count = 0;
      unawaited(prefs.setString(_kConversionWeek, week));
    }
    count += 1;
    unawaited(prefs.setInt(_kConversionCount, count));
    AppAnalytics.setConversionsBucket(count);
  }

  static String _isoWeekKey(DateTime day) {
    final DateTime utc = DateTime.utc(day.year, day.month, day.day);
    final int weekday = utc.weekday;
    final DateTime thursday = utc.add(Duration(days: 4 - weekday));
    final DateTime jan4 = DateTime.utc(thursday.year, 1, 4);
    final int week = 1 + thursday.difference(jan4).inDays ~/ 7;
    return '${thursday.year}-W$week';
  }

  /// Called from [ScreenTracker] so discovery can skip regular users.
  void recordScreen(String analyticsName) {
    final PrefsService? prefs = _prefs;
    if (prefs == null) return;
    final String? key = _featureKey(analyticsName);
    if (key == null) return;
    final Map<String, FeatureUsage> usage = _loadUsage(prefs);
    final FeatureUsage prev = usage[key] ?? const FeatureUsage();
    usage[key] = FeatureUsage(
      count: prev.count + 1,
      lastAt: DateTime.now(),
    );
    unawaited(_saveUsage(prefs, usage));
  }

  /// Rebuild the schedule. Cancels today's remaining reminders because the
  /// user already opened the app.
  Future<void> onAppOpened({
    required bool enabled,
    bool? hasRateAlerts,
    bool bumpLastOpen = true,
  }) async {
    final PrefsService? prefs = _prefs;
    if (prefs == null || kIsWeb) return;
    if (hasRateAlerts != null) _hasRateAlerts = hasRateAlerts;
    _enabled = enabled;
    final DateTime now = DateTime.now();
    _ensureFirstLaunch(now);
    _markPassedAsDelivered(prefs, now);
    if (bumpLastOpen) {
      await prefs.setString(_kLastOpen, now.toIso8601String());
    }
    _armDayRollover();
    if (!enabled) {
      await cancelAllScheduled(track: true);
      return;
    }
    await _reschedule(prefs, now);
  }

  void _armDayRollover() {
    _dayRollover?.cancel();
    final DateTime now = DateTime.now();
    final DateTime next = DateTime(now.year, now.month, now.day + 1);
    _dayRollover = Timer(next.difference(now), () {
      unawaited(
        onAppOpened(
          enabled: _enabled,
          hasRateAlerts: _hasRateAlerts,
        ),
      );
    });
  }

  /// Debug only: post every local reminder in [category] right now.
  /// Release builds keep the real schedule and ignore this.
  Future<int> debugFireCategory(LocalNotifCategory category) async {
    if (kReleaseMode || kIsWeb) return 0;
    await AlertNotifications.initialize();
    final bool granted = await NotificationPermission.request(source: 'debug');
    if (!granted) return 0;
    final List<LocalNotifDef> defs =
        LocalNotificationCatalog.byCategory(category);
    int shown = 0;
    for (final LocalNotifDef def in defs) {
      try {
        await AlertNotifications.plugin.show(
          94000 + def.pluginId,
          def.title,
          def.body,
          NotificationDetails(
            android: AndroidNotificationDetails(
              _channelId(def),
              _channelName(def),
              channelDescription: _channelDescription(def),
              importance: Importance.high,
              priority: Priority.high,
              icon: AlertNotifications.androidIcon,
              playSound: true,
              enableVibration: true,
              category: AndroidNotificationCategory.reminder,
            ),
            iOS: const DarwinNotificationDetails(
              presentAlert: true,
              presentSound: true,
              presentBadge: true,
              interruptionLevel: InterruptionLevel.active,
            ),
          ),
          payload: def.route,
        );
        shown++;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      } catch (e) {
        debugPrint('[LocalNotif] debug ${def.id} failed: $e');
      }
    }
    debugPrint('[LocalNotif] debug fired $shown ${category.name}');
    return shown;
  }

  /// Debug only: a sample rate-alert notification.
  Future<bool> debugFireRateAlert() async {
    if (kReleaseMode || kIsWeb) return false;
    await AlertNotifications.initialize();
    final bool granted = await NotificationPermission.request(source: 'debug');
    if (!granted) return false;
    try {
      await AlertNotifications.plugin.show(
        94100,
        'USD → EUR target hit',
        '1 USD rose to 0.92 EUR (target 0.90)',
        NotificationDetails(
          android: AndroidNotificationDetails(
            AlertNotifications.channelId,
            AlertNotifications.channelName,
            channelDescription: AlertNotifications.channelDescription,
            importance: Importance.max,
            priority: Priority.high,
            icon: AlertNotifications.androidIcon,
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
        payload: Routes.alerts,
      );
      return true;
    } catch (e) {
      debugPrint('[LocalNotif] debug rate alert failed: $e');
      return false;
    }
  }

  /// Debug only: a sample FCM / news-channel notification.
  Future<bool> debugFirePushSample() async {
    if (kReleaseMode || kIsWeb) return false;
    await AlertNotifications.initialize();
    final bool granted = await NotificationPermission.request(source: 'debug');
    if (!granted) return false;
    try {
      await AlertNotifications.showPush(
        id: 94101,
        title: 'CurrencyPro update',
        body: 'Debug test of the News and updates channel.',
        route: Routes.home,
      );
      return true;
    } catch (e) {
      debugPrint('[LocalNotif] debug push sample failed: $e');
      return false;
    }
  }

  Future<void> cancelAllScheduled({bool track = false}) async {
    try {
      await AlertNotifications.initialize();
      final PrefsService? prefs = _prefs;
      final String raw = prefs?.getString(_kScheduled) ?? '';
      if (raw.isNotEmpty) {
        try {
          final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
          for (final dynamic row in list) {
            if (row is Map && row['pluginId'] is num) {
              await AlertNotifications.plugin
                  .cancel((row['pluginId'] as num).toInt());
            }
          }
        } catch (_) {}
      }
      for (int id = LocalNotificationCatalog.pluginIdMin;
          id <= LocalNotificationCatalog.pluginIdMax;
          id++) {
        await AlertNotifications.plugin.cancel(id);
      }
    } catch (e) {
      debugPrint('[LocalNotif] cancel failed: $e');
    }
    await _prefs?.remove(_kScheduled);
    if (track) {
      AppAnalytics.notificationEvent(
        AppAnalytics.notificationCancelled,
        id: 'local_batch',
        type: 'local',
        category: 'reminder',
        userAction: 'disabled',
      );
    }
  }

  Future<void> _reschedule(PrefsService prefs, DateTime now) async {
    await AlertNotifications.initialize();
    await _ensureTimeZone();
    await cancelAllScheduled();
    final AndroidScheduleMode androidMode = await _androidScheduleMode();

    final LocalNotificationSnapshot snap = LocalNotificationSnapshot(
      now: now,
      firstLaunch: _readTime(prefs, _kFirstLaunch) ?? now,
      lastOpen: _readTime(prefs, _kLastOpen) ?? now,
      usage: _loadUsage(prefs),
      lastDelivered: _loadDelivered(prefs),
      hasRateAlerts: _hasRateAlerts,
      enabled: true,
      isPremium: prefs.getBool(PrefsService.kPremium) ?? false,
      tipsEnabled: prefs.getBool(PrefsService.kNotifTipsEnabled) ?? true,
      offersEnabled: prefs.getBool(PrefsService.kNotifOffersEnabled) ?? true,
      permissionFailed: prefs.getBool(_kPermissionFailed) ?? false,
      paywallDismissed: prefs.getBool(_kPaywallDismissed) ?? false,
      conversionsThisWeek: _conversionsThisWeek(prefs, now),
      ignoreCounts: _loadIgnoreCounts(prefs),
    );
    final List<PlannedLocalNotification> plan =
        const LocalNotificationPlanner().plan(snap);
    final List<Map<String, Object>> stored = <Map<String, Object>>[];
    for (final PlannedLocalNotification item in plan) {
      try {
        await AlertNotifications.plugin.zonedSchedule(
          item.pluginId,
          item.title,
          item.body,
          tz.TZDateTime.from(item.fireAt, tz.local),
          NotificationDetails(
            android: AndroidNotificationDetails(
              _channelId(item.def),
              _channelName(item.def),
              channelDescription: _channelDescription(item.def),
              importance: item.def.promotional
                  ? Importance.defaultImportance
                  : Importance.high,
              priority: item.def.promotional ? Priority.defaultPriority : Priority.high,
              icon: AlertNotifications.androidIcon,
              category: AndroidNotificationCategory.reminder,
            ),
            iOS: const DarwinNotificationDetails(
              presentAlert: true,
              presentSound: true,
              presentBadge: true,
              interruptionLevel: InterruptionLevel.active,
            ),
          ),
          androidScheduleMode: androidMode,
          payload: item.route,
        );
        stored.add(<String, Object>{
          'id': item.id,
          'pluginId': item.pluginId,
          'at': item.fireAt.toIso8601String(),
        });
        AppAnalytics.notificationEvent(
          AppAnalytics.notificationScheduled,
          id: item.id,
          type: 'local',
          category: item.def.category.name,
          title: item.title,
          targetScreen: item.route,
          deliveryStatus: 'scheduled',
          userAction: item.fireAt.toIso8601String(),
          extra: <String, Object>{
            'fire_at': item.fireAt.toIso8601String(),
          },
          onceWithin: const Duration(hours: 12),
        );
      } catch (e) {
        debugPrint('[LocalNotif] schedule ${item.id} failed: $e');
        AppAnalytics.notificationEvent(
          AppAnalytics.notificationDeliveryFailed,
          id: item.id,
          type: 'local',
          category: 'reminder',
          deliveryStatus: 'schedule_error',
        );
      }
    }
    await prefs.setString(_kScheduled, jsonEncode(stored));
    debugPrint('[LocalNotif] scheduled ${stored.length} reminders');
  }

  void _markPassedAsDelivered(PrefsService prefs, DateTime now) {
    final String raw = prefs.getString(_kScheduled) ?? '';
    if (raw.isEmpty) return;
    final Map<String, DateTime> delivered = _loadDelivered(prefs);
    final Map<String, int> ignores = _loadIgnoreCounts(prefs);
    final Set<String> opened = prefs.getStringList(_kOpenedPluginIds).toSet();
    try {
      final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
      for (final dynamic row in list) {
        if (row is! Map) continue;
        final String? id = row['id'] as String?;
        final DateTime? at = DateTime.tryParse(row['at'] as String? ?? '');
        if (id == null || at == null) continue;
        // Still in the future today: cancelled because the user opened the app.
        if (!at.isBefore(now)) continue;
        delivered[id] = at;
        final String pluginId = '${row['pluginId'] ?? ''}';
        if (pluginId.isNotEmpty && opened.contains(pluginId)) {
          ignores[id] = 0;
        } else {
          ignores[id] = (ignores[id] ?? 0) + 1;
        }
      }
    } catch (_) {}
    unawaited(_saveDelivered(prefs, delivered));
    unawaited(_saveIgnoreCounts(prefs, ignores));
  }

  void _ensureFirstLaunch(DateTime now) {
    final PrefsService? prefs = _prefs;
    if (prefs == null) return;
    if ((prefs.getString(_kFirstLaunch) ?? '').isEmpty) {
      unawaited(prefs.setString(_kFirstLaunch, now.toIso8601String()));
    }
    if ((prefs.getString(_kLastOpen) ?? '').isEmpty) {
      unawaited(prefs.setString(_kLastOpen, now.toIso8601String()));
    }
  }

  DateTime? _readTime(PrefsService prefs, String key) =>
      DateTime.tryParse(prefs.getString(key) ?? '');

  Map<String, DateTime> _loadDelivered(PrefsService prefs) {
    final Map<String, DateTime> out = <String, DateTime>{};
    final String raw = prefs.getString(_kLastDelivered) ?? '';
    if (raw.isEmpty) return out;
    try {
      final Map<String, dynamic> map =
          jsonDecode(raw) as Map<String, dynamic>;
      for (final MapEntry<String, dynamic> e in map.entries) {
        final DateTime? at = DateTime.tryParse('${e.value}');
        if (at != null) out[e.key] = at;
      }
    } catch (_) {}
    return out;
  }

  Future<void> _saveDelivered(
    PrefsService prefs,
    Map<String, DateTime> delivered,
  ) {
    final Map<String, String> raw = <String, String>{
      for (final MapEntry<String, DateTime> e in delivered.entries)
        e.key: e.value.toIso8601String(),
    };
    return prefs.setString(_kLastDelivered, jsonEncode(raw));
  }

  Map<String, FeatureUsage> _loadUsage(PrefsService prefs) {
    final Map<String, FeatureUsage> out = <String, FeatureUsage>{};
    final String raw = prefs.getString(_kUsage) ?? '';
    if (raw.isEmpty) return out;
    try {
      final Map<String, dynamic> map =
          jsonDecode(raw) as Map<String, dynamic>;
      for (final MapEntry<String, dynamic> e in map.entries) {
        if (e.value is! Map) continue;
        final Map<String, dynamic> row =
            Map<String, dynamic>.from(e.value as Map);
        out[e.key] = FeatureUsage(
          count: (row['c'] as num?)?.toInt() ?? 0,
          lastAt: DateTime.tryParse(row['t'] as String? ?? ''),
        );
      }
    } catch (_) {}
    return out;
  }

  Future<void> _saveUsage(
    PrefsService prefs,
    Map<String, FeatureUsage> usage,
  ) {
    final Map<String, Object> raw = <String, Object>{
      for (final MapEntry<String, FeatureUsage> e in usage.entries)
        e.key: <String, Object>{
          'c': e.value.count,
          if (e.value.lastAt != null) 't': e.value.lastAt!.toIso8601String(),
        },
    };
    return prefs.setString(_kUsage, jsonEncode(raw));
  }

  static String? _featureKey(String analyticsName) {
    switch (analyticsName) {
      case 'converter':
      case 'multi_currency':
        return analyticsName;
      case 'metals':
        return 'metals';
      case 'trend_chart':
        return 'trend_chart';
      case 'simulation':
        return 'simulation';
      case 'rate_alerts':
        return 'rate_alerts';
      case 'travel_budget':
        return 'travel_budget';
      case 'calculators':
      case 'scientific':
      case 'age':
      case 'date_diff':
      case 'discount':
      case 'bmi':
      case 'loan':
      case 'percentage':
      case 'converters':
        return analyticsName == 'converters' ? 'converters' : 'calculators';
      case 'tip_calculator':
        return 'tip_calculator';
      default:
        return null;
    }
  }

  int _conversionsThisWeek(PrefsService prefs, DateTime now) {
    final String week = _isoWeekKey(now);
    if ((prefs.getString(_kConversionWeek) ?? '') != week) return 0;
    return prefs.getInt(_kConversionCount) ?? 0;
  }

  Map<String, int> _loadIgnoreCounts(PrefsService prefs) {
    final Map<String, int> out = <String, int>{};
    final String raw = prefs.getString(_kIgnoreCounts) ?? '';
    if (raw.isEmpty) return out;
    try {
      final Map<String, dynamic> map =
          jsonDecode(raw) as Map<String, dynamic>;
      for (final MapEntry<String, dynamic> e in map.entries) {
        out[e.key] = (e.value as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
    return out;
  }

  Future<void> _saveIgnoreCounts(
    PrefsService prefs,
    Map<String, int> counts,
  ) {
    return prefs.setString(_kIgnoreCounts, jsonEncode(counts));
  }

  static String _channelId(LocalNotifDef def) {
    switch (def.category) {
      case LocalNotifCategory.offers:
        return AlertNotifications.offerChannelId;
      case LocalNotifCategory.permission:
      case LocalNotifCategory.tips:
        return AlertNotifications.reminderChannelId;
    }
  }

  static String _channelName(LocalNotifDef def) {
    switch (def.category) {
      case LocalNotifCategory.offers:
        return AlertNotifications.offerChannelName;
      case LocalNotifCategory.permission:
      case LocalNotifCategory.tips:
        return AlertNotifications.reminderChannelName;
    }
  }

  static String _channelDescription(LocalNotifDef def) {
    switch (def.category) {
      case LocalNotifCategory.offers:
        return AlertNotifications.offerChannelDescription;
      case LocalNotifCategory.permission:
      case LocalNotifCategory.tips:
        return AlertNotifications.reminderChannelDescription;
    }
  }

  Future<AndroidScheduleMode> _androidScheduleMode() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
    try {
      final bool? exact = await AlertNotifications.plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.canScheduleExactNotifications();
      if (exact == true) {
        return AndroidScheduleMode.exactAllowWhileIdle;
      }
    } catch (_) {}
    return AndroidScheduleMode.inexactAllowWhileIdle;
  }

  Future<void> _ensureTimeZone() async {
    final int minutes = DateTime.now().timeZoneOffset.inMinutes;
    if (_tzReady && minutes == _tzMinutes) return;
    tzdata.initializeTimeZones();
    tz.setLocalLocation(_locationFromDevice());
    _tzMinutes = minutes;
    _tzReady = true;
  }

  /// IANA zone matching the device offset so 09:00 is 09:00 local, not UTC.
  static tz.Location _locationFromDevice() {
    final Duration offset = DateTime.now().timeZoneOffset;
    final int minutes = offset.inMinutes;
    const Map<int, String> named = <int, String>{
      330: 'Asia/Kolkata',
      345: 'Asia/Kathmandu',
      390: 'Asia/Yangon',
      525: 'Australia/Eucla',
      570: 'Australia/Adelaide',
      630: 'Australia/Lord_Howe',
      765: 'Pacific/Chatham',
      -210: 'America/St_Johns',
      -90: 'America/St_Johns',
    };
    final String? known = named[minutes];
    if (known != null) {
      try {
        return tz.getLocation(known);
      } catch (_) {}
    }
    final int hours = minutes ~/ 60;
    if (hours == 0 && minutes % 60 == 0) return tz.UTC;
    final String id =
        hours >= 0 ? 'Etc/GMT-$hours' : 'Etc/GMT+${-hours}';
    try {
      return tz.getLocation(id);
    } catch (_) {
      return tz.UTC;
    }
  }
}

