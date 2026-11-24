import '../../routes.dart';

/// How often a hardcoded local reminder may fire.
enum LocalNotifKind {
  /// Eligible every day at [LocalNotifDef.hour].
  daily,

  /// Eligible on [LocalNotifDef.weekdays] only.
  weekly,

  /// Fires once after [LocalNotifDef.afterDays] of not opening the app.
  inactivity,

  /// Fires once [LocalNotifDef.afterDays] after first launch, if the
  /// linked feature is not already used regularly.
  discovery,

  /// Single "welcome back" after a long gap. Replaces other engagement.
  welcomeBack,
}

/// Settings / Android channel grouping. Users can mute one type.
enum LocalNotifCategory {
  tips,
  offers,
  permission,
}

/// One hardcoded local reminder. Copy, clock time, and rules live here —
/// nothing is fetched from Firebase.
class LocalNotifDef {
  const LocalNotifDef({
    required this.id,
    required this.pluginId,
    required this.title,
    required this.body,
    required this.hour,
    required this.minute,
    required this.kind,
    required this.route,
    this.weekdays = const <int>{},
    this.afterDays = 0,
    this.featureKeys = const <String>{},
    this.skipIfAlertsSet = false,
    this.minRepeat = Duration.zero,
    this.category = LocalNotifCategory.tips,
    this.promotional = false,
    this.minWeekConversions = 0,
    this.requiresPermissionFail = false,
    this.requiresPaywallDismiss = false,
  });

  final String id;

  /// Stable Android/iOS notification id in the 92000 range so we never
  /// cancel a rate-alert notification by mistake.
  final int pluginId;
  final String title;
  final String body;
  final int hour;
  final int minute;
  final LocalNotifKind kind;
  final String route;

  /// DateTime.weekday values (Mon=1 … Sun=7). Used by [LocalNotifKind.weekly].
  final Set<int> weekdays;

  /// Days after first launch (discovery) or last open (inactivity / welcome).
  final int afterDays;

  /// Analytics screen names. Discovery is skipped when any of these is used
  /// regularly; feature-specific reminders are skipped while they are active.
  final Set<String> featureKeys;

  /// Exchange-rate alert reminder is pointless if the user already set one.
  final bool skipIfAlertsSet;

  /// Do not schedule again until this much time has passed since last fire.
  final Duration minRepeat;

  final LocalNotifCategory category;

  /// Never shown to Premium users.
  final bool promotional;

  /// Weekly summary only fires after this many conversions in the ISO week.
  final int minWeekConversions;

  /// Nearby/notification permission reminder after a failed rate-alert grant.
  final bool requiresPermissionFail;

  /// One paywall nudge after the user left Premium without buying.
  final bool requiresPaywallDismiss;
}

/// Hardcoded local-notification catalogue. Firebase push is separate.
class LocalNotificationCatalog {
  const LocalNotificationCatalog._();

  static const int pluginIdMin = 92001;
  static const int pluginIdMax = 92099;

  static const int maxPerDay = 1;
  static const int maxPerWeek = 4;
  static const Duration minGap = Duration(hours: 8);
  static const int planHorizonDays = 14;
  static const int regularUseCount = 3;
  static const Duration activeWindow = Duration(days: 2);
  static const int quietStartHour = 22;
  static const int quietEndHour = 7;
  static const int ignoreMuteAfter = 3;

  static const LocalNotifDef dailyCurrency = LocalNotifDef(
    id: 'daily_currency',
    pluginId: 92001,
    title: 'Daily currency update',
    body: 'Check the latest currency exchange rates and stay updated.',
    hour: 9,
    minute: 0,
    kind: LocalNotifKind.daily,
    route: Routes.home,
    minRepeat: Duration(hours: 20),
  );

  static const LocalNotifDef marketReminder = LocalNotifDef(
    id: 'market_reminder',
    pluginId: 92002,
    title: 'Market reminder',
    body: 'Stay informed about currency market movements and exchange rates.',
    hour: 16,
    minute: 0,
    kind: LocalNotifKind.weekly,
    route: Routes.charts,
    weekdays: <int>{DateTime.monday, DateTime.wednesday, DateTime.friday},
    minRepeat: Duration(hours: 40),
  );

  static const LocalNotifDef currencyReminder = LocalNotifDef(
    id: 'currency_reminder',
    pluginId: 92003,
    title: 'Currency reminder',
    body: 'Need to convert currencies? Check the latest exchange rates today.',
    hour: 11,
    minute: 0,
    kind: LocalNotifKind.weekly,
    route: Routes.home,
    weekdays: <int>{DateTime.tuesday, DateTime.thursday},
    minRepeat: Duration(hours: 40),
  );

  static const LocalNotifDef goldSilver = LocalNotifDef(
    id: 'gold_silver',
    pluginId: 92004,
    title: 'Gold & silver reminder',
    body: 'Check the latest gold and silver rates today.',
    hour: 10,
    minute: 0,
    kind: LocalNotifKind.weekly,
    route: Routes.assets,
    weekdays: <int>{DateTime.monday},
    featureKeys: <String>{'metals'},
    minRepeat: Duration(days: 6),
  );

