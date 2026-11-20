import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Asks iOS for the App Tracking Transparency prompt.
///
/// Apple only shows it while the app is [AppLifecycleState.resumed], and
/// AdMob must not be initialized until this returns when
/// `GADDelayAppMeasurementInit` is true.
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
      await _channel.invokeMethod<int>('requestTracking').timeout(
        const Duration(seconds: 90),
      );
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
