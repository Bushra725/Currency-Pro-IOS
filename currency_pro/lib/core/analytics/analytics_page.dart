import 'package:flutter/material.dart';

import 'app_analytics.dart';

/// Logs a Firebase `screen_opened` event the first time this route is shown.
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key, required this.name, required this.child});

  final String name;
  final Widget child;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  @override
  void initState() {
    super.initState();
    AppAnalytics.screen(widget.name);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
