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
        cfg.contains('iosUseTestAdUnits = false'),
        isTrue,
        reason: 'iOS must request live AdMob units on a store build.',
      );
      expect(
        cfg.contains('iosUseTestAdUnits = true'),
        isFalse,
        reason: 'iOS test ads are still on. Set iosUseTestAdUnits = false.',
      );
      expect(
        cfg.contains('useTestAdUnits = false'),
        isTrue,
        reason: '\n\n'
            '  ***  TEST AD UNITS ARE STILL ON  ***\n\n'
            '  Every format is serving Google demo ads, which earn nothing.\n'
            '  Open lib/core/app_config.dart and set:\n\n'
            '      static const bool useTestAdUnits = false;\n'
            '      static const bool iosUseTestAdUnits = false;\n',
      );
    });

    test('UMP then ATT then MobileAds, never ads first', () {
      final String ads = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      final int ump = ads.indexOf('await _requestConsent()');
      final int att = ads.indexOf('await IosTracking.request()');
      final int sdk = ads.indexOf('await MobileAds.instance.initialize()');
      expect(ump, greaterThanOrEqualTo(0));
      expect(att, greaterThan(ump),
          reason: 'ATT must run after UMP, including after Do not consent.');
      expect(sdk, greaterThan(att),
          reason: 'MobileAds.initialize must wait for UMP and ATT.');
      expect(
        ads.contains('loadAndShowConsentFormIfRequired'),
        isTrue,
      );
      final int consentFn = ads.indexOf('Future<void> _requestConsent()');
      final int formFn = ads.indexOf('Future<void> _requestConsentForm()');
      expect(consentFn, greaterThanOrEqualTo(0));
      expect(formFn, greaterThan(consentFn));
      expect(
        ads.substring(consentFn, formFn).contains('isTester'),
        isFalse,
        reason: 'Skipping UMP for testers hid the form. Geography decides.',
      );
      expect(
        ads.contains('bool get _umpDebug => !kReleaseMode'),
        isTrue,
        reason: 'TestFlight sandboxReceipt must not force EEA. That blocked '
            'live units while demo ads still filled.',
      );
      expect(
        ads.contains('_umpDebug && _remote.umpTestersReset'),
        isTrue,
      );
      final int params = ads.indexOf('ConsentRequestParameters _consentParams()');
      expect(params, greaterThanOrEqualTo(0));
      expect(
        ads.substring(params, params + 400).contains('if (!_umpDebug)'),
        isTrue,
        reason: 'Release must not send UMP debug geography or test IDs.',
      );
      expect(
        ads.contains('PrivacyOptionsRequirementStatus.required'),
        isTrue,
      );
      expect(ads.contains('showPrivacyOptionsForm'), isTrue);
      final int formFnTimeout = ads.indexOf('Future<void> _requestConsentForm()');
      final int recordFn = ads.indexOf('Future<void> _recordConsent()');
      expect(
        ads.substring(formFnTimeout, recordFn).contains('Duration(seconds: 60)'),
        isTrue,
        reason: 'The UMP form must wait for the user, not a 6s timeout.',
      );
      final String splash =
          _codeOnly(_read('lib/features/onboarding/splash_page.dart'));
      expect(
        splash.contains('IosTracking.request'),
        isFalse,
        reason: 'Splash must not ask ATT before initialize() runs UMP.',
      );
      expect(splash.contains('ads.initialize()'), isTrue);
      final String settings =
          _codeOnly(_read('lib/features/settings/settings_page.dart'));
      expect(settings.contains('privacyOptionsRequired'), isTrue);
      expect(settings.contains('showPrivacyOptions()'), isTrue);
    });

    test('Release iOS does not enable Firebase DebugView', () {
      final String app = _read('ios/Runner/AppDelegate.swift');
      expect(
        app.contains('UserDefaults.standard.set(false, forKey: "/google/firebase/debug_mode")'),
        isTrue,
        reason: 'Release must clear leftover DebugView flags.',
      );
      final String scheme = _read(
        'ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme',
      );
      expect(
        scheme.contains('argument = "-FIRDebugEnabled"'),
        isTrue,
      );
      final int fir = scheme.indexOf('argument = "-FIRDebugEnabled"');
      expect(
        scheme.substring(fir, fir + 80).contains('isEnabled = "NO"'),
        isTrue,
        reason: 'Xcode Run must not pass -FIRDebugEnabled.',
      );
    });

    test('iOS does not auto-prompt ATT on becomeActive', () {
      final String scene = _codeOnly(_read('ios/Runner/SceneDelegate.swift'));
      final int become = scene.indexOf('func sceneDidBecomeActive');
      final int next = scene.indexOf('override func sceneDidEnterBackground');
      expect(become, greaterThanOrEqualTo(0));
      expect(next, greaterThan(become));
      expect(
        scene.substring(become, next).contains('AdsTracking.request'),
        isFalse,
        reason: 'Requesting ATT in sceneDidBecomeActive hid the dialog and '
            'locked Dart out of a second attempt.',
      );
      final String app = _codeOnly(_read('ios/Runner/AppDelegate.swift'));
      expect(
        app.contains('if value != 0'),
        isTrue,
        reason: 'A notDetermined (0) ATT result must not be cached.',
      );
      final String dart = _codeOnly(_read('lib/core/ads/ios_tracking.dart'));
      expect(dart.contains('status != 0'), isTrue);
      expect(dart.contains("invokeMethod<int>('requestTracking')"), isTrue);
    });

    test('iOS declares App Tracking Transparency', () {
      final String plist = _read('ios/Runner/Info.plist');
      expect(
        plist.contains('NSUserTrackingUsageDescription'),
        isTrue,
        reason: 'Apple rejects the binary if the ATT purpose string is missing.',
      );
      expect(
        plist.contains('GADDelayAppMeasurementInit'),
        isTrue,
      );
      expect(
        RegExp(r'GADDelayAppMeasurementInit</key>\s*<true/>').hasMatch(plist),
        isTrue,
        reason: 'AdMob must wait for ATT before starting measurement.',
      );
      expect(
        File('ios/Runner/PrivacyInfo.xcprivacy').existsSync(),
        isTrue,
        reason: 'PrivacyInfo.xcprivacy must declare NSPrivacyTracking.',
      );
      final String privacy =
          File('ios/Runner/PrivacyInfo.xcprivacy').readAsStringSync();
      expect(privacy.contains('NSPrivacyTracking'), isTrue);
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

    test('iOS pins a loaded banner to the screen bottom', () {
      final String src = _codeOnly(_read('lib/core/ads/bottom_ad_slot.dart'));
      expect(
        src.contains('TargetPlatform.iOS ? 0 : systemInset'),
        isTrue,
        reason: 'iPhone home-indicator padding under the loaded banner is '
            'the empty strip testers saw on iPhone 12. Android still uses '
            'the nav-bar inset.',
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

    test('no-fill does not retry in a loop', () {
      final String ads = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      expect(ads.contains('shouldRetryInlineLoad'), isTrue);
      expect(ads.contains('noFillErrorCode = 3'), isTrue);
      expect(ads.contains('maxInlineLoadAttempts = 2'), isTrue);
      expect(
        ads.contains('stopping preloader'),
        isTrue,
        reason: 'A no-fill must destroy the preloader so the SDK cannot '
            'keep requesting the same unit.',
      );
      expect(
        _codeOnly(_read('lib/core/ads/bottom_ad_slot.dart'))
            .contains('Duration(seconds: 60)'),
        isFalse,
        reason: 'The banner used to retry forever every 60s, including no-fill.',
      );
      expect(
        _codeOnly(_read('lib/core/ads/native_ad_card.dart'))
            .contains('Duration(seconds: 60)'),
        isFalse,
        reason: 'The native card used to retry forever every 60s.',
      );
    });

    test('rewarded is not requested at app start', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      final int start = src.indexOf('Future<void> _syncPreloadersBody()');
      final int end = src.indexOf('Future<void> _stopFullscreenPreloaders()');
      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final String body = src.substring(start, end);
      expect(
        body.contains('_ensureRewardedPreloader'),
        isFalse,
        reason: 'Rewarded must start from loadRewarded() when Hide Ads is tapped, '
            'not from initialize/_afterConsent.',
      );
      expect(
        body.contains('_ensureInterstitialPreloader'),
        isFalse,
        reason: 'Interstitial must start from loadInterstitial() when home is '
            'ready, not from _syncPreloaders at SDK init.',
      );
      expect(
        body.contains('_ensureAppOpenPreloader'),
        isFalse,
        reason: 'App Open must start from loadAppOpen() for cold start / resume, '
            'not at SDK init.',
      );
    });

    test('first interstitial is preloaded on home, not on first navigation', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      final int ready = src.indexOf('void setHomeReady(bool ready)');
      final int units = src.indexOf('static bool get useTestUnits');
      expect(ready, greaterThanOrEqualTo(0));
      expect(units, greaterThan(ready));
      expect(
        src.substring(ready, units).contains('loadInterstitial()'),
        isTrue,
        reason: 'Home must start the interstitial preloader so the first '
            'feature screen is not a cold request.',
      );
      final int enable = src.indexOf('Future<void> enableReturnAds()');
      final int suppress = src.indexOf('_suppressInlineAdsForFullscreen');
      expect(enable, greaterThanOrEqualTo(0));
      expect(suppress, greaterThan(enable));
      expect(
        src.substring(enable, suppress).contains('loadInterstitial()'),
        isTrue,
      );
    });

    test('Next-Gen Preload API owns fullscreen request timing', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      expect(src.contains('InterstitialAdPreloader.start'), isTrue);
      expect(src.contains('AppOpenAdPreloader.start'), isTrue);
      expect(src.contains('RewardedAdPreloader.start'), isTrue);
      expect(src.contains('preloadBufferSize = 1'), isTrue);
      expect(RegExp(r'\bInterstitialAd\.load\(').hasMatch(src), isFalse);
      expect(RegExp(r'\bAppOpenAd\.load\(').hasMatch(src), isFalse);
      expect(RegExp(r'\bRewardedAd\.load\(').hasMatch(src), isFalse);
      expect(
        src.contains('_restartIosInterstitialPreloader'),
        isFalse,
        reason: 'Destroying the iOS interstitial preloader after every show '
            're-requested the same unit and failed loads in a loop.',
      );
      final String ios = _codeOnly(_read('ios/Runner/SceneDelegate.swift'));
      expect(
        ios.contains('skip native load; Flutter Preload API owns requests'),
        isTrue,
        reason: 'Native iOS must not classic-load App Open / interstitial.',
      );
      expect(RegExp(r'\bAppOpenAd\.load\(').hasMatch(ios), isFalse);
      expect(RegExp(r'\bInterstitialAd\.load\(').hasMatch(ios), isFalse);
    });

    test('a missed App Open dismiss cannot hide ads for the session', () {
      final String ads = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      expect(
        ads.contains('_releaseStuckFullscreenIfHostVisible'),
        isTrue,
        reason: 'Play Internal left presented=true after the first App Open, '
            'which hid the banner and blocked every later full-screen ad.',
      );
      expect(
        ads.contains('presented fullscreen expired'),
        isTrue,
        reason: '_clearStaleFullscreen must expire a confirmed impression, '
            'not keep it forever because onAdDismissed never ran.',
      );
      expect(
        ads.contains('onAndroidActivityResumed'),
        isTrue,
        reason: 'MainActivity.onResume is the signal that AdActivity is gone.',
      );
      final String activity =
          _read('android/app/src/main/kotlin/com/theoccess/currencypro/MainActivity.kt');
      expect(
        activity.contains('activityResumed'),
        isTrue,
        reason: 'Kotlin must ping Dart when MainActivity is visible again.',
      );
    });

    test('banner and native still load while a full-screen ad is up', () {
      final String banner = _codeOnly(_read('lib/core/ads/bottom_ad_slot.dart'));
      final String bannerBuild =
          banner.substring(banner.indexOf('Widget build('));
      expect(
        bannerBuild.indexOf('_load(width)') <
            bannerBuild.indexOf('bannerObscured'),
        isTrue,
        reason: 'If bannerObscured returns before LayoutBuilder _load, the '
            'first App Open leaves the bottom banner empty for the session.',
      );
      final String native = _codeOnly(_read('lib/core/ads/native_ad_card.dart'));
      final String nativeBuild =
          native.substring(native.indexOf('Widget build('));
      expect(
        nativeBuild.indexOf('_ensureLoaded()') <
            nativeBuild.indexOf('overlayAdsHidden'),
        isTrue,
        reason: 'Native must request while overlay-hidden so Rate Alert / '
            'hubs are not empty after the first App Open.',
      );
    });

    test('ads_enabled is a real master switch', () {
      final String src = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      final RegExpMatch? getter = RegExp(
        r'bool get adsMasterEnabled[\s\S]*?\n  bool get interstitialAdsEnabled',
      ).firstMatch(src);
      expect(getter, isNotNull, reason: 'adsMasterEnabled getter is missing.');
      final String body = getter!.group(0)!;
      expect(
        body.contains('kReleaseMode'),
        isFalse,
        reason: 'Debug used to force ads on, so ads_enabled=false did nothing.',
      );
      expect(
        body.contains('||'),
        isFalse,
        reason: 'ORing format flags made ads_enabled=false keep serving ads.',
      );
      expect(
        src.contains('adsMasterEnabled && _remote.bannerAdsEnabled'),
        isTrue,
        reason: 'banner_ads_enabled must be able to hide the bottom banner.',
      );
      final String banner = _codeOnly(_read('lib/core/ads/bottom_ad_slot.dart'));
      expect(
        banner.contains('banner_ads_enabled=false'),
        isTrue,
        reason: 'BottomAdSlot must hide and drop the banner when the flag is off.',
      );
      expect(
        banner.contains('_scheduleDrop()'),
        isTrue,
        reason: 'A loaded banner must be disposed when Remote Config turns it off.',
      );
    });

    test('interstitial wait comes from interstitial_cooldown_ms', () {
      final String rc =
          _codeOnly(_read('lib/core/remote/remote_config_service.dart'));
      expect(
        rc.contains("interstitial_cooldown_ms'"),
        isTrue,
        reason: 'The console key is interstitial_cooldown_ms, not a '
            'hardcoded 10s timer.',
      );
      final String ads = _codeOnly(_read('lib/core/ads/ads_service.dart'));
      expect(
        ads.contains('includeClosedGap: false'),
        isTrue,
        reason: 'The App Open gap must not masquerade as the interstitial '
            'cooldown.',
      );
      final int showed = ads.indexOf(
        'onAdShowedFullScreenContent: (InterstitialAd ad)',
      );
      final int dismissed = ads.indexOf(
        'onAdDismissedFullScreenContent: (InterstitialAd ad)',
      );
      final int stamp = ads.indexOf('_stampInterstitialShown', showed);
      expect(showed, greaterThanOrEqualTo(0));
      expect(dismissed, greaterThan(showed));
      expect(
        stamp,
        greaterThan(dismissed),
        reason: 'interstitial_cooldown_ms must start when the ad is closed, '
            'not when it starts playing.',
      );
      expect(
        rc.contains('interstitialAfterAppOpenSecKey: 0'),
        isTrue,
        reason: 'interstitial_after_app_open_sec must default to 0, not 8/10s.',
      );
      final String ios = _read('ios/Runner/SceneDelegate.swift');
      expect(
        ios.contains('private var cooldown: TimeInterval = 0'),
        isTrue,
        reason: 'iOS App Open must not hardcode a 10s cooldown before RC loads.',
      );
      expect(
        ios.contains('max(3, gapAfterFullscreen)'),
        isFalse,
        reason: 'iOS must not force a 3s wait after a full-screen ad.',
      );
      expect(
        _codeOnly(_read('lib/core/ads/interstitial_policy.dart'))
            .contains('duplicateGuard = Duration.zero'),
        isTrue,
        reason: 'A 2s duplicateGuard waited between interstitials when '
            'interstitial_cooldown_ms was 0.',
      );
    });

    test('Remote Config cooldowns are not remapped', () {
      final String rc =
          _codeOnly(_read('lib/core/remote/remote_config_service.dart'));
      expect(
        rc.contains('appOpenMinIntervalSec >= 60'),
        isFalse,
        reason: 'Values >= 60s were rewritten to 10s, so the console cooldown '
            'never applied.',
      );
      expect(
        _codeOnly(_read('lib/core/ads/ads_service.dart'))
            .contains('!_allowColdStartAppOpen &&'),
        isFalse,
        reason: 'Cold start used to skip app_open_min_interval_sec.',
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
