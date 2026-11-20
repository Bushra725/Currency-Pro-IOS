import 'package:flutter/material.dart';

import 'ads_service.dart';

/// Shows a full-screen ad when the user leaves a feature (back button /
/// toolbar back / drawer switch), not for dialogs, sheets or the drawer itself.
class AdReturnObserver extends NavigatorObserver {
  AdReturnObserver(this._ads);

  final AdsService _ads;
  DateTime? _lastTriggerAt;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && route.settings.name != '/') {
      _trigger();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && route.settings.name != '/') {
      _trigger();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return;
    if (route is! PageRoute) return;
    final String? name = route.settings.name;
    if (name == null || name == '/') return;
    _trigger();
  }

  void _trigger() {
    final DateTime now = DateTime.now();
    final DateTime? last = _lastTriggerAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastTriggerAt = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ads.showAfterReturningFromFeature();
    });
  }
}
