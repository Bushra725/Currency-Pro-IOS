import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Asks iOS for the App Tracking Transparency prompt.
///
/// Apple only shows it while the app is [AppLifecycleState.resumed]. Analytics
/// automatic events start at native launch; this only gates Dart ad requests.
class IosTracking {
  const IosTracking._();

  static const MethodChannel _channel =
      MethodChannel('com.theoccess.currencypro/ads');

  static Completer<void>? _done;

  static Future<void> request() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    final Completer<void>? inFlight = _done;
    if (inFlight != null) return inFlight.future;
    final Completer<void> done = Completer<void>();
    _done = done;
    try {
      await _waitUntilResumed();
      int? status;
      for (int i = 0; i < 3; i++) {
        status = await _channel.invokeMethod<int>('requestTracking').timeout(
          const Duration(seconds: 90),
        );
        // 0 = notDetermined. Apple hid the dialog; ask again once active.
        if (status != null && status != 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 800));
        await _waitUntilResumed();
      }
    } catch (e) {
      debugPrint('ATT request skipped: $e');
    } finally {
      if (!done.isCompleted) done.complete();
    }
    return done.future;
  }

  static Future<void> _waitUntilResumed() async {
    for (int i = 0; i < 40; i++) {
      final AppLifecycleState? state =
          WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
