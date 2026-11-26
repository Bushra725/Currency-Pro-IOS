import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Regression guards for the ad bugs that kept coming back.
///
/// These read the source instead of the behaviour on purpose. Each one
/// corresponds to a specific failure that reached a real device, and each
/// fails loudly if an edit — by anyone, including an AI assistant — puts it
/// back. Run with `flutter test` before every build.
String _read(String path) {
  final File f = File(path);
  if (!f.existsSync()) {
    fail('$path is missing. Run flutter test from the project root.');
  }
  return f.readAsStringSync();
}

/// Source with comment lines removed, so a comment that merely *mentions* a
/// forbidden string does not trip a guard.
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
  group('ads guard', () {
    test('RELEASE CHECK: AppConfig.useTestAdUnits must be false to ship', () {
      final String cfg = _codeOnly(_read('lib/core/app_config.dart'));
      expect(
        cfg.contains('useTestAdUnits = false'),
        isTrue,
        reason: '\n\n'
            '  ***  TEST AD UNITS ARE STILL ON  ***\n\n'
            '  Every format is serving Google demo ads, which earn nothing.\n'
            '  This is expected while you are checking that all the ad slots\n'
            '  work. Before building for a store or a tester, open\n'
            '  lib/core/app_config.dart and set:\n\n'
            '      static const bool useTestAdUnits = false;\n\n'
            '  Then run flutter test again — this is the only guard that\n'
            '  should be failing right now.\n',
      );
    });

    test('demo unit ids are reachable only through that one switch', () {
      // They may exist in app_config (behind useTestAdUnits) but must never
      // be referenced anywhere else, and no automatic fallback may select
      // them — that is what silently swapped the live banner for a demo one.
      const List<String> files = <String>[
        'lib/core/ads/ads_service.dart',
        'lib/core/ads/bottom_ad_slot.dart',
        'lib/core/ads/native_ad_card.dart',
      ];
      for (final String f in files) {
        expect(
          _codeOnly(_read(f)).contains('3940256099942544/'),
          isFalse,
          reason: '$f hard-codes a demo ad unit id. The only place those may '
              'appear is lib/core/app_config.dart, selected by '
              'AppConfig.useTestAdUnits.',
        );
      }
      final String cfg = _codeOnly(_read('lib/core/app_config.dart'));
      expect(
        RegExp(r'3940256099942544/').allMatches(cfg).length,
        12,
        reason: 'Expected exactly the 12 demo units, all behind the switch.',
      );
    });

    test('no AdMob test device is registered', () {
      expect(
        _codeOnly(_read('lib/core/ads/ads_service.dart'))
            .contains('testDeviceIds:'),
        isFalse,
        reason: 'Registering a test device makes EVERY format serve test '
            'creatives on live ad unit ids.',
      );
      expect(
        _codeOnly(_read('lib/core/app_config.dart'))
            .contains('adMobTestDeviceIds = <String>['),
        isFalse,
        reason: 'The adMobTestDeviceIds list was removed on purpose.',
      );
    });

    test('the banner keeps the real bottom inset', () {
      expect(
        _codeOnly(_read('lib/app.dart')).contains('removeBottom'),
        isFalse,
        reason: 'MediaQuery.removePadding around BottomAdSlot zeroes '
            'viewPadding.bottom, which draws the banner underneath the '
            'navigation bar on Android 15+.',
      );
    });

    test('the banner sizes itself from its real layout width', () {
      final String src = _codeOnly(_read('lib/core/ads/bottom_ad_slot.dart'));
      expect(
        src.contains('LayoutBuilder'),
        isTrue,
        reason: 'The adaptive size must be requested for the width the slot '
            'is actually given, or AdMob logs "Not enough space to show ad" '
            'and never retries.',
      );
      expect(
        src.contains('size.height.toDouble()'),
        isTrue,
        reason: 'AdWidget must get a box of exactly the ad size.',
      );
      expect(
        src.contains('AnimatedContainer'),
        isFalse,
        reason: 'Animating the box around AdWidget makes it briefly smaller '
            'than the ad, which is what kills the banner permanently.',
      );
    });

    test('every full-screen format claims the single slot', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      const List<String> owners = <String>[
        '_slotAppOpen',
        '_slotInterstitial',
        '_slotRewarded',
        '_slotRewardedInterstitial',
      ];
      for (final String owner in owners) {
        expect(
          src.contains('_claimFullscreenSlot($owner)'),
          isTrue,
          reason: '$owner must claim the one full-screen slot before any '
              'await, or two ads can be on screen at once.',
        );
      }
      expect(
        src.contains('_releaseFullscreenSlot'),
        isTrue,
        reason: 'The slot must be released when the SDK says the ad is gone.',
      );
    });

    test('loaders do not give up for the whole session', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      expect(
        src.contains('maxLoadRetries'),
        isTrue,
        reason: 'A fixed 5-attempt cap meant a 30-second no-fill window at '
            'launch left that format dead until the app restarted.',
      );
      expect(
        RegExp(r'Retries > 5\b').hasMatch(src),
        isFalse,
        reason: 'The old hard-coded retry cap is back.',
      );
    });

    test('the sample-unit fallback has not been reintroduced', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      for (final String gone in <String>[
        '_bannerForceSample',
        '_nativeForceSample',
        'retryWithSampleAds',
      ]) {
        expect(
          src.contains(gone),
          isFalse,
          reason: '$gone swapped live ad units for Google demo units. It was '
              'deleted on purpose.',
        );
      }
    });
  });
}
