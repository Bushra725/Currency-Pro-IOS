import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Detects TestFlight / App Store sandbox so UMP can force EEA in QA.
///
/// In-app purchases must not use [isTester]. TestFlight always has a
/// `sandboxReceipt`, but those purchases are real App Store products.
/// Lifetime expiry and sandbox paywall copy are debug-only ([isIapTester]).
class StoreEnvironment {
  const StoreEnvironment._();

  static const MethodChannel _channel =
      MethodChannel('com.theoccess.currencypro/store');

  static bool? _tester;

  /// Last resolved value. Debug/Profile defaults to tester until iOS answers.
  static bool get isTester => _tester ?? !kReleaseMode;

  /// Xcode debug / profile only. TestFlight and App Store use live IAP.
  static bool get isIapTester => !kReleaseMode;

  static Future<bool> resolve() async {
    if (_tester != null) return _tester!;
    if (!kReleaseMode) {
      _tester = true;
      return true;
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      _tester = false;
      return false;
    }
    try {
      final bool? sandbox = await _channel.invokeMethod<bool>('isSandbox');
      _tester = sandbox == true;
    } catch (_) {
      _tester = false;
    }
    return _tester!;
  }
}
