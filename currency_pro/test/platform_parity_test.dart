import 'package:currency_pro/core/app_config.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
}
