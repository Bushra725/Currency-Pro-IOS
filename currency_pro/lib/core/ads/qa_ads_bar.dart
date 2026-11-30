import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../analytics/app_analytics.dart';
import '../app_config.dart';
import '../remote/remote_config_service.dart';
import 'ads_service.dart';

/// Temporary full-width QA buttons. Remove before the store build.
class QaAdsBar extends StatefulWidget {
  const QaAdsBar({super.key, this.compact = false});

  /// Home shows ads + FID + cooldown. Premium also shows Firebase.
  final bool compact;

  @override
  State<QaAdsBar> createState() => _QaAdsBarState();
}

class _QaAdsBarState extends State<QaAdsBar> {
  String? _fid = AppAnalytics.lastInstallationId;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFid());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _loadFid() async {
    final String? id = await AppAnalytics.installationId();
    if (mounted) setState(() => _fid = id);
  }

  @override
  Widget build(BuildContext context) {
    final AdsService ads = context.watch<AdsService>();
    final RemoteConfigService remote = context.watch<RemoteConfigService>();
    final String? fid = _fid ?? AppAnalytics.lastInstallationId;
    final int left = ads.interstitialCooldownRemainingSec;
    final String cooldownLine =
        'cooldown ${ads.remoteInterstitialCooldownMs}ms'
        '${ads.qaCooldownOverrideActive ? ' (QA ${ads.interstitialCooldownMs}ms)' : ''}'
        '  ·  ${left}s left';

    return Material(
      color: const Color(0xFF1A1A1A),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'QA  ·  BUILD ${AppConfig.buildNumber}  ·  TEMPORARY',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              fid == null || fid.isEmpty
                  ? 'Installation ID: tap COPY FID'
                  : 'FID: $fid',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              cooldownLine,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFF2C94C),
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            _big(
              label: 'SHOW APP OPEN AD',
              color: const Color(0xFF2F80ED),
              onTap: () {
                unawaited(ads.debugShowAppOpen());
              },
            ),
            _big(
              label: 'SHOW INTERSTITIAL (USES COOLDOWN)',
              color: const Color(0xFF27AE60),
              onTap: () {
                unawaited(ads.debugOfferInterstitial());
              },
            ),
            _big(
              label: 'COPY INSTALLATION ID',
              color: const Color(0xFF9B51E0),
              onTap: () async {
                final String? id = await AppAnalytics.installationId();
                if (!mounted) return;
                setState(() => _fid = id);
                if (!context.mounted) return;
                if (id == null || id.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Installation ID unavailable')),
                  );
                  return;
                }
                await Clipboard.setData(ClipboardData(text: id));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    duration: const Duration(seconds: 8),
                    content: Text('FID copied:\n$id'),
                  ),
                );
              },
            ),
            _big(
              label: 'TEST IN-APP MESSAGE',
              color: const Color(0xFFBB6BD9),
              onTap: () {
                unawaited(AppAnalytics.triggerTestInAppMessage());
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Triggered test_iam. Paste FID in Firebase IAM test.',
                    ),
                  ),
                );
              },
            ),
            _big(
              label: left > 0
                  ? 'APPLY 20s COOLDOWN  ·  ${left}s LEFT'
                  : 'APPLY 20s COOLDOWN',
              color: const Color(0xFFE67E22),
              onTap: () {
                ads.debugApplyTestCooldown();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Cooldown started: ${ads.interstitialCooldownMs}ms. '
                      'SHOW INTERSTITIAL should wait until it hits 0s.',
                    ),
                  ),
                );
              },
            ),
            _big(
              label: 'CLEAR COOLDOWN',
              color: const Color(0xFF2D9CDB),
              onTap: () async {
                await ads.debugClearInterstitialCooldown();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Interstitial cooldown cleared')),
                );
              },
            ),
            if (!widget.compact) ...<Widget>[
              _big(
                label: 'FORCE INTERSTITIAL (SKIP COOLDOWN)',
                color: const Color(0xFF219653),
                onTap: () {
                  unawaited(ads.debugShowInterstitial());
                },
              ),
              _big(
                label: 'DEBUGVIEW PING',
                color: const Color(0xFFF2994A),
                onTap: () async {
                  await AppAnalytics.enableIosDebugView();
                  await AppAnalytics.pingDebugView();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('debugview_ping sent')),
                  );
                },
              ),
              _big(
                label: 'FETCH REMOTE CONFIG',
                color: const Color(0xFF56CCF2),
                onTap: () async {
                  await remote.load(force: true);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'RC interstitial_cooldown_ms='
                        '${remote.interstitialCooldownMs}',
                      ),
                    ),
                  );
                },
              ),
              _big(
                label: 'CRASH APP',
                color: const Color(0xFFEB5757),
                onTap: () {
                  unawaited(AppAnalytics.forceTestCrash());
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _big({
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: 56,
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: onTap,
          child: Text(label, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}
