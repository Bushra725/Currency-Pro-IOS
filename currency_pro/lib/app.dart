import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/ads/ad_return_observer.dart';
import 'core/ads/ads_service.dart';
import 'core/ads/bottom_ad_slot.dart';
import 'core/analytics/app_analytics.dart';
import 'core/analytics/screen_tracker.dart';
import 'core/app_config.dart';
import 'core/remote/remote_config_service.dart';
import 'core/remote/remote_gate.dart';
import 'core/l10n/l10n.dart';
import 'core/notifications/push_service.dart';
import 'core/notifications/alert_notifications.dart';
import 'core/notifications/local_notification_service.dart';
import 'core/notifications/notification_permission.dart';
import 'core/theme/app_palette.dart';
import 'core/theme/app_theme.dart';
import 'data/models/rate_alert.dart';
import 'features/onboarding/onboarding_page.dart';
import 'features/onboarding/splash_page.dart';
import 'routes.dart';
import 'state/alerts_provider.dart';
import 'state/premium_controller.dart';
import 'state/rates_provider.dart';
import 'state/settings_provider.dart';

class CurrencyProApp extends StatefulWidget {
  const CurrencyProApp({super.key});

  @override
  State<CurrencyProApp> createState() => _CurrencyProAppState();
}

class _CurrencyProAppState extends State<CurrencyProApp>
    with WidgetsBindingObserver {
  RatesProvider? _rates;
  int _seenGeneration = 0;
  bool _showSplash = true;
  bool _returnAdsArmed = false;
  AdReturnObserver? _adObserver;
  final ScreenTracker _screenTracker = ScreenTracker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _rates?.removeListener(_onRatesChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _bootstrap() {
    final RatesProvider rates = context.read<RatesProvider>();
    final SettingsProvider settings = context.read<SettingsProvider>();
    _rates = rates;
    rates.addListener(_onRatesChanged);
    rates.ensureFresh();
    if (!settings.autoRefresh) {
      settings.setAutoRefresh(true);
    }
    rates.startAutoRefresh(
      every: context.read<RemoteConfigService>().rateFreshness,
    );
    unawaited(context.read<AdsService>().initialize());
    if (!settings.onboardingDone) {
      context.read<AdsService>().suppressAppOpenForFirstInstall();
    }
    _evaluateAlerts();
    unawaited(_syncLocalNotifications());
  }

  void _onRatesChanged() {
    final RatesProvider? rates = _rates;
    if (rates == null) return;
    if (rates.generation <= _seenGeneration) return;
    _seenGeneration = rates.generation;
    _evaluateAlerts();
  }

  Future<void> _evaluateAlerts() async {
    if (!mounted) return;
    final RatesProvider rates = context.read<RatesProvider>();
    final AlertsProvider alerts = context.read<AlertsProvider>();
    final List<RateAlert> fired = await alerts.evaluate(rates.pairRate);
    if (fired.isEmpty || !mounted) return;
    if (!context.read<SettingsProvider>().notificationsEnabled) return;
    await AlertNotifications.showFired(fired, rates.pairRate);
    if (!mounted) return;
    final ScaffoldMessengerState? messenger = scaffoldMessengerKey.currentState;
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          fired.length == 1
              ? '${fired.first.from}/${fired.first.to} reached its target'
              : '${fired.length} alerts reached their target',
        ),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _adObserver ??= AdReturnObserver(context.read<AdsService>());
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    // While the user is on "System default", a language change in Android
    // settings should take effect without restarting the app.
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final AdsService ads = context.read<AdsService>();
    // iOS also emits `hidden` while returning to the foreground. Treating
    // that as a new background stamp zeroed the app-open timer.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      ads.markBackgrounded();
    }
    if (state == AppLifecycleState.resumed) {
      // AppStateEventNotifier is the primary resume source. Flutter
      // lifecycle is a backup for devices where that stream never fires.
      // AdsService ignores short pauses (permission / purchase / our ads).
      unawaited(_onResumed());
      unawaited(ads.onHostResumed());
    }
  }

  Future<void> _onResumed() async {
    if (!mounted) return;
    await context.read<PremiumController>().refreshFromStore();
    if (!mounted) return;
    final RatesProvider rates = context.read<RatesProvider>();
    rates.ensureFresh();
    if (context.read<SettingsProvider>().autoRefresh) {
      rates.startAutoRefresh(
        every: context.read<RemoteConfigService>().rateFreshness,
      );
    }
    unawaited(_evaluateAlerts());
    unawaited(_syncLocalNotifications());
    unawaited(PushService.instance.retryIfNeeded());
  }

  Future<void> _syncLocalNotifications() async {
    if (!mounted) return;
    final SettingsProvider settings = context.read<SettingsProvider>();
    final AlertsProvider alerts = context.read<AlertsProvider>();
    final bool osGranted = await NotificationPermission.isGranted();
    AppAnalytics.setNotificationPermission(osGranted);
    if (!mounted) return;
    await LocalNotificationService.instance.onAppOpened(
      enabled: settings.notificationsEnabled && osGranted,
      hasRateAlerts: alerts.all.isNotEmpty,
    );
  }

  @override
  Widget build(BuildContext context) {
    _adObserver ??= AdReturnObserver(context.read<AdsService>());
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final AppPalette palette = settings.palette;

    final SystemUiOverlayStyle overlay = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness:
          palette.isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness:
          palette.isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          palette.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: MaterialApp(
        title: AppConfig.appName,
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: scaffoldMessengerKey,
        // Lets a tapped push notification open its `route`.
        navigatorKey: PushService.instance.navigatorKey,
        theme: AppTheme.build(palette),
        // Always explicit. Leaving this null for "System default" let
        // WidgetsApp fall back to the locale it had cached at startup, which
        // was the previously chosen language.
        locale: AppLocales.effectiveLocale(settings.localeCode),
        supportedLocales: AppLocales.materialLocales,
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        localeListResolutionCallback:
            (List<Locale>? locales, Iterable<Locale> supported) {
          return AppLocales.effectiveLocale(settings.localeCode);
        },
        initialRoute: Routes.home,
        routes: Routes.table(),
        navigatorObservers: <NavigatorObserver>[
          if (_adObserver != null) _adObserver!,
          // ScreenTracker is the only observer that logs screen_view.
          _screenTracker,
        ],
        builder: (BuildContext context, Widget? child) {
          final MediaQueryData mq = MediaQuery.of(context);
          final double bottomInset = _bottomInset(mq);
          final RemoteConfigService remote =
              context.watch<RemoteConfigService>();
          if (remote.blocksApp) {
            return const RemoteGate();
          }
          final bool showLaunch = _showSplash || !settings.onboardingDone;
          // Watch so BottomAdSlot rebuilds when mute/sdk state changes, but
          // never unmount the slot — that discarded a filled live banner on
          // Internal Testing and it often never came back.
          context.watch<AdsService>();
          if (!showLaunch && !_returnAdsArmed) {
            _returnAdsArmed = true;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!mounted) return;
              final AdsService ads = context.read<AdsService>();
              await ads.initialize();
              if (!mounted) return;
              ads.enableReturnAds();
            });
          }
          return MediaQuery(
            data: mq.copyWith(
              textScaler: TextScaler.linear(
                mq.textScaler.scale(1).clamp(0.85, 1.25),
              ),
              padding: mq.padding.copyWith(
                bottom: 0,
                left: 0,
                right: 0,
              ),
              viewPadding: mq.viewPadding.copyWith(
                bottom: 0,
                left: 0,
                right: 0,
              ),
            ),
            child: ColoredBox(
              color: palette.background,
              // The launch experience is painted over the whole window rather
              // than inside the app's column. That keeps the splash and the
              // onboarding edge to edge, with no colour band along the
              // status bar or the navigation bar.
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Column(
                    children: <Widget>[
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: mq.viewPadding.left,
                            right: mq.viewPadding.right,
                          ),
                          child: Offstage(
                            offstage: showLaunch,
                            child: child ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      if (!showLaunch)
                        // The slot needs the REAL bottom inset. The app-level
                        // MediaQuery above zeroes it so page content can run
                        // to the edge. Keep this widget mounted even while a
                        // full-screen ad is up — unmounting it was why the
                        // live bottom banner vanished on Internal Testing.
                        MediaQuery(
                          data: mq,
                          child: const BottomAdSlot(),
                        )
                      else
                        ColoredBox(
                          color: palette.background,
                          child: SizedBox(
                            height: bottomInset,
                            width: double.infinity,
                          ),
                        ),
                    ],
                  ),
                  if (showLaunch)
                    Positioned.fill(
                      child: _showSplash
                          ? SplashPage(
                              onFinished: () {
                                if (!mounted) return;
                                setState(() => _showSplash = false);
                                if (context
                                    .read<SettingsProvider>()
                                    .onboardingDone) {
                                  ScreenTracker.launchFinished();
                                  PushService.instance.flushPendingRoute();
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (!mounted) return;
                                    unawaited(
                                      context
                                          .read<AdsService>()
                                          .enableReturnAds(),
                                    );
                                  });
                                }
                              },
                            )
                          : OnboardingPage(
                              onFinished: () {
                                ScreenTracker.launchFinished();
                                PushService.instance.flushPendingRoute();
                                if (mounted) setState(() {});
                                WidgetsBinding.instance
                                    .addPostFrameCallback((_) {
                                  if (!mounted) return;
                                  unawaited(
                                    context
                                        .read<AdsService>()
                                        .enableReturnAds(),
                                  );
                                });
                              },
                            ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

double _bottomInset(MediaQueryData mq) {
  final double reported = mq.padding.bottom >= mq.viewPadding.bottom
      ? mq.padding.bottom
      : mq.viewPadding.bottom;
  if (reported > 0) return reported;
  // Android 15+ edge-to-edge can report 0 while the 3-button bar still
  // covers the bottom of the screen.
  return defaultTargetPlatform == TargetPlatform.android ? 48 : 0;
}
