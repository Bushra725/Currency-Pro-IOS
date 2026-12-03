import 'package:flutter/material.dart';

/// Route wrapper. Screen events are owned by [ScreenTracker] so this
/// widget must not log `screen_view` again.
class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({super.key, required this.name, required this.child});

  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
