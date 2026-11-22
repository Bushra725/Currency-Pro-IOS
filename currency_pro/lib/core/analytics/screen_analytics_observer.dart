import 'package:flutter/material.dart';

import '../../routes.dart';
import 'app_analytics.dart';

/// Maps a Navigator route name to the Firebase `screen_name` value.
String analyticsScreenName(RouteSettings settings) =>
    Routes.analyticsName(settings.name);

/// Logs `screen_opened` / `screen_view` whenever a page becomes visible,
/// including when the user presses back onto a route that was already in
/// the stack (AnalyticsPage only fires in initState).
class ScreenAnalyticsObserver extends NavigatorObserver {
  void _logVisible(Route<dynamic>? route) {
    if (route is! PageRoute<dynamic>) return;
    final String name = analyticsScreenName(route.settings);
    if (name == 'unknown') return;
    AppAnalytics.screen(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _logVisible(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _logVisible(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _logVisible(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && route is PageRoute<dynamic>) {
      _logVisible(previousRoute);
    }
  }
}
