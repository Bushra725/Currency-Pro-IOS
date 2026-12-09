import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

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
  static const String interstitialCooldownMsKey = 'interstitial_cooldown_ms';
  static const String interstitialMinIntervalSecKey =
      'interstitial_min_interval_sec';
  static const String interstitialFrequencyKey = 'interstitial_frequency';
  static const String interstitialPerSessionKey = 'interstitial_per_session';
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
  // UMP (GDPR consent form) testing knobs. Debug, TestFlight and sandbox
  // builds only — App Store builds always use the real geography.
  static const String umpTestersForceEeaKey = 'ump_testers_force_eea';
  static const String umpTestersResetKey = 'ump_testers_reset';
  static const String umpTestDeviceIdsKey = 'ump_test_device_ids';

  static const Map<String, Object> defaults = <String, Object>{
    umpTestersForceEeaKey: true,
    umpTestersResetKey: true,
    umpTestDeviceIdsKey: '',
    adsEnabledKey: true,
    bannerAdsEnabledKey: true,
    interstitialAdsEnabledKey: true,
    nativeAdsEnabledKey: true,
    appOpenAdsEnabledKey: true,
    rewardedAdsEnabledKey: true,
    interstitialCooldownMsKey: 0,
    interstitialMinIntervalSecKey: 0,
    interstitialFrequencyKey: 3,
    interstitialPerSessionKey: 12,
    appOpenMinIntervalSecKey: 10,
    appOpenMinBackgroundSecKey: 2,
    appOpenResumeEnabledKey: true,
    interstitialEveryNScreensKey: 1,
    interstitialAfterAppOpenSecKey: 0,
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
  int interstitialCooldownMs = 0;
  int interstitialMinIntervalSec = 0;
  int interstitialFrequency = 3;
  int interstitialPerSession = 12;
  int appOpenMinIntervalSec = 10;
  int appOpenMinBackgroundSec = 2;
  bool appOpenResumeEnabled = true;
  int interstitialEveryNScreens = 1;
  int interstitialAfterAppOpenSec = 0;
  int rewardedAdFreeMinutes = 60;
  bool pushEnabled = true;
  int forceUpdateVersion = 1;
  int ratesRefreshMinutes = 5;
  bool maintenanceMode = false;
  String maintenanceMessage = "We'll be back soon.";

  /// Testers (debug / TestFlight / Play & App Store sandbox) get the EEA
  /// consent form regardless of their real location.
  bool umpTestersForceEea = true;

  /// Testers see the consent form again on every launch.
  bool umpTestersReset = true;

  /// UMP hashed test device IDs (comma / space separated) so the forced
  /// geography applies on physical devices. The UMP SDK prints each
  /// device's ID in the console on first `requestConsentInfoUpdate`.
  List<String> umpTestDeviceIds = const <String>[];

  bool get needsForceUpdate =>
      isForceUpdateRequired(AppConfig.buildNumber, forceUpdateVersion);

  bool get blocksApp => maintenanceMode || needsForceUpdate;

  Duration get rateFreshness => Duration(
        minutes: ratesRefreshMinutes.clamp(1, 1440),
      );

  bool _cooldownMsRemote = false;

  /// Cooldown between two interstitials. Driven only by Firebase
  /// `interstitial_cooldown_ms` (milliseconds). 0 = no wait.
  Duration get interstitialGap => Duration(
        milliseconds: interstitialCooldownMs.clamp(0, 3600000),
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

  bool _everyNScreensRemote = false;
  bool _frequencyRemote = false;

  /// Show an interstitial on every Nth eligible screen open.
  /// `interstitial_every_n_screens` wins when published; otherwise
  /// `interstitial_frequency` (older name). In-app default is every screen.
  int get interstitialEvery {
    if (_everyNScreensRemote) {
      return interstitialEveryNScreens.clamp(1, 50);
    }
    if (_frequencyRemote) {
      return interstitialFrequency.clamp(1, 50);
    }
    return 1;
  }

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
          fetchTimeout: const Duration(minutes: 1),
          // Zero so a console publish is on the next launch. Realtime
          // [onConfigUpdated] still applies while the app stays open.
          // Do not use the sample 1h / 5min interval — that hid ads_enabled
          // and interstitial_cooldown_ms during testing.
          minimumFetchInterval: Duration.zero,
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
        'ads_enabled=$adsEnabled '
        'banner=$bannerAdsEnabled interstitial=$interstitialAdsEnabled '
        'native=$nativeAdsEnabled appOpen=$appOpenAdsEnabled '
        'interstitial_cooldown_ms=$interstitialCooldownMs '
        '(${interstitialGap.inSeconds}s) '
        'app_open_min_interval_sec=$appOpenMinIntervalSec '
        'app_open_min_background_sec=$appOpenMinBackgroundSec '
        'interstitial_after_app_open_sec=$interstitialAfterAppOpenSec '
        'interstitial_per_session=$interstitialPerSession '
        'interstitial_every_n=$interstitialEvery '
        'rewarded=$rewardedAdsEnabled push=$pushEnabled',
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
          'ads_enabled=$adsEnabled '
          'interstitial_cooldown_ms=$interstitialCooldownMs '
          '(${interstitialGap.inSeconds}s) '
          'interstitial_per_session=$interstitialPerSession '
          'app_open_min_interval_sec=$appOpenMinIntervalSec',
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
    interstitialCooldownMs = _remoteInt(rc, interstitialCooldownMsKey, 0);
    _cooldownMsRemote = _isRemote(rc, interstitialCooldownMsKey);
    if (_cooldownMsRemote) {
      final int raw = interstitialCooldownMs;
      interstitialCooldownMs = normalizeCooldownMs(raw);
      if (interstitialCooldownMs != raw) {
        debugPrint(
          '[RC] interstitial_cooldown_ms=$raw looks like seconds; '
          'using ${interstitialCooldownMs}ms',
        );
      }
    }
    interstitialMinIntervalSec =
        _remoteInt(rc, interstitialMinIntervalSecKey, 0);
    interstitialFrequency = _remoteInt(rc, interstitialFrequencyKey, 3);
    _frequencyRemote = _isRemote(rc, interstitialFrequencyKey);
    interstitialPerSession = _remoteInt(rc, interstitialPerSessionKey, 12);
    interstitialEveryNScreens = _remoteInt(rc, interstitialEveryNScreensKey, 1);
    _everyNScreensRemote = _isRemote(rc, interstitialEveryNScreensKey);
    appOpenMinIntervalSec = _remoteInt(rc, appOpenMinIntervalSecKey, 10);
    appOpenMinBackgroundSec = _remoteInt(rc, appOpenMinBackgroundSecKey, 2);
    appOpenResumeEnabled = _remoteBool(rc, appOpenResumeEnabledKey, true);
    interstitialAfterAppOpenSec =
        _remoteInt(rc, interstitialAfterAppOpenSecKey, 0);
    rewardedAdFreeMinutes = _remoteInt(rc, rewardedAdFreeMinutesKey, 60);
    pushEnabled = _remoteBool(rc, pushEnabledKey, true);
    forceUpdateVersion = _remoteInt(rc, forceUpdateVersionKey, 1);
    ratesRefreshMinutes = _remoteInt(rc, ratesRefreshMinutesKey, 5);
    maintenanceMode = _remoteBool(rc, maintenanceModeKey, false);
    final String message = rc.getString(maintenanceMessageKey);
    if (message.trim().isNotEmpty) maintenanceMessage = message;
    umpTestersForceEea = _remoteBool(rc, umpTestersForceEeaKey, true);
    umpTestersReset = _remoteBool(rc, umpTestersResetKey, true);
    umpTestDeviceIds = parseIdList(rc.getString(umpTestDeviceIdsKey));
  }

  /// "id1, id2 id3\nid4" → ["id1", "id2", "id3", "id4"].
  @visibleForTesting
  static List<String> parseIdList(String raw) {
    final Set<String> ids = <String>{};
    for (final String part in raw.split(RegExp(r'[,\s;]+'))) {
      final String id = part.trim();
      if (id.isNotEmpty) ids.add(id);
    }
    return List<String>.unmodifiable(ids);
  }

  static bool _isRemote(FirebaseRemoteConfig rc, String key) =>
      rc.getValue(key).source == ValueSource.valueRemote;

  /// Console Number, String ("30"), or a default from [setDefaults].
  /// Prefer the string form, then [RemoteConfigValue.asInt] — an empty
  /// string used to make every cooldown fall back to the in-app default.
  static int _remoteInt(FirebaseRemoteConfig rc, String key, int fallback) {
    final RemoteConfigValue value = rc.getValue(key);
    if (value.source == ValueSource.valueStatic) return fallback;
    return parseRemoteInt(value.asString(), fallback: value.asInt());
  }

  /// Console Boolean, String ("false" / "0"), or a default from [setDefaults].
  /// Firebase Boolean `false` often has an empty `asString()`, which used
  /// to hit [parseRemoteBool]'s fallback and keep the flag ON — that is
  /// why `banner_ads_enabled=false` (and the other bools) did nothing.
  static bool _remoteBool(
    FirebaseRemoteConfig rc,
    String key,
    bool fallback,
  ) {
    final RemoteConfigValue value = rc.getValue(key);
    if (value.source == ValueSource.valueStatic) return fallback;
    final String raw = value.asString().trim();
    if (raw.isNotEmpty) {
      final String v = raw.toLowerCase();
      const Set<String> off = <String>{'false', '0', 'no', 'off', 'f', 'n'};
      const Set<String> on = <String>{'true', '1', 'yes', 'on', 't', 'y'};
      if (off.contains(v)) return false;
      if (on.contains(v)) return true;
    }
    return value.asBool();
  }

  /// Parses a Remote Config string/number/bool payload.
  @visibleForTesting
  static bool parseRemoteBool(String raw, {required bool fallback}) {
    final String v = raw.trim().toLowerCase();
    if (v.isEmpty) return fallback;
    const Set<String> off = <String>{'false', '0', 'no', 'off', 'f', 'n'};
    const Set<String> on = <String>{'true', '1', 'yes', 'on', 't', 'y'};
    if (off.contains(v)) return false;
    if (on.contains(v)) return true;
    return fallback;
  }

  /// Values below 1000 on an `_ms` key are treated as seconds.
  @visibleForTesting
  static int normalizeCooldownMs(int raw) {
    if (raw > 0 && raw < 1000) return raw * 1000;
    return raw.clamp(0, 3600000);
  }

  /// Parses a Remote Config number that may have been stored as a string.
  @visibleForTesting
  static int parseRemoteInt(String raw, {required int fallback}) {
    final String v = raw.trim();
    if (v.isEmpty) return fallback;
    return int.tryParse(v) ?? double.tryParse(v)?.round() ?? fallback;
  }
}
