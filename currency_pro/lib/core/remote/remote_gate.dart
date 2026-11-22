import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_config.dart';
import '../theme/app_palette.dart';
import '../utils/links.dart';
import 'remote_config_service.dart';
import '../analytics/app_analytics.dart';

/// Blocks the app when Remote Config asks for maintenance or a store update.
class RemoteGate extends StatelessWidget {
  const RemoteGate({super.key});

  @override
  Widget build(BuildContext context) {
    final RemoteConfigService remote = context.watch<RemoteConfigService>();
    final AppPalette p = context.palette;
    final bool update = remote.needsForceUpdate;
    return Material(
      color: p.background,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 48, 28, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Icon(
                update ? Icons.system_update_alt : Icons.cloud_off_outlined,
                size: 56,
                color: p.primary,
              ),
              const SizedBox(height: 20),
              Text(
                update ? 'Update required' : 'Temporarily unavailable',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                update
                    ? 'Install the latest CurrencyPro to keep converting.'
                    : remote.maintenanceMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: p.textSecondary,
                ),
              ),
              const Spacer(),
              if (update)
                FilledButton(
                  onPressed: () {
                    AppAnalytics.tap('force_update_open_store');
                    openUrl(
                    defaultTargetPlatform == TargetPlatform.iOS
                        ? AppConfig.iosStoreUrl
                        : AppConfig.androidStoreUrl,
                  );
                  },
                  child: const Text('Update'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
