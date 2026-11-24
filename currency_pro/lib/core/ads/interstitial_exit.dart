import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'ads_service.dart';
import 'interstitial_policy.dart';

/// Fires an interstitial when this page is popped back to real-time currency.
class InterstitialExitScope extends StatelessWidget {
  const InterstitialExitScope({
    super.key,
    required this.placement,
    required this.child,
  });

  final InterstitialPlacement placement;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    AdsService? ads;
    try {
      ads = context.read<AdsService>();
    } catch (_) {}
    ads?.prepareReturnInterstitial();
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) return;
        debugPrint('[Inter] pop ${placement.name}');
        ads?.offerInterstitial(placement);
      },
      child: child,
    );
  }
}
