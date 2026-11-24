import 'package:currency_pro/core/ads/interstitial_policy.dart';
import 'package:currency_pro/core/app_config.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS AdMob units match the App Store AdMob app', () {
    expect(AppConfig.iosAdMobAppId,
        'ca-app-pub-9297250663056879~5715532468');
    expect(AppConfig.iosAppOpenAdUnitId,
        'ca-app-pub-9297250663056879/5823343673');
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
  });

  test('Remote Config knobs are shared by both stores', () {
    expect(RemoteConfigService.defaults.keys, containsAll(<String>[
      RemoteConfigService.adsEnabledKey,
      RemoteConfigService.bannerAdsEnabledKey,
      RemoteConfigService.interstitialAdsEnabledKey,
      RemoteConfigService.nativeAdsEnabledKey,
      RemoteConfigService.appOpenAdsEnabledKey,
      RemoteConfigService.rewardedAdsEnabledKey,
      RemoteConfigService.interstitialMinIntervalSecKey,
      RemoteConfigService.ratesRefreshMinutesKey,
      RemoteConfigService.forceUpdateVersionKey,
      RemoteConfigService.maintenanceModeKey,
    ]));
    expect(RemoteConfigService.defaults[RemoteConfigService.ratesRefreshMinutesKey], 5);
  });

  test('interstitial cooldown and session cap are shared Dart policy', () {
    expect(RemoteConfigService.defaults['interstitial_min_interval_sec'], 0);
    expect(InterstitialPolicy.defaultTimeFloor, Duration.zero);
    expect(InterstitialPolicy.sessionCap, 4);
  });
}
