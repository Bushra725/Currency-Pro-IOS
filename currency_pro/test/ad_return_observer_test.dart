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
          Routes.converters: (_) => const Scaffold(body: Text('converters')),
          Routes.scientific: (_) => const Scaffold(body: Text('scientific')),
          Routes.premium: (_) => const Scaffold(body: Text('premium')),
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

  testWidgets('opening a main screen requests an interstitial',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.multi);
    await tester.pump();
    await settleOffer(tester);

    expect(find.text('multi'), findsOneWidget);
    expect(ads.returns, 1);
    expect(ads.placements, <InterstitialPlacement>[
      InterstitialPlacement.openMainScreen,
    ]);
    expect(observer.awayFromHome, isTrue);
  });

  testWidgets('trend chart open offers; returning home does not',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.charts);
    await tester.pump();
    await settleOffer(tester);
    expect(ads.returns, 1);

    nav.currentState!.pop();
    await tester.pump();
    await settleOffer(tester);

    expect(ads.returns, 1);
    expect(ads.placements, <InterstitialPlacement>[
      InterstitialPlacement.openMainScreen,
    ]);
  });

  testWidgets('drawer replace onto a main screen offers',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamedAndRemoveUntil(
      Routes.travel,
      (Route<dynamic> route) => route.isFirst,
    );
    await tester.pump();
    await settleOffer(tester);

    expect(ads.placements, contains(InterstitialPlacement.openMainScreen));
  });

  testWidgets('premium and settings do not offer', (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.premium);
    await tester.pump();
    await settleOffer(tester);

    expect(ads.returns, 0);
  });

  testWidgets('hub to tool offers an interstitial like Android',
      (WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamed(Routes.calculators);
    await tester.pump();
    await settleOffer(tester);
    expect(ads.returns, 1);

    // AdReturnObserver drops the same placement within 200ms of wall time.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    nav.currentState!.pushNamed(Routes.scientific);
    await tester.pump();
    await settleOffer(tester);

    expect(ads.returns, 2);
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
