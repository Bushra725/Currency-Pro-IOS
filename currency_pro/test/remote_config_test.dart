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
    expect(RemoteConfigService.defaults['interstitial_cooldown_ms'], 0);
    expect(RemoteConfigService.defaults['interstitial_min_interval_sec'], 0);
    expect(RemoteConfigService.defaults['interstitial_per_session'], 12);
    expect(RemoteConfigService.defaults['interstitial_ads_enabled'], isTrue);
    expect(RemoteConfigService.defaults['app_open_ads_enabled'], isTrue);
  });

  test('UMP tester knobs default to a visible consent form', () {
    expect(RemoteConfigService.defaults['ump_testers_force_eea'], isTrue);
    expect(RemoteConfigService.defaults['ump_testers_reset'], isTrue);
    expect(RemoteConfigService.defaults['ump_test_device_ids'], '');
    final RemoteConfigService remote = RemoteConfigService();
    expect(remote.umpTestersForceEea, isTrue);
    expect(remote.umpTestersReset, isTrue);
    expect(remote.umpTestDeviceIds, isEmpty);
  });

  test('ump_test_device_ids accepts commas, spaces and newlines', () {
    expect(
      RemoteConfigService.parseIdList(
        ' 2077EF9A63D2B398840261C8221A0C9B, abc;def\nghi  ghi ',
      ),
      <String>['2077EF9A63D2B398840261C8221A0C9B', 'abc', 'def', 'ghi'],
    );
    expect(RemoteConfigService.parseIdList(''), isEmpty);
    expect(RemoteConfigService.parseIdList(' , '), isEmpty);
  });

  test('cooldown_ms under 1000 is treated as seconds', () {
    expect(RemoteConfigService.normalizeCooldownMs(20), 20000);
    expect(RemoteConfigService.normalizeCooldownMs(10000), 10000);
    expect(RemoteConfigService.normalizeCooldownMs(0), 0);
  });

  test('interstitial cooldown uses interstitial_cooldown_ms', () {
    final RemoteConfigService remote = RemoteConfigService();
    expect(remote.interstitialCooldownMs, 0);
    expect(remote.interstitialGap, Duration.zero);
    remote.interstitialCooldownMs = 45000;
    expect(remote.interstitialGap, const Duration(milliseconds: 45000));
    expect(remote.interstitialGap.inSeconds, 45);
  });

  test('interstitial every-N defaults to every screen until a remote key is set', () {
    final RemoteConfigService remote = RemoteConfigService()
      ..interstitialEveryNScreens = 1
      ..interstitialFrequency = 3;
    expect(remote.interstitialEvery, 1);
  });

  test('App Open cooldown of 60s+ is kept, not rewritten to 10s', () {
    final RemoteConfigService remote = RemoteConfigService()
      ..appOpenMinIntervalSec = 90;
    expect(remote.appOpenGap, const Duration(seconds: 90));
  });

  test('console string payloads parse as bool and int', () {
    expect(
      RemoteConfigService.parseRemoteBool('false', fallback: true),
      isFalse,
    );
    expect(
      RemoteConfigService.parseRemoteBool('0', fallback: true),
      isFalse,
    );
    expect(
      RemoteConfigService.parseRemoteBool('true', fallback: false),
      isTrue,
    );
    expect(RemoteConfigService.parseRemoteInt('120', fallback: 0), 120);
    expect(RemoteConfigService.parseRemoteInt('2.0', fallback: 12), 2);
    expect(RemoteConfigService.parseRemoteInt('3', fallback: 12), 3);
    expect(RemoteConfigService.parseRemoteInt('', fallback: 10), 10);
  });

  test('force update only blocks builds below the minimum versionCode', () {
    expect(RemoteConfigService.isForceUpdateRequired(205, 1), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(205, 205), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(213, 1), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(213, 213), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(212, 213), isTrue);
    expect(AppConfig.buildNumber, 306);
  });
}
