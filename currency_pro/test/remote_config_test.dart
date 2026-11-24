import 'package:currency_pro/core/app_config.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('in-app defaults match the Firebase Remote Config keys', () {
    expect(RemoteConfigService.defaults['ads_enabled'], isTrue);
    expect(RemoteConfigService.defaults['banner_ads_enabled'], isTrue);
    expect(RemoteConfigService.defaults['interstitial_ads_enabled'], isTrue);
    expect(RemoteConfigService.defaults['force_update_version'], 1);
    expect(RemoteConfigService.defaults['rates_refresh_minutes'], 5);
    expect(RemoteConfigService.defaults['maintenance_mode'], isFalse);
    expect(RemoteConfigService.defaults['interstitial_min_interval_sec'], 0);
    expect(RemoteConfigService.defaults['interstitial_ads_enabled'], isTrue);
    expect(RemoteConfigService.defaults['app_open_ads_enabled'], isTrue);
  });

  test('interstitial cooldown uses the Remote Config seconds', () {
    final RemoteConfigService remote = RemoteConfigService();
    expect(remote.interstitialMinIntervalSec, 30);
    expect(remote.interstitialGap, const Duration(seconds: 30));
    remote.interstitialMinIntervalSec = 75;
    expect(remote.interstitialGap, const Duration(seconds: 75));
  });

  test('force update only blocks builds below the minimum versionCode', () {
    expect(RemoteConfigService.isForceUpdateRequired(205, 1), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(205, 205), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(209, 1), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(209, 209), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(208, 209), isTrue);
    expect(AppConfig.buildNumber, 209);
