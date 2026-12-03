import 'package:flutter/material.dart';

import '../../routes.dart';

/// Maps a Navigator route name to the Firebase `screen_name` value.
String analyticsScreenName(RouteSettings settings) =>
    Routes.analyticsName(settings.name);

/// Intentionally a no-op. [ScreenTracker] is the only navigator observer
/// that logs `screen_view`. Registering this observer used to fire a
/// second `screen_view` for the same route.
class ScreenAnalyticsObserver extends NavigatorObserver {}
