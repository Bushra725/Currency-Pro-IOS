import 'dart:io';

import 'package:currency_pro/core/utils/store_environment.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) {
  final File f = File(path);
  if (!f.existsSync()) {
    fail('$path is missing. Run flutter test from the project root.');
  }
  return f.readAsStringSync();
}

String _codeOnly(String src) {
  return src
      .split('\n')
      .where((String l) {
        final String t = l.trimLeft();
        return !t.startsWith('//') && !t.startsWith('*') && !t.startsWith('/*');
      })
      .join('\n');
}

void main() {
  test('IAP tester path is debug-only, not TestFlight sandboxReceipt', () {
    expect(StoreEnvironment.isIapTester, isTrue);
    expect(StoreEnvironment.isIapTester, equals(!kReleaseMode));

    final String billing = _codeOnly(_read('lib/state/premium_billing.dart'));
    expect(
      billing.contains('StoreEnvironment.isIapTester'),
      isTrue,
    );
    expect(
      billing.contains('StoreEnvironment.isTester'),
      isFalse,
      reason: 'TestFlight sandboxReceipt must not expire Lifetime.',
    );

    final String paywall = _codeOnly(_read('lib/features/premium/paywall_page.dart'));
    expect(paywall.contains('StoreEnvironment.isIapTester'), isTrue);
    expect(
      paywall.contains('StoreEnvironment.isTester'),
      isFalse,
      reason: 'Store paywall must not tell users to use a sandbox account.',
    );

    final String scheme = _read(
      'ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme',
    );
    expect(
      scheme.contains('StoreKitConfigurationFileReference'),
      isFalse,
      reason: 'Any scheme StoreKit file shows the Xcode test sheet '
          '("For testing purposes only"). StoreKit Configuration must be None.',
    );
  });
}
