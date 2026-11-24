import 'package:currency_pro/core/ads/interstitial_policy.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late InterstitialPolicy policy;
  final DateTime t0 = DateTime(2026, 11, 23, 12);

  setUp(() {
    policy = InterstitialPolicy();
  });

  test('maps dwell exits only onto real-time currency, plus hub→tool', () {
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.charts,
        toName: Routes.home,
      ),
      InterstitialPlacement.exitTrendChart,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.charts,
        toName: Routes.calculators,
      ),
      isNull,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.rateList,
        toName: Routes.home,
      ),
      InterstitialPlacement.exitRateList,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.rateList,
        toName: Routes.calculators,
      ),
      isNull,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.profile,
        toName: Routes.home,
      ),
      InterstitialPlacement.exitProfile,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.travel,
        toName: Routes.home,
      ),
      InterstitialPlacement.exitTravel,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.calculators,
        toName: Routes.scientific,
      ),
      InterstitialPlacement.hubToTool,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.converters,
        toName: '/unit-length',
      ),
      InterstitialPlacement.hubToTool,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.charts,
      ),
      isNull,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.multi,
        toName: Routes.home,
      ),
      isNull,
    );
  });

  test('first dwell-exit is eligible immediately', () {
    expect(
      policy.noteEligible(InterstitialPlacement.exitTrendChart, t0),
      isTrue,
    );
    expect(policy.eligibleEvents, 1);
  });

  test('blocks a duplicate offer within 2s', () {
    expect(
      policy.noteEligible(InterstitialPlacement.exitTrendChart, t0),
      isTrue,
    );
    expect(
      policy.noteEligible(
        InterstitialPlacement.exitRateList,
        t0.add(const Duration(seconds: 1)),
      ),
      isFalse,
    );
    expect(policy.lastSkipReason, 'duplicate');
  });

  test('after a show, waits for the Remote Config floor', () {
    final InterstitialPolicy remotePolicy =
        InterstitialPolicy(timeFloor: const Duration(seconds: 30));
    expect(
      remotePolicy.noteEligible(InterstitialPlacement.exitTrendChart, t0),
      isTrue,
    );
    remotePolicy.markShown(t0);
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.exitRateList,
        t0.add(const Duration(seconds: 20)),
      ),
      isFalse,
    );
    expect(remotePolicy.lastSkipReason, 'time_floor');
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.exitTravel,
        t0.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
  });

  test('uses a custom Remote Config cooldown when provided', () {
    final InterstitialPolicy remotePolicy =
        InterstitialPolicy(timeFloor: const Duration(seconds: 75));
    expect(
      remotePolicy.noteEligible(InterstitialPlacement.exitTrendChart, t0),
      isTrue,
    );
    remotePolicy.markShown(t0);
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.exitRateList,
        t0.add(const Duration(seconds: 40)),
      ),
      isFalse,
    );
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.exitTravel,
        t0.add(const Duration(seconds: 75)),
      ),
      isTrue,
    );
  });

  test('caps at 4 shows per session', () {
    DateTime now = t0;
    for (int i = 0; i < 4; i++) {
      expect(
        policy.noteEligible(InterstitialPlacement.exitProfile, now),
        isTrue,
        reason: 'show #$i',
      );
      policy.markShown(now);
      now = now.add(const Duration(seconds: 75));
    }
    expect(
      policy.noteEligible(InterstitialPlacement.exitTrendChart, now),
      isFalse,
    );
    expect(policy.lastSkipReason, 'session_cap');
    expect(policy.shownThisSession, 4);
  });

  test('hub→tool never fires on the first navigation', () {
    expect(
      policy.noteEligible(InterstitialPlacement.hubToTool, t0),
      isFalse,
    );
    expect(policy.lastSkipReason, 'hub_first');
    expect(policy.eligibleEvents, 0);
    expect(policy.hubToToolNavigations, 1);

    expect(
      policy.noteEligible(
        InterstitialPlacement.hubToTool,
        t0.add(const Duration(seconds: 3)),
      ),
      isTrue,
    );
  });

  test('simulation result only becomes eligible on the second dismiss', () {
    expect(
      policy.noteEligible(InterstitialPlacement.simulationResult, t0),
      isFalse,
    );
    expect(policy.lastSkipReason, 'sim_first_dismiss');
    expect(policy.eligibleEvents, 0);

    expect(
      policy.noteEligible(
        InterstitialPlacement.simulationResult,
        t0.add(const Duration(seconds: 3)),
      ),
      isTrue,
    );
  });

  test('debug zero floor still allows the first dwell-exit', () {
    final InterstitialPolicy debugPolicy =
        InterstitialPolicy(timeFloor: Duration.zero);
    expect(
      debugPolicy.noteEligible(InterstitialPlacement.exitTravel, t0),
      isTrue,
    );
  });

  test('seeded last show restores the cooldown without a session count', () {
    final InterstitialPolicy remotePolicy =
        InterstitialPolicy(timeFloor: const Duration(seconds: 30));
    remotePolicy.seedLastShown(t0);
    expect(remotePolicy.shownThisSession, 0);
    expect(remotePolicy.cooldownLeftAt(t0.add(const Duration(seconds: 10))), 20);
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.exitTrendChart,
        t0.add(const Duration(seconds: 10)),
      ),
      isFalse,
    );
    expect(remotePolicy.lastSkipReason, 'time_floor');
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.exitTrendChart,
        t0.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
  });
}
