import 'local_notification_catalog.dart';

/// Visit counts used to skip discovery / feature reminders.
class FeatureUsage {
  const FeatureUsage({this.count = 0, this.lastAt});

  final int count;
  final DateTime? lastAt;

  bool get usedRegularly =>
      count >= LocalNotificationCatalog.regularUseCount;

  bool isActiveAt(DateTime now) {
    final DateTime? last = lastAt;
    if (last == null) return false;
    return now.difference(last) <= LocalNotificationCatalog.activeWindow;
  }
}

/// One local notification the OS should fire (user's local timezone).
class PlannedLocalNotification {
  const PlannedLocalNotification({
    required this.def,
    required this.fireAt,
    this.bodyOverride,
  });

  final LocalNotifDef def;
  final DateTime fireAt;
  final String? bodyOverride;

  String get id => def.id;
  int get pluginId =>
      def.pluginId * 10000 + fireAt.month * 100 + fireAt.day;
  String get title => def.title;
  String get body => bodyOverride ?? def.body;
  String get route => def.route;
}

/// Inputs for [LocalNotificationPlanner]. All times are local.
class LocalNotificationSnapshot {
  const LocalNotificationSnapshot({
    required this.now,
    required this.firstLaunch,
    required this.lastOpen,
    this.usage = const <String, FeatureUsage>{},
    this.lastDelivered = const <String, DateTime>{},
    this.hasRateAlerts = false,
    this.enabled = true,
    this.isPremium = false,
    this.tipsEnabled = true,
    this.offersEnabled = true,
    this.permissionFailed = false,
    this.paywallDismissed = false,
    this.conversionsThisWeek = 0,
    this.ignoreCounts = const <String, int>{},
  });

  final DateTime now;
  final DateTime firstLaunch;
  final DateTime lastOpen;
  final Map<String, FeatureUsage> usage;
  final Map<String, DateTime> lastDelivered;
  final bool hasRateAlerts;
  final bool enabled;
  final bool isPremium;
  final bool tipsEnabled;
  final bool offersEnabled;
  final bool permissionFailed;
  final bool paywallDismissed;
  final int conversionsThisWeek;
  final Map<String, int> ignoreCounts;
}

/// Picks at most one hardcoded reminder per day, with weekly / gap caps.
///
/// Pure Dart so tests do not need a plugin or timezone database.
class LocalNotificationPlanner {
  const LocalNotificationPlanner();

  List<PlannedLocalNotification> plan(LocalNotificationSnapshot snap) {
    if (!snap.enabled) return const <PlannedLocalNotification>[];

    final List<PlannedLocalNotification> out = <PlannedLocalNotification>[];
    final List<DateTime> occupied = <DateTime>[
      ...snap.lastDelivered.values,
    ];
    final Set<String> plannedIds = <String>{};

    final DateTime today = _date(snap.now);
    for (int i = 1; i <= LocalNotificationCatalog.planHorizonDays; i++) {
      final DateTime day = today.add(Duration(days: i));
      final PlannedLocalNotification? pick =
          _pickForDay(snap, day, occupied, plannedIds);
      if (pick == null) continue;
      out.add(pick);
      occupied.add(pick.fireAt);
      plannedIds.add(pick.id);
      if (pick.def.kind == LocalNotifKind.welcomeBack) {
        // After a long gap, only the welcome-back ping is allowed.
        break;
      }
    }
    return out;
  }

  PlannedLocalNotification? _pickForDay(
    LocalNotificationSnapshot snap,
    DateTime day,
    List<DateTime> occupied,
    Set<String> plannedIds,
  ) {
    if (_countOnDate(occupied, day) >= LocalNotificationCatalog.maxPerDay) {
      return null;
    }
    if (_countInWeek(occupied, day) >= LocalNotificationCatalog.maxPerWeek) {
      return null;
    }

    final bool welcomeDue = _isEligible(
      snap,
      LocalNotificationCatalog.welcomeBack,
      day,
      plannedIds,
    );
    if (welcomeDue) {
      final DateTime at = _at(day, LocalNotificationCatalog.welcomeBack);
      if (_respectsGap(occupied, at)) {
        return PlannedLocalNotification(
          def: LocalNotificationCatalog.welcomeBack,
          fireAt: at,
        );
      }
      return null;
    }

    LocalNotifDef? best;
    DateTime? bestLast;
    for (final LocalNotifDef def in LocalNotificationCatalog.all) {
      if (def.kind == LocalNotifKind.welcomeBack) continue;
      if (!_isEligible(snap, def, day, plannedIds)) continue;
      final DateTime at = _at(day, def);
      if (!_respectsGap(occupied, at)) continue;
      final DateTime last = snap.lastDelivered[def.id] ??
          DateTime.fromMillisecondsSinceEpoch(0);
      if (best == null ||
          last.isBefore(bestLast!) ||
          (last == bestLast && _priority(def) < _priority(best))) {
        best = def;
        bestLast = last;
      }
    }
    if (best == null) return null;
    return PlannedLocalNotification(
      def: best,
      fireAt: _at(day, best),
      bodyOverride: _bodyFor(snap, best),
    );
  }

