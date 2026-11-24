import '../../routes.dart';

/// The only moments an interstitial may be offered.
enum InterstitialPlacement {
  exitTrendChart,
  exitRateList,
  exitProfile,
  exitTravel,
  simulationResult,
  hubToTool,
}

/// Session gates shared by every interstitial placement.
///
/// Hub → tool skips the first tool open. Simulation skips the first result
/// dismiss. The wait between shows comes from Firebase Remote Config
/// (`interstitial_min_interval_sec`), default 30s.
class InterstitialPolicy {
  InterstitialPolicy({Duration? timeFloor})
      : timeFloor = timeFloor ?? defaultTimeFloor;

  static const Duration defaultTimeFloor = Duration(seconds: 30);
  static const Duration duplicateGuard = Duration(seconds: 2);
  static const int sessionCap = 4;

  Duration timeFloor;

  int eligibleEvents = 0;
  int shownThisSession = 0;
  int hubToToolNavigations = 0;
  int simulationResultDismisses = 0;
  DateTime? lastShownAt;
  DateTime? lastAttemptAt;
  String? lastSkipReason;

  static const Set<String> _homeNames = <String>{
    Routes.home,
  };

  static const Set<String> _hubNames = <String>{
    Routes.calculators,
    Routes.converters,
  };

  static const Set<String> _hubTools = <String>{
    Routes.scientific,
    Routes.age,
    Routes.dateDiff,
    Routes.discount,
    Routes.percentage,
    Routes.bmi,
    Routes.loan,
    Routes.tip,
    Routes.height,
    Routes.numberBase,
  };

  static const Set<String> dwellScreens = <String>{
    Routes.charts,
    Routes.rateList,
    Routes.profile,
    Routes.travel,
  };

  static bool isHome(String? name) => name != null && _homeNames.contains(name);

  static bool isHub(String? name) => name != null && _hubNames.contains(name);

  static bool isDwell(String? name) =>
      name != null && dwellScreens.contains(name);

  static bool isHubTool(String? name) {
    if (name == null) return false;
    if (_hubTools.contains(name)) return true;
    return name.startsWith('/unit-');
  }

  /// Maps a real navigation onto one of the six placements, or null.
  /// The four dwell screens only fire when returning to real-time currency.
  static InterstitialPlacement? placementFor({
    required String? fromName,
    required String? toName,
  }) {
    if (fromName == Routes.charts && isHome(toName)) {
      return InterstitialPlacement.exitTrendChart;
    }
    if (fromName == Routes.rateList && isHome(toName)) {
      return InterstitialPlacement.exitRateList;
    }
    if (fromName == Routes.profile && isHome(toName)) {
      return InterstitialPlacement.exitProfile;
    }
    if (fromName == Routes.travel && isHome(toName)) {
      return InterstitialPlacement.exitTravel;
    }
    if (isHub(fromName) && isHubTool(toName)) {
      return InterstitialPlacement.hubToTool;
    }
    return null;
  }

  /// Records [placement] and returns whether an ad may be shown now.
  bool noteEligible(InterstitialPlacement placement, DateTime now) {
    lastSkipReason = null;

    if (placement == InterstitialPlacement.hubToTool) {
      hubToToolNavigations++;
      if (hubToToolNavigations < 2) {
        lastSkipReason = 'hub_first';
        return false;
      }
    }
    if (placement == InterstitialPlacement.simulationResult) {
      simulationResultDismisses++;
      if (simulationResultDismisses < 2) {
        lastSkipReason = 'sim_first_dismiss';
        return false;
      }
    }

    if (shownThisSession >= sessionCap) {
      lastSkipReason = 'session_cap';
      return false;
    }
    if (lastAttemptAt != null &&
        now.difference(lastAttemptAt!) < duplicateGuard) {
      lastSkipReason = 'duplicate';
      return false;
    }
    if (lastShownAt != null && now.difference(lastShownAt!) < timeFloor) {
      lastSkipReason = 'time_floor';
      return false;
    }

    eligibleEvents++;
    lastAttemptAt = now;
    return true;
  }

  void markShown(DateTime now) {
    shownThisSession++;
    lastShownAt = now;
    lastAttemptAt = now;
  }

  /// Restore the last show time from disk without counting a new session show.
  void seedLastShown(DateTime at) {
    lastShownAt = at;
  }

  int cooldownLeftAt(DateTime now) {
    if (lastShownAt == null) return 0;
    final Duration left = timeFloor - now.difference(lastShownAt!);
    return left.isNegative ? 0 : left.inSeconds;
  }
}
