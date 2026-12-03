import 'package:flutter/material.dart';

import '../../routes.dart';
import '../notifications/local_notification_service.dart';
import 'app_analytics.dart';

/// Tracks the visible screen, including dialogs, sheets, splash and the drawer.
class ScreenTracker extends NavigatorObserver {
  ScreenTracker();

  static String get current => AppAnalytics.currentScreen;
  static set current(String value) => AppAnalytics.currentScreen = value;
  static String? _restoreAfterDrawer;

  static bool launchOverlay = true;
  static String _underLaunch = 'converter';

  static void launchFinished() {
    if (!launchOverlay) return;
    launchOverlay = false;
    setManual(_underLaunch);
  }

  static String nameOf(Route<dynamic>? route) {
    if (route == null) return 'unknown';
    final String? name = route.settings.name;
    if (name == null || name.isEmpty) {
      return route is PopupRoute ? 'popup' : 'unknown';
    }
    return Routes.analyticsName(name);
  }

  static void _log(String from, String to, String action) {
    if (from == to && action != 'back') return;
    final String entry = action == 'back' ? 'back_button' : 'home_card';
    AppAnalytics.logScreenView(
      screenName: to,
      previousScreen: AppAnalytics.sheetScreenName(from),
      entryMethod: entry,
    );
    if (action != 'back' &&
        action != 'remove' &&
        AppAnalytics.isCoreTool(to)) {
      AppAnalytics.logFeatureStart(
        featureCategory: AppAnalytics.categoryForScreen(to),
        sourceScreen: AppAnalytics.sheetScreenName(from),
      );
    }
    if (!launchOverlay) {
      LocalNotificationService.instance.recordScreen(to);
    }
  }

  static void setManual(String name) {
    final String from = current;
    _log(from, name, 'open');
    current = name;
  }

  static void onDrawerChanged(bool open) {
    if (open) {
      _restoreAfterDrawer = current;
      logSelectDrawer();
      return;
    }
    final String? restore = _restoreAfterDrawer;
    _restoreAfterDrawer = null;
    if (restore != null && restore.isNotEmpty) {
      setManual(restore);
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
    final String to = nameOf(route);
    if (launchOverlay && route is PageRoute) {
      _underLaunch = to;
      return;
    }
    _log(current, to, 'open');
    current = to;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute && route is! PopupRoute) return;
    _open(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute && route is! PopupRoute) return;
    final String previous = nameOf(previousRoute);
    _log(nameOf(route), previous, 'back');
    current = previousRoute == null ? current : previous;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is! PageRoute && newRoute is! PopupRoute) return;
    final String to = nameOf(newRoute);
    _log(current, to, 'replace');
    current = to;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute && route is! PopupRoute) return;
    final String previous = nameOf(previousRoute);
    _log(nameOf(route), previous, 'remove');
    if (previousRoute != null) current = previous;
  }
}
