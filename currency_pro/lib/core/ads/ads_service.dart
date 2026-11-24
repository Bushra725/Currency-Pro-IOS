import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../analytics/adjust_analytics.dart';
import '../analytics/app_analytics.dart';
import '../app_config.dart';
import '../remote/remote_config_service.dart';
import '../utils/store_environment.dart';
import '../../data/services/prefs_service.dart';
import 'interstitial_policy.dart';
import 'ios_tracking.dart';

/// Loads every AdMob format used in the published app.
class AdsService extends ChangeNotifier {
  AdsService(this._prefs, {RemoteConfigService? remote})
      : _remote = remote ?? RemoteConfigService() {
    final int until = _prefs.getInt(PrefsService.kAdsFreeUntil) ?? 0;
    if (until > 0) {
      _adsFreeUntil = DateTime.fromMillisecondsSinceEpoch(until);
    }
    // App Open and interstitial cooldowns both survive restarts so the
    // Remote Config gap cannot be bypassed by killing the process.
    _lastAppOpenAt = _readStamp(PrefsService.kLastAppOpenAt);
    _lastInterstitialAt = _readStamp(PrefsService.kLastInterstitialAt);
    if (_lastInterstitialAt != null) {
      _interstitialPolicy.seedLastShown(_lastInterstitialAt!);
    }
    _syncInterstitialFloor();
    _remote.addListener(_onRemoteChanged);
  }

  final PrefsService _prefs;
  final RemoteConfigService _remote;

  BannerAd? _banner;
  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;
  RewardedInterstitialAd? _rewardedInterstitial;
  AppOpenAd? _appOpen;

  bool _loadingBanner = false;
  bool _loadingInterstitial = false;
  bool _loadingRewarded = false;
  bool _loadingRewardedInterstitial = false;
  bool _loadingAppOpen = false;
  bool _fullscreenFlag = false;
  DateTime? _lastFullscreenClosedAt;

  /// True while any full-screen ad (interstitial, rewarded, App Open) is up.
  /// iOS's native App Open presenter is told too, so it never stacks an
  /// App Open on top of an interstitial (e.g. after an ad click returns).
  bool get _showingFullscreen => _fullscreenFlag;
  DateTime? _fullscreenSetAt;
  bool _fullscreenPresented = false;
  set _showingFullscreen(bool value) {
    if (_fullscreenFlag == value) return;
    _fullscreenFlag = value;
    if (value) {
      _fullscreenSetAt = DateTime.now();
    } else {
      _lastFullscreenClosedAt = DateTime.now();
      _fullscreenSetAt = null;
      _fullscreenPresented = false;
    }
    if (!_android) unawaited(_iosInvoke('setFullscreenBusy', value));
  }

  /// Minimum gap between any two full-screen ads so they never stack.
  Duration get _fullscreenGap => _remote.gapAfterAppOpen;

  /// App Open can leave this flag stuck if the SDK never dismisses. Never
  /// clear it while a show callback has confirmed an ad is on screen —
  /// that would let the next format overlap.
  void _clearStaleFullscreen() {
    if (!_fullscreenFlag) return;
    if (_fullscreenPresented) return;
    final DateTime? setAt = _fullscreenSetAt;
    if (setAt == null ||
        DateTime.now().difference(setAt) > const Duration(seconds: 6)) {
      debugPrint('[Inter] clearing stale fullscreen flag');
      _showingFullscreen = false;
    }
  }

  /// True when another full-screen ad is up, or one just closed.
  @visibleForTesting
  static bool fullscreenWouldOverlap({
    required bool showing,
    required DateTime? lastAt,
    required DateTime now,
    required Duration gap,
  }) {
    if (showing) return true;
    if (lastAt == null) return false;
    return now.difference(lastAt) < gap;
  }

  bool _wouldOverlapNow({
    bool includeInterstitialLock = true,
    bool includeAppOpenLock = true,
  }) {
    _clearStaleFullscreen();
    return fullscreenWouldOverlap(
      showing: _showingFullscreen ||
          (includeAppOpenLock && _appOpenShowLock) ||
          (includeInterstitialLock && _interstitialShowLock),
      lastAt: _lastFullscreenAt ?? _lastFullscreenClosedAt,
      now: DateTime.now(),
      gap: _fullscreenGap,
    );
  }
  bool _initialized = false;
  Future<void>? _initFuture;
  bool _failed = false;
  bool _enabled = false;
  int _featureExits = 0;
  int _screenChangesSinceAd = 0;
  final InterstitialPolicy _interstitialPolicy = InterstitialPolicy();

  /// Wait between two interstitial shows. Driven by Remote Config
  /// `interstitial_min_interval_sec` (0–3600s). App default is 0.
  Duration get interstitialCooldown => _remote.interstitialGap;

  void _syncInterstitialFloor() {
    _interstitialPolicy.timeFloor = interstitialCooldown;
  }

  int get interstitialCooldownRemainingSec =>
      cooldownLeft(_lastInterstitialAt, interstitialCooldown);

  int get interstitialShownThisSession => _interstitialPolicy.shownThisSession;

  InterstitialPlacement? _offeredPlacement;
  int _interstitialRetries = 0;
  int _appOpenRetries = 0;
  DateTime? _lastFullscreenAt;
  DateTime? _lastInterstitialAt;
  DateTime? _lastAppOpenAt;
  DateTime? _adsFreeUntil;
  DateTime? _backgroundedAt;
  bool _coldStartOffered = false;
  bool _homeReady = false;
  DateTime? _lastResumeAttempt;
  bool _appOpenRequested = false;
  DateTime? _appOpenRequestedAt;

  /// An App Open request is only valid for a few seconds: the ad must appear
  /// right at launch / return, never later in the middle of a screen
  /// (that would be an unexpected ad under AdMob policy).
  /// Kept long enough that a load started at splash can still present after
  /// onboarding, without popping up minutes later.
  static const Duration _appOpenRequestWindow = Duration(seconds: 60);

  bool get _pendingAppOpenShow {
    if (!_appOpenRequested) return false;
    // An in-flight present must not expire while we wait for the SDK.
    if (_appOpenShowLock) return true;
    final DateTime? at = _appOpenRequestedAt;
    if (at == null) return false;
    return DateTime.now().difference(at) <= _appOpenRequestWindow;
  }

  set _pendingAppOpenShow(bool value) {
    _appOpenRequested = value;
    _appOpenRequestedAt = value ? DateTime.now() : null;
  }
  bool _pendingInterstitialShow = false;
  DateTime? _pendingInterstitialAt;