  static const LocalNotifDef bitcoin = LocalNotifDef(
    id: 'bitcoin',
    pluginId: 92005,
    title: 'Bitcoin reminder',
    body: 'Stay updated with the latest Bitcoin and cryptocurrency rates.',
    hour: 12,
    minute: 0,
    kind: LocalNotifKind.weekly,
    route: Routes.assets,
    weekdays: <int>{DateTime.wednesday},
    featureKeys: <String>{'metals'},
    minRepeat: Duration(days: 6),
  );

  static const LocalNotifDef marketTrends = LocalNotifDef(
    id: 'market_trends',
    pluginId: 92006,
    title: 'Market trends',
    body: 'Explore currency trends and see how exchange rates have changed.',
    hour: 17,
    minute: 0,
    kind: LocalNotifKind.inactivity,
    route: Routes.charts,
    afterDays: 3,
    featureKeys: <String>{'trend_chart', 'simulation'},
    minRepeat: Duration(days: 7),
  );

  static const LocalNotifDef alertReminder = LocalNotifDef(
    id: 'alert_reminder',
    pluginId: 92007,
    title: 'Exchange rate alert reminder',
    body: 'Set your currency alerts and never miss an important rate change.',
    hour: 13,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.alerts,
    afterDays: 5,
    featureKeys: <String>{'rate_alerts'},
    skipIfAlertsSet: true,
  );

  static const LocalNotifDef currencyCalculator = LocalNotifDef(
    id: 'currency_calculator',
    pluginId: 92008,
    title: 'Currency calculator',
    body: 'Calculate and compare multiple currencies with ease.',
    hour: 12,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.multi,
    afterDays: 3,
    featureKeys: <String>{'multi_currency'},
  );

  static const LocalNotifDef simulation = LocalNotifDef(
    id: 'simulation',
    pluginId: 92009,
    title: 'Currency simulation',
    body:
        'Explore currency movements and see how exchange rates affect your conversions.',
    hour: 15,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.simulation,
    afterDays: 5,
    featureKeys: <String>{'simulation'},
  );

  static const LocalNotifDef travelBudget = LocalNotifDef(
    id: 'travel_budget',
    pluginId: 92010,
    title: 'Travel budget',
    body:
        'Planning a trip? Calculate your travel budget and manage your expenses.',
    hour: 11,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.travel,
    afterDays: 7,
    featureKeys: <String>{'travel_budget'},
  );

  static const LocalNotifDef calculatorHub = LocalNotifDef(
    id: 'calculator_hub',
    pluginId: 92011,
    title: 'Calculator hub',
    body:
        'Explore scientific, age, unit conversion, and other useful calculators.',
    hour: 16,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.calculators,
    afterDays: 5,
    featureKeys: <String>{
      'calculators',
      'scientific',
      'age',
      'converters',
    },
  );

  static const LocalNotifDef tipCalculator = LocalNotifDef(
    id: 'tip_calculator',
    pluginId: 92012,
    title: 'Tip calculator',
    body: 'Calculate tips and split bills easily with the Tip Calculator.',
    hour: 13,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.tip,
    afterDays: 7,
    featureKeys: <String>{'tip_calculator'},
  );

  static const LocalNotifDef welcomeBack = LocalNotifDef(
    id: 'welcome_back',
    pluginId: 92013,
    title: 'Welcome back',
    body: 'Catch up on the latest currency exchange rates.',
    hour: 9,
    minute: 0,
    kind: LocalNotifKind.welcomeBack,
    route: Routes.home,
    afterDays: 7,
  );

  static const LocalNotifDef weeklySummary = LocalNotifDef(
    id: 'weekly_summary',
    pluginId: 92014,
    title: 'Your week in CurrencyPro',
    body: 'You converted currencies this week. Open the app to check rates.',
    hour: 18,
    minute: 0,
    kind: LocalNotifKind.weekly,
    route: Routes.home,
    weekdays: <int>{DateTime.sunday},
    minRepeat: Duration(days: 6),
    minWeekConversions: 3,
  );

  static const LocalNotifDef permissionReminder = LocalNotifDef(
    id: 'permission_reminder',
    pluginId: 92015,
    title: 'Turn on notifications',
    body:
        'Notification permission is off, so rate alerts cannot be delivered. Tap to fix.',
    hour: 12,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.settings,
    afterDays: 0,
    category: LocalNotifCategory.permission,
    requiresPermissionFail: true,
  );

  static const LocalNotifDef paywallOffer = LocalNotifDef(
    id: 'paywall_offer',
    pluginId: 92016,
    title: 'Go ad-free with Premium',
    body: 'Remove ads and unlock the full CurrencyPro toolkit.',
    hour: 19,
    minute: 0,
    kind: LocalNotifKind.discovery,
    route: Routes.premium,
    afterDays: 0,
    category: LocalNotifCategory.offers,
    promotional: true,
    requiresPaywallDismiss: true,
  );

  static const List<LocalNotifDef> all = <LocalNotifDef>[
    welcomeBack,
    marketTrends,
    permissionReminder,
    weeklySummary,
    paywallOffer,
    dailyCurrency,
    currencyReminder,
    marketReminder,
    goldSilver,
    bitcoin,
    alertReminder,
    currencyCalculator,
    simulation,
    calculatorHub,
    travelBudget,
    tipCalculator,
  ];

  static LocalNotifDef? byId(String id) {
    for (final LocalNotifDef def in all) {
      if (def.id == id) return def;
    }
    return null;
  }

  static List<LocalNotifDef> byCategory(LocalNotifCategory category) =>
      all.where((LocalNotifDef def) => def.category == category).toList();
}
