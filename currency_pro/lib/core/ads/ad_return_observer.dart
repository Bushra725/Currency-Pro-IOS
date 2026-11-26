import 'package:flutter/material.dart';

import 'ads_service.dart';
import 'interstitial_policy.dart';

/// Offers an interstitial only on the six natural-break placements.
class AdReturnObserver extends NavigatorObserver {
  AdReturnObserver(this._ads);

  final AdsService _ads;
  DateTime? _lastTriggerAt;
  InterstitialPlacement? _lastPlacement;
  bool _awayFromHome = false;

  /// Last dwell screen (trend / rate list / profile / travel). Used when
  /// the drawer replaces the whole stack and [previousRoute] is unreliable.
  String? _dwell;

  @visibleForTesting
  bool get awayFromHome => _awayFromHome;

  @visibleForTesting
  String? get dwell => _dwell;

  @visibleForTesting
  static bool isHomeRoute(Route<dynamic>? route) {
    return InterstitialPolicy.isHome(route?.settings.name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    _trackHome(route);
    _rememberDwell(route);
    final String? name = route.settings.name;
    if (InterstitialPolicy.isHome(name) && _dwell != null) {
      _offerFrom(fromName: _dwell, toName: name);
      _dwell = null;
      return;
    }
    _consider(from: previousRoute, to: route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    _trackHome(previousRoute);
    _consider(from: route, to: previousRoute);
    if (isHomeRoute(previousRoute)) {
      _dwell = null;
    } else {
      final String? name = previousRoute?.settings.name;
      if (InterstitialPolicy.isDwell(name)) {
        _dwell = name;
      }
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) {
      _trackHome(previousRoute);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is PageRoute) {
      _trackHome(newRoute);
      _rememberDwell(newRoute);
      final String? name = newRoute.settings.name;
      if (InterstitialPolicy.isHome(name) && _dwell != null) {
        _offerFrom(fromName: _dwell, toName: name);
        _dwell = null;
        return;
      }
    }
    _consider(from: oldRoute, to: newRoute);
  }

  void _trackHome(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    _awayFromHome = !isHomeRoute(route);
    // Lets AdsService keep the bottom banner off the paywall.
    _ads.setCurrentRoute(route.settings.name);
  }

  void _rememberDwell(Route<dynamic> route) {
    final String? name = route.settings.name;
    if (InterstitialPolicy.isDwell(name)) {
      _dwell = name;
      _ads.prepareReturnInterstitial();
      return;
    }
    if (!InterstitialPolicy.isHome(name)) {
      _dwell = null;
    }
  }

  void _consider({Route<dynamic>? from, Route<dynamic>? to}) {
    if (from is! PageRoute || to is! PageRoute) return;
    _offerFrom(
      fromName: from.settings.name,
      toName: to.settings.name,
    );
  }

  void _offerFrom({required String? fromName, required String? toName}) {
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
