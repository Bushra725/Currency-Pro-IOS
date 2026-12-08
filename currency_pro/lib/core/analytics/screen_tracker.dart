import 'package:flutter/material.dart';

import '../../routes.dart';
import '../notifications/local_notification_service.dart';
import 'app_analytics.dart';

/// Tracks the visible screen, including dialogs, sheets, splash and the drawer.
class ScreenTracker extends RouteObserver<PageRoute<dynamic>> {
  ScreenTracker() {
    _active = this;
  }

  static ScreenTracker? _active;
  static ScreenTracker get observer => _active ??= ScreenTracker();

  static String get current => AppAnalytics.currentScreen;
  static set current(String value) => AppAnalytics.currentScreen = value;

  static bool launchOverlay = true;
  static String _underLaunch = 'converter';

  static void launchFinished() {
    if (!launchOverlay) return;
    launchOverlay = false;
    setManual(_underLaunch);
  }

  static String nameOf(Route<dynamic>? route) {
    final String fallback = _knownScreen();
    if (route == null) return fallback;
    final String? name = route.settings.name;
    if (name == null || name.isEmpty) {
      return fallback;
    }
    final String mapped = Routes.analyticsName(name);
    if (mapped == 'unknown' || mapped.isEmpty) return fallback;
    return mapped;
  }

  static String _knownScreen() {
    if (current.isNotEmpty && current != 'unknown' && current != 'none') {
      return current;
    }
    final String last = AnalyticsBreadcrumbTracker.lastScreen;
    if (last != 'none' && last != 'unknown' && last.isNotEmpty) {
      return last;
    }
    return 'converter';
  }

  static const Set<String> _overlayRouteNames = <String>{
    'currency_picker',
    'dropdown_menu',
    'date_picker',
    'trip_create',
    'popup',
  };

  static bool _isOverlayName(String? name) {
    if (name == null || name.isEmpty) return false;
    final String n = name.toLowerCase();
    if (_overlayRouteNames.contains(n)) return true;
    return n.contains('picker') ||
        n.contains('dropdown') ||
        n.contains('dialog') ||
        n.endsWith('_sheet') ||
        n.contains('menu');
  }

  static bool _isVisibleScreen(Route<dynamic> route) {
    // Dropdowns, menus, tabs, and pickers stay on the same screen.
    if (route is! PageRoute<dynamic>) return false;
    return !_isOverlayName(route.settings.name);
  }

  static void _log(String from, String to, String action) {
    final String dest = to == 'unknown' || to.isEmpty ? _knownScreen() : to;
    final String origin =
        from == 'unknown' || from.isEmpty ? _knownScreen() : from;
    if (dest == 'unknown' || dest.isEmpty) return;
    final bool coldStart = AnalyticsBreadcrumbTracker.lastScreen == 'none';
    final String destMapped = AppAnalytics.sheetScreenName(dest);
    final String last = AnalyticsBreadcrumbTracker.lastScreen;
    if (action != 'back' &&
        !coldStart &&
        destMapped == last &&
        last != 'none') {
      current = dest;
      return;
    }
    final String entry = action == 'back' ? 'back_button' : 'home_card';
    AppAnalytics.logScreenView(
      screenName: dest,
      previousScreen: coldStart ? 'none' : AppAnalytics.sheetScreenName(origin),
      entryMethod: entry,
    );
    if (!launchOverlay) {
      LocalNotificationService.instance.recordScreen(to);
    }
  }

  static void setManual(String name) {
    final String from = current;
    _log(from, name, 'open');
    current = name;
  }

  /// Modal pickers are PopupRoutes, so [RouteObserver] never sees them.
  /// Log the chooser as a real screen, then restore the parent when it closes.
  static Future<T?> trackChooser<T>(
    String name,
    Future<T?> Function() open,
  ) async {
    final String parent = AppAnalytics.currentScreen;
    AppAnalytics.logScreenView(
      screenName: name,
      previousScreen: AppAnalytics.sheetScreenName(parent),
    );
    try {
      return await open();
    } finally {
      AppAnalytics.logScreenView(
        screenName: parent,
        previousScreen: AppAnalytics.sheetScreenName(name),
        entryMethod: 'back_button',
      );
    }
  }

  static Future<DateTime?> pickDate(
    BuildContext context, {
    required DateTime initialDate,
    required DateTime firstDate,
    required DateTime lastDate,
    String name = 'date_picker',
  }) {
    return trackChooser(
      name,
      () => showDatePicker(
        context: context,
        routeSettings: RouteSettings(name: name),
        initialDate: initialDate,
        firstDate: firstDate,
        lastDate: lastDate,
      ),
    );
  }

  static Future<DateTimeRange?> pickDateRange(
    BuildContext context, {
    required DateTime firstDate,
    required DateTime lastDate,
    DateTimeRange? initialDateRange,
    String name = 'date_range_picker',
  }) {
    return trackChooser(
      name,
      () => showDateRangePicker(
        context: context,
        routeSettings: RouteSettings(name: name),
        firstDate: firstDate,
        lastDate: lastDate,
        initialDateRange: initialDateRange,
      ),
    );
  }

  static void onDrawerChanged(bool open) {
    if (open) {
      // Hamburger only. The drawer is not a screen, so closing it must not
      // replay screen_view of the previous page after a Case 1/2 navigation.
      logSelectDrawer();
    }
  }

  static void logSelectDrawer() {
    AppAnalytics.logSelectContent(
      contentType: 'button',
      itemId: 'btn_menu',
      featureCategory: 'general_navigation',
    );
  }

  void _open(Route<dynamic> route) {
    if (!_isVisibleScreen(route)) return;
    final String to = nameOf(route);
    if (launchOverlay && route is PageRoute<dynamic>) {
      _underLaunch = to;
      return;
    }
    _log(current, to, 'open');
    if (to != 'unknown' && to.isNotEmpty) current = to;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _open(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (!_isVisibleScreen(route)) return;
    final String previous = nameOf(previousRoute);
    _log(nameOf(route), previous, 'back');
    if (previousRoute != null && previous != 'unknown' && previous.isNotEmpty) {
      current = previous;
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute == null || !_isVisibleScreen(newRoute)) return;
    final String to = nameOf(newRoute);
    _log(current, to, 'replace');
    if (to != 'unknown' && to.isNotEmpty) current = to;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    // Stack cleanup after pushAndRemoveUntil. didPush/didPop already
    // logged the visible screen; logging here duplicated screen_exit.
  }
}