  /// A queued interstitial may only appear right after the screen change
  /// that asked for it. Showing it later, in the middle of a screen, is an
  /// "unexpected interstitial" under AdMob policy.
  static const Duration _pendingInterstitialWindow = Duration(seconds: 20);

  void _queueInterstitial() {
    _pendingInterstitialShow = true;
    _pendingInterstitialAt = DateTime.now();
  }

  bool get _pendingInterstitialFresh {
    if (!_pendingInterstitialShow) return false;
    final DateTime? at = _pendingInterstitialAt;
    if (at == null ||
        DateTime.now().difference(at) > _pendingInterstitialWindow) {
      _pendingInterstitialShow = false;
      return false;
    }
    return true;
  }
  bool _interstitialShowLock = false;
  bool _seenAppBackground = false;
  bool _appOpenShowLock = false;
  Completer<AppOpenAd?>? _appOpenReady;
  StreamSubscription<AppState>? _appStateSub;

  bool _sampleFallback = false;
  bool _sdkReady = false;
  int _lastBannerWidth = 320;
  int? _pendingBannerWidth;
  static bool _iosBannerSecondary = false;
  static int _iosInterstitialSlot = 0;

  BannerAd? get banner => adsMuted ? null : _banner;
  bool get isReady => banner != null;
  bool get sdkReady => _sdkReady;
  bool get failed => _failed;
  bool get isLoadingBanner => _loadingBanner;
  bool get interstitialReady => _interstitial != null;
  bool get rewardedReady => _rewarded != null;
  bool get usingSampleAds => _sampleFallback;

  bool _premium = false;

  /// Premium removes every ad placement, not only the temporary reward.
  void setPremium(bool value) {
    if (_premium == value) return;
    _premium = value;
    if (value) {
      _clearLoadedAds();
    } else {
      _reloadAfterUnmute();
    }
    unawaited(_syncIosMuted());
    notifyListeners();
  }

  void _clearLoadedAds() {
    _banner?.dispose();
    _banner = null;
    _interstitial?.dispose();
    _interstitial = null;
    _rewarded?.dispose();
    _rewarded = null;
    _rewardedInterstitial?.dispose();
    _rewardedInterstitial = null;
    _appOpen?.dispose();
    _appOpen = null;
    _loadingBanner = false;
    _loadingInterstitial = false;
    _loadingRewarded = false;
    _loadingRewardedInterstitial = false;
    _loadingAppOpen = false;
    _interstitialRetries = 0;
    _appOpenRetries = 0;
    _failed = false;
  }

  void _reloadAfterUnmute() {
    if (!isSupported) return;
    unawaited(_reloadAfterUnmuteAsync());
  }

  Future<void> _reloadAfterUnmuteAsync() async {
    if (!_sdkReady) {
      await initialize();
    }
    if (adsMuted || !isSupported) return;
    _enabled = true;
    _interstitialRetries = 0;
    _appOpenRetries = 0;
    _failed = false;
    // Banner width comes from [BottomAdSlot] after unmute; preload the
    // full-screen units so the next return / resume is not an empty wait.
    unawaited(loadInterstitial());
    unawaited(loadRewarded());
    unawaited(loadRewardedInterstitial());
    unawaited(loadAppOpen());
    notifyListeners();
  }

  /// Master switch. Debug always serves ads. In release, `ads_enabled=false`
  /// only kills ads when every format flag is also off — a lone false master
  /// with interstitial/app-open still true is treated as a console mistake.
  bool get adsMasterEnabled {
    if (!kReleaseMode) return true;
    if (_remote.adsEnabled) return true;
    return _remote.bannerAdsEnabled ||
        _remote.interstitialAdsEnabled ||
        _remote.nativeAdsEnabled ||
        _remote.appOpenAdsEnabled ||
        _remote.rewardedAdsEnabled;
  }

  bool get bannerAdsEnabled => adsMasterEnabled && _remote.bannerAdsEnabled;
  bool get interstitialAdsEnabled =>
      adsMasterEnabled && _remote.interstitialAdsEnabled;
  bool get nativeAdsEnabled => adsMasterEnabled && _remote.nativeAdsEnabled;
  bool get appOpenAdsEnabled => adsMasterEnabled && _remote.appOpenAdsEnabled;
  bool get rewardedAdsEnabled => adsMasterEnabled && _remote.rewardedAdsEnabled;

  bool get adsMuted {
    if (!adsMasterEnabled) return true;
    if (_premium) return true;
    final DateTime? until = _adsFreeUntil;
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _adsFreeUntil = null;
    return false;
  }

