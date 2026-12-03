import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:provider/provider.dart';

import '../analytics/app_analytics.dart';
import '../app_config.dart';
import '../theme/app_palette.dart';
import 'ads_service.dart';

/// In-feed native ad. iOS uses a custom factory whose MediaView is framed
/// at 200×336 pt before AdMob validates video size. If that factory is
/// missing, the Google medium template (also ≥120 pt) is the fallback.
class NativeAdCard extends StatefulWidget {
  const NativeAdCard({
    super.key,
    this.height,
  });

  final double? height;

  @override
  State<NativeAdCard> createState() => _NativeAdCardState();
}

class _NativeAdCardState extends State<NativeAdCard>
    with WidgetsBindingObserver {
  NativeAd? _ad;
  bool _loaded = false;
  bool _failed = false;
  bool _loading = false;
  bool _retriedMedium = false;
  bool _wasMuted = false;
  bool _attachedToWidget = false;
  bool _overlayDropScheduled = false;
  Timer? _retryTimer;
  int _retries = 0;
  DateTime? _noFillUntil;

  static bool get _ios =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureLoaded());
  }

  NativeTemplateStyle _mediumStyle(AppPalette p) {
    return NativeTemplateStyle(
      templateType: TemplateType.medium,
      mainBackgroundColor: p.surface,
      cornerRadius: 14,
      callToActionTextStyle: NativeTemplateTextStyle(
        textColor: p.onPrimary,
        backgroundColor: p.primary,
        style: NativeTemplateFontStyle.bold,
        size: 13,
      ),
      primaryTextStyle: NativeTemplateTextStyle(
        textColor: p.textPrimary,
        style: NativeTemplateFontStyle.bold,
        size: 14,
      ),
      secondaryTextStyle: NativeTemplateTextStyle(
        textColor: p.textSecondary,
        size: 12,
      ),
      tertiaryTextStyle: NativeTemplateTextStyle(
        textColor: p.textSecondary,
        size: 11,
      ),
    );
  }

  void _disposeAd() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _ad?.dispose();
    _ad = null;
    _loaded = false;
    _loading = false;
    _attachedToWidget = false;
  }

  void _scheduleRetry() {
    _retries++;
    if (_retries >= AdsService.maxInlineLoadAttempts) {
      debugPrint('[Native] not retrying after $_retries attempts');
      return;
    }
    final Duration wait = Duration(seconds: 4 * _retries);
    debugPrint('[Native] retry #$_retries in ${wait.inSeconds}s');
    _retryTimer?.cancel();
    _retryTimer = Timer(wait, () {
      if (!mounted) return;
      _failed = false;
      _loading = false;
      _ensureLoaded();
    });
  }

  void _ensureLoaded() {
    if (!mounted || _loading || _loaded) return;
    if (_noFillUntil != null && DateTime.now().isBefore(_noFillUntil!)) {
      debugPrint('[Native] skip load: no-fill cooldown');
      return;
    }
    _load();
  }

  void _load({bool useIosFactory = true}) {
    if (!mounted || !AdsService.isSupported) return;
    final AdsService ads = context.read<AdsService>();
    if (ads.adsMuted || !ads.nativeAdsEnabled || !ads.sdkReady) {
      return;
    }
    if (_loading) return;
    if (_noFillUntil != null && DateTime.now().isBefore(_noFillUntil!)) {
      return;
    }

    _retryTimer?.cancel();
    _ad?.dispose();
    _ad = null;
    _loaded = false;
    _attachedToWidget = false;
    _loading = true;

    final AppPalette p = context.palette;
    final bool factory = _ios && useIosFactory;
    final String unitId = AdsService.nativeAdUnitId;
    debugPrint('[Native] loading $unitId factory=$factory');
    AppAnalytics.adRequested(format: 'native', placement: 'feed');
    final NativeAdListener listener = NativeAdListener(
      onPaidEvent: AdsService.reportPaid,
      onAdLoaded: (Ad ad) {
        debugPrint('[Native] loaded ${ad.adUnitId}');
        if (!mounted) {
          ad.dispose();
          return;
        }
        setState(() {
          _loaded = true;
          _loading = false;
          _failed = false;
          _retries = 0;
          _noFillUntil = null;
        });
      },
      onAdImpression: (Ad ad) {
        AppAnalytics.adShownEvent(
          format: 'native',
          placement: 'feed',
          adUnitId: ad.adUnitId,
        );
      },
      onAdFailedToLoad: (Ad ad, LoadAdError error) {
        AppAnalytics.adFailedToLoad(
          format: 'native',
          code: '${error.code}',
          message: error.message,
        );
        debugPrint('[Native] failed: $error');
        ad.dispose();
        if (identical(_ad, ad)) _ad = null;
        _loading = false;
        if (!mounted) return;
        if (AdsService.isNoFill(code: error.code, message: error.message)) {
          _noFillUntil = DateTime.now().add(AdsService.noFillCooldown);
          setState(() => _failed = true);
          return;
        }
        if (factory && !_retriedMedium) {
          _retriedMedium = true;
          _load(useIosFactory: false);
          return;
        }
        setState(() => _failed = true);
        if (!_retriedMedium &&
            AdsService.shouldRetryInlineLoad(
              code: error.code,
              message: error.message,
              failedAttempts: _retries + 1,
            )) {
          _retriedMedium = true;
          _scheduleRetry();
        }
      },
    );
    final NativeAd ad = factory
        ? NativeAd(
            adUnitId: unitId,
            factoryId: 'native_media',
            request: const AdRequest(),
            listener: listener,
          )
        : NativeAd(
            adUnitId: unitId,
            request: const AdRequest(),
            listener: listener,
            nativeTemplateStyle: _mediumStyle(p),
          );
    _ad = ad;
    ad.load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_loaded || _loading) return;
    if (_noFillUntil != null && DateTime.now().isBefore(_noFillUntil!)) {
      return;
    }
    _failed = false;
    _retries = 0;
    _retriedMedium = false;
    _ensureLoaded();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeAd();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AdsService ads = context.watch<AdsService>();
    if (!AdsService.isSupported || ads.adsMuted || !ads.nativeAdsEnabled) {
      if (!_wasMuted) {
        _wasMuted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _disposeAd();
          setState(() {});
        });
      }
      return const SizedBox.shrink();
    }
    if (_wasMuted) {
      _wasMuted = false;
      _failed = false;
      _retriedMedium = false;
    }
    if (ads.sdkReady && _ad == null && !_failed && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureLoaded();
      });
    }
    // Hide the platform view during a live full-screen ad so it cannot
    // draw on top. Load still runs above so Internal Testing is not left
    // with an empty card after the first App Open.
    if (ads.overlayAdsHidden) {
      return const SizedBox.shrink();
    }
    if (_failed || _ad == null || !_loaded) {
      return const SizedBox.shrink();
    }

    _attachedToWidget = true;
    final double height = widget.height ?? AppConfig.nativeAdCardHeight;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: AdWidget(key: ObjectKey(_ad), ad: _ad!),
      ),
    );
  }
}
