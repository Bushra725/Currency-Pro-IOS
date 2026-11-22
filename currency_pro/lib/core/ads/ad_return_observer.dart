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
      _trigger(route);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && route.settings.name != '/') {
      _trigger(route);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return;
    if (route is! PageRoute) return;
    final String? name = route.settings.name;
    if (name == '/') return;
    _trigger(route);
  }

  void _trigger(Route<dynamic> route) {
    final DateTime now = DateTime.now();
    final DateTime? last = _lastTriggerAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastTriggerAt = now;
    void fire() {
      _ads.showAfterReturningFromFeature();
    }

    if (route is ModalRoute<dynamic>) {
      final Animation<double>? animation = route.animation;
      if (animation != null &&
          animation.status != AnimationStatus.completed &&
          animation.status != AnimationStatus.dismissed) {
        late final void Function(AnimationStatus) listener;
        listener = (AnimationStatus status) {
          if (status == AnimationStatus.completed ||
              status == AnimationStatus.dismissed) {
            animation.removeStatusListener(listener);
            fire();
          }
        };
        animation.addStatusListener(listener);
        return;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => fire());
  }
}
