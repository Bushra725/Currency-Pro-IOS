import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../analytics/app_analytics.dart';
import '../notifications/push_service.dart';
import '../remote/remote_config_service.dart';
import 'ads_service.dart';

/// Three small orange QA chips. Remove before the store build.
class QaAdsBar extends StatelessWidget {
  const QaAdsBar({super.key, this.compact = false});

  final bool compact;

  static const Color _orange = Color(0xE6E67E22);

  @override
  Widget build(BuildContext context) {
    final AdsService ads = context.watch<AdsService>();
    final RemoteConfigService remote = context.watch<RemoteConfigService>();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          _chip(context, 'FID', () async {
            final String? id = await AppAnalytics.installationId();
            if (!context.mounted) return;
            if (id == null || id.isEmpty) return;
            await Clipboard.setData(ClipboardData(text: id));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(duration: const Duration(seconds: 6), content: Text('FID: $id')),
            );
          }),
          const SizedBox(width: 6),
          _chip(context, 'FIAM', () {
            unawaited(AppAnalytics.triggerTestInAppMessage());
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                duration: Duration(seconds: 5),
                content: Text(
                  'FIAM: test_iam sent. For Test-on-device, tap FID, paste it in the iOS Firebase project, then force-quit and reopen.',
                ),
              ),
            );
          }),
          const SizedBox(width: 6),
          _chip(context, 'FCM', () async {
            await PushService.instance.retryIfNeeded();
            final String? token = await PushService.instance.fcmToken();
            if (!context.mounted) return;
            if (token == null || token.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'FCM: no token. Allow notifications, use a real iPhone, wait a few seconds, tap again.',
                  ),
                ),
              );
              return;
            }
            await Clipboard.setData(ClipboardData(text: token));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 8),
                content: Text('FCM: $token'),
              ),
            );
          }),
          const SizedBox(width: 6),
          _chip(context, 'CD ${ads.remoteInterstitialCooldownMs}ms', () async {
            await remote.load(force: true);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'interstitial_cooldown_ms=${remote.interstitialCooldownMs}  '
                  'left=${ads.interstitialCooldownRemainingSec}s  '
                  'per_session=${remote.interstitialPerSession}  '
                  'shown=${ads.interstitialShownThisSession}',
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, VoidCallback onTap) {
    return SizedBox(
      height: 22,
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 22),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          foregroundColor: _orange,
          backgroundColor: _orange.withOpacity(0.18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: const BorderSide(color: _orange, width: 0.8),
          ),
        ),
        onPressed: onTap,
        child: Text(
          label,
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
