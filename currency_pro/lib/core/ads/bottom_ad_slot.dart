import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:provider/provider.dart';

import '../analytics/app_analytics.dart';
import 'ads_service.dart';

/// Anchored adaptive bottom banner. Height is the exact adaptive size
/// AdMob returned — never a 300×250 medium rectangle.
///
/// Two rules keep AdMob's "Not enough space to show ad" out of the log:
///
/// 1. The adaptive size is requested for the width this widget is **actually
///    given** ([LayoutBuilder]), not for `MediaQuery.sizeOf().width`. Those
///    differ whenever a parent pads the slot, and in landscape they differ by
///    the width of the side navigation bar. Asking for a 411dp banner and then
///    handing the platform view a 363dp box is exactly what makes the SDK
///    refuse to draw.
/// 2. The box handed to [AdWidget] is the ad's own size and nothing else —
///    never animated, never shrunk. On Android the navigation-bar inset is
///    padding *underneath* the ad so the bar never covers it. On iOS the
///    home indicator is a thin overlay, so a loaded banner sits on the
///    physical bottom — padding it by the full 34pt inset left a blank
///    strip under the ad on iPhone 12 and similar.
class BottomAdSlot extends StatefulWidget {
  const BottomAdSlot({
    super.key,
    this.adUnitId,
  });

  final String? adUnitId;

  @override
  State<BottomAdSlot> createState() => _BottomAdSlotState();
}

