import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Temporary debug-only controls on the converter. Hidden in release builds.
class DebugFirebaseTokenBar extends StatelessWidget {
  const DebugFirebaseTokenBar({super.key});

  static const MethodChannel _crashlyticsChannel =
      MethodChannel('com.theoccess.currencypro/crashlytics');

  static Future<void> _testCrash() async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _crashlyticsChannel.invokeMethod<void>('testCrash');
      return;
    }
    FirebaseCrashlytics.instance.crash();
  }

  static Future<void> _copy(
    BuildContext context, {
    required String label,
    required Future<String?> Function() fetch,
  }) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text('Fetching $label…')));
    try {
      final String? value = await fetch();
      if (value == null || value.isEmpty) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(content: Text('$label is not ready yet. Try again.')),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: value));
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text('$label copied:\n$value'),
        ),
      );
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text('$label failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kReleaseMode) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          FilledButton.icon(
            key: const Key('debug-fid-copy'),
            onPressed: () => _copy(
              context,
              label: 'Firebase Installation ID',
              fetch: () => FirebaseInstallations.instance.getId(),
            ),
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Firebase Installation ID'),
          ),
          const SizedBox(height: 6),
          FilledButton.tonalIcon(
            key: const Key('debug-fcm-copy'),
            onPressed: () => _copy(
              context,
              label: 'FCM token',
              fetch: () => FirebaseMessaging.instance.getToken(),
            ),
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('FCM Token'),
          ),
          const SizedBox(height: 6),
          FilledButton.tonal(
            key: const Key('debug-crashlytics-crash'),
            style: FilledButton.styleFrom(foregroundColor: Colors.red.shade700),
            onPressed: _testCrash,
            child: const Text('Crash'),
          ),
        ],
      ),
    );
  }
}
