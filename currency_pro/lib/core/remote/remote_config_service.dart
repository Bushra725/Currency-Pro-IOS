import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

import '../analytics/app_analytics.dart';
import '../app_config.dart';

/// Firebase Remote Config knobs. Console values only apply after [load].
class RemoteConfigService extends ChangeNotifier {
  RemoteConfigService();

  static const String adsEnabledKey = 'ads_enabled';
  static const String bannerAdsEnabledKey = 'banner_ads_enabled';
  static const String interstitialAdsEnabledKey = 'interstitial_ads_enabled';
  static const String nativeAdsEnabledKey = 'native_ads_enabled';
  static const String appOpenAdsEnabledKey = 'app_open_ads_enabled';
  static const String rewardedAdsEnabledKey = 'rewarded_ads_enabled';
  static const String interstitialMinIntervalSecKey =
      'interstitial_min_interval_sec';
  static const String interstitialFrequencyKey = 'interstitial_frequency';
  static const String forceUpdateVersionKey = 'force_update_version';
  static const String ratesRefreshMinutesKey = 'rates_refresh_minutes';
  static const String maintenanceModeKey = 'maintenance_mode';
  static const String maintenanceMessageKey = 'maintenance_message';

  static const Map<String, Object> defaults = <String, Object>{
    adsEnabledKey: true,
    bannerAdsEnabledKey: true,
    interstitialAdsEnabledKey: true,
    nativeAdsEnabledKey: true,
    appOpenAdsEnabledKey: true,
    rewardedAdsEnabledKey: true,
    interstitialMinIntervalSecKey: 30,
    interstitialFrequencyKey: 3,
    forceUpdateVersionKey: 1,
    ratesRefreshMinutesKey: 5,
    maintenanceModeKey: false,
    maintenanceMessageKey: "We'll be back soon.",
  };

  bool adsEnabled = true;
  bool bannerAdsEnabled = true;
  bool interstitialAdsEnabled = true;
  bool nativeAdsEnabled = true;
  bool appOpenAdsEnabled = true;
  bool rewardedAdsEnabled = true;
  int interstitialMinIntervalSec = 30;
  int interstitialFrequency = 3;
  int forceUpdateVersion = 1;
  int ratesRefreshMinutes = 5;
  bool maintenanceMode = false;
  String maintenanceMessage = "We'll be back soon.";

  bool get needsForceUpdate =>
      isForceUpdateRequired(AppConfig.buildNumber, forceUpdateVersion);

  bool get blocksApp => maintenanceMode || needsForceUpdate;

  Duration get rateFreshness => Duration(
        minutes: ratesRefreshMinutes.clamp(1, 1440),
      );

  Duration get interstitialGap => Duration(
        seconds: interstitialMinIntervalSec.clamp(30, 3600),
      );

  static bool isForceUpdateRequired(int buildNumber, int minimum) =>
      buildNumber < minimum;

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> load() async {
    if (!_supported) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      final FirebaseRemoteConfig rc = FirebaseRemoteConfig.instance;
      await rc.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 8),
          minimumFetchInterval:
              kReleaseMode ? const Duration(hours: 1) : Duration.zero,
        ),
      );
      await rc.setDefaults(defaults);
      await rc.fetchAndActivate().timeout(const Duration(seconds: 8));
      _read(rc);
      AppAnalytics.remoteConfig(
        maintenance: maintenanceMode,
        forceUpdate: forceUpdateVersion,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('Remote Config skipped: $e');
    }
  }

  void _read(FirebaseRemoteConfig rc) {
    adsEnabled = _remoteBool(rc, adsEnabledKey, true);
    bannerAdsEnabled = _remoteBool(rc, bannerAdsEnabledKey, true);
    interstitialAdsEnabled = _remoteBool(rc, interstitialAdsEnabledKey, true);
    nativeAdsEnabled = _remoteBool(rc, nativeAdsEnabledKey, true);
    appOpenAdsEnabled = _remoteBool(rc, appOpenAdsEnabledKey, true);
    rewardedAdsEnabled = _remoteBool(rc, rewardedAdsEnabledKey, true);
    interstitialMinIntervalSec = rc.getInt(interstitialMinIntervalSecKey);
    interstitialFrequency = rc.getInt(interstitialFrequencyKey);
    forceUpdateVersion = rc.getInt(forceUpdateVersionKey);
    ratesRefreshMinutes = rc.getInt(ratesRefreshMinutesKey);
    maintenanceMode = rc.getBool(maintenanceModeKey);
    final String message = rc.getString(maintenanceMessageKey);
    if (message.trim().isNotEmpty) maintenanceMessage = message;
  }

  /// Missing Remote Config keys must stay on the in-app default. `getBool`
  /// returns false for an unset key, which was turning app-open ads off.
  static bool _remoteBool(
    FirebaseRemoteConfig rc,
    String key,
    bool fallback,
  ) {
    final RemoteConfigValue value = rc.getValue(key);
    if (value.source != ValueSource.valueRemote) return fallback;
    return value.asBool();
  }
}
