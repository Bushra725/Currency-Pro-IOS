import 'package:flutter/material.dart';

import '../../routes.dart';
import '../notifications/local_notification_service.dart';
import 'app_analytics.dart';

/// Tracks the visible screen, including dialogs, sheets, splash and the drawer.
class ScreenTracker extends NavigatorObserver {
  ScreenTracker();

  /// Current screen. Stored on [AppAnalytics] so every tap event can
  /// include it without importing the navigator.
  static String get current => AppAnalytics.currentScreen;
  static set current(String value) => AppAnalytics.currentScreen = value;
  static String? _restoreAfterDrawer;

  /// True while the splash / onboarding cover the navigator. The home route
  /// is pushed underneath them at launch; logging it then would record a
  /// "converter" view the user never saw.
  static bool launchOverlay = true;
  static String _underLaunch = 'converter';

  /// Called when splash (and onboarding, if shown) is gone and the real
  /// app screen becomes visible.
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
    AppAnalytics.log(AppAnalytics.screenChange, <String, Object>{
      'from_screen': from,
      'to_screen': to,
      'action': action,
    });
    AppAnalytics.screen(to);
    if (!launchOverlay) {
      LocalNotificationService.instance.recordScreen(to);
    }
    // Dedicated "<feature>_open" event (real_time_currency_open,
    // trend_chart_open, ...). Only for forward navigation: going back to a
    // screen is not the user choosing it again.
    if (action != 'back' && action != 'remove') {
      AppAnalytics.featureOpened(to, from: from);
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
      setManual('drawer');
      return;
    }
    final String? restore = _restoreAfterDrawer;
    _restoreAfterDrawer = null;
    if (restore != null && restore.isNotEmpty) {
      setManual(restore);
    }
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
    final String popped = nameOf(route);
    final String previous = nameOf(previousRoute);
    _log(popped, previous, 'back');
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
    final String removed = nameOf(route);
    final String previous = nameOf(previousRoute);
    _log(removed, previous, 'remove');
    if (previousRoute != null) current = previous;
  }
}