  Duration get adsFreeRemaining {
    final DateTime? until = _adsFreeUntil;
    if (until == null) return Duration.zero;
    final Duration left = until.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// After a live-unit no-fill (sideloaded / new app), Google sample units
  /// keep the slots filled. Live units are always tried first.
  static bool _forceSample = false;

  /// iOS always requests the live AdMob units from App Config first.
  /// Google sample ads are only a no-fill fallback (`_forceSample`).
  /// Android debug / tester builds still start on sample units so slots fill.
  static bool get _useSampleAds {
    if (_forceSample) return true;
    if (!_android) return false;
    return !kReleaseMode || StoreEnvironment.isTester;
  }

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  static const MethodChannel _iosChannel =
      MethodChannel('com.theoccess.currencypro/ads');

  Future<void> _iosInvoke(String method, [Object? arguments]) async {
    if (_android || !isSupported) return;
    try {
      await _iosChannel.invokeMethod<void>(method, arguments);
    } catch (e) {
      debugPrint('iOS ads $method failed: $e');
    }
  }

  /// Sends mute state + Remote Config pacing to the native iOS App Open
  /// presenter (it decides resume ads on its own, in SceneDelegate.swift).
  Future<void> _syncIosMuted() async {
    if (_android) return;
    await _iosInvoke('setAdsMuted', adsMuted);
    await _iosInvoke('configureAppOpen', <String, Object>{
      'enabled': appOpenAdsEnabled && !adsMuted,
      'resumeEnabled': _remote.appOpenResumeEnabled,
      'cooldownSec': _remote.appOpenGap.inSeconds,
      'minBackgroundSec': _remote.appOpenMinBackground.inSeconds,
      'gapAfterFullscreenSec': _remote.gapAfterAppOpen.inSeconds,
    });
  }

  DateTime? _readStamp(String key) {
    final int ms = _prefs.getInt(key) ?? 0;
    if (ms <= 0) return null;
    final DateTime at = DateTime.fromMillisecondsSinceEpoch(ms);
    // A clock change into the past would block ads forever. Ignore stamps
    // from the future.
    return at.isAfter(DateTime.now()) ? null : at;
  }

  void _saveStamp(String key, DateTime at) {
    unawaited(_prefs.setInt(key, at.millisecondsSinceEpoch));
  }

  /// Seconds left before [gap] has passed since [last]; 0 when ready.
  static int cooldownLeft(DateTime? last, Duration gap) {
    if (last == null) return 0;
    final Duration left = gap - DateTime.now().difference(last);
    return left.isNegative ? 0 : left.inSeconds;
  }

  /// Cold-start App Open is shown once the converter is visible — never
  /// over splash or onboarding.
  @visibleForTesting
  static bool canOfferColdStart({
    required bool homeReady,
    required bool alreadyOffered,
    required bool muted,
    required bool adsEnabled,
  }) {
    return homeReady && !alreadyOffered && !muted && adsEnabled;
  }

  /// True once splash / onboarding are gone and the converter is on screen.
  void setHomeReady(bool ready) {
    if (_homeReady == ready) return;
    _homeReady = ready;
    debugPrint('[Ads] homeReady=$ready');
    if (ready) _enabled = true;
  }

  static String get bannerAdUnitId {
    if (_useSampleAds) return AppConfig.testBannerAdUnitId;
    if (_android) return AppConfig.androidBannerAdUnitId;
    return _iosBannerSecondary
        ? AppConfig.iosBannerAdUnitId2
        : AppConfig.iosBannerAdUnitId;
  }

  static String get interstitialAdUnitId {
    if (_useSampleAds) {
      return _android
          ? AppConfig.testInterstitialAdUnitId
          : AppConfig.iosTestInterstitialAdUnitId;
    }
    if (_android) return AppConfig.androidInterstitialAdUnitId;
    return _iosInterstitialSlot.isEven
        ? AppConfig.iosInterstitialAdUnitId
        : AppConfig.iosInterstitialAdUnitId2;
  }

  static String get rewardedAdUnitId {
    if (_useSampleAds) {
      return _android
          ? AppConfig.testRewardedAdUnitId
          : AppConfig.iosTestRewardedAdUnitId;
    }
    return _android
        ? AppConfig.androidRewardedAdUnitId
        : AppConfig.iosRewardedAdUnitId;
  }

  static String get rewardedInterstitialAdUnitId {
    if (_useSampleAds) {
      return _android
          ? AppConfig.testRewardedInterstitialAdUnitId
          : AppConfig.iosTestRewardedInterstitialAdUnitId;
    }
    return _android
        ? AppConfig.androidRewardedInterstitialAdUnitId
        : AppConfig.iosRewardedInterstitialAdUnitId;
  }

  static String get nativeAdUnitId {
    if (_useSampleAds) {
      return _android
          ? AppConfig.testNativeAdUnitId
          : AppConfig.iosTestNativeAdUnitId;
    }
    return _android
        ? AppConfig.androidNativeAdUnitId
        : AppConfig.iosNativeAdUnitId;
  }

  static String get appOpenAdUnitId {
    if (_useSampleAds) {
      return _android
          ? AppConfig.testAppOpenAdUnitId
          : AppConfig.iosTestAppOpenAdUnitId;
    }
    return _android
        ? AppConfig.androidAppOpenAdUnitId
        : AppConfig.iosAppOpenAdUnitId;
  }

  void _onRemoteChanged() {
    _syncInterstitialFloor();
    if (adsMasterEnabled && !_sdkReady) {
      unawaited(initialize());
    }
    if (!bannerAdsEnabled && _banner != null) {
      _banner?.dispose();
      _banner = null;
    }
    if (!interstitialAdsEnabled) {
      _interstitial?.dispose();
      _interstitial = null;
      _rewardedInterstitial?.dispose();
      _rewardedInterstitial = null;
    }
    if (!rewardedAdsEnabled) {
      _rewarded?.dispose();
      _rewarded = null;
    }
    if (!appOpenAdsEnabled) {
      _appOpen?.dispose();
      _appOpen = null;
    }
    unawaited(_syncIosMuted());
    notifyListeners();
  }

  Future<void> initialize() async {
    if (!isSupported) return;
    if (!adsMasterEnabled) {
      debugPrint(
        '[Ads] initialize skipped: remote ads_enabled='
        '${_remote.adsEnabled} formats banner=${_remote.bannerAdsEnabled} '
        'inter=${_remote.interstitialAdsEnabled} '
        'native=${_remote.nativeAdsEnabled} '
        'appOpen=${_remote.appOpenAdsEnabled}',
      );
      return;
    }
    if (_sdkReady) return;
    final Future<void>? inFlight = _initFuture;
    if (inFlight != null) return inFlight;
    final Future<void> started = _doInitialize();
    _initFuture = started;
    await started;
  }

  Future<void> _doInitialize() async {
    _initialized = true;
    try {
      // GADDelayAppMeasurementInit is true on iOS. AdMob will not fill
      // app-open / interstitial until ATT has been answered.
      await IosTracking.request();
      await _requestConsent();
      try {
        await ConsentInformation.instance.canRequestAds();
      } catch (_) {}
      await MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(
          testDeviceIds: AppConfig.adMobTestDeviceIds,
        ),
      );
      await MobileAds.instance.initialize();
      await AppStateEventNotifier.startListening();
      _appStateSub ??=
          AppStateEventNotifier.appStateStream.listen(_onNativeAppState);
    } catch (e) {
      debugPrint('Mobile Ads failed to initialize: $e');
      _failed = true;
    }
    _sdkReady = true;
    notifyListeners();
    unawaited(_syncIosMuted());
    unawaited(loadInterstitial());
    unawaited(loadAppOpen());
    final int? pending = _pendingBannerWidth;
    if (pending != null) {
      _pendingBannerWidth = null;
      await loadBanner(width: pending);
    }
  }

