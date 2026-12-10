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
import '../../routes.dart';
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
    _bindHostChannel();
  }

  final PrefsService _prefs;
  final RemoteConfigService _remote;

  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;
  RewardedInterstitialAd? _rewardedInterstitial;
  AppOpenAd? _appOpen;
  BannerAd? _banner;

  bool _loadingInterstitial = false;
  bool _loadingRewarded = false;
  bool _loadingRewardedInterstitial = false;
  bool _loadingAppOpen = false;
  bool _loadingBanner = false;
  int _lastBannerWidth = 0;
  bool _fullscreenFlag = false;
  DateTime? _lastFullscreenClosedAt;

  /// True while any full-screen ad (interstitial, rewarded, App Open) is up.
  /// iOS's native App Open presenter is told too, so it never stacks an
  /// App Open on top of an interstitial (e.g. after an ad click returns).
  bool get _showingFullscreen => _fullscreenFlag;
  bool get isShowingFullscreen => _showingFullscreen;

  /// First-install session: never show App Open until the next process start.
  bool _suppressAppOpenThisLaunch = false;

  void suppressAppOpenForFirstInstall() {
    _suppressAppOpenThisLaunch = true;
    debugPrint('[AppOpen] suppressed for first-install session');
  }

  @visibleForTesting
  bool get appOpenSuppressedForFirstInstall => _suppressAppOpenThisLaunch;
  DateTime? _fullscreenSetAt;
  bool _fullscreenPresented = false;

  /// Set the instant `show()` is handed to the SDK. Between that call and
  /// `onAdShowedFullScreenContent` an ad may already be on screen while
  /// [_fullscreenPresented] is still false — clearing the busy flag in that
  /// window is what let an interstitial land on top of a visible App Open.
  DateTime? _fullscreenDispatchedAt;

  void _markFullscreenDispatched() {
    _fullscreenDispatchedAt = DateTime.now();
  }

  set _showingFullscreen(bool value) {
    if (_fullscreenFlag == value) return;
    _fullscreenFlag = value;
    if (value) {
      _fullscreenSetAt = DateTime.now();
    } else {
      // Only a real impression starts the 8s inter-format gap. Watchdog /
      // failed-present resets must not look like an ad that just closed —
      // that was skipping App Open and the next interstitial.
      if (_fullscreenPresented) {
        _lastFullscreenClosedAt = DateTime.now();
      }
      _fullscreenSetAt = null;
      _fullscreenDispatchedAt = null;
      _fullscreenPresented = false;
      _suppressInlineAds = false;
      _restoreSystemUi();
    }
    if (!_android) unawaited(_iosInvoke('setFullscreenBusy', value));
    notifyListeners();
  }

  /// Gap after App Open / rewarded before another format. Interstitial-to-
  /// interstitial wait is [interstitialCooldown] (`interstitial_cooldown_ms`),
  /// not this value.
  Duration get _fullscreenGap => _remote.gapAfterAppOpen;

  /// App Open can leave this flag stuck if the SDK never dismisses.
  /// A confirmed impression still expires: Play Internal left presented=true
  /// forever after the first App Open, which hid banner/native and blocked
  /// every later full-screen ad.
  void _clearStaleFullscreen() {
    if (!_fullscreenFlag) return;
    final DateTime? setAt = _fullscreenSetAt;
    if (setAt == null) {
      debugPrint('[Ads] clearing stale fullscreen flag (no timestamp)');
      _showingFullscreen = false;
      return;
    }
    final Duration age = DateTime.now().difference(setAt);
    if (_fullscreenPresented) {
      if (age > const Duration(seconds: 45)) {
        debugPrint('[Ads] presented fullscreen expired after ${age.inSeconds}s');
        _showingFullscreen = false;
        final String? owner = _fullscreenOwner;
        if (owner != null) _releaseFullscreenSlot(owner);
      }
      return;
    }
    // Once show() has been dispatched the ad may well be on screen even
    // though the SDK has not called back yet. Clearing after 6s there was
    // racing a live App Open and letting the next format draw over it, so
    // a dispatched show gets a much longer leash. A genuine failure still
    // clears the flag immediately via onAdFailedToShowFullScreenContent.
    final Duration grace = _fullscreenDispatchedAt == null
        ? const Duration(seconds: 6)
        : const Duration(seconds: 8);
    if (age > grace) {
      debugPrint('[Ads] clearing stale fullscreen flag after ${grace.inSeconds}s');
      _showingFullscreen = false;
    }
  }

  /// Host Flutter activity is visible, so no AdActivity is covering us.
  /// A missed onAdDismissed used to leave presented=true forever: no banner,
  /// no native, no second App Open, no second interstitial.
  void _releaseStuckFullscreenIfHostVisible({
    Duration minAge = Duration.zero,
  }) {
    if (!_fullscreenFlag &&
        _fullscreenOwner == null &&
        !_suppressInlineAds &&
        !_appOpenShowLock &&
        !_interstitialShowLock) {
      return;
    }
    final DateTime? ageFrom =
        _fullscreenDispatchedAt ?? _fullscreenSetAt ?? _fullscreenOwnerSince;
    if (minAge > Duration.zero &&
        ageFrom != null &&
        DateTime.now().difference(ageFrom) < minAge) {
      debugPrint('[Ads] host visible but fullscreen is young; keeping slot');
      return;
    }
    debugPrint(
      '[Ads] host visible; releasing fullscreen presented=$_fullscreenPresented '
      'owner=$_fullscreenOwner suppress=$_suppressInlineAds',
    );
    final String? owner = _fullscreenOwner;
    if (owner != null) _releaseFullscreenSlot(owner);
    _appOpenShowLock = false;
    _interstitialShowLock = false;
    _pendingAppOpenShow = false;
    _showingFullscreen = false;
  }

  /// The most recent moment a full-screen ad was on screen — whichever of
  /// "started" and "closed" is later. Using only the start time meant a
  /// 30s rewarded ad had already "aged out" of the gap by the time the user
  /// closed it, so the next format could appear the instant it dismissed.
  DateTime? get _latestFullscreenMark {
    final DateTime? started = _lastFullscreenAt;
    final DateTime? closed = _lastFullscreenClosedAt;
    if (started == null) return closed;
    if (closed == null) return started;
    return started.isAfter(closed) ? started : closed;
  }

  // ------------------------------------------------------------------
  // One slot, one ad.
  //
  // _showingFullscreen and the per-format locks only covered part of the
  // story: each one was released as soon as show() *returned*, which on
  // Android is the moment the AdActivity is launched, not the moment the
  // user is done with it. Two ads launched a few hundred ms apart therefore
  // stacked two AdActivities, and the second drew over the first.
  //
  // This slot is claimed before any await on a show path and is held until
  // the SDK confirms the ad is gone. Every full-screen format must win it.
  // ------------------------------------------------------------------
  static const String _slotAppOpen = 'app_open';
  static const String _slotInterstitial = 'interstitial';
  static const String _slotRewarded = 'rewarded';
  static const String _slotRewardedInterstitial = 'rewarded_interstitial';

  String? _fullscreenOwner;
  DateTime? _fullscreenOwnerSince;

  /// A hung SDK must not block ads forever. Long enough that no real ad —
  /// including a rewarded video the user leaves on screen — reaches it.
  static const Duration _fullscreenOwnerMax = Duration(minutes: 3);

  bool get _fullscreenSlotBusy {
    final String? owner = _fullscreenOwner;
    if (owner == null) return false;
    final DateTime? since = _fullscreenOwnerSince;
    if (since != null &&
        DateTime.now().difference(since) > _fullscreenOwnerMax) {
      debugPrint('[Ads] force-releasing slot stuck on $owner');
      _fullscreenOwner = null;
      _fullscreenOwnerSince = null;
      if (_showingFullscreen) _showingFullscreen = false;
      _appOpenShowLock = false;
      _interstitialShowLock = false;
      return false;
    }
    return true;
  }

  bool _claimFullscreenSlot(String owner) {
    if (_fullscreenSlotBusy) {
      debugPrint('[Ads] $owner refused: $_fullscreenOwner holds the slot');
      return false;
    }
    _fullscreenOwner = owner;
    _fullscreenOwnerSince = DateTime.now();
    debugPrint('[Ads] $owner claimed the slot');
    return true;
  }

  void _releaseFullscreenSlot(String owner) {
    if (_fullscreenOwner != owner) return;
    debugPrint('[Ads] $owner released the slot');
    _fullscreenOwner = null;
    _fullscreenOwnerSince = null;
  }

  /// iOS presents App Open from native code. Hold the slot until native
  /// reports presented/dismissed, with a short fallback if it never does.
  void _holdSlotForNativeAppOpen() {
    if (!_claimFullscreenSlot(_slotAppOpen)) return;
    Future<void>.delayed(const Duration(seconds: 12), () {
      if (_fullscreenOwner == _slotAppOpen && !_showingFullscreen) {
        debugPrint('[AppOpen] native never presented; releasing slot');
        _releaseFullscreenSlot(_slotAppOpen);
      }
    });
  }

  /// True when another full-screen ad is up, or one just closed.
  @visibleForTesting
  static bool shouldHoldAppOpenForInterstitialGap({
    required bool bypass,
    required DateTime? lastInterstitialAt,
    required DateTime now,
    required Duration gap,
  }) {
    if (bypass) return false;
    if (lastInterstitialAt == null) return false;
    return now.difference(lastInterstitialAt) < gap;
  }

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
    String? owner,
    bool includeClosedGap = true,
  }) {
    _clearStaleFullscreen();
    final bool showingNow =
        (_fullscreenSlotBusy && _fullscreenOwner != owner) ||
            _showingFullscreen ||
            (includeAppOpenLock && _appOpenShowLock) ||
            (includeInterstitialLock && _interstitialShowLock);
    if (!includeClosedGap) return showingNow;
    return fullscreenWouldOverlap(
      showing: showingNow,
      lastAt: _latestFullscreenMark,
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

  /// Wait between two interstitial shows. Driven only by Firebase Remote
  /// Config `interstitial_cooldown_ms`. In-app default is 0.
  Duration get interstitialCooldown => _remote.interstitialGap;

  int get interstitialCooldownMs => interstitialCooldown.inMilliseconds;

  void _syncInterstitialFloor() {
    _interstitialPolicy.timeFloor = interstitialCooldown;
    _interstitialPolicy.sessionCap =
        _remote.interstitialPerSession.clamp(0, 100);
    _interstitialPolicy.everyN = _remote.interstitialEvery;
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
  /// Cold start may show App Open even if a persisted 60s stamp would
  /// block a resume. Force-stop / relaunch must still get one impression.
  bool _allowColdStartAppOpen = false;
  /// Live interstitial often fills first on Play Internal and steals the
  /// slot, so App Open never appears. Hold interstitial until App Open has
  /// had a real impression or this window elapses.
  DateTime? _coldStartAppOpenUntil;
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
  static const Duration _pendingInterstitialWindow = Duration(seconds: 25);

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
  /// Drop native [AdWidget]s before a full-screen ad. Android
  /// platform views otherwise composite on top of App Open.
  bool _suppressInlineAds = false;
  bool _holdInlineUntilAppOpenSettled = true;
  Completer<AppOpenAd?>? _appOpenReady;
  StreamSubscription<AppState>? _appStateSub;

  bool _sdkReady = false;
  static int _iosInterstitialSlot = 0;
  static int _iosBannerSlot = 0;

  /// Hide inline ads only while a full-screen creative is actually up.
  /// Holding this during an App Open *load* left the banner and native
  /// empty for the whole session when App Open never appeared.
  bool get overlayAdsHidden =>
      _suppressInlineAds || (_fullscreenFlag && _fullscreenPresented);

  bool get sdkReady => _sdkReady;
  bool get failed => _failed;
  bool get interstitialReady => _interstitial != null;
  bool get rewardedReady => _rewarded != null;

  bool _premium = false;

  /// Exposed for the banner's "why am I not on screen" log line.
  bool get isPremium => _premium;

  /// Premium removes every ad placement, not only the temporary reward.
  void setPremium(bool value) {
    if (_premium == value) return;
    _premium = value;
    if (value) {
      _pendingAppOpenShow = false;
      _allowColdStartAppOpen = false;
      _coldStartAppOpenUntil = null;
      _clearLoadedAds();
    } else {
      _reloadAfterUnmute();
    }
    unawaited(_syncIosMuted());
    notifyListeners();
  }

  void _clearLoadedAds() {
    _interstitial?.dispose();
    _interstitial = null;
    _rewarded?.dispose();
    _rewarded = null;
    _rewardedInterstitial?.dispose();
    _rewardedInterstitial = null;
    _appOpen?.dispose();
    _appOpen = null;
    _banner?.dispose();
    _banner = null;
    _loadingInterstitial = false;
    _loadingRewarded = false;
    _loadingRewardedInterstitial = false;
    _loadingAppOpen = false;
    _loadingBanner = false;
    _interstitialRetries = 0;
    _appOpenRetries = 0;
    _failed = false;
    unawaited(_stopFullscreenPreloaders());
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
    unawaited(_syncPreloaders());
    // No loadBanner() here: the visible banner belongs to BottomAdSlot, which
    // reloads itself off notifyListeners(). Requesting a second BannerAd that
    // nothing ever renders just burned an impression opportunity.
    notifyListeners();
  }

  /// Master switch. `ads_enabled=false` in Remote Config turns every format
  /// off, including debug and Play Internal. Per-format flags only apply
  /// when the master is on.
  bool get adsMasterEnabled => _remote.adsEnabled;

  bool get interstitialAdsEnabled =>
      adsMasterEnabled && _remote.interstitialAdsEnabled;
  bool get nativeAdsEnabled => adsMasterEnabled && _remote.nativeAdsEnabled;
  bool get appOpenAdsEnabled => adsMasterEnabled && _remote.appOpenAdsEnabled;
  bool get rewardedAdsEnabled => adsMasterEnabled && _remote.rewardedAdsEnabled;
  bool get bannerAdsEnabled =>
      adsMasterEnabled && _remote.bannerAdsEnabled;
  BannerAd? get banner => _banner;

  /// Hide the banner only while a full-screen creative is on screen.
  bool get bannerObscured =>
      _suppressInlineAds || (_fullscreenFlag && _fullscreenPresented);

  /// Screens the bottom banner stays off. The paywall is the whole list:
  /// running ads on the page that asks the user to pay for removing ads
  /// argues against itself, and the banner competes with the buy button
  /// for the bottom of the screen.
  static const Set<String> _bannerFreeRoutes = <String>{
    Routes.premium,
  };

  String? _currentRoute;

  /// Fed by [AdReturnObserver] on every push / pop / replace.
  void setCurrentRoute(String? name) {
    if (_currentRoute == name) return;
    final bool wasHidden = bannerHiddenForRoute;
    _currentRoute = name;
    if (wasHidden != bannerHiddenForRoute) notifyListeners();
  }

  bool get bannerHiddenForRoute {
    final String? name = _currentRoute;
    return name != null && _bannerFreeRoutes.contains(name);
  }

  bool get adsMuted {
    if (_premium) return true;
    if (!adsMasterEnabled) return true;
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

  /// After a live-unit no-fill (sideloaded iOS), Google sample units can
  /// keep the remaining formats filled. Android stays on live units.
  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  static const MethodChannel _iosChannel =
      MethodChannel('com.theoccess.currencypro/ads');
  static const MethodChannel _hostChannel =
      MethodChannel('com.theoccess.currencypro/ads_host');
  bool _hostChannelBound = false;
  bool _iosAdsChannelBound = false;

  void _bindHostChannel() {
    if (_android) {
      if (_hostChannelBound) return;
      _hostChannelBound = true;
      _hostChannel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'activityResumed') {
          onAndroidActivityResumed();
        }
      });
      return;
    }
    _bindIosAdsChannel();
  }

  void _bindIosAdsChannel() {
    if (_android || _iosAdsChannelBound) return;
    _iosAdsChannelBound = true;
    _iosChannel.setMethodCallHandler((MethodCall call) async {
      switch (call.method) {
        case 'appOpenPresented':
          _onNativeAppOpenPresented();
          break;
        case 'appOpenDismissed':
          _onNativeAppOpenDismissed();
          break;
        case 'appOpenFailed':
          _onNativeAppOpenFailed();
          break;
        case 'interstitialPresented':
          _onNativeInterstitialPresented();
          break;
        case 'interstitialDismissed':
          _onNativeInterstitialDismissed();
          break;
        case 'interstitialFailed':
          _onNativeInterstitialFailed();
          break;
      }
    });
  }

  void _onNativeAppOpenPresented() {
    debugPrint('[AppOpen] native presented');
    _showingFullscreen = true;
    _fullscreenPresented = true;
    _fullscreenOwner = _slotAppOpen;
    _fullscreenOwnerSince = DateTime.now();
    _coldStartAppOpenUntil = null;
    AppAnalytics.adShownEvent(
      format: 'app_open',
      placement: 'app_open',
      adUnitId: appOpenAdUnitId,
    );
  }

  void _onNativeAppOpenDismissed() {
    debugPrint('[AppOpen] native dismissed');
    AppAnalytics.adClosed(
      format: 'app_open',
      placement: AppAnalytics.adPlacementHomeScreenButton,
    );
    final DateTime at = DateTime.now();
    _lastAppOpenAt = at;
    _lastFullscreenAt = at;
    _saveStamp(PrefsService.kLastAppOpenAt, at);
    _showingFullscreen = false;
    _fullscreenPresented = false;
    _releaseFullscreenSlot(_slotAppOpen);
    _releaseInlineAdsHold();
    notifyListeners();
  }

  void _onNativeAppOpenFailed() {
    debugPrint('[AppOpen] native failed to present');
    _showingFullscreen = false;
    _releaseFullscreenSlot(_slotAppOpen);
    _releaseInlineAdsHold();
  }

  void _onNativeInterstitialPresented() {
    debugPrint('[Inter] native presented');
    _showingFullscreen = true;
    _fullscreenPresented = true;
    _fullscreenOwner = _slotInterstitial;
    _fullscreenOwnerSince = DateTime.now();
    AppAnalytics.adShownEvent(
      format: 'interstitial',
      placement: _offeredPlacement?.name ?? 'navigation',
      adUnitId: interstitialAdUnitId,
    );
  }

  void _onNativeInterstitialDismissed() {
    debugPrint('[Inter] native dismissed');
    AppAnalytics.adClosed(
      format: 'interstitial',
      placement: AppAnalytics.adPlacementHomeScreenButton,
    );
    _stampInterstitialShown(DateTime.now());
    _showingFullscreen = false;
    _fullscreenPresented = false;
    _releaseFullscreenSlot(_slotInterstitial);
    _releaseInlineAdsHold();
    unawaited(loadInterstitial());
  }

  void _onNativeInterstitialFailed() {
    debugPrint('[Inter] native failed to present');
    _showingFullscreen = false;
    _releaseFullscreenSlot(_slotInterstitial);
    _releaseInlineAdsHold();
    unawaited(loadInterstitial());
  }

  /// MainActivity is in front. An AdActivity that was covering us is gone,
  /// even if onAdDismissed never ran.
  void onAndroidActivityResumed() {
    if (!_android) return;
    _releaseStuckFullscreenIfHostVisible();
  }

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
      'unitId': appOpenAdUnitId,
    });
    await _iosInvoke('configureInterstitial', <String, Object>{
      'enabled': interstitialAdsEnabled && !adsMuted,
      'unitId': interstitialAdUnitId,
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
    bool firstInstall = false,
  }) {
    return homeReady &&
        !alreadyOffered &&
        !muted &&
        adsEnabled &&
        !firstInstall;
  }

  /// True once splash / onboarding are gone and the converter is on screen.
  void setHomeReady(bool ready) {
    if (_homeReady == ready) return;
    _homeReady = ready;
    debugPrint('[Ads] homeReady=$ready');
    if (ready) {
      _enabled = true;
      // Fill interstitial while the user is on home so the first feature
      // screen does not wait on a cold request.
      unawaited(loadInterstitial());
    }
  }

  // Live units only. There is no demo-unit branch in this app any more, and
  // the demo IDs are no longer compiled into it — the binary cannot request
  // `ca-app-pub-3940256099942544/…`, so no format can serve a "Test Ad".
  //
  // The banner was the only format that ever did: BottomAdSlot called
  // useBannerSampleFallback() on the FIRST no-fill, which flipped a static
  // and made bannerAdUnitId return Google's demo unit for the rest of the
  // session. Interstitial / App Open went through _handleNoFill, which
  // already refused to swap on Android — which is exactly why every other
  // format was serving real ads and only the bottom banner was not.

  /// The one switch. There is no automatic fallback to demo units anywhere
  /// else: a no-fill is always answered by retrying the live unit.
  static bool get useTestUnits {
    if (AppConfig.iosUseTestAdUnits &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      return true;
    }
    return AppConfig.useTestAdUnits;
  }

  /// Android GMA Next-Gen SDK. Must match `--dart-define=USE_NEXT_GEN_SDK=true`
  /// so the plugin compiles `ads-mobile-sdk` instead of `play-services-ads`.
  static const bool useNextGenSdk =
      bool.fromEnvironment('USE_NEXT_GEN_SDK', defaultValue: false);

  /// Ads the Next-Gen Preload API keeps in memory per format. The SDK
  /// refills this buffer on its own — we do not schedule request retries.
  static const int preloadBufferSize = 1;
  static const String _preloadInterstitialId = 'interstitial';
  static const String _preloadRewardedId = 'rewarded';
  static const String _preloadAppOpenId = 'app_open';

  /// AdMob error code 3 = no fill. Retrying that in a loop is treated as
  /// invalid traffic.
  static const int noFillErrorCode = 3;
  static const Duration noFillCooldown = Duration(minutes: 5);
  static const int maxInlineLoadAttempts = 2;

  bool _interstitialPreloaderStarted = false;
  bool _rewardedPreloaderStarted = false;
  bool _appOpenPreloaderStarted = false;
  DateTime? _interstitialNoFillUntil;
  DateTime? _rewardedNoFillUntil;
  DateTime? _appOpenNoFillUntil;

  static bool isNoFill({required int code, String? message}) {
    if (code == noFillErrorCode) return true;
    final String m = (message ?? '').toLowerCase();
    return m.contains('no fill') ||
        m.contains('no-fill') ||
        m.contains('nofill');
  }

  static bool shouldRetryInlineLoad({
    required int code,
    String? message,
    required int failedAttempts,
  }) {
    if (isNoFill(code: code, message: message)) return false;
    return failedAttempts < maxInlineLoadAttempts;
  }

  bool _isNoFillCooling(DateTime? until) =>
      until != null && DateTime.now().isBefore(until);

  static String get interstitialAdUnitId {
    if (useTestUnits) {
      return _android
          ? AppConfig.testInterstitialAdUnitId
          : AppConfig.iosTestInterstitialAdUnitId;
    }
    if (_android) return AppConfig.androidInterstitialAdUnitId;
    return _iosInterstitialSlot.isEven
        ? AppConfig.iosInterstitialAdUnitId
        : AppConfig.iosInterstitialAdUnitId2;
  }

  static String get rewardedAdUnitId => useTestUnits
      ? (_android
          ? AppConfig.testRewardedAdUnitId
          : AppConfig.iosTestRewardedAdUnitId)
      : (_android
          ? AppConfig.androidRewardedAdUnitId
          : AppConfig.iosRewardedAdUnitId);

  static String get rewardedInterstitialAdUnitId => useTestUnits
      ? (_android
          ? AppConfig.testRewardedInterstitialAdUnitId
          : AppConfig.iosTestRewardedInterstitialAdUnitId)
      : (_android
          ? AppConfig.androidRewardedInterstitialAdUnitId
          : AppConfig.iosRewardedInterstitialAdUnitId);

  static String get bannerAdUnitId {
    if (useTestUnits) {
      return _android
          ? AppConfig.testBannerAdUnitId
          : AppConfig.iosTestBannerAdUnitId;
    }
    if (_android) return AppConfig.androidBannerAdUnitId;
    return _iosBannerSlot.isEven
        ? AppConfig.iosBannerAdUnitId
        : AppConfig.iosBannerAdUnitId2;
  }

  static void rotateIosBannerUnit() {
    if (_android || useTestUnits) return;
    _iosBannerSlot++;
  }

  static String get nativeAdUnitId => useTestUnits
      ? (_android
          ? AppConfig.testNativeAdUnitId
          : AppConfig.iosTestNativeAdUnitId)
      : (_android
          ? AppConfig.androidNativeAdUnitId
          : AppConfig.iosNativeAdUnitId);

  static String get appOpenAdUnitId => useTestUnits
      ? (_android
          ? AppConfig.testAppOpenAdUnitId
          : AppConfig.iosTestAppOpenAdUnitId)
      : (_android
          ? AppConfig.androidAppOpenAdUnitId
          : AppConfig.iosAppOpenAdUnitId);

  void _onRemoteChanged() {
    _syncInterstitialFloor();
    if (!adsMasterEnabled) {
      _pendingAppOpenShow = false;
      _allowColdStartAppOpen = false;
      _coldStartAppOpenUntil = null;
      _clearLoadedAds();
      unawaited(_syncIosMuted());
      notifyListeners();
      return;
    }
    if (!_sdkReady) {
      unawaited(initialize());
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
    if (!bannerAdsEnabled) {
      _banner?.dispose();
      _banner = null;
    }
    unawaited(_syncPreloaders());
    unawaited(_syncIosMuted());
    notifyListeners();
  }

  Future<void> initialize() async {
    if (!isSupported) return;
    if (_sdkReady) return;
    final Future<void>? inFlight = _initFuture;
    if (inFlight != null) return inFlight;
    final Future<void> started = _doInitialize();
    _initFuture = started;
    await started;
  }

  Future<void> _doInitialize() async {
    _initialized = true;
    _bindHostChannel();
    try {
      // First Flutter frame is already on screen (splash post-frame).
      // UMP first (form in EEA/UK/CH, skip when notRequired), then ATT
      // even if the user declined UMP, then Mobile Ads. Never reverse this.
      await _requestConsent();
      await IosTracking.request();
      await _refreshPrivacyOptions();
      if (!adsMasterEnabled) {
        debugPrint(
          '[Ads] Mobile Ads skipped after UMP/ATT: remote ads_enabled='
          '${_remote.adsEnabled}',
        );
        _initFuture = null;
        notifyListeners();
        return;
      }
      // Do not register testDeviceIds. That made this phone serve Google
      // sample creatives on live unit IDs (Internal testing looked mixed).
      await MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(),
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
    // One line that explains "no ads at all" without any other digging.
    // adsMuted here is almost always a leftover on the test device: a
    // sandbox purchase sets kPremium=true, and watching the rewarded ad
    // sets kAdsFreeUntil — both persist when a new build is installed over
    // the old one, and both silence every format.
    if (useTestUnits) {
      debugPrint('[Ads] ===== TEST AD UNITS ARE ON =====');
      debugPrint('[Ads] every format is requesting a Google demo unit, which '
          'always fills. Set AppConfig.useTestAdUnits = false before any '
          'real build.');
    }
    debugPrint(
      '[Ads] ready. nextGen=$useNextGenSdk preloadBuffer=$preloadBufferSize '
      'testUnits=$useTestUnits muted=$adsMuted premium=$_premium '
      'adFreeLeft=${adsFreeRemaining.inMinutes}min '
      'master=$adsMasterEnabled failed=$_failed',
    );
    debugPrint('[Ads] units  banner=$bannerAdUnitId');
    debugPrint('[Ads] units  inter =$interstitialAdUnitId');
    debugPrint('[Ads] units  native=$nativeAdUnitId');
    debugPrint('[Ads] units  appOpen=$appOpenAdUnitId');
    debugPrint('[Ads] units  rewarded=$rewardedAdUnitId');
    if (adsMuted) {
      debugPrint(
        '[Ads] *** EVERY AD IS MUTED. '
        'premium=$_premium adFreeLeft=${adsFreeRemaining.inMinutes}min '
        'master=$adsMasterEnabled — uninstall the app (not install-over) '
        'to clear this test state. ***',
      );
    }
    notifyListeners();
    unawaited(_syncIosMuted());
    unawaited(_afterConsent());
    unawaited(_syncPreloaders());
    if (_homeReady && !adsMuted && interstitialAdsEnabled) {
      unawaited(loadInterstitial());
    }
  }

  Future<void> _afterConsent() async {
    try {
      lastCanRequestAds =
          await ConsentInformation.instance.canRequestAds();
      final ConsentStatus status =
          await ConsentInformation.instance.getConsentStatus();
      lastConsentStatus = status.name;
      debugPrint('[Ads] consent: canRequestAds=$lastCanRequestAds '
          'status=${status.name}');
      await _refreshPrivacyOptions();
      if (lastCanRequestAds == false) {
        debugPrint(
          '[Ads] *** CONSENT NOT GRANTED — AdMob will not fill live ad '
          'units on this device. Publish a GDPR/UMP message in AdMob '
          '(Privacy & messaging) and make sure it covers this region. ***',
        );
      }
    } catch (e) {
      debugPrint('[Ads] consent status unavailable: $e');
    }
    notifyListeners();
    unawaited(_syncPreloaders());
    if (_homeReady && !adsMuted && appOpenAdsEnabled) {
      _pendingAppOpenShow = true;
      unawaited(_tryPresentAppOpen());
    }
  }

  /// Load App Open during onboarding so it can show the instant the
  /// last intro screen closes — not after the home converter paints.
  Future<void> preloadLaunchAppOpen() async {
    if (_suppressAppOpenThisLaunch) return;
    if (!isSupported || adsMuted || !appOpenAdsEnabled) return;
    await initialize();
    await loadAppOpen();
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
      await _iosInvoke('pinWindow');
    }
    unawaited(loadAppOpen());
    final DateTime deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_appOpen != null) return;
      try {
        if (await AppOpenAdPreloader.isAdAvailable(_preloadAppOpenId)) {
          return;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }

  /// Show the cold-start app-open ad the instant splash / onboarding
  /// close. Home may be underneath; do not wait for it to finish painting.
  Future<void> presentColdStartAppOpen() async {
    if (_suppressAppOpenThisLaunch) {
      debugPrint('[AppOpen] cold start skipped: first-install session');
      _coldStartOffered = true;
      _releaseInlineAdsHold();
      return;
    }
    if (!isSupported) return;
    setHomeReady(true);
    _enabled = true;
    if (_coldStartOffered) return;
    final bool offer = canOfferColdStart(
      homeReady: true,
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
      _releaseInlineAdsHold();
      return;
    }
    _coldStartOffered = true;
    _allowColdStartAppOpen = true;
    _coldStartAppOpenUntil =
        DateTime.now().add(const Duration(seconds: 25));
    _pendingAppOpenShow = true;
    bool ready = _appOpen != null;
    if (!ready) {
      try {
        ready = await AppOpenAdPreloader.isAdAvailable(_preloadAppOpenId);
      } catch (_) {}
    }
    if (!ready) {
      await waitUntilAppOpenReady(const Duration(seconds: 2));
    }
    if (!_android) {
      debugPrint(
        '[AppOpen] iOS cold start muted=$adsMuted premium=$_premium '
        'appOpenEnabled=$appOpenAdsEnabled unit=$appOpenAdUnitId',
      );
      await _syncIosMuted();
      await _iosInvoke('pinWindow');
    }
    _pendingAppOpenShow = true;
    try {
      await _tryPresentAppOpen();
    } finally {
      _holdInlineUntilAppOpenSettled = false;
      if (!_showingFullscreen && !_appOpenShowLock) {
        _releaseInlineAdsHold();
      }
    }
    _armColdStartAppOpenRetries();
  }

  void _armColdStartAppOpenRetries() {
    for (final int sec in <int>[1, 3]) {
      Future<void>.delayed(Duration(seconds: sec), () {
        if (!_allowColdStartAppOpen || adsMuted || !appOpenAdsEnabled) return;
        if (_showingFullscreen || _appOpenShowLock) return;
        if (_lastAppOpenAt != null) return;
        debugPrint('[AppOpen] cold-start present retry after ${sec}s');
        _pendingAppOpenShow = true;
        unawaited(_tryPresentAppOpen());
      });
    }
  }

  Future<void> enableReturnAds() async {
    if (!isSupported) return;
    setHomeReady(true);
    _enabled = true;
    if (!_sdkReady) {
      await initialize();
    }
    unawaited(_syncPreloaders());
    unawaited(loadInterstitial());
    // Rewarded-interstitial is not loaded here any more. _showRewardedInterstitial
    // has no callers, so the format can never reach the screen — every request
    // was an ad fetched and thrown away. It also uses unit
    // .../8561640933, which is not in the account's unit list, so each attempt
    // failed and retried, filling the log with errors that looked like a real
    // ads problem. loadRewardedInterstitial() still exists for when a caller
    // is added.
    if (!_coldStartOffered && !adsMuted && appOpenAdsEnabled) {
      unawaited(presentColdStartAppOpen());
      Future<void>.delayed(const Duration(seconds: 16), () {
        if (!_holdInlineUntilAppOpenSettled) return;
        if (_showingFullscreen || _appOpenShowLock) return;
        debugPrint('[Ads] releasing inline hold after App Open wait');
        _releaseInlineAdsHold();
      });
    } else {
      _releaseInlineAdsHold();
    }
  }

  bool get _coldStartAppOpenBlockingInterstitial {
    final DateTime? until = _coldStartAppOpenUntil;
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _coldStartAppOpenUntil = null;
      return false;
    }
    return true;
  }

  Future<void> _suppressInlineAdsForFullscreen() async {
    _suppressInlineAds = true;
    notifyListeners();
    // Two frames so the banner's platform view is really gone from the tree
    // before the full-screen ad is handed to the SDK.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }

  /// Formerly flipped the window into [SystemUiMode.immersiveSticky] before
  /// every full-screen ad and back to edge-to-edge afterwards. On Android 15+
  /// the app is permanently edge-to-edge anyway, so all this did was hide and
  /// restore the system bars around each ad — changing the window insets
  /// twice, which made the page content and the banner jump. Dropping the
  /// inline [AdWidget]s (above) is what actually stops a platform view
  /// compositing over the ad.
  void _restoreSystemUi() {}

  void _releaseInlineAdsHold() {
    _holdInlineUntilAppOpenSettled = false;
    if (!_fullscreenFlag) {
      _suppressInlineAds = false;
    }
    notifyListeners();
  }

  /// Android only: AppStateEventNotifier reports the whole app (process)
  /// going to background / foreground. Our own full-screen ads, the Play
  /// purchase sheet and permission dialogs run inside the app, so they do
  /// NOT count as background, which is exactly what we want.
  /// iOS resume ads are decided natively (NativeAppOpenAd.handleBecomeActive).
  void _onNativeAppState(AppState state) {
    if (state == AppState.background) {
      _seenAppBackground = true;
      markBackgrounded();
      return;
    }
    if (state != AppState.foreground) return;
    _releaseStuckFullscreenIfHostVisible();
    unawaited(_maybeShowResumeAppOpen(reason: 'app_state'));
  }

  /// Flutter lifecycle backup for resume App Open. AppStateEventNotifier
  /// does not fire on every Android device / OS version.
  Future<void> onHostResumed() async {
    // Flutter can emit resumed while AdActivity is still launching. Keep
    // the slot for a few seconds; MainActivity.onResume is the real "ad
    // is gone" signal.
    _releaseStuckFullscreenIfHostVisible(
      minAge: const Duration(seconds: 3),
    );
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
    await StoreEnvironment.resolve();
    await _requestConsentForm();
  }

  Future<void> _requestConsentForm() async {
    try {
      await _waitForPresenter();
      await _clearLeftoverTesterConsent();
      if (_umpDebug && _remote.umpTestersReset) {
        // Xcode debug only. TestFlight / App Store keep real geography so
        // live units can fill; demo units ignore UMP and always fill.
        try {
          await ConsentInformation.instance.reset();
        } catch (e) {
          debugPrint('[Ads] UMP reset failed: $e');
        }
      }
      // One more attempt when the form failed (iOS: root view controller
      // not ready yet is the usual reason).
      for (int attempt = 1; attempt <= 2; attempt++) {
        final FormError? error = await _updateAndShowConsent(attempt);
        if (error == null) break;
        debugPrint('[Ads] UMP attempt $attempt failed: '
            '${error.errorCode} ${error.message}');
        if (attempt == 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        await _waitForPresenter();
      }
      await _logConsentState('after update');
    } catch (e) {
      debugPrint('UMP consent skipped: $e');
    }
    unawaited(_recordConsent());
  }

  /// Xcode debug / profile only. TestFlight sandboxReceipt must not force
  /// EEA — that made `canRequestAds` false, so live units no-filled while
  /// Google demo units still served.
  bool get _umpDebug => !kReleaseMode;

  /// Drops EEA consent saved by 303–306 tester builds, once per install.
  Future<void> _clearLeftoverTesterConsent() async {
    if (!kReleaseMode) return;
    if (_prefs.getBool(PrefsService.kUmpClearedTesterEea) ?? false) return;
    try {
      await ConsentInformation.instance.reset();
      debugPrint('[Ads] UMP: cleared leftover tester EEA consent');
    } catch (e) {
      debugPrint('[Ads] UMP leftover reset failed: $e');
    }
    await _prefs.setBool(PrefsService.kUmpClearedTesterEea, true);
  }

  /// Why the UMP form is (not) going to show, in one console line.
  Future<void> _logConsentState(String when) async {
    try {
      final ConsentStatus status =
          await ConsentInformation.instance.getConsentStatus();
      final bool available =
          await ConsentInformation.instance.isConsentFormAvailable();
      final bool canRequest =
          await ConsentInformation.instance.canRequestAds();
      debugPrint('[Ads] UMP $when: status=${status.name} '
          'formAvailable=$available canRequestAds=$canRequest '
          'debug=$_umpDebug forceEea=${_remote.umpTestersForceEea} '
          'testIds=${_umpTestDeviceIds.length}');
    } catch (e) {
      debugPrint('[Ads] UMP $when: status unavailable ($e)');
    }
  }

  /// iOS presents the UMP form from the key window's root view controller.
  /// Before the first frame / while inactive there is none and the form
  /// fails silently, so wait until the app is really on screen.
  Future<void> _waitForPresenter() async {
    // Android presents from the Activity; only iOS needs a key window.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    for (int i = 0; i < 50; i++) {
      final AppLifecycleState? state =
          WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // The google_mobile_ads plugin presents the UMP form from
    // UIApplication.keyWindow.rootViewController (its registrar has no
    // view controller under UIScene). Make sure that is the Flutter window.
    await _iosInvoke('pinWindow');
  }

  /// Runs requestConsentInfoUpdate and then loadAndShowConsentFormIfRequired
  /// (Google's reference flow — no isConsentFormAvailable gate; the SDK
  /// returns immediately when no form is needed). Resolves with the error
  /// that stopped the form, or null.
  Future<FormError?> _updateAndShowConsent(int attempt) async {
    final Completer<FormError?> done = Completer<FormError?>();
    void finish(FormError? error) {
      if (!done.isCompleted) done.complete(error);
    }

    ConsentInformation.instance.requestConsentInfoUpdate(
      _consentParams(),
      () async {
        await _logConsentState('info updated (attempt $attempt)');
        try {
          ConsentForm.loadAndShowConsentFormIfRequired((FormError? error) {
            if (error != null) {
              debugPrint('[Ads] UMP form error: ${error.errorCode} '
                  '${error.message}');
            } else {
              debugPrint('[Ads] UMP form flow finished');
            }
            unawaited(_recordConsent());
            finish(error);
          });
        } catch (e) {
          debugPrint('[Ads] UMP loadAndShow threw: $e');
          finish(null);
        }
      },
      (FormError error) {
        debugPrint('[Ads] UMP info update failed: ${error.errorCode} '
            '${error.message}');
        unawaited(_recordConsent());
        finish(error);
      },
    );
    return done.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        debugPrint('[Ads] UMP form timed out after 60s');
        return null;
      },
    );
  }

  List<String> get _umpTestDeviceIds => <String>{
        ...AppConfig.umpTestDeviceIds,
        ..._remote.umpTestDeviceIds,
      }.toList(growable: false);

  /// Production and TestFlight: real geography so live AdMob units can
  /// fill. Debug may force EEA to QA the form. The UMP SDK only honours
  /// forced geography on simulators and hashed [testIdentifiers].
  ConsentRequestParameters _consentParams() {
    if (!_umpDebug) {
      return ConsentRequestParameters(tagForUnderAgeOfConsent: false);
    }
    final bool forceEea = _remote.umpTestersForceEea;
    final List<String> testIds = _umpTestDeviceIds;
    if (!forceEea && testIds.isEmpty) {
      return ConsentRequestParameters(tagForUnderAgeOfConsent: false);
    }
    if (forceEea && testIds.isEmpty) {
      debugPrint('[Ads] UMP: EEA forced for this debug build, but no test '
          'device IDs are registered. A physical device keeps its real '
          'geography; add the hashed ID the UMP SDK prints in the console '
          'to Remote Config `ump_test_device_ids` or '
          'AppConfig.umpTestDeviceIds.');
    }
    return ConsentRequestParameters(
      tagForUnderAgeOfConsent: false,
      consentDebugSettings: ConsentDebugSettings(
        debugGeography: forceEea
            ? DebugGeography.debugGeographyEea
            : DebugGeography.debugGeographyDisabled,
        testIdentifiers: testIds.isEmpty ? null : testIds,
      ),
    );
  }

  bool _privacyOptionsRequired = false;

  /// True only when UMP says the privacy-options entry point is required.
  bool get privacyOptionsRequired => _privacyOptionsRequired;

  Future<void> _refreshPrivacyOptions() async {
    try {
      final PrivacyOptionsRequirementStatus status =
          await ConsentInformation.instance.getPrivacyOptionsRequirementStatus();
      final bool required =
          status == PrivacyOptionsRequirementStatus.required;
      if (required != _privacyOptionsRequired) {
        _privacyOptionsRequired = required;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[Ads] privacy options status failed: $e');
    }
  }

  /// Opens the UMP privacy options form. Call only when
  /// [privacyOptionsRequired] is true.
  Future<void> showPrivacyOptions() async {
    try {
      await ConsentForm.showPrivacyOptionsForm((FormError? error) {
        if (error != null) {
          debugPrint('[Ads] privacy options error: ${error.message}');
        }
      });
    } catch (e) {
      debugPrint('[Ads] privacy options failed: $e');
    }
    await _refreshPrivacyOptions();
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

  /// A no-fill is never answered by swapping in Google's demo units, and it
  /// is never retried in a loop. The demo IDs are no longer compiled in.
  bool _handleNoFill(LoadAdError error, String label) {
    final bool noFill =
        isNoFill(code: error.code, message: error.message);
    debugPrint(
      '$label ${noFill ? 'no-fill' : 'load-fail'} (code ${error.code}); '
      '${noFill ? 'not retrying' : 'caller decides retry'}',
    );
    return noFill;
  }

  void _onPreloadFailed({
    required String format,
    required AdError error,
    required Future<void> Function() stop,
    required void Function(DateTime until) markCooling,
  }) {
    AppAnalytics.adFailedToLoad(
      format: format,
      code: '${error.code}',
      message: error.message,
    );
    debugPrint('[$format] preload failed: $error');
    if (!isNoFill(code: error.code, message: error.message)) return;
    debugPrint(
      '[$format] no-fill — stopping preloader for '
      '${noFillCooldown.inMinutes}m to avoid invalid traffic',
    );
    markCooling(DateTime.now().add(noFillCooldown));
    unawaited(stop());
  }

  /// Google's demo publisher prefix, kept only so the diagnostics sheet can
  /// assert that nothing is using it.
  static const String demoPublisherPrefix = 'ca-app-pub-3940256099942544';

  /// What the banner actually asked for last, surfaced in the on-device
  /// diagnostics sheet (long-press the Premium title) so "is this a real
  /// unit?" can be answered on the phone instead of over logcat.
  static String? lastBannerUnitId;
  static String? lastBannerSize;
  static String? lastBannerError;

  /// UMP consent outcome. When [lastCanRequestAds] is false, AdMob will not
  /// fill live units on this device no matter what the app does — but demo
  /// units still serve, which is why test ads can look fine while a store
  /// build shows nothing.
  static bool? lastCanRequestAds;
  static String? lastConsentStatus;

  static const bool allowSampleUnitFallback = false;

  static bool get usingDemoUnits =>
      bannerAdUnitId.startsWith(demoPublisherPrefix) ||
      interstitialAdUnitId.startsWith(demoPublisherPrefix) ||
      nativeAdUnitId.startsWith(demoPublisherPrefix) ||
      appOpenAdUnitId.startsWith(demoPublisherPrefix);

  /// Retained so existing call sites keep compiling. They no longer change
  /// which unit is requested — they only log.
  void useNativeSampleFallback() {
    debugPrint('[Native] no-fill; staying on the live unit');
  }

  static void useBannerSampleFallback() {
    debugPrint('[Banner] no-fill; staying on the live unit');
  }

  Future<void>? _syncPreloadersInFlight;

  Future<void> _syncPreloaders() async {
    if (_syncPreloadersInFlight != null) {
      return _syncPreloadersInFlight;
    }
    final Future<void> work = _syncPreloadersBody();
    _syncPreloadersInFlight = work;
    try {
      await work;
    } finally {
      if (identical(_syncPreloadersInFlight, work)) {
        _syncPreloadersInFlight = null;
      }
    }
  }

  Future<void> _syncPreloadersBody() async {
    if (!_sdkReady || adsMuted || !adsMasterEnabled) {
      await _stopFullscreenPreloaders();
      return;
    }
    // Start happens from loadInterstitial / loadRewarded / loadAppOpen
    // when a screen actually needs that format. Starting all three at
    // initialize() requested Rewarded (and often Interstitial / App Open)
    // before anything could show them.
    if (!interstitialAdsEnabled) {
      await _stopInterstitialPreloader();
    }
    if (!rewardedAdsEnabled) {
      await _stopRewardedPreloader();
    }
    if (!appOpenAdsEnabled) {
      await _stopAppOpenPreloader();
    }
  }

  Future<void> _stopFullscreenPreloaders() async {
    await _stopInterstitialPreloader();
    await _stopRewardedPreloader();
    await _stopAppOpenPreloader();
  }

  Future<void> _ensureInterstitialPreloader() async {
    if (!isSupported || !_sdkReady || adsMuted || !interstitialAdsEnabled) {
      return;
    }
    if (_isNoFillCooling(_interstitialNoFillUntil)) {
      debugPrint('[Inter] skip preload: no-fill cooldown');
      return;
    }
    if (!_android) {
      await _iosInvoke('pinWindow');
    }
    if (_interstitialPreloaderStarted) return;
    _interstitialPreloaderStarted = true;
    debugPrint(
      '[Inter] Next-Gen preloader start buffer=$preloadBufferSize '
      'unit=$interstitialAdUnitId',
    );
    try {
      await InterstitialAdPreloader.start(
        preloadId: _preloadInterstitialId,
        preloadConfiguration: PreloadConfiguration(
          adUnitId: interstitialAdUnitId,
          bufferSize: preloadBufferSize,
        ),
        callback: PreloadCallback(
          onAdPreloaded: (String id, ResponseInfo info) {
            _interstitialNoFillUntil = null;
            debugPrint('[Inter] preloaded id=$id');
            notifyListeners();
            if (_pendingInterstitialFresh &&
                _homeReady &&
                _enabled &&
                !adsMuted &&
                !_wouldOverlapNow()) {
              unawaited(_showInterstitial());
            }
          },
          onAdFailedToPreload: (String id, AdError error) {
            _onPreloadFailed(
              format: 'interstitial',
              error: error,
              stop: _stopInterstitialPreloader,
              markCooling: (DateTime until) {
                _interstitialNoFillUntil = until;
              },
            );
          },
          onAdsExhausted: (String id) {
            debugPrint('[Inter] preload buffer exhausted; SDK refilling');
          },
        ),
      );
    } catch (e) {
      _interstitialPreloaderStarted = false;
      debugPrint('[Inter] preloader start threw: $e');
    }
  }

  Future<void> _stopInterstitialPreloader() async {
    if (!_interstitialPreloaderStarted) return;
    _interstitialPreloaderStarted = false;
    try {
      await InterstitialAdPreloader.destroy(_preloadInterstitialId);
    } catch (e) {
      debugPrint('[Inter] preloader destroy: $e');
    }
  }

  Future<void> _ensureRewardedPreloader() async {
    if (!isSupported || !_sdkReady || adsMuted || !rewardedAdsEnabled) return;
    if (_isNoFillCooling(_rewardedNoFillUntil)) {
      debugPrint('[Rewarded] skip preload: no-fill cooldown');
      return;
    }
    if (_rewardedPreloaderStarted) return;
    _rewardedPreloaderStarted = true;
    debugPrint(
      '[Rewarded] Next-Gen preloader start buffer=$preloadBufferSize '
      'unit=$rewardedAdUnitId',
    );
    try {
      await RewardedAdPreloader.start(
        preloadId: _preloadRewardedId,
        preloadConfiguration: PreloadConfiguration(
          adUnitId: rewardedAdUnitId,
          bufferSize: preloadBufferSize,
        ),
        callback: PreloadCallback(
          onAdPreloaded: (String id, ResponseInfo info) {
            _rewardedNoFillUntil = null;
            debugPrint('[Rewarded] preloaded id=$id');
            notifyListeners();
          },
          onAdFailedToPreload: (String id, AdError error) {
            _onPreloadFailed(
              format: 'rewarded',
              error: error,
              stop: _stopRewardedPreloader,
              markCooling: (DateTime until) {
                _rewardedNoFillUntil = until;
              },
            );
          },
          onAdsExhausted: (String id) {
            debugPrint('[Rewarded] preload buffer exhausted; SDK refilling');
          },
        ),
      );
    } catch (e) {
      _rewardedPreloaderStarted = false;
      debugPrint('[Rewarded] preloader start threw: $e');
    }
  }

  Future<void> _stopRewardedPreloader() async {
    if (!_rewardedPreloaderStarted) return;
    _rewardedPreloaderStarted = false;
    try {
      await RewardedAdPreloader.destroy(_preloadRewardedId);
    } catch (e) {
      debugPrint('[Rewarded] preloader destroy: $e');
    }
  }

  Future<void> _ensureAppOpenPreloader() async {
    if (!isSupported || !_sdkReady || adsMuted || !appOpenAdsEnabled) return;
    if (_isNoFillCooling(_appOpenNoFillUntil)) {
      debugPrint('[AppOpen] skip preload: no-fill cooldown');
      return;
    }
    if (!_android) {
      await _iosInvoke('pinWindow');
    }
    if (_appOpenPreloaderStarted) return;
    _appOpenPreloaderStarted = true;
    debugPrint(
      '[AppOpen] Next-Gen preloader start buffer=$preloadBufferSize '
      'unit=$appOpenAdUnitId',
    );
    try {
      await AppOpenAdPreloader.start(
        preloadId: _preloadAppOpenId,
        preloadConfiguration: PreloadConfiguration(
          adUnitId: appOpenAdUnitId,
          bufferSize: preloadBufferSize,
        ),
        callback: PreloadCallback(
          onAdPreloaded: (String id, ResponseInfo info) {
            _appOpenNoFillUntil = null;
            debugPrint('[AppOpen] preloaded id=$id');
            notifyListeners();
            if (_pendingAppOpenShow &&
                !_showingFullscreen &&
                !_appOpenShowLock) {
              unawaited(_tryPresentAppOpen());
            }
          },
          onAdFailedToPreload: (String id, AdError error) {
            _onPreloadFailed(
              format: 'app_open',
              error: error,
              stop: _stopAppOpenPreloader,
              markCooling: (DateTime until) {
                _appOpenNoFillUntil = until;
              },
            );
          },
          onAdsExhausted: (String id) {
            debugPrint('[AppOpen] preload buffer exhausted; SDK refilling');
          },
        ),
      );
    } catch (e) {
      _appOpenPreloaderStarted = false;
      debugPrint('[AppOpen] preloader start threw: $e');
    }
  }

  Future<void> _stopAppOpenPreloader() async {
    if (!_appOpenPreloaderStarted) return;
    _appOpenPreloaderStarted = false;
    try {
      await AppOpenAdPreloader.destroy(_preloadAppOpenId);
    } catch (e) {
      debugPrint('[AppOpen] preloader destroy: $e');
    }
  }

  /// Starts the Next-Gen preloader. Request timing is owned by the SDK.
  Future<void> loadInterstitial() async {
    if (!isSupported || adsMuted || !interstitialAdsEnabled) return;
    if (!_sdkReady) return;
    await _ensureInterstitialPreloader();
  }

  Future<void> loadRewarded() async {
    if (!isSupported || adsMuted || !rewardedAdsEnabled) return;
    if (!_sdkReady) return;
    await _ensureRewardedPreloader();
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
    if (!_sdkReady) return;
    if (!_android) await _iosInvoke('pinWindow');
    await _ensureAppOpenPreloader();
  }

  void markBackgrounded() {
    if (_fullscreenFlag || _appOpenShowLock || _interstitialShowLock) {
      debugPrint('[Ads] ignore background stamp (fullscreen ad up)');
      return;
    }
    _backgroundedAt = DateTime.now();
  }

  /// Anchored adaptive if its height is ≤50 dp, otherwise standard 320×50.
  /// Never requests medium rectangle / 300×250.
  Future<void> loadBanner({required int width}) async {
    if (!isSupported || adsMuted || !bannerAdsEnabled) return;
    if (!_sdkReady) return;
    if (width < 32) return;
    if (_loadingBanner && _lastBannerWidth == width) return;
    if (_banner != null && _lastBannerWidth == width) return;

    _lastBannerWidth = width;
    _loadingBanner = true;
    _banner?.dispose();
    _banner = null;

    AdSize size = AdSize.banner;
    try {
      final AnchoredAdaptiveBannerAdSize? adaptive =
          await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
        width,
      );
      if (adaptive != null &&
          adaptive.height > 0 &&
          adaptive.height <= AppConfig.bannerAdMaxHeightDp) {
        size = adaptive;
      }
    } catch (e) {
      debugPrint('[Banner] adaptive size failed: $e');
    }
    if (size.height > AppConfig.bannerAdMaxHeightDp) {
      size = AdSize.banner;
    }

    final String unitId = bannerAdUnitId;
    debugPrint('[Banner] loading $unitId ${size.width}x${size.height}');
    final BannerAd ad = BannerAd(
      adUnitId: unitId,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onPaidEvent: reportPaid,
        onAdLoaded: (Ad ad) {
          debugPrint('[Banner] loaded ${ad.adUnitId} ${size.width}x${size.height}');
          _loadingBanner = false;
          if (ad is! BannerAd) {
            ad.dispose();
            return;
          }
          _banner = ad;
          notifyListeners();
        },
        onAdFailedToLoad: (Ad ad, LoadAdError error) {
          AppAnalytics.adFailedToLoad(
            format: 'banner',
            code: '${error.code}',
            message: error.message,
          );
          debugPrint('[Banner] failed: $error');
          ad.dispose();
          if (identical(_banner, ad)) _banner = null;
          _loadingBanner = false;
          notifyListeners();
        },
        onAdImpression: (Ad ad) {
          AppAnalytics.adShownEvent(
            format: 'banner',
            placement: 'bottom',
            adUnitId: ad.adUnitId,
          );
        },
      ),
    );
    try {
      await ad.load();
    } catch (e) {
      debugPrint('[Banner] load threw: $e');
      ad.dispose();
      _loadingBanner = false;
    }
  }

  /// Preload while the user is on a dwell screen so the ad is ready on exit.
  void prepareReturnInterstitial() {
    if (adsMuted) return;
    if (!_homeReady || !interstitialAdsEnabled) return;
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

  /// Simulation result sheet. Interstitials now fire when the screen opens.
  Future<void> onSimulationResultDismissed() async {}

  /// Offer an interstitial when a main feature screen is opened.
  Future<void> offerInterstitial(InterstitialPlacement placement) async {
    _syncInterstitialFloor();
    debugPrint('[Inter] requested (${placement.name}) homeReady=$_homeReady '
        'enabled=$_enabled muted=$adsMuted sdk=$_sdkReady '
        'ready=${_interstitial != null} showing=$_showingFullscreen '
        'cooldown_ms=${_remote.interstitialCooldownMs} '
        'per_session=${_interstitialPolicy.sessionCap} '
        'shown=${_interstitialPolicy.shownThisSession}');
    _enabled = true;
    _homeReady = true;
    if (!_sdkReady) {
      await initialize();
    }
    if (adsMuted) {
      debugPrint('[Inter] skipped muted premium=$_premium');
      return;
    }
    if (_coldStartAppOpenBlockingInterstitial) {
      debugPrint('[Inter] deferred: cold-start App Open has priority');
      unawaited(loadInterstitial());
      return;
    }
    if (!interstitialAdsEnabled) {
      debugPrint('[Inter] skipped: remote flag off');
      return;
    }
    if (_wouldOverlapNow(includeClosedGap: false)) {
      debugPrint('[Inter] skipped overlap showing=$_showingFullscreen '
          'appOpenLock=$_appOpenShowLock interLock=$_interstitialShowLock');
      unawaited(loadInterstitial());
      return;
    }
    // Only `interstitial_after_app_open_sec` from Firebase. Default 0 —
    // never a hardcoded 8s/10s wait after App Open.
    final int afterAppOpenSec =
        cooldownLeft(_lastAppOpenAt, _remote.gapAfterAppOpen);
    if (afterAppOpenSec > 0) {
      debugPrint('[Inter] gated ${placement.name}: ${afterAppOpenSec}s '
          'after App Open (interstitial_after_app_open_sec='
          '${_remote.interstitialAfterAppOpenSec})');
      unawaited(loadInterstitial());
      return;
    }
    final DateTime now = DateTime.now();
    // The only interstitial↔interstitial timer. Default 0; Firebase
    // `interstitial_cooldown_ms` is the source of truth.
    debugPrint(
      '[Inter] cooldown interstitial_cooldown_ms='
      '${_remote.interstitialCooldownMs} '
      '(${interstitialCooldown.inSeconds}s) lastAt=$_lastInterstitialAt',
    );
    final int cooldownSec =
        cooldownLeft(_lastInterstitialAt, interstitialCooldown);
    if (cooldownSec > 0) {
      debugPrint('[Inter] gated ${placement.name} cooldown ${cooldownSec}s left '
          '(interstitial_cooldown_ms=${_remote.interstitialCooldownMs})');
      unawaited(loadInterstitial());
      return;
    }
    if (!_interstitialPolicy.noteEligible(placement, now)) {
      debugPrint('[Inter] gated ${placement.name} '
          '${_interstitialPolicy.lastSkipReason} '
          'eligible=${_interstitialPolicy.eligibleEvents} '
          'shown=${_interstitialPolicy.shownThisSession} '
          'cap=${_interstitialPolicy.sessionCap}');
      unawaited(loadInterstitial());
      return;
    }
    _offeredPlacement = placement;
    _screenChangesSinceAd = 0;
    _featureExits++;
    AppAnalytics.adRequested(
      format: 'interstitial',
      placement: AppAnalytics.adPlacementHomeScreenButton,
    );
    await _showInterstitial();
  }

  Future<void> showColdStartAppOpen() async {
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  Future<void> showAppOpenIfEligible() async {
    if (!_android) await _iosInvoke('pinWindow');
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  Future<void> _tryPresentAppOpen() async {
    if (_suppressAppOpenThisLaunch) return;
    if (!_pendingAppOpenShow || _appOpenShowLock) return;
    if (!_homeReady ||
        !_enabled ||
        adsMuted ||
        !appOpenAdsEnabled ||
        _wouldOverlapNow(includeAppOpenLock: false)) {
      debugPrint(
        '[AppOpen] skipped homeReady=$_homeReady enabled=$_enabled '
        'muted=$adsMuted showing=$_showingFullscreen '
        'appOpenLock=$_appOpenShowLock interLock=$_interstitialShowLock',
      );
      return;
    }
    if (!_canShowFullscreen(_remote.appOpenGap, last: _lastAppOpenAt)) {
      debugPrint('[AppOpen] skipped: cooldown '
          '${cooldownLeft(_lastAppOpenAt, _remote.appOpenGap)}s left');
      unawaited(loadAppOpen());
      return;
    }
    if (cooldownLeft(_lastInterstitialAt, _remote.gapAfterAppOpen) > 0) {
      debugPrint('[AppOpen] deferred: interstitial shown moments ago');
      Future<void>.delayed(_remote.gapAfterAppOpen, () {
        if (!adsMuted) unawaited(_tryPresentAppOpen());
      });
      return;
    }
    AppOpenAd? ad = _appOpen;
    ad ??= await _waitForAppOpen();
    if (!_homeReady || adsMuted) {
      debugPrint(
        '[AppOpen] aborted after wait homeReady=$_homeReady muted=$adsMuted',
      );
      return;
    }
    if (ad == null) {
      debugPrint('[AppOpen] not loaded yet; waiting for a retry');
      AppAnalytics.adNotReady(
        format: 'app_open',
        placement: AppAnalytics.adPlacementHomeScreenButton,
      );
      unawaited(loadAppOpen());
      return;
    }
    await _waitUntilUiActive();
    if (!_homeReady ||
        adsMuted ||
        _wouldOverlapNow(includeAppOpenLock: false)) {
      debugPrint(
        '[AppOpen] aborted after ui wait homeReady=$_homeReady '
        'muted=$adsMuted showing=$_showingFullscreen',
      );
      return;
    }
    if (!_claimFullscreenSlot(_slotAppOpen)) {
      debugPrint('[AppOpen] skipped: slot held by $_fullscreenOwner');
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (!adsMuted) unawaited(_tryPresentAppOpen());
      });
      return;
    }
    _appOpenShowLock = true;
    bool dispatched = false;
    try {
      await _suppressInlineAdsForFullscreen();
      if (adsMuted ||
          _wouldOverlapNow(includeAppOpenLock: false, owner: _slotAppOpen)) {
        _releaseInlineAdsHold();
        return;
      }
      dispatched = await _presentAppOpen(ad);
      if (dispatched) {
        _pendingAppOpenShow = false;
        _allowColdStartAppOpen = false;
        _backgroundedAt = null;
      }
    } finally {
      _appOpenShowLock = false;
      if (!dispatched) {
        _releaseFullscreenSlot(_slotAppOpen);
        _releaseInlineAdsHold();
      }
    }
  }

  Future<void> _waitUntilUiActive({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final DateTime deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final AppLifecycleState? state =
          WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) return;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  /// Returns true once `show()` has actually been handed to the SDK, so the
  /// caller knows whether the full-screen slot is now owned by a live ad.
  Future<bool> _presentAppOpen(AppOpenAd ad) async {
    if (!_android) await _iosInvoke('pinWindow');
    if (_wouldOverlapNow(includeAppOpenLock: false, owner: _slotAppOpen)) {
      debugPrint(
        '[AppOpen] present skipped overlap showing=$_showingFullscreen '
        'interLock=$_interstitialShowLock',
      );
      _releaseInlineAdsHold();
      return false;
    }
    _showingFullscreen = true;
    _appOpen = null;
    bool presented = false;
    // Watchdog: if the SDK never reports back, a stuck flag would block
    // every later interstitial ("queued: another fullscreen ad is up").
    // Backstop for a show() that silently does nothing (seen on iOS when the
    // SDK cannot find a view controller). It must outlast a real ad: firing
    // while one is genuinely on screen is what allowed a second full-screen
    // ad to be drawn over it.
    Future<void>.delayed(const Duration(seconds: 30), () {
      if (presented || !_showingFullscreen) return;
      debugPrint('[AppOpen] no show callback after 30s; resetting');
      _showingFullscreen = false;
      _releaseFullscreenSlot(_slotAppOpen);
    });

    AppAnalytics.adRequested(
      format: 'app_open',
      placement: AppAnalytics.adPlacementHomeScreenButton,
    );
    ad.fullScreenContentCallback = FullScreenContentCallback<AppOpenAd>(
        onAdClicked: (AppOpenAd ad) {
        AppAnalytics.adClicked(
          format: 'app_open',
          placement: AppAnalytics.adPlacementHomeScreenButton,
        );
      },
        onAdShowedFullScreenContent: (AppOpenAd ad) {
        presented = true;
        _fullscreenPresented = true;
        debugPrint('[AppOpen] showed');
        _coldStartAppOpenUntil = null;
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
        AppAnalytics.adClosed(
          format: 'app_open',
          placement: AppAnalytics.adPlacementHomeScreenButton,
        );
        ad.dispose();
        _showingFullscreen = false;
        _pendingInterstitialShow = false;
        _releaseFullscreenSlot(_slotAppOpen);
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
        _releaseFullscreenSlot(_slotAppOpen);
        loadAppOpen();
      },
    );

    try {
      _markFullscreenDispatched();
      await ad.show();
      final DateTime until = DateTime.now().add(const Duration(seconds: 3));
      while (!presented && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      if (!presented) {
        debugPrint('[AppOpen] show() returned with no onAdShowed; releasing');
        _showingFullscreen = false;
        _releaseFullscreenSlot(_slotAppOpen);
        _releaseInlineAdsHold();
        loadAppOpen();
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('[AppOpen] show threw: $e');
      ad.dispose();
      _showingFullscreen = false;
      loadAppOpen();
      return false;
    }
  }

  /// Watch a rewarded video to hide ads for Remote Config
  /// `rewarded_ad_free_minutes` (default 60).
  Future<bool> watchToHideAds() async {
    if (!isSupported || !rewardedAdsEnabled) return false;
    RewardedAd? ad = _rewarded;
    if (ad == null) {
      await loadRewarded();
      try {
        if (await RewardedAdPreloader.isAdAvailable(_preloadRewardedId)) {
          ad = await RewardedAdPreloader.pollAd(_preloadRewardedId);
          if (ad != null) {
            ad.onPaidEvent = reportPaid;
            _rewarded = ad;
          }
        }
      } catch (e) {
        debugPrint('[Rewarded] poll failed: $e');
      }
      ad ??= _rewarded;
    }
    AppAnalytics.adRequested(
      format: 'rewarded',
      placement: AppAnalytics.adPlacementHomeScreenButton,
    );
    if (ad == null) {
      AppAnalytics.adNotReady(
        format: 'rewarded',
        placement: AppAnalytics.adPlacementHomeScreenButton,
      );
      return false;
    }

    // Same single slot as every other full-screen format.
    if (!_claimFullscreenSlot(_slotRewarded)) {
      debugPrint('[Rewarded] refused: slot held by $_fullscreenOwner');
      return false;
    }

    final Completer<bool> earned = Completer<bool>();
    _rewarded = null;
    await _suppressInlineAdsForFullscreen();
    _showingFullscreen = true;
    bool presented = false;
    // 6s was far shorter than the ad itself: a rewarded video runs 15–30s,
    // so this used to clear the busy flag while the user was still watching
    // and let another full-screen ad launch on top of it.
    Future<void>.delayed(const Duration(seconds: 45), () {
      if (presented || earned.isCompleted) return;
      debugPrint('[Rewarded] no show callback after 45s; resetting');
      _showingFullscreen = false;
      _releaseFullscreenSlot(_slotRewarded);
      earned.complete(false);
    });

    ad.fullScreenContentCallback = FullScreenContentCallback<RewardedAd>(
      onAdClicked: (RewardedAd ad) {
        AppAnalytics.adClicked(
          format: 'rewarded',
          placement: AppAnalytics.adPlacementHomeScreenButton,
        );
      },
      onAdShowedFullScreenContent: (RewardedAd ad) {
        presented = true;
        AppAnalytics.adShownEvent(
          format: 'rewarded',
          placement: 'hide_ads',
          adUnitId: ad.adUnitId,
        );
      },
      onAdDismissedFullScreenContent: (RewardedAd ad) {
        AppAnalytics.adClosed(
          format: 'rewarded',
          placement: AppAnalytics.adPlacementHomeScreenButton,
        );
        ad.dispose();
        _showingFullscreen = false;
        _releaseFullscreenSlot(_slotRewarded);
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
        _releaseFullscreenSlot(_slotRewarded);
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
      _releaseFullscreenSlot(_slotRewarded);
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
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 2));
    while (true) {
      try {
        if (await InterstitialAdPreloader.isAdAvailable(
          _preloadInterstitialId,
        )) {
          final InterstitialAd? ad =
              await InterstitialAdPreloader.pollAd(_preloadInterstitialId);
          if (ad != null) {
            ad.onPaidEvent = reportPaid;
            _interstitial = ad;
            return ad;
          }
        }
      } catch (e) {
        debugPrint('[Inter] poll failed: $e');
      }
      if (_interstitial != null) return _interstitial;
      if (!DateTime.now().isBefore(deadline)) break;
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    return _interstitial;
  }

  Future<AppOpenAd?> _waitForAppOpen() async {
    if (_appOpen != null) return _appOpen;
    unawaited(loadAppOpen());
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      if (_appOpen != null) return _appOpen;
      try {
        if (await AppOpenAdPreloader.isAdAvailable(_preloadAppOpenId)) {
          final AppOpenAd? ad =
              await AppOpenAdPreloader.pollAd(_preloadAppOpenId);
          if (ad != null) {
            ad.onPaidEvent = reportPaid;
            _appOpen = ad;
            return ad;
          }
        }
      } catch (e) {
        debugPrint('[AppOpen] poll failed: $e');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return _appOpen;
  }

  Future<void> _showInterstitial() async {
    if (!_android) await _iosInvoke('pinWindow');
    if (_interstitialShowLock ||
        _wouldOverlapNow(
          includeInterstitialLock: false,
          includeClosedGap: false,
        )) {
      debugPrint('[Inter] skipped show: overlap or already in flight');
      return;
    }
    // Claim the one full-screen slot before any await, and keep it until the
    // ad is confirmed gone. An App Open that is loading, presenting or on
    // screen already holds it, so this is where "interstitial over App Open"
    // now stops — regardless of which flag raced which.
    if (!_claimFullscreenSlot(_slotInterstitial)) {
      debugPrint('[Inter] skipped show: slot held by $_fullscreenOwner');
      unawaited(loadInterstitial());
      return;
    }
    _interstitialShowLock = true;
    bool dispatched = false;
    _queueInterstitial();
    try {
      if (!_sdkReady) {
        await initialize();
      }
      final InterstitialAd? ad = await _waitForInterstitial();
      if (ad == null) {
        debugPrint('[Inter] not loaded yet; will show if it loads in 20s');
        AppAnalytics.adNotReady(
          format: 'interstitial',
          placement: AppAnalytics.adPlacementHomeScreenButton,
        );
        unawaited(loadInterstitial());
        return;
      }

      await _waitUntilUiActive(
        timeout: const Duration(milliseconds: 250),
      );
      if (adsMuted ||
          _wouldOverlapNow(
            includeInterstitialLock: false,
            owner: _slotInterstitial,
            includeClosedGap: false,
          )) {
        debugPrint('[Inter] aborted muted=$adsMuted');
        return;
      }
      await _suppressInlineAdsForFullscreen();
      if (adsMuted ||
          _wouldOverlapNow(
            includeInterstitialLock: false,
            owner: _slotInterstitial,
            includeClosedGap: false,
          )) {
        _releaseInlineAdsHold();
        debugPrint('[Inter] aborted after inline hide muted=$adsMuted');
        return;
      }
      _showingFullscreen = true;
      _interstitial = null;
      bool presented = false;
      bool closed = false;

      ad.fullScreenContentCallback = FullScreenContentCallback<InterstitialAd>(
        onAdClicked: (InterstitialAd ad) {
          AppAnalytics.adClicked(
            format: 'interstitial',
            placement: AppAnalytics.adPlacementHomeScreenButton,
          );
        },
        onAdShowedFullScreenContent: (InterstitialAd ad) {
          presented = true;
          _fullscreenPresented = true;
          debugPrint('[Inter] showed');
          _pendingInterstitialShow = false;
          _screenChangesSinceAd = 0;
          AppAnalytics.adShownEvent(
            format: 'interstitial',
            placement: _offeredPlacement?.name ?? 'navigation',
            adUnitId: ad.adUnitId,
          );
        },
        onAdDismissedFullScreenContent: (InterstitialAd ad) {
          closed = true;
          debugPrint('[Inter] dismissed');
          AppAnalytics.adClosed(
            format: 'interstitial',
            placement: AppAnalytics.adPlacementHomeScreenButton,
          );
          // Cooldown starts when the user leaves the ad, not when it opens.
          _stampInterstitialShown(DateTime.now());
          ad.dispose();
          _showingFullscreen = false;
          _releaseFullscreenSlot(_slotInterstitial);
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
          _releaseFullscreenSlot(_slotInterstitial);
          loadInterstitial();
        },
      );

      if (!_android) await _iosInvoke('pinWindow');
      debugPrint('[Inter] show() called');
      // If the SDK never reports back (seen on iOS when it cannot find a
      // view controller to present from), don't leave _showingFullscreen
      // stuck: that would block every later full-screen ad.
      Future<void>.delayed(const Duration(seconds: 30), () {
        if (presented || closed || !_showingFullscreen) return;
        debugPrint('[Inter] no show callback after 30s; resetting');
        _showingFullscreen = false;
        _releaseFullscreenSlot(_slotInterstitial);
      });
      try {
        _markFullscreenDispatched();
        await ad.show();
        dispatched = true;
      } catch (e) {
        debugPrint('[Inter] show threw: $e');
        ad.dispose();
        _showingFullscreen = false;
        _pendingInterstitialShow = false;
        loadInterstitial();
      }
    } finally {
      _interstitialShowLock = false;
      // Nothing reached show() → hand the slot straight back. If it did, a
      // dismissed / failed callback frees it when the ad is really gone.
      if (!dispatched) _releaseFullscreenSlot(_slotInterstitial);
    }
  }

  Future<void> _showIosNativeInterstitial() async {
    if (_interstitialShowLock ||
        _wouldOverlapNow(
          includeInterstitialLock: false,
          includeClosedGap: false,
        )) {
      debugPrint('[Inter] skipped iOS show: overlap or already in flight');
      return;
    }
    if (!_claimFullscreenSlot(_slotInterstitial)) {
      debugPrint('[Inter] skipped iOS show: slot held by $_fullscreenOwner');
      unawaited(loadInterstitial());
      return;
    }
    _interstitialShowLock = true;
    try {
      await _iosInvoke('pinWindow');
      await _iosInvoke('configureInterstitial', <String, Object>{
        'enabled': interstitialAdsEnabled && !adsMuted,
        'unitId': interstitialAdUnitId,
      });
      debugPrint('[Inter] iOS native show() called unit=$interstitialAdUnitId');
      await _iosInvoke('showInterstitial');
    } catch (e) {
      debugPrint('[Inter] iOS native show failed: $e');
      _releaseFullscreenSlot(_slotInterstitial);
    } finally {
      _interstitialShowLock = false;
    }
  }

  /// QA: present App Open now, bypassing the cold-start / resume gates.
  Future<void> debugShowAppOpen() async {
    _homeReady = true;
    _enabled = true;
    if (!_sdkReady) {
      await initialize();
    }
    if (!_android) {
      await _syncIosMuted();
      await _iosInvoke('pinWindow');
    }
    _pendingAppOpenShow = true;
    await _tryPresentAppOpen();
  }

  /// QA: present an interstitial now, bypassing every-N / cooldown policy.
  Future<void> debugShowInterstitial() async {
    _homeReady = true;
    _enabled = true;
    if (!_sdkReady) {
      await initialize();
    }
    await _showInterstitial();
  }

  /// QA: same path as opening a feature screen, so `interstitial_cooldown_ms`
  /// is applied. Use this to test the cooldown; [debugShowInterstitial]
  /// skips it.
  Future<void> debugOfferInterstitial() async {
    _homeReady = true;
    _enabled = true;
    if (!_sdkReady) {
      await initialize();
    }
    await offerInterstitial(InterstitialPlacement.openMainScreen);
  }

  int get remoteInterstitialCooldownMs => _remote.interstitialCooldownMs;

  Future<void> debugClearInterstitialCooldown() async {
    _lastInterstitialAt = null;
    _interstitialPolicy.clearLastShown();
    await _prefs.remove(PrefsService.kLastInterstitialAt);
    _syncInterstitialFloor();
    debugPrint('[Inter] QA cooldown stamp cleared; wait is RC only');
    notifyListeners();
  }

  Future<void> enableIosDebugView() async {
    if (_android || kReleaseMode) return;
    await _iosInvoke('enableDebugView');
  }

  Future<void> _showRewardedInterstitial() async {
    final RewardedInterstitialAd? ad = _rewardedInterstitial;
    if (ad == null) {
      await _showInterstitial();
      return;
    }

    // This path had no overlap check of any kind — it went straight to
    // _showingFullscreen = true and show(). It has no callers today, but it
    // must not be the hole that reopens this bug later.
    if (!_claimFullscreenSlot(_slotRewardedInterstitial)) {
      debugPrint('[Inter] rewarded interstitial refused: '
          'slot held by $_fullscreenOwner');
      return;
    }
    await _waitUntilUiActive();
    await _suppressInlineAdsForFullscreen();
    _showingFullscreen = true;
    _rewardedInterstitial = null;
    bool presented = false;

    ad.fullScreenContentCallback =
        FullScreenContentCallback<RewardedInterstitialAd>(
      onAdShowedFullScreenContent: (RewardedInterstitialAd ad) {
        presented = true;
        debugPrint('[Inter] rewarded interstitial showed');
        _screenChangesSinceAd = 0;
        AppAnalytics.adShownEvent(
          format: 'rewarded_interstitial',
          placement: 'navigation',
          adUnitId: ad.adUnitId,
        );
      },
      onAdDismissedFullScreenContent: (RewardedInterstitialAd ad) {
        _stampInterstitialShown(DateTime.now());
        ad.dispose();
        _showingFullscreen = false;
        _releaseFullscreenSlot(_slotRewardedInterstitial);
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
        _releaseFullscreenSlot(_slotRewardedInterstitial);
        loadRewardedInterstitial();
      },
    );

    Future<void>.delayed(const Duration(seconds: 45), () {
      if (presented || !_showingFullscreen) return;
      debugPrint('[Inter] rewarded interstitial: no callback; resetting');
      _showingFullscreen = false;
      _releaseFullscreenSlot(_slotRewardedInterstitial);
    });
    try {
      await ad.show(
        onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {},
      );
    } catch (e) {
      debugPrint('Rewarded interstitial show threw: $e');
      ad.dispose();
      _showingFullscreen = false;
      _releaseFullscreenSlot(_slotRewardedInterstitial);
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
    // Preload API refills the buffer. Destroying and restarting it on
    // iOS after every show re-requested the same unit and filled the
    // log with failed loads at launch and after each interstitial.
    notifyListeners();
  }

  bool _canShowFullscreen(Duration gap, {DateTime? last}) {
    final DateTime? stamp = last ?? _lastFullscreenAt;
    if (stamp == null) return true;
    return DateTime.now().difference(stamp) >= gap;
  }

  /// Clears the rewarded "ad-free for 60 minutes" window, which otherwise
  /// silences every format and survives installing a new build over the old
  /// one. Reachable from the diagnostics sheet while the test switch is on,
  /// so a QA device can be unstuck without uninstalling the app.
  Future<void> clearAdFreeWindow() async {
    _adsFreeUntil = null;
    await _prefs.remove(PrefsService.kAdsFreeUntil);
    debugPrint('[Ads] ad-free window cleared; muted=$adsMuted');
    _enabled = true;
    unawaited(_syncIosMuted());
    notifyListeners();
    if (!adsMuted) {
      unawaited(_syncPreloaders());
    }
  }

  Future<void> _muteAds() async {
    _adsFreeUntil = DateTime.now().add(_remote.rewardedAdFree);
    await _prefs.setInt(
      PrefsService.kAdsFreeUntil,
      _adsFreeUntil!.millisecondsSinceEpoch,
    );
    _interstitial?.dispose();
    _interstitial = null;
    _rewardedInterstitial?.dispose();
    _rewardedInterstitial = null;
    _appOpen?.dispose();
    _appOpen = null;
    _banner?.dispose();
    _banner = null;
    unawaited(_stopFullscreenPreloaders());
    unawaited(_syncIosMuted());
    notifyListeners();
  }

  @override
  void dispose() {
    _appStateSub?.cancel();
    _appStateSub = null;
    _remote.removeListener(_onRemoteChanged);
    unawaited(_stopFullscreenPreloaders());
    _interstitial?.dispose();
    _interstitial = null;
    _rewarded?.dispose();
    _rewarded = null;
    _rewardedInterstitial?.dispose();
    _rewardedInterstitial = null;
    _appOpen?.dispose();
    _appOpen = null;
    _banner?.dispose();
    _banner = null;
    super.dispose();
  }
}
