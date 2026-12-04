import 'package:flutter/material.dart';

import 'screen_tracker.dart';

/// Wraps a named route so `screen_view` / `screen_exit` fire even when the
/// navigator observer misses a hub sub-screen push.
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key, required this.name, required this.child});

  final String name;
  final Widget child;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> with RouteAware {
  bool _subscribed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (!_subscribed && route is PageRoute<dynamic>) {
      ScreenTracker.observer.subscribe(this, route);
      _subscribed = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _logIfVisible();
    });
  }

  @override
  void didPopNext() {
    ScreenTracker.setManual(widget.name);
  }

  @override
  void dispose() {
    if (_subscribed) {
      ScreenTracker.observer.unsubscribe(this);
    }
    super.dispose();
  }

  void _logIfVisible() {
    if (ScreenTracker.launchOverlay) return;
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    ScreenTracker.setManual(widget.name);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
