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
    expect(RemoteConfigService.defaults['interstitial_min_interval_sec'], 30);
  });

  test('force update only blocks builds below the minimum versionCode', () {
    expect(RemoteConfigService.isForceUpdateRequired(191, 1), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(191, 191), isFalse);
    expect(RemoteConfigService.isForceUpdateRequired(190, 191), isTrue);
    expect(AppConfig.buildNumber, 191);
  });
}