class _BottomAdSlotState extends State<BottomAdSlot>
    with WidgetsBindingObserver {
  BannerAd? _ad;
  AdSize? _size;

  /// Width the current [_size] was requested for. Also the "already asked"
  /// guard: without it the build method re-scheduled a load every frame.
  int _requestedWidth = 0;

  bool _loading = false;
  bool _wasObscured = false;

  /// Transient-error retries. No-fill (code 3) does not retry.
  int _retries = 0;
  int _sizeRetries = 0;
  DateTime? _noFillUntil;
  Timer? _retryTimer;

  /// Width of the last layout, so a resume can re-ask without one.
  int _lastWidth = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _load(int width) async {
    if (!mounted || _loading) return;
    if (width < 32) return;
    final AdsService ads = context.read<AdsService>();
    if (!AdsService.isSupported || ads.adsMuted || !ads.bannerAdsEnabled) {
      return;
    }
    if (!ads.sdkReady) return;
    if (_noFillUntil != null && DateTime.now().isBefore(_noFillUntil!)) {
      debugPrint('[Banner] skip load: no-fill cooldown');
      return;
    }

    // Set only once every precondition has passed, so a build that happened
    // before the SDK was ready still retries later.
    _requestedWidth = width;
    _loading = true;
    _ad?.dispose();
    _ad = null;

    final AnchoredAdaptiveBannerAdSize? size =
        await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(width);
    if (!mounted ||
        context.read<AdsService>().adsMuted ||
        !context.read<AdsService>().bannerAdsEnabled) {
      _loading = false;
      _requestedWidth = 0;
      return;
    }
    if (size == null || !mounted) {
      _loading = false;
      if (mounted) {
        _requestedWidth = 0;
        _sizeRetries++;
        if (_sizeRetries > AdsService.maxInlineLoadAttempts) {
          debugPrint('[Banner] adaptive size failed; not retrying');
          return;
        }
        _retryTimer?.cancel();
        _retryTimer = Timer(const Duration(seconds: 5), () {
          if (mounted) _load(width);
        });
      }
      return;
    }

    // Reserve the exact height before the ad exists, so the layout never
    // shifts under the user's finger when it arrives.
    setState(() => _size = size);

    final String unitId = widget.adUnitId ?? AdsService.bannerAdUnitId;
    AdsService.lastBannerUnitId = unitId;
    AdsService.lastBannerSize = '${size.width}x${size.height}';
    debugPrint('[Banner] loading $unitId ${size.width}x${size.height}');
    AppAnalytics.adRequested(
      format: 'banner',
      placement: AppAnalytics.adPlacementHomeScreenButton,
    );
    if (unitId.startsWith(AdsService.demoPublisherPrefix)) {
      debugPrint(
        AdsService.useTestUnits
            ? '[Banner] demo unit (AppConfig.useTestAdUnits = true)'
            : '[Banner] *** DEMO UNIT WITH THE TEST SWITCH OFF — '
                'stale build? ***',
      );
    }
    final BannerAd ad = BannerAd(
      size: size,
      adUnitId: unitId,
      request: const AdRequest(),
      listener: BannerAdListener(
        onPaidEvent: AdsService.reportPaid,
        onAdLoaded: (Ad ad) {
          debugPrint('[Banner] loaded ${ad.adUnitId}');
          _loading = false;
          if (!mounted) {
            ad.dispose();
            return;
          }
          final AdsService ads = context.read<AdsService>();
          if (ads.adsMuted || !ads.bannerAdsEnabled) {
            ad.dispose();
            return;
          }
          _retries = 0;
          _sizeRetries = 0;
          _noFillUntil = null;
          _lastWhy = null;
          setState(() => _ad = ad as BannerAd);
        },
        onAdFailedToLoad: (Ad ad, LoadAdError error) {
          AppAnalytics.adFailedToLoad(
            format: 'banner',
            code: '${error.code}',
            message: error.message,
          );
          debugPrint('[Banner] failed: $error');
          AdsService.lastBannerError = '${error.code} ${error.message}';
          ad.dispose();
          _loading = false;
          if (!mounted) return;
          _retries++;
          if (!AdsService.shouldRetryInlineLoad(
            code: error.code,
            message: error.message,
            failedAttempts: _retries,
          )) {
            if (AdsService.isNoFill(
              code: error.code,
              message: error.message,
            )) {
              _noFillUntil = DateTime.now().add(AdsService.noFillCooldown);
            }
            debugPrint(
              '[Banner] not retrying code=${error.code} retries=$_retries',
            );
            setState(() {});
            return;
          }
          AdsService.rotateIosBannerUnit();
          final Duration wait = Duration(seconds: 4 * _retries);
          debugPrint('[Banner] retry #$_retries in ${wait.inSeconds}s');
          _retryTimer?.cancel();
          _retryTimer = Timer(wait, () {
            if (mounted) _load(width);
          });
          setState(() {});
        },
        onAdClicked: (Ad ad) {
          AppAnalytics.adClicked(
            format: 'banner',
            placement: AppAnalytics.adPlacementHomeScreenButton,
          );
        },
        onAdClosed: (Ad ad) {
          AppAnalytics.adClosed(
            format: 'banner',
            placement: AppAnalytics.adPlacementHomeScreenButton,
          );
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
    await ad.load();
  }

  void _dropAd() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _ad?.dispose();
    _ad = null;
    _loading = false;
    _retries = 0;
    // Force the next layout to request a fresh size for whatever width it
    // gets, rather than reusing a size measured before the ad was hidden.
    _requestedWidth = 0;
  }

  void _scheduleDrop() {
    if (_ad == null && !_loading) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_ad == null && !_loading) return;
      _dropAd();
      setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back to the app is the cheapest moment to recover a slot that
    // is sitting empty after a run of no-fills.
    if (state != AppLifecycleState.resumed) return;
    if (_ad != null || _loading || _lastWidth < 32) return;
    if (_noFillUntil != null && DateTime.now().isBefore(_noFillUntil!)) return;
    final AdsService ads = context.read<AdsService>();
    if (ads.adsMuted || !ads.bannerAdsEnabled) return;
    _retries = 0;
    _sizeRetries = 0;
    _requestedWidth = 0;
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _load(_lastWidth);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    _retryTimer = null;
    _ad?.dispose();
    _ad = null;
    super.dispose();
  }

  /// Last reason the banner was not on screen. Logged once per change so a
  /// single `adb logcat -s flutter` capture says exactly which gate is shut,
  /// instead of leaving "the banner sometimes doesn't appear" to guesswork.
  String? _lastWhy;

  void _why(String reason) {
    if (_lastWhy == reason) return;
    _lastWhy = reason;
    debugPrint('[Banner] NOT SHOWN: $reason');
  }

  Widget _blocked(String reason, Widget Function() fallback) {
    _why(reason);
    return fallback();
  }

  @override
  Widget build(BuildContext context) {
    final AdsService ads = context.watch<AdsService>();

    // viewPadding, not padding: padding.bottom collapses to zero while the
    // keyboard is open, and the banner would slide under the navigation bar
    // for as long as the user was typing.
    final double systemInset = MediaQuery.viewPaddingOf(context).bottom;
    // Android 15+ needs the full nav-bar inset under a loaded banner.
    // iOS does not: the home indicator floats over the bottom of the
    // screen, and padding the ad by that inset is the empty strip on
    // iPhone 12.
    final double bannerBottomPad =
        defaultTargetPlatform == TargetPlatform.iOS ? 0 : systemInset;

    // This widget is the app's only bottom spacer — the app-level MediaQuery
    // zeroes padding.bottom so pages can paint edge to edge. So when there is
    // no banner (premium, ads off, paywall) it must still hold the system
    // inset, or page content ends up under the navigation bar.
    Widget insetOnly() => SizedBox(height: systemInset, width: double.infinity);

    if (!AdsService.isSupported) return _blocked('platform', insetOnly);
    if (ads.adsMuted) {
      _scheduleDrop();
      return _blocked(
        'adsMuted (premium=${ads.isPremium} master=${ads.adsMasterEnabled} '
        'adFreeLeft=${ads.adsFreeRemaining.inSeconds}s)',
        insetOnly,
      );
    }
    if (!ads.bannerAdsEnabled) {
      _scheduleDrop();
      return _blocked('remote banner_ads_enabled=false', insetOnly);
    }
    if (ads.bannerHiddenForRoute) return _blocked('paywall route', insetOnly);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double available = constraints.maxWidth;
        final int width = available.isFinite ? available.floor() : 0;
        if (width >= 32) _lastWidth = width;
        if (!ads.sdkReady) _why('SDK not ready yet');
        if (width < 32) _why('slot has no width ($width)');
        if (ads.sdkReady && width >= 32 && width != _requestedWidth) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _load(width);
          });
        }

        if (ads.bannerObscured) {
          _wasObscured = true;
          _why('a full-screen ad is up');
          return insetOnly();
        }
        if (_wasObscured) {
          _wasObscured = false;
        }

        final AdSize? size = _size;
        if (size == null) {
          // Nothing to show yet: still hold the system inset so the page
          // above it is not drawn under the navigation bar.
          return insetOnly();
        }
        if (_ad == null && _retries > 0) {
          // The unit has not filled yet. Holding an empty grey strip open
          // looks broken; collapse to the system inset and expand again the
          // moment an ad actually arrives. Retries keep running underneath.
          _why('no fill yet (live-unit retry #$_retries)');
          return insetOnly();
        }

        return Container(
          color: Theme.of(context).scaffoldBackgroundColor,
          padding: EdgeInsets.only(bottom: bannerBottomPad),
          alignment: Alignment.center,
          child: SizedBox(
            // Exactly the ad's own box. Never animated, never clamped to
            // something smaller than the size that was requested.
            width: size.width.toDouble(),
            height: size.height.toDouble(),
            child: _ad == null ? const SizedBox.shrink() : AdWidget(ad: _ad!),
          ),
        );
      },
    );
  }
}
