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
    _maybeShow(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _maybeShow(route, previousRoute);
  }

  void _maybeShow(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!_shouldShow(route, previousRoute)) return;
    final DateTime now = DateTime.now();
    final DateTime? last = _lastTriggerAt;
    if (last != null && now.difference(last) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastTriggerAt = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ads.showAfterReturningFromFeature();
    });
  }

  bool _shouldShow(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return false;
    if (route.settings.name == '/') return false;
    if (previousRoute == null) return false;
    return true;
  }
}
