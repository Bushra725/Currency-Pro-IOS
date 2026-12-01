import 'package:currency_pro/core/ads/interstitial_policy.dart';
import 'package:currency_pro/core/remote/remote_config_service.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late InterstitialPolicy policy;
  final DateTime t0 = DateTime(2026, 11, 23, 12);

  setUp(() {
    policy = InterstitialPolicy();
  });

  test('maps opening a main screen, not leaving it', () {
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.charts,
      ),
      InterstitialPlacement.openMainScreen,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.multi,
      ),
      InterstitialPlacement.openMainScreen,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.travel,
      ),
      InterstitialPlacement.openMainScreen,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.converters,
      ),
      InterstitialPlacement.openMainScreen,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.charts,
        toName: Routes.home,
      ),
      isNull,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.premium,
      ),
      isNull,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.home,
        toName: Routes.settings,
      ),
      isNull,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.calculators,
        toName: Routes.scientific,
      ),
      InterstitialPlacement.openMainScreen,
    );
    expect(
      InterstitialPolicy.placementFor(
        fromName: Routes.converters,
        toName: '/unit-length',
      ),
      InterstitialPlacement.openMainScreen,
    );
    expect(
      InterstitialPolicy.mainScreens.length,
      22,
    );
  });

  test('first main-screen open is eligible immediately', () {
    expect(
      policy.noteEligible(InterstitialPlacement.openMainScreen, t0),
      isTrue,
    );
    expect(policy.eligibleEvents, 1);
  });

  test('zero cooldown allows the next screen immediately', () {
    expect(
      policy.noteEligible(InterstitialPlacement.openMainScreen, t0),
      isTrue,
    );
    policy.markShown(t0);
    expect(
      policy.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(milliseconds: 1)),
      ),
      isTrue,
    );
  });

  test('after a show, waits for the Remote Config floor', () {
    final InterstitialPolicy remotePolicy =
        InterstitialPolicy(timeFloor: const Duration(seconds: 30));
    expect(
      remotePolicy.noteEligible(InterstitialPlacement.openMainScreen, t0),
      isTrue,
    );
    remotePolicy.markShown(t0);
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(seconds: 20)),
      ),
      isFalse,
    );
    expect(remotePolicy.lastSkipReason, 'time_floor');
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
  });

  test('session cap follows a live Remote Config value', () {
    final InterstitialPolicy capped = InterstitialPolicy(sessionCap: 2);
    expect(
      capped.noteEligible(InterstitialPlacement.openMainScreen, t0),
      isTrue,
    );
    capped.markShown(t0);
    expect(
      capped.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(milliseconds: 10)),
      ),
      isTrue,
    );
    capped.markShown(t0.add(const Duration(milliseconds: 10)));
    expect(
      capped.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(milliseconds: 20)),
      ),
      isFalse,
    );
    expect(capped.lastSkipReason, 'session_cap');
    capped.sessionCap = 3;
    expect(
      capped.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(milliseconds: 30)),
      ),
      isTrue,
    );
  });

  test('caps at interstitial_per_session shows', () {
    final InterstitialPolicy capped = InterstitialPolicy(sessionCap: 12);
    DateTime now = t0;
    for (int i = 0; i < 12; i++) {
      expect(
        capped.noteEligible(InterstitialPlacement.openMainScreen, now),
        isTrue,
        reason: 'show #$i',
      );
      capped.markShown(now);
      now = now.add(const Duration(seconds: 3));
    }
    expect(
      capped.noteEligible(InterstitialPlacement.openMainScreen, now),
      isFalse,
    );
    expect(capped.lastSkipReason, 'session_cap');
    expect(capped.shownThisSession, 12);
    expect(
      RemoteConfigService.defaults[RemoteConfigService.interstitialPerSessionKey],
      12,
    );
  });

  test('session cap of 0 is unlimited', () {
    final InterstitialPolicy unlimited = InterstitialPolicy(sessionCap: 0);
    DateTime now = t0;
    for (int i = 0; i < 20; i++) {
      expect(
        unlimited.noteEligible(InterstitialPlacement.openMainScreen, now),
        isTrue,
      );
      unlimited.markShown(now);
      now = now.add(const Duration(seconds: 3));
    }
    expect(unlimited.shownThisSession, 20);
  });

  test('interstitial_every_n_screens shows only on the Nth open', () {
    final InterstitialPolicy everyThird = InterstitialPolicy(everyN: 3);
    expect(
      everyThird.noteEligible(InterstitialPlacement.openMainScreen, t0),
      isFalse,
    );
    expect(everyThird.lastSkipReason, 'every_n');
    expect(
      everyThird.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(seconds: 3)),
      ),
      isFalse,
    );
    expect(
      everyThird.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(seconds: 6)),
      ),
      isTrue,
    );
    expect(everyThird.eligibleEvents, 3);
  });

  test('seeded last show restores the cooldown without a session count', () {
    final InterstitialPolicy remotePolicy =
        InterstitialPolicy(timeFloor: const Duration(seconds: 30));
    remotePolicy.seedLastShown(t0);
    expect(remotePolicy.shownThisSession, 0);
    expect(remotePolicy.cooldownLeftAt(t0.add(const Duration(seconds: 10))), 20);
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(seconds: 10)),
      ),
      isFalse,
    );
    expect(remotePolicy.lastSkipReason, 'time_floor');
    expect(
      remotePolicy.noteEligible(
        InterstitialPlacement.openMainScreen,
        t0.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
  });
}