  /// Resolves when an app-open ad is in memory, or [timeout] elapses.
  /// Used by splash so the first show happens as the splash is dismissed.
  Future<void> waitUntilAppOpenReady(Duration timeout) async {
    if (!isSupported || adsMuted || !appOpenAdsEnabled) return;
    if (_appOpen != null) return;
    if (!_sdkReady) {
      await initialize();
    }
    if (!_android) {
      try {
        await _iosChannel.invokeMethod<void>('prepareAppOpen');
      } catch (e) {
        debugPrint('iOS app open prepare failed: $e');
      }
      final DateTime iosDeadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(iosDeadline)) {
        try {
          final bool ready =
              await _iosChannel.invokeMethod<bool>('isAppOpenReady') ?? false;
          if (ready) return;
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      return;
    }
    unawaited(loadAppOpen());
    final DateTime deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_appOpen != null) return;
      final Completer<AppOpenAd?>? ready = _appOpenReady;
      if (ready != null && !ready.isCompleted) {
        final Duration left = deadline.difference(DateTime.now());
        if (left.isNegative) return;
        try {
          await ready.future.timeout(left);
        } on TimeoutException {
          return;
        }
        if (_appOpen != null) return;
        continue;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  /// Show the cold-start app-open ad once the converter is on screen.
  /// Must not run during splash / onboarding — that burns the only show
  /// and looks like an unexpected ad on the intro slides.
  Future<void> presentColdStartAppOpen() async {
    if (!isSupported) return;
    if (!_homeReady) {
      debugPrint('[AppOpen] cold start deferred: splash/onboarding still up');
      return;
    }
    _enabled = true;
    if (_coldStartOffered) return;
    final bool offer = canOfferColdStart(
      homeReady: _homeReady,
      alreadyOffered: _coldStartOffered,
      muted: adsMuted,
      adsEnabled: appOpenAdsEnabled,
    );
    if (!offer) {
      debugPrint(
        '[AppOpen] cold start skipped muted=$adsMuted premium=$_premium '
        'appOpenEnabled=$appOpenAdsEnabled',
      );
      if (adsMuted || !appOpenAdsEnabled) {
        _coldStartOffered = true;
      }
      return;
    }
    _coldStartOffered = true;
    if (!_android) {
      debugPrint(
        '[AppOpen] iOS cold start muted=$adsMuted premium=$_premium '
        'appOpenEnabled=$appOpenAdsEnabled',
      );
      await _syncIosMuted();
      // Native side applies mute / premium / cooldown itself.
      await _iosInvoke('showAppOpen');
      return;
    }
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  Future<void> enableReturnAds() async {
    if (!isSupported) return;
    setHomeReady(true);
    _enabled = true;
    if (!_sdkReady) {
      await initialize();
    }
    loadInterstitial();
    loadRewarded();
    loadRewardedInterstitial();
    loadAppOpen();
    if (!_coldStartOffered && !adsMuted && appOpenAdsEnabled) {
      unawaited(presentColdStartAppOpen());
    }
  }

  /// Android only: AppStateEventNotifier reports the whole app (process)
  /// going to background / foreground. Our own full-screen ads, the Play
  /// purchase sheet and permission dialogs run inside the app, so they do
  /// NOT count as background, which is exactly what we want.
  /// iOS resume ads are decided natively (NativeAppOpenAd.handleBecomeActive).
  void _onNativeAppState(AppState state) {
    if (!_android) return;
    if (state == AppState.background) {
      _seenAppBackground = true;
      markBackgrounded();
      return;
    }
    if (state != AppState.foreground) return;
    unawaited(_maybeShowResumeAppOpen(reason: 'app_state'));
  }

  /// Flutter lifecycle backup for resume App Open. AppStateEventNotifier
  /// does not fire on every Android device / OS version.
  Future<void> onHostResumed() async {
    if (!_android) return;
    await _maybeShowResumeAppOpen(reason: 'lifecycle');
  }

  Future<void> _maybeShowResumeAppOpen({required String reason}) async {
    if (!_homeReady) {
      debugPrint('[AppOpen] resume skipped ($reason): home not ready');
      _backgroundedAt = null;
      return;
    }
    if (!_enabled || _showBlocked || !_remote.appOpenResumeEnabled) {
      debugPrint('[AppOpen] resume skipped ($reason): enabled=$_enabled '
          'blocked=$_showBlocked resume=${_remote.appOpenResumeEnabled}');
      return;
    }
    final DateTime now = DateTime.now();
    if (_lastResumeAttempt != null &&
        now.difference(_lastResumeAttempt!) < const Duration(seconds: 2)) {
      return;
    }
    final DateTime? wentAway = _backgroundedAt;
    if (wentAway == null) {
      debugPrint('[AppOpen] resume skipped ($reason): no background stamp');
      return;
    }
    if (now.difference(wentAway) < _remote.appOpenMinBackground) {
      debugPrint('[AppOpen] resume skipped ($reason): quick app switch');
      _backgroundedAt = null;
      return;
    }
    if (_wouldOverlapNow()) {
      debugPrint('[AppOpen] resume skipped ($reason): another ad is up or just closed');
      _backgroundedAt = null;
      return;
    }
    _lastResumeAttempt = now;
    _backgroundedAt = null;
    debugPrint(
      '[AppOpen] resume ($reason) seenBg=$_seenAppBackground',
    );
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  bool get _showBlocked => adsMuted || _showingFullscreen;

  Future<void> _requestConsent() async {
    if (!kReleaseMode || StoreEnvironment.isTester) {
      // Google sample ads on Xcode / TestFlight do not need UMP. Waiting
      // here delayed iOS app-open past splash.
      return;
    }
    if (!_android) {
      unawaited(_requestConsentForm());
      return;
    }
    await _requestConsentForm();
  }

  Future<void> _requestConsentForm() async {
    try {
      final Completer<void> done = Completer<void>();
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () async {
          try {
            if (await ConsentInformation.instance.isConsentFormAvailable()) {
              ConsentForm.loadAndShowConsentFormIfRequired((FormError? error) {
                unawaited(_recordConsent());
                if (!done.isCompleted) done.complete();
              });
            } else {
              unawaited(_recordConsent());
              if (!done.isCompleted) done.complete();
            }
          } catch (_) {
            if (!done.isCompleted) done.complete();
          }
        },
        (FormError error) {
          unawaited(_recordConsent());
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () {},
      );
    } catch (e) {
      debugPrint('UMP consent skipped: $e');
    }
    unawaited(_recordConsent());
  }

  Future<void> _recordConsent() async {
    try {
      final ConsentStatus status =
          await ConsentInformation.instance.getConsentStatus();
      switch (status) {
        case ConsentStatus.obtained:
          AppAnalytics.setAdConsent('obtained');
        case ConsentStatus.notRequired:
          AppAnalytics.setAdConsent('not_required');
        case ConsentStatus.required:
          AppAnalytics.consentRejected();
        case ConsentStatus.unknown:
          AppAnalytics.setAdConsent('unknown');
      }
    } catch (e) {
      debugPrint('UMP consent status failed: $e');
    }
  }

  Future<void> loadBanner({required int width}) async {
    if (!isSupported || adsMuted || !bannerAdsEnabled) return;
    if (_loadingBanner || _banner != null) return;
    if (width <= 0) return;
    if (!_sdkReady) {
      _pendingBannerWidth = width;
      return;
    }
    _lastBannerWidth = width;
    _loadingBanner = true;
    _failed = false;

    AdSize size = AdSize.banner;
    try {
      final AdSize? adaptive =
          await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
        width,
      );
      if (adaptive != null) size = adaptive;
    } catch (_) {
      size = AdSize.banner;
    }

    final BannerAd ad = BannerAd(
      adUnitId: bannerAdUnitId,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (Ad ad) {
          _banner = ad as BannerAd;
          _loadingBanner = false;
          _failed = false;
          notifyListeners();
        },
        onAdImpression: (Ad ad) {
          AppAnalytics.adShownEvent(
            format: 'banner',
            placement: 'bottom',
            adUnitId: ad.adUnitId,
          );
        },
        onPaidEvent: reportPaid,
        onAdFailedToLoad: (Ad ad, LoadAdError error) {
          AppAnalytics.adFailedToLoad(
            format: 'banner',
            code: '${error.code}',
            message: error.message,
          );
          debugPrint('Banner failed: $error');
          ad.dispose();
          _banner = null;
          _loadingBanner = false;
          if (_handleNoFill(error, 'Banner')) return;
          _failed = true;
          notifyListeners();
          _retrySoon(() {
            if (_banner == null) {
              loadBanner(width: _lastBannerWidth);
            }
          }, 1);
        },
      ),
    );

    try {
      await ad.load();
    } catch (e) {
      debugPrint('Banner load threw: $e');
      ad.dispose();
      _loadingBanner = false;
      _failed = true;
      notifyListeners();
    }
  }

  void _retrySoon(VoidCallback action, int attempt) {
    final int seconds = (1 + attempt * 2).clamp(1, 8);
    Future<void>.delayed(Duration(seconds: seconds), () {
      if (adsMuted) return;
      action();
    });
  }

  bool _handleNoFill(LoadAdError error, String label) {
    // 0 internal, 1 invalid request, 2 network, 3 no-fill. Sideloaded iOS
    // builds often return 1/3 on live units until the app is on the store.
    if (_forceSample) return false;
    if (error.code > 3) return false;
    // Live App Store / Play users must never be switched to Google test
    // ads (no revenue, and against AdMob policy). The sample fallback is
    // only for Xcode / TestFlight / debug builds, where live units rarely
    // fill before the app is published.
    final bool devBuild = !kReleaseMode || StoreEnvironment.isTester;
    if (!_android && label == 'Banner' && !_iosBannerSecondary) {
      debugPrint('iOS Banner 1 no-fill; loading Banner 2');
      _iosBannerSecondary = true;
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        loadBanner(width: _lastBannerWidth);
      });
      return true;
    }
    if (!devBuild) {
      debugPrint('$label no-fill (code ${error.code}); retrying live unit');
      return false;
    }
    debugPrint('$label no-fill on live units; loading Google sample ads');
    retryWithSampleAds();
    return true;
  }

