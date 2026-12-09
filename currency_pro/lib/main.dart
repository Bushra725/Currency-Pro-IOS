import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/ads/ads_service.dart';
import 'core/analytics/adjust_analytics.dart';
import 'core/analytics/app_analytics.dart';
import 'core/remote/remote_config_service.dart';
import 'core/notifications/alert_notifications.dart';
import 'core/notifications/local_notification_service.dart';
import 'core/notifications/push_service.dart';
import 'core/utils/haptics.dart';
import 'data/repositories/rates_repository.dart';
import 'data/services/prefs_service.dart';
import 'state/alerts_provider.dart';
import 'state/clocks_provider.dart';
import 'state/premium_controller.dart';
import 'state/rates_provider.dart';
import 'state/settings_provider.dart';
import 'state/trips_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppAnalytics.initialize();
  await AdjustAnalytics.initialize();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  FlutterError.onError = (FlutterErrorDetails details) {
    AppAnalytics.error(details.exception, source: 'flutter', stack: details.stack);
    AppAnalytics.recordFlutterFatal(details);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    AppAnalytics.error(error, source: 'platform', stack: stack);
    AppAnalytics.recordCrash(error, stack: stack, fatal: true, reason: 'platform');
    return true;
  };
  Isolate.current.addErrorListener(
    RawReceivePort((dynamic pair) {
      final List<dynamic> errorAndStack = pair as List<dynamic>;
      final Object error = errorAndStack.first as Object;
      final StackTrace stack = errorAndStack.length > 1
          ? StackTrace.fromString('${errorAndStack[1]}')
          : StackTrace.empty;
      AppAnalytics.recordCrash(
        error,
        stack: stack,
        fatal: true,
        reason: 'isolate',
      );
    }).sendPort,
  );

  final PrefsService prefs = await PrefsService.create();
  LocalNotificationService.instance.attach(prefs);
  final RemoteConfigService remoteConfig = RemoteConfigService();
  await remoteConfig.load();
  final RatesRepository repository = RatesRepository(prefs: prefs);
  final AdsService ads = AdsService(prefs, remote: remoteConfig);
  final PremiumController premium = PremiumController(prefs);
  await premium.start(queryStore: false);
  ads.setPremium(premium.isPremium);
  premium.addListener(() => ads.setPremium(premium.isPremium));
  // Android can start AdMob here. iOS plugins are not registered until
  // runApp, and ATT must be asked on an active screen — splash does both.
  if (defaultTargetPlatform == TargetPlatform.android) {
    unawaited(ads.initialize());
  }
  try {
    await Haptics.warmup();
  } catch (e) {
    debugPrint('Haptics warmup failed: $e');
  }
  try {
    await AlertNotifications.initialize();
  } catch (e) {
    debugPrint('Notifications init failed: $e');
  }
  // Firebase Cloud Messaging. Registers the background handler before
  // runApp; asks for no permission (onboarding / settings do that).
  // Remote Config `push_enabled` = false turns registration off.
  if (remoteConfig.pushEnabled) {
    unawaited(
      PushService.instance.start(
        languageCode: prefs.getString(PrefsService.kLocaleCode) ?? 'system',
      ),
    );
  }

  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(AppAnalytics.ensureCrashlyticsReady());
    unawaited(premium.connectStore());
    unawaited(remoteConfig.load(force: true));
  });
  runApp(
    MultiProvider(
      providers: [
        Provider<PrefsService>.value(value: prefs),
        ChangeNotifierProvider<RemoteConfigService>.value(value: remoteConfig),
        ChangeNotifierProvider<AdsService>.value(value: ads),
        ChangeNotifierProvider<SettingsProvider>(
          create: (_) => SettingsProvider(prefs),
        ),
        ChangeNotifierProvider<RatesProvider>(
          create: (_) => RatesProvider(repository),
        ),
        ChangeNotifierProvider<AlertsProvider>(
          create: (_) => AlertsProvider(prefs),
        ),
        ChangeNotifierProvider<TripsProvider>(
          create: (_) => TripsProvider(prefs),
        ),
        ChangeNotifierProvider<ClocksProvider>(
          create: (_) => ClocksProvider(prefs),
        ),
        ChangeNotifierProvider<PremiumController>.value(value: premium),
      ],
      child: const CurrencyProApp(),
    ),
  );
}
