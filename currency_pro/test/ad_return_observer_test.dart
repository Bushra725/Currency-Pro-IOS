import 'package:currency_pro/core/ads/ad_return_observer.dart';
import 'package:currency_pro/core/ads/ads_service.dart';
import 'package:currency_pro/core/ads/interstitial_policy.dart';
import 'package:currency_pro/data/services/prefs_service.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingAds extends AdsService {
  _CountingAds(super.prefs);

  int returns = 0;
  final List<InterstitialPlacement> placements = <InterstitialPlacement>[];

  @override
  Future<void> showAfterReturningFromFeature() async {}

  @override
  Future<void> showInterstitialNow({String reason = 'navigation'}) async {}

  @override
  Future<void> offerInterstitial(InterstitialPlacement placement) async {
    returns++;
    placements.add(placement);
  }

  @override
  void prepareReturnInterstitial() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CountingAds ads;
  late AdReturnObserver observer;
  late GlobalKey<NavigatorState> nav;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ads = _CountingAds(PrefsService(await SharedPreferences.getInstance()));
    observer = AdReturnObserver(ads);
    nav = GlobalKey<NavigatorState>();
  });

  Future<void> pumpApp(WidgetTester tester, {String initial = Routes.home}) {
    return tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        initialRoute: initial,
        navigatorObservers: <NavigatorObserver>[observer],
        routes: <String, WidgetBuilder>{
          Routes.home: (_) => const Scaffold(body: Text('home')),
          Routes.multi: (_) => const Scaffold(body: Text('multi')),
          Routes.charts: (_) => const Scaffold(body: Text('charts')),
          Routes.rateList: (_) => const Scaffold(body: Text('rates')),
          Routes.profile: (_) => const Scaffold(body: Text('profile')),
          Routes.travel: (_) => const Scaffold(body: Text('travel')),
          Routes.calculators: (_) => const Scaffold(body: Text('calculators')),
          Routes.scientific: (_) => const Scaffold(body: Text('scientific')),
        },
      ),
    );
  }

  Future<void> settleOffer(WidgetTester tester) {
    return tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('first home route does not request an interstitial',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(ads.returns, 0);
  });

  testWidgets('opening a feature does not request an interstitial',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.multi);
    await tester.pump();
    await settleOffer(tester);

    expect(find.text('multi'), findsOneWidget);
    expect(ads.returns, 0);
    expect(observer.awayFromHome, isTrue);
  });

  testWidgets('trend chart → real-time currency offers an interstitial',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.charts);
    await tester.pump();
    await settleOffer(tester);
    expect(ads.returns, 0);

    nav.currentState!.pop();
    await tester.pump();
    await settleOffer(tester);

    expect(ads.returns, 1);
    expect(ads.placements, <InterstitialPlacement>[
      InterstitialPlacement.exitTrendChart,
    ]);
  });

  testWidgets('drawer replace of trend chart with home still offers',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.charts);
    await tester.pump();
    nav.currentState!.pushNamedAndRemoveUntil(
      Routes.home,
      (Route<dynamic> route) => false,
    );
    await tester.pump();
    await settleOffer(tester);

    expect(ads.placements, contains(InterstitialPlacement.exitTrendChart));
  });

  testWidgets('trend chart → hub does not offer', (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.charts);
    await tester.pump();
    nav.currentState!.pushNamedAndRemoveUntil(
      Routes.calculators,
      (Route<dynamic> route) => route.isFirst,
    );
    await tester.pump();
    await settleOffer(tester);

    expect(ads.returns, 0);
  });

  testWidgets('rate list / profile / travel → home offer; hub does not',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.rateList);
    await tester.pump();
    nav.currentState!.pushNamedAndRemoveUntil(
      Routes.calculators,
      (Route<dynamic> route) => route.isFirst,
    );
    await tester.pump();
    await settleOffer(tester);
    expect(ads.returns, 0);

    nav.currentState!.pushNamedAndRemoveUntil(
      Routes.home,
      (Route<dynamic> route) => false,
    );
    await tester.pump();
    await settleOffer(tester);
    expect(ads.returns, 0);

    nav.currentState!.pushNamed(Routes.rateList);
    await tester.pump();
    nav.currentState!.pop();
    await tester.pump();
    await settleOffer(tester);
    expect(ads.placements.last, InterstitialPlacement.exitRateList);

    nav.currentState!.pushNamed(Routes.profile);
    await tester.pump();
    nav.currentState!.pop();
    await tester.pump();
    await settleOffer(tester);
    expect(ads.placements.last, InterstitialPlacement.exitProfile);

    nav.currentState!.pushNamed(Routes.travel);
    await tester.pump();
    nav.currentState!.pop();
    await tester.pump();
    await settleOffer(tester);
    expect(ads.placements.last, InterstitialPlacement.exitTravel);
  });

  testWidgets('hub to tool is offered from the first navigation onward',
      (WidgetTester tester) async {
    await pumpApp(tester, initial: Routes.calculators);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.scientific);
    await tester.pump();
    await settleOffer(tester);

    expect(ads.placements, <InterstitialPlacement>[
      InterstitialPlacement.hubToTool,
    ]);
  });

  test('home route helper matches converter paths', () {
    expect(AdReturnObserver.isHomeRoute(null), isFalse);
    expect(
      AdReturnObserver.isHomeRoute(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: Routes.home),
          pageBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
      isTrue,
    );
    expect(
      AdReturnObserver.isHomeRoute(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: Routes.multi),
          pageBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
      isFalse,
    );
  });
}