  bool _isEligible(
    LocalNotificationSnapshot snap,
    LocalNotifDef def,
    DateTime day,
    Set<String> plannedIds,
  ) {
    final DateTime fireAt = _at(day, def);
    final DateTime? last = snap.lastDelivered[def.id];
    if (last != null) {
      if (def.kind == LocalNotifKind.discovery) return false;
      if (def.minRepeat > Duration.zero &&
          fireAt.difference(last) < def.minRepeat) {
        return false;
      }
    }
    if ((snap.ignoreCounts[def.id] ?? 0) >=
        LocalNotificationCatalog.ignoreMuteAfter) {
      return false;
    }
    if (def.promotional && snap.isPremium) return false;
    if (def.category == LocalNotifCategory.tips && !snap.tipsEnabled) {
      return false;
    }
    if (def.category == LocalNotifCategory.offers && !snap.offersEnabled) {
      return false;
    }
    if (def.requiresPermissionFail && !snap.permissionFailed) return false;
    if (def.requiresPaywallDismiss && !snap.paywallDismissed) return false;
    if (def.minWeekConversions > 0 &&
        snap.conversionsThisWeek < def.minWeekConversions) {
      return false;
    }
    if (featureBlocked(snap, def, day)) return false;
    if (plannedIds.contains(def.id) &&
        (def.kind == LocalNotifKind.inactivity ||
            def.kind == LocalNotifKind.discovery ||
            def.kind == LocalNotifKind.welcomeBack)) {
      return false;
    }

    switch (def.kind) {
      case LocalNotifKind.daily:
        return true;
      case LocalNotifKind.weekly:
        return def.weekdays.contains(day.weekday);
      case LocalNotifKind.inactivity:
        return _daysBetween(_date(snap.lastOpen), day) >= def.afterDays &&
            _daysBetween(_date(snap.lastOpen), day) <
                LocalNotificationCatalog.welcomeBack.afterDays &&
            (last == null || !last.isAfter(snap.lastOpen));
      case LocalNotifKind.welcomeBack:
        return _daysBetween(_date(snap.lastOpen), day) >= def.afterDays &&
            (last == null || !last.isAfter(snap.lastOpen));
      case LocalNotifKind.discovery:
        if (def.skipIfAlertsSet && snap.hasRateAlerts) return false;
        if (_usedRegularly(snap, def.featureKeys)) return false;
        return _daysBetween(_date(snap.firstLaunch), day) >= def.afterDays;
    }
  }

  bool _usedRegularly(LocalNotificationSnapshot snap, Set<String> keys) {
    for (final String key in keys) {
      if (snap.usage[key]?.usedRegularly == true) return true;
    }
    return false;
  }

  bool _featureActive(
    LocalNotificationSnapshot snap,
    Set<String> keys,
    DateTime day,
  ) {
    for (final String key in keys) {
      if (snap.usage[key]?.isActiveAt(day) == true) return true;
    }
    return false;
  }

  // Feature-specific reminders (gold, bitcoin, discovery, trends) skip when
  // the user has been using that screen. Daily/weekly convert reminders stay
  // — opening the app already cancels *today*; future days still remind.
  bool featureBlocked(LocalNotificationSnapshot snap, LocalNotifDef def, DateTime day) {
    if (def.featureKeys.isEmpty) return false;
    if (def.kind == LocalNotifKind.daily) return false;
    if (def.kind == LocalNotifKind.weekly &&
        (def.id == LocalNotificationCatalog.marketReminder.id ||
            def.id == LocalNotificationCatalog.currencyReminder.id)) {
      return false;
    }
    if (def.kind == LocalNotifKind.discovery) {
      return _usedRegularly(snap, def.featureKeys);
    }
    return _featureActive(snap, def.featureKeys, day) ||
        (def.kind == LocalNotifKind.weekly &&
            _usedRegularly(snap, def.featureKeys));
  }

  int _priority(LocalNotifDef def) =>
      LocalNotificationCatalog.all.indexOf(def);

  DateTime _at(DateTime day, LocalNotifDef def) {
    int hour = def.hour;
    if (hour >= LocalNotificationCatalog.quietStartHour ||
        hour < LocalNotificationCatalog.quietEndHour) {
      hour = LocalNotificationCatalog.quietEndHour;
    }
    return DateTime(day.year, day.month, day.day, hour, def.minute);
  }

  String? _bodyFor(LocalNotificationSnapshot snap, LocalNotifDef def) {
    if (def.id != LocalNotificationCatalog.weeklySummary.id) return null;
    final int n = snap.conversionsThisWeek;
    return 'You converted $n time${n == 1 ? '' : 's'} this week.';
  }

  DateTime _date(DateTime t) => DateTime(t.year, t.month, t.day);

  int _daysBetween(DateTime from, DateTime to) {
    return _date(to).difference(_date(from)).inDays;
  }

  bool _respectsGap(List<DateTime> occupied, DateTime at) {
    for (final DateTime other in occupied) {
      final Duration delta = at.difference(other).abs();
      if (delta < LocalNotificationCatalog.minGap) return false;
    }
    return true;
  }

  int _countOnDate(List<DateTime> occupied, DateTime day) {
    return occupied.where((DateTime t) => _sameDay(t, day)).length;
  }

  int _countInWeek(List<DateTime> occupied, DateTime day) {
    final DateTime start = _date(day).subtract(const Duration(days: 6));
    final DateTime end = DateTime(day.year, day.month, day.day, 23, 59, 59);
    return occupied
        .where((DateTime t) => !t.isBefore(start) && !t.isAfter(end))
        .length;
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
