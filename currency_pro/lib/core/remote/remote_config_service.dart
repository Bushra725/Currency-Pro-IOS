import 'dart:async';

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
  // Cooldowns (seconds) and ad pacing. Same keys drive Android (Dart) and
  // iOS (native App Open presenter, synced over the ads channel).
  static const String appOpenMinIntervalSecKey = 'app_open_min_interval_sec';
  static const String appOpenMinBackgroundSecKey =
      'app_open_min_background_sec';
  static const String appOpenResumeEnabledKey = 'app_open_resume_enabled';
  static const String interstitialEveryNScreensKey =
      'interstitial_every_n_screens';
  static const String interstitialAfterAppOpenSecKey =
      'interstitial_after_app_open_sec';
  static const String rewardedAdFreeMinutesKey = 'rewarded_ad_free_minutes';
  static const String pushEnabledKey = 'push_enabled';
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
    interstitialMinIntervalSecKey: 0,
    interstitialFrequencyKey: 3,
    appOpenMinIntervalSecKey: 10,
    appOpenMinBackgroundSecKey: 2,
    appOpenResumeEnabledKey: true,
    interstitialEveryNScreensKey: 1,
    interstitialAfterAppOpenSecKey: 8,
    rewardedAdFreeMinutesKey: 60,
    pushEnabledKey: true,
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
  int interstitialMinIntervalSec = 0;
  int interstitialFrequency = 3;
  int appOpenMinIntervalSec = 10;
  int appOpenMinBackgroundSec = 2;
  bool appOpenResumeEnabled = true;
  int interstitialEveryNScreens = 1;
  int interstitialAfterAppOpenSec = 8;
  int rewardedAdFreeMinutes = 60;
  bool pushEnabled = true;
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

  /// Cooldown between two interstitials. App default is 0 so Firebase
  /// `interstitial_min_interval_sec` is the only wait (0–3600s).
  Duration get interstitialGap => Duration(
        seconds: interstitialMinIntervalSec.clamp(0, 3600),
      );

  /// Cooldown between two App Open ads.
  Duration get appOpenGap => Duration(
        seconds: appOpenMinIntervalSec.clamp(0, 86400),
      );

  /// How long the app must have been in the background before returning
  /// shows an App Open ad. Stops ads after a quick app switch.
  Duration get appOpenMinBackground => Duration(
        seconds: appOpenMinBackgroundSec.clamp(0, 3600),
      );

  /// No interstitial this soon after an App Open ad (and the reverse).
  Duration get gapAfterAppOpen => Duration(
        seconds: interstitialAfterAppOpenSec.clamp(0, 3600),
      );

  /// Show an interstitial on every Nth eligible screen change.
  int get interstitialEvery => interstitialEveryNScreens.clamp(1, 50);

  /// Ad-free time after watching a rewarded video.
  Duration get rewardedAdFree => Duration(
        minutes: rewardedAdFreeMinutes.clamp(1, 1440),
      );

  static bool isForceUpdateRequired(int buildNumber, int minimum) =>
      buildNumber < minimum;

  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  StreamSubscription<RemoteConfigUpdate>? _updates;
  bool fetchSucceeded = false;
  String? lastFetchError;

  Future<void> load({bool force = false}) async {
    if (!_supported) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      final FirebaseRemoteConfig rc = FirebaseRemoteConfig.instance;
      await rc.ensureInitialized();
      await rc.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 30),
          minimumFetchInterval: force || !kReleaseMode
              ? Duration.zero
              : const Duration(minutes: 5),
        ),
      );
      await rc.setDefaults(defaults);
      bool activated = false;
      try {
        activated = await rc.fetchAndActivate();
        fetchSucceeded =
            rc.lastFetchStatus == RemoteConfigFetchStatus.success;
        lastFetchError = fetchSucceeded
            ? null
            : rc.lastFetchStatus.toString();
      } catch (e) {
        lastFetchError = '$e';
        debugPrint('Remote Config fetch failed: $e');
        try {
          activated = await rc.activate();
        } catch (_) {}
      }
      _read(rc);
      debugPrint(
        '[RC] status=${rc.lastFetchStatus} activated=$activated '
        'last=${rc.lastFetchTime} '
        'interstitial_min_interval_sec=$interstitialMinIntervalSec '
        'ads=$adsEnabled banner=$bannerAdsEnabled '
        'interstitial=$interstitialAdsEnabled native=$nativeAdsEnabled '
        'appOpen=$appOpenAdsEnabled',
      );
      AppAnalytics.remoteConfig(
        maintenance: maintenanceMode,
        forceUpdate: forceUpdateVersion,
      );
      _listenForUpdates(rc);
      notifyListeners();
    } catch (e) {
      lastFetchError = '$e';
      debugPrint('Remote Config skipped: $e');
    }
  }

  void _listenForUpdates(FirebaseRemoteConfig rc) {
    _updates ??= rc.onConfigUpdated.listen((RemoteConfigUpdate event) async {
      try {
        await rc.activate();
        _read(rc);
        fetchSucceeded = true;
        lastFetchError = null;
        debugPrint(
          '[RC] realtime update keys=${event.updatedKeys} '
          'interstitial_min_interval_sec=$interstitialMinIntervalSec',
        );
        notifyListeners();
      } catch (e) {
        debugPrint('Remote Config realtime update failed: $e');
      }
    });
  }

  void _read(FirebaseRemoteConfig rc) {
    adsEnabled = _remoteBool(rc, adsEnabledKey, true);
    bannerAdsEnabled = _remoteBool(rc, bannerAdsEnabledKey, true);
    interstitialAdsEnabled = _remoteBool(rc, interstitialAdsEnabledKey, true);
    nativeAdsEnabled = _remoteBool(rc, nativeAdsEnabledKey, true);
    appOpenAdsEnabled = _remoteBool(rc, appOpenAdsEnabledKey, true);
    rewardedAdsEnabled = _remoteBool(rc, rewardedAdsEnabledKey, true);
    interstitialMinIntervalSec =
        _remoteInt(rc, interstitialMinIntervalSecKey, 0);
    interstitialFrequency = _remoteInt(rc, interstitialFrequencyKey, 3);
    appOpenMinIntervalSec = _remoteInt(rc, appOpenMinIntervalSecKey, 10);
    // Old console default was 60s, which made App Open look broken.
    if (appOpenMinIntervalSec >= 60) {
      appOpenMinIntervalSec = 10;
    }
    appOpenMinBackgroundSec = _remoteInt(rc, appOpenMinBackgroundSecKey, 2);
    appOpenResumeEnabled = _remoteBool(rc, appOpenResumeEnabledKey, true);
    interstitialEveryNScreens = _remoteInt(rc, interstitialEveryNScreensKey, 1);
    interstitialAfterAppOpenSec =
        _remoteInt(rc, interstitialAfterAppOpenSecKey, 8);
    rewardedAdFreeMinutes = _remoteInt(rc, rewardedAdFreeMinutesKey, 60);
    pushEnabled = _remoteBool(rc, pushEnabledKey, true);
    forceUpdateVersion = rc.getInt(forceUpdateVersionKey);
    ratesRefreshMinutes = rc.getInt(ratesRefreshMinutesKey);
    maintenanceMode = rc.getBool(maintenanceModeKey);
    final String message = rc.getString(maintenanceMessageKey);
    if (message.trim().isNotEmpty) maintenanceMessage = message;
  }

  /// Same as [_remoteBool] for numbers: a key that is missing in the console
  /// keeps the in-app default instead of becoming 0.
  static int _remoteInt(FirebaseRemoteConfig rc, String key, int fallback) {
    final RemoteConfigValue value = rc.getValue(key);
    if (value.source != ValueSource.valueRemote) return fallback;
    return value.asInt();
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
