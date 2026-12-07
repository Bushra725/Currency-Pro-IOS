import 'package:currency_pro/core/ads/ads_service.dart';
import 'package:currency_pro/core/ads/interstitial_policy.dart';
import 'package:currency_pro/core/app_config.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('store builds request live AdMob units', () {
    expect(AppConfig.useTestAdUnits, isFalse);
    expect(AppConfig.iosUseTestAdUnits, isFalse);
    expect(AdsService.useTestUnits, isFalse);
  });

  test('iOS AdMob units match the App Store AdMob app', () {
    expect(AppConfig.iosAdMobAppId,
        'ca-app-pub-9297250663056879~5715532468');
    expect(AppConfig.iosAppOpenAdUnitId,
        'ca-app-pub-9297250663056879/6676762906');
    expect(AppConfig.iosBannerAdUnitId,
        'ca-app-pub-9297250663056879/2704345416');
    expect(AppConfig.iosBannerAdUnitId2,
        'ca-app-pub-9297250663056879/6459757598');
    expect(AppConfig.iosInterstitialAdUnitId,
        'ca-app-pub-9297250663056879/3151067978');
    expect(AppConfig.iosInterstitialAdUnitId2,
        'ca-app-pub-9297250663056879/9078182078');
    expect(AppConfig.iosNativeAdUnitId,
        'ca-app-pub-9297250663056879/6587750101');
    expect(AppConfig.iosRewardedAdUnitId,
        'ca-app-pub-9297250663056879/6452018735');
    expect(AppConfig.iosRewardedInterstitialAdUnitId,
        'ca-app-pub-9297250663056879/6065005925');
  });

  test('Google sample ad units are never requested', () {
    if (AppConfig.useTestAdUnits) {
      expect(AdsService.useTestUnits, isTrue);
      expect(AdsService.usingDemoUnits, isTrue);
      return;
    }
    expect(AdsService.allowSampleUnitFallback, isFalse);
    expect(AdsService.usingDemoUnits, isFalse);
    expect(
      AdsService.bannerAdUnitId,
      anyOf(
        AppConfig.androidBannerAdUnitId,
        AppConfig.iosBannerAdUnitId,
      ),
    );
    expect(AdsService.bannerAdUnitId, isNot(contains('3940256099942544')));
    expect(AdsService.interstitialAdUnitId, isNot(contains('3940256099942544')));
    expect(AdsService.appOpenAdUnitId, isNot(contains('3940256099942544')));
    expect(AdsService.nativeAdUnitId, isNot(contains('3940256099942544')));
    expect(AdsService.rewardedAdUnitId, isNot(contains('3940256099942544')));
    expect(AdsService.rewardedInterstitialAdUnitId,
        isNot(contains('3940256099942544')));
    expect(AppConfig.androidBannerAdUnitId, isNot(contains('3940256099942544')));
    expect(AppConfig.androidInterstitialAdUnitId,
        isNot(contains('3940256099942544')));
    expect(AppConfig.androidAppOpenAdUnitId, isNot(contains('3940256099942544')));
    expect(AppConfig.androidNativeAdUnitId, isNot(contains('3940256099942544')));
    expect(AppConfig.androidRewardedAdUnitId, isNot(contains('3940256099942544')));
  });

  test('Android AdMob units match the Play AdMob app', () {
    expect(AppConfig.androidAdMobAppId,
        'ca-app-pub-9297250663056879~6205423802');
    expect(AppConfig.androidBannerAdUnitId,
        'ca-app-pub-9297250663056879/1893298457');
    expect(AppConfig.androidInterstitialAdUnitId,
        'ca-app-pub-9297250663056879/4421628563');
    expect(AppConfig.androidRewardedAdUnitId,
        'ca-app-pub-9297250663056879/9482383550');
    expect(AppConfig.androidAppOpenAdUnitId,
        'ca-app-pub-9297250663056879/6954053441');
    expect(AppConfig.androidNativeAdUnitId,
        'ca-app-pub-9297250663056879/6411413373');
  });

  test('iOS and Android both have every AdMob format', () {
    expect(AppConfig.androidAdMobAppId, startsWith('ca-app-pub-'));
    expect(AppConfig.iosAdMobAppId, startsWith('ca-app-pub-'));
    expect(AppConfig.androidBannerAdUnitId, isNotEmpty);
    expect(AppConfig.iosBannerAdUnitId, isNotEmpty);
    expect(AppConfig.androidInterstitialAdUnitId, isNotEmpty);
    expect(AppConfig.iosInterstitialAdUnitId, isNotEmpty);
    expect(AppConfig.androidRewardedAdUnitId, isNotEmpty);
    expect(AppConfig.iosRewardedAdUnitId, isNotEmpty);
    expect(AppConfig.androidRewardedInterstitialAdUnitId, isNotEmpty);
    expect(AppConfig.iosRewardedInterstitialAdUnitId, isNotEmpty);
    expect(AppConfig.androidNativeAdUnitId, isNotEmpty);
    expect(AppConfig.iosNativeAdUnitId, isNotEmpty);
    expect(AppConfig.androidAppOpenAdUnitId, isNotEmpty);
    expect(AppConfig.iosAppOpenAdUnitId, isNotEmpty);
    expect(AppConfig.bannerAdSlotHeight, 50);
    expect(AppConfig.bannerAdMaxHeightDp, 50);
  });

  test('Remote Config knobs are shared by both stores', () {
    expect(RemoteConfigService.defaults.keys, containsAll(<String>[
      RemoteConfigService.adsEnabledKey,
      RemoteConfigService.bannerAdsEnabledKey,
      RemoteConfigService.interstitialAdsEnabledKey,
      RemoteConfigService.nativeAdsEnabledKey,
      RemoteConfigService.appOpenAdsEnabledKey,
      RemoteConfigService.rewardedAdsEnabledKey,
      RemoteConfigService.interstitialCooldownMsKey,
      RemoteConfigService.interstitialMinIntervalSecKey,
      RemoteConfigService.interstitialPerSessionKey,
      RemoteConfigService.ratesRefreshMinutesKey,
      RemoteConfigService.forceUpdateVersionKey,
      RemoteConfigService.maintenanceModeKey,
    ]));
    expect(RemoteConfigService.defaults[RemoteConfigService.ratesRefreshMinutesKey], 5);
  });

  test('interstitial cooldown and session cap are shared Dart policy', () {
    expect(RemoteConfigService.defaults['app_open_min_interval_sec'], 10);
    expect(RemoteConfigService.defaults['interstitial_cooldown_ms'], 0);
    expect(RemoteConfigService.defaults['interstitial_min_interval_sec'], 0);
    expect(InterstitialPolicy.defaultTimeFloor, Duration.zero);
    expect(InterstitialPolicy.defaultSessionCap, 12);
    expect(
      RemoteConfigService.defaults[RemoteConfigService.interstitialPerSessionKey],
      12,
    );
  });
}
