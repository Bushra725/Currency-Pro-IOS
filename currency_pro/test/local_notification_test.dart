import 'package:currency_pro/core/notifications/local_notification_catalog.dart';
import 'package:currency_pro/core/notifications/local_notification_planner.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const LocalNotificationPlanner planner = LocalNotificationPlanner();

  LocalNotificationSnapshot snap({
    DateTime? now,
    DateTime? firstLaunch,
    DateTime? lastOpen,
    Map<String, FeatureUsage> usage = const <String, FeatureUsage>{},
    Map<String, DateTime> lastDelivered = const <String, DateTime>{},
    bool hasRateAlerts = false,
    bool enabled = true,
    bool isPremium = false,
    bool tipsEnabled = true,
    bool offersEnabled = true,
    bool permissionFailed = false,
    bool paywallDismissed = false,
    int conversionsThisWeek = 0,
    Map<String, int> ignoreCounts = const <String, int>{},
  }) {
    final DateTime n = now ?? DateTime(2026, 11, 23, 8, 0); // Monday
    return LocalNotificationSnapshot(
      now: n,
      firstLaunch: firstLaunch ?? n,
      lastOpen: lastOpen ?? n,
      usage: usage,
      lastDelivered: lastDelivered,
      hasRateAlerts: hasRateAlerts,
      enabled: enabled,
      isPremium: isPremium,
      tipsEnabled: tipsEnabled,
      offersEnabled: offersEnabled,
      permissionFailed: permissionFailed,
      paywallDismissed: paywallDismissed,
      conversionsThisWeek: conversionsThisWeek,
      ignoreCounts: ignoreCounts,
    );
  }

  test('hardcoded copy, times and routes match the product list', () {
    expect(LocalNotificationCatalog.dailyCurrency.body,
        'Check the latest currency exchange rates and stay updated.');
    expect(LocalNotificationCatalog.dailyCurrency.hour, 9);
    expect(LocalNotificationCatalog.dailyCurrency.route, Routes.home);

    expect(LocalNotificationCatalog.marketReminder.hour, 16);
    expect(LocalNotificationCatalog.marketReminder.weekdays,
        <int>{DateTime.monday, DateTime.wednesday, DateTime.friday});

    expect(LocalNotificationCatalog.currencyReminder.hour, 11);
    expect(LocalNotificationCatalog.currencyReminder.weekdays,
        <int>{DateTime.tuesday, DateTime.thursday});

    expect(LocalNotificationCatalog.goldSilver.hour, 10);
    expect(LocalNotificationCatalog.bitcoin.hour, 12);
    expect(LocalNotificationCatalog.marketTrends.afterDays, 3);
    expect(LocalNotificationCatalog.alertReminder.afterDays, 5);
    expect(LocalNotificationCatalog.currencyCalculator.afterDays, 3);
    expect(LocalNotificationCatalog.simulation.afterDays, 5);
    expect(LocalNotificationCatalog.travelBudget.afterDays, 7);
    expect(LocalNotificationCatalog.calculatorHub.afterDays, 5);
    expect(LocalNotificationCatalog.tipCalculator.afterDays, 7);
    expect(LocalNotificationCatalog.welcomeBack.afterDays, 7);
  });

  test('disabled preference schedules nothing', () {
    expect(planner.plan(snap(enabled: false)), isEmpty);
  });

  test('opening the app skips today — first fire is tomorrow or later', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(now: now));
    expect(plan, isNotEmpty);
    for (final PlannedLocalNotification item in plan) {
      expect(item.fireAt.isAfter(now), isTrue);
      expect(item.fireAt.day, isNot(now.day));
    }
  });

  test('at most one local notification per calendar day', () {
    final List<PlannedLocalNotification> plan = planner.plan(snap());
    final Set<String> days = <String>{};
    for (final PlannedLocalNotification item in plan) {
      final String key =
          '${item.fireAt.year}-${item.fireAt.month}-${item.fireAt.day}';
      expect(days.add(key), isTrue, reason: 'two fires on $key');
    }
  });

  test('at most four local notifications in any rolling 7-day window', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 30)),
    ));
    for (final PlannedLocalNotification item in plan) {
      final DateTime start =
          DateTime(item.fireAt.year, item.fireAt.month, item.fireAt.day)
              .subtract(const Duration(days: 6));
      final int inWeek = plan
          .where((PlannedLocalNotification p) =>
              !p.fireAt.isBefore(start) &&
              !p.fireAt.isAfter(DateTime(
                item.fireAt.year,
                item.fireAt.month,
                item.fireAt.day,
                23,
                59,
              )))
          .length;
      expect(inWeek, lessThanOrEqualTo(4));
    }
  });

  test('keeps an 8-hour gap between consecutive notifications', () {
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      firstLaunch: DateTime(2026, 11, 1),
    ));
    for (int i = 1; i < plan.length; i++) {
      expect(
        plan[i].fireAt.difference(plan[i - 1].fireAt),
        greaterThanOrEqualTo(const Duration(hours: 8)),
      );
    }
  });

  test('after 7 days inactive only welcome-back is scheduled', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      lastOpen: now.subtract(const Duration(days: 7)),
      firstLaunch: now.subtract(const Duration(days: 40)),
    ));
    expect(plan, isNotEmpty);
    expect(plan.first.id, 'welcome_back');
    expect(plan.length, 1);
  });

  test('market trends fires once after 3 days inactive, not at day 7', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> three = planner.plan(snap(
      now: now,
      lastOpen: now.subtract(const Duration(days: 3)),
      firstLaunch: now.subtract(const Duration(days: 40)),
    ));
    expect(
      three.where((PlannedLocalNotification p) => p.id == 'market_trends').length,
      1,
    );
    expect(three.first.id, 'market_trends');
    expect(three.last.id, 'welcome_back');
  });

  test('skips feature discovery the user already uses regularly', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 20)),
      usage: <String, FeatureUsage>{
        'travel_budget': FeatureUsage(
          count: 5,
          lastAt: now.subtract(const Duration(days: 1)),
        ),
        'simulation': const FeatureUsage(count: 4),
        'tip_calculator': const FeatureUsage(count: 3),
        'calculators': const FeatureUsage(count: 6),
        'multi_currency': const FeatureUsage(count: 8),
        'rate_alerts': const FeatureUsage(count: 3),
      },
    ));
    final Set<String> ids =
        plan.map((PlannedLocalNotification p) => p.id).toSet();
    expect(ids, isNot(contains('travel_budget')));
    expect(ids, isNot(contains('simulation')));
    expect(ids, isNot(contains('tip_calculator')));
    expect(ids, isNot(contains('calculator_hub')));
    expect(ids, isNot(contains('currency_calculator')));
    expect(ids, isNot(contains('alert_reminder')));
  });

  test('skips gold reminder when metals are used regularly', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0); // Monday
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 20)),
      usage: <String, FeatureUsage>{
        'metals': const FeatureUsage(count: 5),
      },
    ));
    final Set<String> ids =
        plan.map((PlannedLocalNotification p) => p.id).toSet();
    expect(ids, isNot(contains('gold_silver')));
    expect(ids, isNot(contains('bitcoin')));
  });

  test('alert reminder is skipped when the user already set an alert', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 20)),
      hasRateAlerts: true,
    ));
    expect(
      plan.map((PlannedLocalNotification p) => p.id),
      isNot(contains('alert_reminder')),
    );
  });

  test('does not resend a discovery notification after it already fired', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 20)),
      lastDelivered: <String, DateTime>{
        'travel_budget': now.subtract(const Duration(days: 2)),
        'currency_calculator': now.subtract(const Duration(days: 1)),
      },
    ));
    final Set<String> ids =
        plan.map((PlannedLocalNotification p) => p.id).toSet();
    expect(ids, isNot(contains('travel_budget')));
    expect(ids, isNot(contains('currency_calculator')));
  });

  test('plugin ids stay in the dedicated local-reminder range', () {
    for (final LocalNotifDef def in LocalNotificationCatalog.all) {
      expect(def.pluginId, greaterThanOrEqualTo(92001));
      expect(def.pluginId, lessThanOrEqualTo(92099));
    }
  });

  test('weekly summary uses conversion count and skips quiet hours', () {
    final DateTime saturday = DateTime(2026, 11, 21, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: saturday,
      firstLaunch: saturday.subtract(const Duration(days: 20)),
      conversionsThisWeek: 24,
    ));
    final PlannedLocalNotification summary = plan.firstWhere(
      (PlannedLocalNotification p) => p.id == 'weekly_summary',
    );
    expect(summary.fireAt.weekday, DateTime.sunday);
    expect(summary.fireAt.hour, 18);
    expect(summary.body, 'You converted 24 times this week.');
  });

  test('paywall offer fires once after dismiss and never for premium', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> free = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 10)),
      paywallDismissed: true,
    ));
    expect(
      free.map((PlannedLocalNotification p) => p.id),
      contains('paywall_offer'),
    );
    final List<PlannedLocalNotification> pro = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 10)),
      paywallDismissed: true,
      isPremium: true,
    ));
    expect(
      pro.map((PlannedLocalNotification p) => p.id),
      isNot(contains('paywall_offer')),
    );
  });

  test('stops a type after it is ignored three times', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    final List<PlannedLocalNotification> plan = planner.plan(snap(
      now: now,
      firstLaunch: now.subtract(const Duration(days: 20)),
      ignoreCounts: <String, int>{'daily_currency': 3},
    ));
    expect(
      plan.map((PlannedLocalNotification p) => p.id),
      isNot(contains('daily_currency')),
    );
  });

  test('permission reminder only after a failed rate-alert grant', () {
    final DateTime now = DateTime(2026, 11, 23, 8, 0);
    expect(
      planner
          .plan(snap(now: now, firstLaunch: now.subtract(const Duration(days: 2))))
          .map((PlannedLocalNotification p) => p.id),
      isNot(contains('permission_reminder')),
    );
    expect(
      planner
          .plan(snap(
            now: now,
            firstLaunch: now.subtract(const Duration(days: 2)),
            permissionFailed: true,
          ))
          .map((PlannedLocalNotification p) => p.id),
      contains('permission_reminder'),
    );
  });

  test('every local category has catalog entries for debug fire-now', () {
    expect(
      LocalNotificationCatalog.byCategory(LocalNotifCategory.tips),
      isNotEmpty,
    );
    expect(
      LocalNotificationCatalog.byCategory(LocalNotifCategory.offers),
      isNotEmpty,
    );
    expect(
      LocalNotificationCatalog.byCategory(LocalNotifCategory.permission),
      isNotEmpty,
    );
    expect(
      LocalNotificationCatalog.byCategory(LocalNotifCategory.offers).single.id,
      'paywall_offer',
    );
    expect(
      LocalNotificationCatalog.byCategory(LocalNotifCategory.permission)
          .single
          .id,
      'permission_reminder',
    );
    final Set<int> pluginIds = LocalNotificationCatalog.all
        .map((LocalNotifDef d) => d.pluginId)
        .toSet();
    expect(pluginIds.length, LocalNotificationCatalog.all.length);
  });
}
