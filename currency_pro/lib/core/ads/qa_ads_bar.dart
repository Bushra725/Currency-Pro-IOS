import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../analytics/app_analytics.dart';
import '../app_config.dart';
import '../remote/remote_config_service.dart';
import 'ads_service.dart';

/// Temporary full-width QA buttons. Remove before the store build.
class QaAdsBar extends StatelessWidget {
  const QaAdsBar({super.key, this.compact = false});

  /// Home shows only the two ad buttons. Premium shows Firebase too.
  final bool compact;

  @override
  Widget build(BuildContext context) {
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
            const SizedBox(height: 10),
            _big(
              label: 'SHOW APP OPEN AD',
              color: const Color(0xFF2F80ED),
              onTap: () {
                unawaited(context.read<AdsService>().debugShowAppOpen());
              },
            ),
            _big(
              label: 'SHOW INTERSTITIAL AD',
              color: const Color(0xFF27AE60),
              onTap: () {
                unawaited(context.read<AdsService>().debugShowInterstitial());
              },
            ),
            if (!compact) ...<Widget>[
              _big(
                label: 'DEBUGVIEW PING',
                color: const Color(0xFFE67E22),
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
                label: 'TEST IN-APP MESSAGE',
                color: const Color(0xFF9B51E0),
                onTap: () {
                  unawaited(AppAnalytics.triggerTestInAppMessage());
                },
              ),
              _big(
                label: 'FETCH REMOTE CONFIG',
                color: const Color(0xFF2D9CDB),
                onTap: () async {
                  await context.read<RemoteConfigService>().load(force: true);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Remote Config fetched')),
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
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: onTap,
          child: Text(label),
        ),
      ),
    );
  }
}