  void retryWithSampleAds() {
    if (_forceSample && _sampleFallback) return;
    _forceSample = true;
    _sampleFallback = true;
    notifyListeners();
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      loadBanner(width: _lastBannerWidth);
      loadInterstitial();
      loadRewarded();
      loadRewardedInterstitial();
      loadAppOpen();
    });
  }

  Future<void> loadInterstitial() async {
    if (!isSupported || adsMuted) {
      return;
    }
    if (kReleaseMode && !interstitialAdsEnabled) {
      return;
    }
    if (!_sdkReady) return;
    if (_loadingInterstitial || _interstitial != null) return;
    _loadingInterstitial = true;

    final String unitId = interstitialAdUnitId;
    if (!_android) _iosInterstitialSlot++;
    debugPrint('[Inter] loading $unitId');
    try {
      await InterstitialAd.load(
        adUnitId: unitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            ad.onPaidEvent = reportPaid;
            _interstitial = ad;
            _loadingInterstitial = false;
            _interstitialRetries = 0;
            notifyListeners();
            debugPrint('[Inter] loaded ${ad.adUnitId}');
            if (_pendingInterstitialFresh &&
                _homeReady &&
                _enabled &&
                !adsMuted &&
                !_wouldOverlapNow()) {
              unawaited(_showInterstitial());
            }
          },
          onAdFailedToLoad: (LoadAdError error) {
            AppAnalytics.adFailedToLoad(
              format: 'interstitial',
              code: '${error.code}',
              message: error.message,
            );
            debugPrint('[Inter] load failed: $error');
            _interstitial = null;
            _loadingInterstitial = false;
            if (_handleNoFill(error, 'Interstitial')) return;
            _interstitialRetries++;
            if (_interstitialRetries > 5) return;
            _retrySoon(loadInterstitial, _interstitialRetries);
          },
        ),
      );
    } catch (e) {
      debugPrint('[Inter] load threw: $e');
      _loadingInterstitial = false;
      _interstitialRetries++;
      if (_interstitialRetries <= 5) {
        _retrySoon(loadInterstitial, _interstitialRetries);
      }
    }
  }

  Future<void> loadRewarded() async {
    if (!isSupported || !_enabled || adsMuted || !rewardedAdsEnabled) return;
    if (_loadingRewarded || _rewarded != null) {
      return;
    }
    _loadingRewarded = true;
    try {
      await RewardedAd.load(
        adUnitId: rewardedAdUnitId,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (RewardedAd ad) {
            ad.onPaidEvent = reportPaid;
            _rewarded = ad;
            _loadingRewarded = false;
            notifyListeners();
          },
          onAdFailedToLoad: (LoadAdError error) {
            AppAnalytics.adFailedToLoad(
              format: 'rewarded',
              code: '${error.code}',
              message: error.message,
            );
            debugPrint('Rewarded failed: $error');
            _rewarded = null;
            _loadingRewarded = false;
            if (!_handleNoFill(error, 'Rewarded')) notifyListeners();
          },
        ),
      );
    } catch (e) {
      debugPrint('Rewarded load threw: $e');
      _loadingRewarded = false;
    }
  }

  Future<void> loadRewardedInterstitial() async {
    if (!isSupported || !_enabled || adsMuted || !interstitialAdsEnabled) {
      return;
    }
    if (_loadingRewardedInterstitial || _rewardedInterstitial != null) return;
    _loadingRewardedInterstitial = true;
    try {
      await RewardedInterstitialAd.load(
        adUnitId: rewardedInterstitialAdUnitId,
        request: const AdRequest(),
        rewardedInterstitialAdLoadCallback: RewardedInterstitialAdLoadCallback(
          onAdLoaded: (RewardedInterstitialAd ad) {
            ad.onPaidEvent = reportPaid;
            _rewardedInterstitial = ad;
            _loadingRewardedInterstitial = false;
          },
          onAdFailedToLoad: (LoadAdError error) {
            AppAnalytics.adFailedToLoad(
              format: 'rewarded_interstitial',
              code: '${error.code}',
              message: error.message,
            );
            debugPrint('Rewarded interstitial failed: $error');
            _rewardedInterstitial = null;
            _loadingRewardedInterstitial = false;
            _handleNoFill(error, 'Rewarded interstitial');
          },
        ),
      );
    } catch (e) {
      debugPrint('Rewarded interstitial load threw: $e');
      _loadingRewardedInterstitial = false;
    }
  }

  Future<void> loadAppOpen() async {
    if (!isSupported || adsMuted || !appOpenAdsEnabled) return;
    if (!_android) {
      try {
        await _iosChannel.invokeMethod<void>('prepareAppOpen');
      } catch (e) {
        debugPrint('iOS app open load failed: $e');
      }
      return;
    }
    if (!_sdkReady) return;
    if (_appOpen != null) return;
    if (_loadingAppOpen) return;
    _loadingAppOpen = true;
    _appOpenReady = Completer<AppOpenAd?>();
    debugPrint('App open loading ${appOpenAdUnitId}');
    try {
      await AppOpenAd.load(
        adUnitId: appOpenAdUnitId,
        request: const AdRequest(),
        adLoadCallback: AppOpenAdLoadCallback(
          onAdLoaded: (AppOpenAd ad) {
            debugPrint('App open loaded');
            ad.onPaidEvent = reportPaid;
            _appOpen = ad;
            _loadingAppOpen = false;
            _appOpenRetries = 0;
            if (!(_appOpenReady?.isCompleted ?? true)) {
              _appOpenReady!.complete(ad);
            }
            notifyListeners();
            if (_pendingAppOpenShow && !_showingFullscreen && !_appOpenShowLock) {
              unawaited(_tryPresentAppOpen());
            }
          },
          onAdFailedToLoad: (LoadAdError error) {
            AppAnalytics.adFailedToLoad(
              format: 'app_open',
              code: '${error.code}',
              message: error.message,
            );
            debugPrint('App open failed: $error');
            _appOpen = null;
            _loadingAppOpen = false;
            if (!(_appOpenReady?.isCompleted ?? true)) {
              _appOpenReady!.complete(null);
            }
            if (_handleNoFill(error, 'App open')) return;
            _appOpenRetries++;
            if (_appOpenRetries > 5) return;
            _retrySoon(loadAppOpen, _appOpenRetries);
          },
        ),
      );
    } catch (e) {
      debugPrint('App open load threw: $e');
      _loadingAppOpen = false;
      if (!(_appOpenReady?.isCompleted ?? true)) {
        _appOpenReady!.complete(null);
      }
      _appOpenRetries++;
      if (_appOpenRetries <= 5) {
        _retrySoon(loadAppOpen, _appOpenRetries);
      }
    }
  }

  void markBackgrounded() {
    _backgroundedAt = DateTime.now();
  }

  /// Preload while the user is on a dwell screen so the ad is ready on exit.
  void prepareReturnInterstitial() {
    if (adsMuted) return;
    if (kReleaseMode && (!_homeReady || !interstitialAdsEnabled)) return;
    unawaited(loadInterstitial());
  }

  /// Kept for older call sites; placement now goes through [offerInterstitial].
  Future<void> showAfterReturningFromFeature() async {}

  Future<void> showInterstitialNow({String reason = 'navigation'}) async {
    debugPrint('[Inter] ignored unplaced request ($reason)');
  }

  /// Drawer / explicit navigation. Maps onto a placement if the pair matches.
  void onNavigated({required String from, required String to}) {
    final InterstitialPlacement? placement = InterstitialPolicy.placementFor(
      fromName: from,
      toName: to,
    );
    if (placement == null) return;
    debugPrint('[Inter] nav $from → $to (${placement.name})');
    unawaited(offerInterstitial(placement));
  }

  /// Second dismiss of the simulation result sheet.
  Future<void> onSimulationResultDismissed() {
    return offerInterstitial(InterstitialPlacement.simulationResult);
  }

  /// Offer an interstitial at one of the six natural breaks.
  Future<void> offerInterstitial(InterstitialPlacement placement) async {
    debugPrint('[Inter] requested (${placement.name}) homeReady=$_homeReady '
        'enabled=$_enabled muted=$adsMuted sdk=$_sdkReady '
        'ready=${_interstitial != null} showing=$_showingFullscreen');
    _enabled = true;
    _homeReady = true;
    if (!_sdkReady) {
      await initialize();
    }
    if (adsMuted) {
      debugPrint('[Inter] skipped muted premium=$_premium');
      return;
    }
    if (kReleaseMode && !interstitialAdsEnabled) {
      debugPrint('[Inter] skipped: remote flag off');
      return;
    }
    if (_wouldOverlapNow()) {
      debugPrint('[Inter] skipped overlap showing=$_showingFullscreen '
          'appOpenLock=$_appOpenShowLock interLock=$_interstitialShowLock');
      unawaited(loadInterstitial());
      return;
    }
    final DateTime now = DateTime.now();
    final int cooldownSec =
        cooldownLeft(_lastInterstitialAt, interstitialCooldown);
    if (cooldownSec > 0) {
      debugPrint('[Inter] gated ${placement.name} cooldown ${cooldownSec}s left');
      unawaited(loadInterstitial());
      return;
    }
    if (!_interstitialPolicy.noteEligible(placement, now)) {
      debugPrint('[Inter] gated ${placement.name} '
          '${_interstitialPolicy.lastSkipReason} '
          'eligible=${_interstitialPolicy.eligibleEvents} '
          'shown=${_interstitialPolicy.shownThisSession} '
          'hub=${_interstitialPolicy.hubToToolNavigations} '
          'sim=${_interstitialPolicy.simulationResultDismisses}');
      unawaited(loadInterstitial());
      return;
    }
    _offeredPlacement = placement;
    _screenChangesSinceAd = 0;
    _featureExits++;
    await _showInterstitial();
  }

  Future<void> showColdStartAppOpen() async {
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  Future<void> showAppOpenIfEligible() async {
    if (!_android) {
      try {
        await _iosChannel.invokeMethod<void>('showAppOpen');
      } catch (e) {
        debugPrint('iOS app open resume failed: $e');
      }
      return;
    }
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  Future<void> _tryPresentAppOpen() async {
    if (!_pendingAppOpenShow || _appOpenShowLock) return;
    if (!_homeReady ||
        !_enabled ||
        adsMuted ||
        !appOpenAdsEnabled ||
        _wouldOverlapNow()) {
      debugPrint(
        '[AppOpen] skipped homeReady=$_homeReady enabled=$_enabled '
        'muted=$adsMuted showing=$_showingFullscreen overlap=true',
      );
      return;
    }
    if (!_canShowFullscreen(_remote.appOpenGap, last: _lastAppOpenAt)) {
      debugPrint('[AppOpen] skipped: cooldown '
          '${cooldownLeft(_lastAppOpenAt, _remote.appOpenGap)}s left');
      _pendingAppOpenShow = false;
      unawaited(loadAppOpen());
      return;
    }
    if (cooldownLeft(_lastInterstitialAt, _remote.gapAfterAppOpen) > 0) {
      debugPrint('[AppOpen] skipped: interstitial shown moments ago');
      _pendingAppOpenShow = false;
      return;
    }
    _appOpenShowLock = true;
    try {
      AppOpenAd? ad = _appOpen;
      ad ??= await _waitForAppOpen();
      if (!_homeReady ||
          adsMuted ||
          _wouldOverlapNow(includeAppOpenLock: false)) {
        debugPrint(
          '[AppOpen] aborted after wait homeReady=$_homeReady '
          'muted=$adsMuted showing=$_showingFullscreen '
          'interLock=$_interstitialShowLock',
        );
        return;
      }
      if (ad == null) {
        debugPrint('[AppOpen] not loaded yet; kept for a later resume');
        unawaited(loadAppOpen());
        return;
      }
      _pendingAppOpenShow = false;
      _backgroundedAt = null;
      await _waitUntilUiActive();
      await _presentAppOpen(ad);
    } finally {
      _appOpenShowLock = false;
    }
  }

  Future<void> _waitUntilUiActive() async {
    for (int i = 0; i < 25; i++) {
      final AppLifecycleState? state =
          WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) return;
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }

  Future<void> _presentAppOpen(AppOpenAd ad) async {
    if (_wouldOverlapNow(includeAppOpenLock: false)) return;
    _showingFullscreen = true;
    _appOpen = null;
    bool presented = false;
    // Watchdog: if the SDK never reports back, a stuck flag would block
    // every later interstitial ("queued: another fullscreen ad is up").
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (presented || !_showingFullscreen) return;
      debugPrint('[AppOpen] no show callback after 5s; resetting');
      _showingFullscreen = false;
    });

    ad.fullScreenContentCallback = FullScreenContentCallback<AppOpenAd>(
        onAdShowedFullScreenContent: (AppOpenAd ad) {
        presented = true;
        _fullscreenPresented = true;
        debugPrint('[AppOpen] showed');
        _lastAppOpenAt = DateTime.now();
        _lastFullscreenAt = _lastAppOpenAt;
        _saveStamp(PrefsService.kLastAppOpenAt, _lastAppOpenAt!);
        AppAnalytics.adShownEvent(
          format: 'app_open',
          placement: 'app_open',
          adUnitId: ad.adUnitId,
        );
      },
      onAdDismissedFullScreenContent: (AppOpenAd ad) {
        debugPrint('[AppOpen] dismissed');
        ad.dispose();
        _showingFullscreen = false;
        _pendingInterstitialShow = false;
        loadAppOpen();
      },
      onAdFailedToShowFullScreenContent: (AppOpenAd ad, AdError error) {
        AppAnalytics.adFailedToShow(
          format: 'app_open',
          code: '${error.code}',
          message: error.message,
        );
        debugPrint('[AppOpen] show failed: $error');
        ad.dispose();
        _showingFullscreen = false;
        _appOpenShowLock = false;
        loadAppOpen();
      },
    );

    try {
      await ad.show();
    } catch (e) {
      debugPrint('[AppOpen] show threw: $e');
      ad.dispose();
      _showingFullscreen = false;
      loadAppOpen();
    }
  }

  /// Watch a rewarded video to hide ads for Remote Config
  /// `rewarded_ad_free_minutes` (default 60).
  Future<bool> watchToHideAds() async {
    if (!isSupported || !rewardedAdsEnabled) return false;
    RewardedAd? ad = _rewarded;
    if (ad == null) {
      await loadRewarded();
      ad = _rewarded;
    }
    if (ad == null) return false;

    final Completer<bool> earned = Completer<bool>();
    _rewarded = null;
    _showingFullscreen = true;
    bool presented = false;
    Future<void>.delayed(const Duration(seconds: 6), () {
      if (presented || earned.isCompleted) return;
      debugPrint('[Rewarded] no show callback after 6s; resetting');
      _showingFullscreen = false;
      earned.complete(false);
    });

    ad.fullScreenContentCallback = FullScreenContentCallback<RewardedAd>(
      onAdShowedFullScreenContent: (RewardedAd ad) {
        presented = true;
        AppAnalytics.adShownEvent(
          format: 'rewarded',
          placement: 'hide_ads',
          adUnitId: ad.adUnitId,
        );
      },
      onAdDismissedFullScreenContent: (RewardedAd ad) {
        ad.dispose();
        _showingFullscreen = false;
        loadRewarded();
        if (!earned.isCompleted) earned.complete(false);
      },
      onAdFailedToShowFullScreenContent: (RewardedAd ad, AdError error) {
        AppAnalytics.adFailedToShow(
          format: 'rewarded',
          code: '${error.code}',
          message: error.message,
        );
        debugPrint('Rewarded show failed: $error');
        ad.dispose();
        _showingFullscreen = false;
        loadRewarded();
        if (!earned.isCompleted) earned.complete(false);
      },
    );

    try {
      await ad.show(
        onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {
          AppAnalytics.rewardedCompleted(placement: 'hide_ads');
          if (!earned.isCompleted) earned.complete(true);
        },
      );
    } catch (e) {
      debugPrint('Rewarded show threw: $e');
      ad.dispose();
      _showingFullscreen = false;
      loadRewarded();
      return false;
    }

    final bool ok = await earned.future;
    if (ok) await _muteAds();
    return ok;
  }

  Future<InterstitialAd?> _waitForInterstitial() async {
    if (_interstitial != null) return _interstitial;
    unawaited(loadInterstitial());
    for (int i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (adsMuted || !_homeReady) return null;
      if (_interstitial != null) return _interstitial;
    }
    return _interstitial;
  }

  Future<AppOpenAd?> _waitForAppOpen() async {
    if (_appOpen != null) return _appOpen;
    unawaited(loadAppOpen());
    final Completer<AppOpenAd?>? ready = _appOpenReady;
    if (ready == null) return _appOpen;
    try {
      return await ready.future.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      return _appOpen;
    }
  }

  Future<void> _showInterstitial() async {
    if (_interstitialShowLock ||
        _wouldOverlapNow(includeInterstitialLock: false)) {
      debugPrint('[Inter] skipped show: overlap or already in flight');
      return;
    }
    _interstitialShowLock = true;
    _queueInterstitial();
    try {
      if (!_sdkReady) {
        await initialize();
      }
      final InterstitialAd? ad = await _waitForInterstitial();
      if (ad == null) {
        debugPrint('[Inter] not loaded yet; will show if it loads in 20s');
        unawaited(loadInterstitial());
        return;
      }

      await _waitUntilUiActive();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (adsMuted ||
          _wouldOverlapNow(includeInterstitialLock: false)) {
        debugPrint('[Inter] aborted muted=$adsMuted');
        return;
      }
      _showingFullscreen = true;
      _interstitial = null;
      bool presented = false;
      bool closed = false;

      ad.fullScreenContentCallback = FullScreenContentCallback<InterstitialAd>(
        onAdShowedFullScreenContent: (InterstitialAd ad) {
          presented = true;
          _fullscreenPresented = true;
          debugPrint('[Inter] showed');
          _pendingInterstitialShow = false;
          _screenChangesSinceAd = 0;
          _stampInterstitialShown(DateTime.now());
          AppAnalytics.adShownEvent(
            format: 'interstitial',
            placement: _offeredPlacement?.name ?? 'navigation',
            adUnitId: ad.adUnitId,
          );
        },
        onAdDismissedFullScreenContent: (InterstitialAd ad) {
          closed = true;
          debugPrint('[Inter] dismissed');
          ad.dispose();
          _showingFullscreen = false;
          loadInterstitial();
        },
        onAdFailedToShowFullScreenContent: (InterstitialAd ad, AdError error) {
          AppAnalytics.adFailedToShow(
            format: 'interstitial',
            code: '${error.code}',
            message: error.message,
          );
          debugPrint('[Inter] show failed: $error');
          ad.dispose();
          _showingFullscreen = false;
          _pendingInterstitialShow = false;
          loadInterstitial();
        },
      );

      debugPrint('[Inter] show() called');
      // If the SDK never reports back (seen on iOS when it cannot find a
      // view controller to present from), don't leave _showingFullscreen
      // stuck: that would block every later full-screen ad.
      Future<void>.delayed(const Duration(seconds: 5), () {
        if (presented || closed || !_showingFullscreen) return;
        debugPrint('[Inter] no show callback after 5s; resetting');
        _showingFullscreen = false;
      });
      try {
        await ad.show();
      } catch (e) {
        debugPrint('[Inter] show threw: $e');
        ad.dispose();
        _showingFullscreen = false;
        _pendingInterstitialShow = false;
        loadInterstitial();
      }
    } finally {
      _interstitialShowLock = false;
    }
  }

  Future<void> _showRewardedInterstitial() async {
    final RewardedInterstitialAd? ad = _rewardedInterstitial;
    if (ad == null) {
      await _showInterstitial();
      return;
    }

    await _waitUntilUiActive();
    _showingFullscreen = true;
    _rewardedInterstitial = null;
    bool presented = false;

    ad.fullScreenContentCallback =
        FullScreenContentCallback<RewardedInterstitialAd>(
      onAdShowedFullScreenContent: (RewardedInterstitialAd ad) {
        presented = true;
        debugPrint('[Inter] rewarded interstitial showed');
        _screenChangesSinceAd = 0;
        _stampInterstitialShown(DateTime.now());
        AppAnalytics.adShownEvent(
          format: 'rewarded_interstitial',
          placement: 'navigation',
          adUnitId: ad.adUnitId,
        );
      },
      onAdDismissedFullScreenContent: (RewardedInterstitialAd ad) {
        ad.dispose();
        _showingFullscreen = false;
        loadRewardedInterstitial();
      },
      onAdFailedToShowFullScreenContent:
          (RewardedInterstitialAd ad, AdError error) {
        AppAnalytics.adFailedToShow(
          format: 'rewarded_interstitial',
          code: '${error.code}',
          message: error.message,
        );
        debugPrint('Rewarded interstitial show failed: $error');
        ad.dispose();
        _showingFullscreen = false;
        loadRewardedInterstitial();
      },
    );

    Future<void>.delayed(const Duration(seconds: 5), () {
      if (presented || !_showingFullscreen) return;
      debugPrint('[Inter] rewarded interstitial: no callback; resetting');
      _showingFullscreen = false;
    });
    try {
      await ad.show(
        onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {},
      );
    } catch (e) {
      debugPrint('Rewarded interstitial show threw: $e');
      ad.dispose();
      _showingFullscreen = false;
      loadRewardedInterstitial();
    }
  }

  static void reportPaid(
    Ad ad,
    double valueMicros,
    PrecisionType _,
    String currencyCode,
  ) {
    AdjustAnalytics.trackAdRevenue(
      valueMicros: valueMicros,
      currencyCode: currencyCode,
      adUnitId: ad.adUnitId,
    );
    AppAnalytics.adImpression(
      format: ad.runtimeType.toString(),
      adUnitId: ad.adUnitId,
      valueMicros: valueMicros,
      currency: currencyCode,
    );
  }

  void _stampInterstitialShown(DateTime at) {
    _lastFullscreenAt = at;
    _lastInterstitialAt = at;
    _interstitialPolicy.markShown(at);
    _saveStamp(PrefsService.kLastInterstitialAt, at);
    notifyListeners();
  }

  bool _canShowFullscreen(Duration gap, {DateTime? last}) {
    final DateTime? stamp = last ?? _lastFullscreenAt;
    if (stamp == null) return true;
    return DateTime.now().difference(stamp) >= gap;
  }

  Future<void> _muteAds() async {
    _adsFreeUntil = DateTime.now().add(_remote.rewardedAdFree);
    await _prefs.setInt(
      PrefsService.kAdsFreeUntil,
      _adsFreeUntil!.millisecondsSinceEpoch,
    );
    _banner?.dispose();
    _banner = null;
    _interstitial?.dispose();
    _interstitial = null;
    _rewardedInterstitial?.dispose();
    _rewardedInterstitial = null;
    _appOpen?.dispose();
    _appOpen = null;
    unawaited(_syncIosMuted());
    notifyListeners();
  }

  @override
  void dispose() {
    _appStateSub?.cancel();
    _appStateSub = null;
    _remote.removeListener(_onRemoteChanged);
    _banner?.dispose();
    _banner = null;
    _interstitial?.dispose();
    _interstitial = null;
    _rewarded?.dispose();
    _rewarded = null;
    _rewardedInterstitial?.dispose();
    _rewardedInterstitial = null;
    _appOpen?.dispose();
    _appOpen = null;
    super.dispose();
  }
}
