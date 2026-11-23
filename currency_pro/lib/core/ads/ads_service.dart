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
import 'ios_tracking.dart';

/// Loads every AdMob format used in the published app.
class AdsService extends ChangeNotifier {
  AdsService(this._prefs, {RemoteConfigService? remote})
      : _remote = remote ?? RemoteConfigService() {
    final int until = _prefs.getInt(PrefsService.kAdsFreeUntil) ?? 0;
    if (until > 0) {
      _adsFreeUntil = DateTime.fromMillisecondsSinceEpoch(until);
    }
    // Cooldowns survive restarts, so relaunching the app does not reset the
    // timer and show another App Open / interstitial straight away.
    _lastAppOpenAt = _readStamp(PrefsService.kLastAppOpenAt);
    _lastInterstitialAt = _readStamp(PrefsService.kLastInterstitialAt);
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
  set _showingFullscreen(bool value) {
    if (_fullscreenFlag == value) return;
    _fullscreenFlag = value;
    if (!value) _lastFullscreenClosedAt = DateTime.now();
    if (!_android) unawaited(_iosInvoke('setFullscreenBusy', value));
  }
  bool _initialized = false;
  Future<void>? _initFuture;
  bool _failed = false;
  bool _enabled = false;
  int _featureExits = 0;
  int _screenChangesSinceAd = 0;
  int _interstitialRetries = 0;
  int _appOpenRetries = 0;
  DateTime? _lastFullscreenAt;
  DateTime? _lastInterstitialAt;
  DateTime? _lastAppOpenAt;
  DateTime? _adsFreeUntil;
  DateTime? _backgroundedAt;
  bool _coldStartOffered = false;
  bool _appOpenRequested = false;
  DateTime? _appOpenRequestedAt;

  /// An App Open request is only valid for a few seconds: the ad must appear
  /// right at launch / return, never later in the middle of a screen
  /// (that would be an unexpected ad under AdMob policy).
  static const Duration _appOpenRequestWindow = Duration(seconds: 6);

  bool get _pendingAppOpenShow {
    if (!_appOpenRequested) return false;
    final DateTime? at = _appOpenRequestedAt;
    if (at == null || DateTime.now().difference(at) > _appOpenRequestWindow) {
      _appOpenRequested = false;
      return false;
    }
    return true;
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
  static const Duration _pendingInterstitialWindow = Duration(seconds: 4);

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

  bool get adsMasterEnabled => _remote.adsEnabled;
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
    if (!isSupported || !adsMasterEnabled) return;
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

  /// Show the cold-start app-open ad now. Call this while splash is still
  /// visible so the converter is not on screen for a few seconds first.
  Future<void> presentColdStartAppOpen() async {
    if (!isSupported) return;
    _enabled = true;
    if (_coldStartOffered) return;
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
    if (adsMuted || !appOpenAdsEnabled) {
      debugPrint(
        'App open skipped muted=$adsMuted premium=$_premium '
        'appOpenEnabled=$appOpenAdsEnabled',
      );
      return;
    }
    _pendingAppOpenShow = true;
    if (_appOpen == null) {
      // Splash already waited for a load. Don't hold it another 12s.
      unawaited(_tryPresentAppOpen());
      return;
    }
    await _tryPresentAppOpen();
  }

  Future<void> enableReturnAds() async {
    if (!isSupported) return;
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
    if (state != AppState.foreground || !_seenAppBackground) return;
    final DateTime? wentAway = _backgroundedAt;
    _backgroundedAt = null;
    if (!_enabled || _showBlocked || !_remote.appOpenResumeEnabled) {
      debugPrint('[AppOpen] resume skipped: enabled=$_enabled '
          'blocked=$_showBlocked resume=${_remote.appOpenResumeEnabled}');
      return;
    }
    if (wentAway != null &&
        DateTime.now().difference(wentAway) < _remote.appOpenMinBackground) {
      debugPrint('[AppOpen] resume skipped: quick app switch');
      return;
    }
    final DateTime? closed = _lastFullscreenClosedAt;
    if (closed != null &&
        DateTime.now().difference(closed) < const Duration(seconds: 3)) {
      debugPrint('[AppOpen] resume skipped: an ad just closed');
      return;
    }
    _pendingAppOpenShow = true;
    unawaited(_tryPresentAppOpen());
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
    if (!isSupported || adsMuted || !interstitialAdsEnabled) {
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
            if (_pendingInterstitialFresh && _enabled && !adsMuted) {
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

  /// Full-screen ad after leaving a calculator / converter / tool.
  Future<void> showAfterReturningFromFeature() async {
    debugPrint('[Inter] screen change -> interstitial requested');
    if (!_enabled || adsMuted) {
      debugPrint(
        '[Inter] skipped enabled=$_enabled muted=$adsMuted '
        'premium=$_premium',
      );
      return;
    }
    if (_showingFullscreen) {
      _queueInterstitial();
      debugPrint('[Inter] queued: another fullscreen ad is up');
      return;
    }
    if (!interstitialAdsEnabled) {
      debugPrint('[Inter] skipped: remote flag off');
      return;
    }
    if (!_canShowFullscreen(
      _remote.interstitialGap,
      last: _lastInterstitialAt,
    )) {
      debugPrint('[Inter] skipped: cooldown '
          '${cooldownLeft(_lastInterstitialAt, _remote.interstitialGap)}s left');
      unawaited(loadInterstitial());
      unawaited(loadRewardedInterstitial());
      return;
    }
    if (cooldownLeft(_lastAppOpenAt, _remote.gapAfterAppOpen) > 0) {
      debugPrint('[Inter] skipped: too soon after App Open '
          '(${cooldownLeft(_lastAppOpenAt, _remote.gapAfterAppOpen)}s left)');
      unawaited(loadInterstitial());
      return;
    }
    // Every Nth eligible screen change (Remote Config
    // interstitial_every_n_screens, default 1 = every time the cooldown
    // allows).
    _screenChangesSinceAd++;
    if (_screenChangesSinceAd < _remote.interstitialEvery) {
      debugPrint('[Inter] skipped: screen $_screenChangesSinceAd of '
          '${_remote.interstitialEvery}');
      unawaited(loadInterstitial());
      return;
    }

    _featureExits++;
    final int frequency = _remote.interstitialFrequency.clamp(2, 20);
    final bool preferRewardedInterstitial = _featureExits % frequency == 0;
    if (preferRewardedInterstitial && _rewardedInterstitial != null) {
      await _showRewardedInterstitial();
      return;
    }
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
    if (!_enabled || adsMuted || !appOpenAdsEnabled || _showingFullscreen) {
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
    AppOpenAd? ad = _appOpen;
    ad ??= await _waitForAppOpen();
    if (ad == null || _showingFullscreen || adsMuted) {
      debugPrint('[AppOpen] not loaded yet; shows only if it loads in time');
      _appOpenShowLock = false;
      unawaited(loadAppOpen());
      return;
    }
    if (!_pendingAppOpenShow) {
      // Loaded too late: keep it cached for the next launch / return
      // instead of popping it up in the middle of a screen.
      debugPrint('[AppOpen] loaded after the request expired; kept for later');
      _appOpenShowLock = false;
      return;
    }
    _pendingAppOpenShow = false;
    _backgroundedAt = null;
    await _waitUntilUiActive();
    if (!_android) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    await _presentAppOpen(ad);
    _appOpenShowLock = false;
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
    if (_showingFullscreen) return;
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
        loadAppOpen();
        // No interstitial right after an App Open: two ads back to back.
        _pendingInterstitialShow = false;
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
    await loadInterstitial();
    if (_interstitial != null) return _interstitial;
    for (int i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (adsMuted) return null;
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
      return await ready.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      return _appOpen;
    }
  }

  Future<void> _showInterstitial() async {
    if (_interstitialShowLock || _showingFullscreen) {
      _queueInterstitial();
      return;
    }
    _interstitialShowLock = true;
    _queueInterstitial();
    try {
      final InterstitialAd? ad = await _waitForInterstitial();
      if (ad == null) {
        debugPrint('[Inter] not loaded yet; shows only if it loads within 4s');
        unawaited(loadInterstitial());
        return;
      }

      await _waitUntilUiActive();
      await Future<void>.delayed(
        Duration(milliseconds: _android ? 450 : 200),
      );
      if (adsMuted || _showingFullscreen) {
        debugPrint(
          '[Inter] aborted muted=$adsMuted showing=$_showingFullscreen',
        );
        return;
      }
      _showingFullscreen = true;
      _interstitial = null;
      bool presented = false;
      bool closed = false;

      ad.fullScreenContentCallback = FullScreenContentCallback<InterstitialAd>(
        onAdShowedFullScreenContent: (InterstitialAd ad) {
          presented = true;
          debugPrint('[Inter] showed');
          _pendingInterstitialShow = false;
          _screenChangesSinceAd = 0;
          _lastFullscreenAt = DateTime.now();
          _lastInterstitialAt = _lastFullscreenAt;
          _saveStamp(PrefsService.kLastInterstitialAt, _lastInterstitialAt!);
          AppAnalytics.adShownEvent(
            format: 'interstitial',
            placement: 'navigation',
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
        _lastFullscreenAt = DateTime.now();
        _lastInterstitialAt = _lastFullscreenAt;
        _saveStamp(PrefsService.kLastInterstitialAt, _lastInterstitialAt!);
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
