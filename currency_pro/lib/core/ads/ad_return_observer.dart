import 'package:flutter/material.dart';

import 'ads_service.dart';
import 'interstitial_policy.dart';

/// Offers an interstitial when a main feature screen is opened.
class AdReturnObserver extends NavigatorObserver {
  AdReturnObserver(this._ads);

  final AdsService _ads;
  DateTime? _lastTriggerAt;
  InterstitialPlacement? _lastPlacement;
  bool _awayFromHome = false;

  @visibleForTesting
  bool get awayFromHome => _awayFromHome;

  @visibleForTesting
  static bool isHomeRoute(Route<dynamic>? route) {
    return InterstitialPolicy.isHome(route?.settings.name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    _trackHome(route);
    if (previousRoute is! PageRoute) return;
    _offerEnter(
      fromName: previousRoute.settings.name,
      toName: route.settings.name,
    );
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute is PageRoute) {
      _trackHome(previousRoute);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute is PageRoute) {
      _trackHome(previousRoute);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is PageRoute) {
      _trackHome(newRoute);
    }
    if (newRoute is! PageRoute || oldRoute is! PageRoute) return;
    _offerEnter(
      fromName: oldRoute.settings.name,
      toName: newRoute.settings.name,
    );
  }

  void _trackHome(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    _awayFromHome = !isHomeRoute(route);
    _ads.setCurrentRoute(route.settings.name);
  }

  void _offerEnter({required String? fromName, required String? toName}) {
    final InterstitialPlacement? placement = InterstitialPolicy.placementFor(
      fromName: fromName,
      toName: toName,
    );
    if (placement == null) return;
    _offer(placement);
  }

  void _offer(InterstitialPlacement placement) {
    final DateTime now = DateTime.now();
    final DateTime? last = _lastTriggerAt;
    if (placement == _lastPlacement &&
        last != null &&
        now.difference(last) < const Duration(milliseconds: 200)) {
      return;
    }
    _lastTriggerAt = now;
    _lastPlacement = placement;
    debugPrint('[Inter] trigger ${placement.name}');
    _ads.offerInterstitial(placement);
  }
}
