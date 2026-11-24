import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ads/ads_service.dart';
import '../ads/interstitial_policy.dart';

/// Debug-only live countdown for the Remote Config interstitial cooldown.
/// Hidden in release so production UI stays unchanged.
class DebugInterstitialCooldownBar extends StatefulWidget {
  const DebugInterstitialCooldownBar({super.key});

  @override
  State<DebugInterstitialCooldownBar> createState() =>
      _DebugInterstitialCooldownBarState();
}

class _DebugInterstitialCooldownBarState
    extends State<DebugInterstitialCooldownBar> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _mmss(int seconds) {
    final int m = seconds ~/ 60;
    final int s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (kReleaseMode) return const SizedBox.shrink();
    final AdsService ads = context.watch<AdsService>();
    final int left = ads.interstitialCooldownRemainingSec;
    final int shown = ads.interstitialShownThisSession;
    final int cap = InterstitialPolicy.sessionCap;
    final int gap = ads.interstitialCooldown.inSeconds;
    final String label = left == 0
        ? 'Interstitial cooldown: ready (${gap}s RC)  •  $shown/$cap this session'
        : 'Interstitial cooldown: ${_mmss(left)} / ${gap}s RC  •  $shown/$cap this session';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: Material(
        color: left == 0
            ? const Color(0xFF1B5E20)
            : const Color(0xFF4E342E),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            key: const Key('debug-interstitial-cooldown'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
