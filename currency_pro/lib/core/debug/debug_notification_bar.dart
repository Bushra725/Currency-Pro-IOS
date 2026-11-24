import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../notifications/local_notification_catalog.dart';
import '../notifications/local_notification_service.dart';

/// Temporary debug buttons that fire every notification in a category now.
/// Hidden in release builds so the real schedule is unchanged.
class DebugNotificationBar extends StatelessWidget {
  const DebugNotificationBar({super.key});

  Future<void> _run(
    BuildContext context, {
    required String label,
    required Future<int> Function() fire,
  }) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text('Firing $label…')));
    final int n = await fire();
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          n == 0
              ? '$label: none posted (allow notifications and try again)'
              : '$label: posted $n notification${n == 1 ? '' : 's'}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (kReleaseMode) return const SizedBox.shrink();
    final LocalNotificationService svc = LocalNotificationService.instance;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            'Debug notifications (immediate)',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _btn(
                key: const Key('debug-notif-reminders'),
                label: 'Reminders',
                onTap: () => _run(
                  context,
                  label: 'Reminders',
                  fire: () => svc.debugFireCategory(LocalNotifCategory.tips),
                ),
              ),
              _btn(
                key: const Key('debug-notif-offers'),
                label: 'Offers',
                onTap: () => _run(
                  context,
                  label: 'Offers',
                  fire: () => svc.debugFireCategory(LocalNotifCategory.offers),
                ),
              ),
              _btn(
                key: const Key('debug-notif-permission'),
                label: 'Permission',
                onTap: () => _run(
                  context,
                  label: 'Permission',
                  fire: () =>
                      svc.debugFireCategory(LocalNotifCategory.permission),
                ),
              ),
              _btn(
                key: const Key('debug-notif-rate-alerts'),
                label: 'Rate alerts',
                onTap: () => _run(
                  context,
                  label: 'Rate alerts',
                  fire: () async =>
                      (await svc.debugFireRateAlert()) ? 1 : 0,
                ),
              ),
              _btn(
                key: const Key('debug-notif-news'),
                label: 'News / FCM',
                onTap: () => _run(
                  context,
                  label: 'News / FCM',
                  fire: () async =>
                      (await svc.debugFirePushSample()) ? 1 : 0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _btn({
    required Key key,
    required String label,
    required VoidCallback onTap,
  }) {
    return FilledButton.tonal(
      key: key,
      onPressed: onTap,
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}
