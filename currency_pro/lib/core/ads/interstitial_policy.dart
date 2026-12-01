import '../../routes.dart';

/// Moments an interstitial may be offered.
enum InterstitialPlacement {
  /// Opening one of the main feature screens from the drawer or a push.
  openMainScreen,
}

/// Session gates shared by every interstitial placement.
///
/// The wait between shows comes from Firebase Remote Config
/// (`interstitial_cooldown_ms`). The cap comes from
/// `interstitial_per_session`.
class InterstitialPolicy {
  InterstitialPolicy({Duration? timeFloor, int? sessionCap, int? everyN})
      : timeFloor = timeFloor ?? defaultTimeFloor,
        sessionCap = sessionCap ?? defaultSessionCap,
        everyN = everyN ?? defaultEveryN;

  static const Duration defaultTimeFloor = Duration.zero;
  /// Only debounce a double-fired navigation, not a cooldown. A 2s guard
  /// was waiting between interstitials even when Remote Config cooldown
  /// was 0.
  static const Duration duplicateGuard = Duration.zero;
  static const int defaultSessionCap = 12;
  static const int defaultEveryN = 1;

  Duration timeFloor;

  /// Max interstitial impressions this process. 0 = no cap.
  /// Driven by Remote Config `interstitial_per_session`.
  int sessionCap;

  /// Show on every Nth eligible open. Remote Config
  /// `interstitial_every_n_screens` / `interstitial_frequency`.
  int everyN;

  int eligibleEvents = 0;
  int shownThisSession = 0;
  DateTime? lastShownAt;
  DateTime? lastAttemptAt;
  String? lastSkipReason;

  static const Set<String> _homeNames = <String>{
    Routes.home,
  };

  /// Feature screens that show an interstitial on open.
  /// Home is excluded so cold-start App Open is not stacked.
  /// Premium / settings / language / theme / about stay ad-free.
  /// Child calculator and converter tools are included so iOS matches
  /// Android: every feature screen, not only the hubs.
  static const Set<String> mainScreens = <String>{
    Routes.multi,
    Routes.charts,
    Routes.assets,
    Routes.rateList,
    Routes.simulation,
    Routes.adjustment,
    Routes.profile,
    Routes.alerts,
    Routes.travel,
    Routes.calculators,
    Routes.converters,
    Routes.clock,
    Routes.scientific,
    Routes.age,
    Routes.dateDiff,
    Routes.discount,
    Routes.bmi,
    Routes.loan,
    Routes.percentage,
    Routes.height,
    Routes.numberBase,
    Routes.tip,
  };

  static const Set<String> _adFree = <String>{
    Routes.premium,
    Routes.settings,
    Routes.theme,
    Routes.language,
    Routes.about,
    'premium_diagnostics',
  };

  static bool isHome(String? name) => name != null && _homeNames.contains(name);

  static bool isAdFree(String? name) => name != null && _adFree.contains(name);

  static bool isMainScreen(String? name) {
    if (name == null || name.isEmpty) return false;
    if (isHome(name) || isAdFree(name)) return false;
    if (mainScreens.contains(name)) return true;
    // Unit-converter categories use `/unit-length` style names.
    return name.startsWith('/unit-');
  }

  /// Maps a real navigation onto a placement, or null.
  static InterstitialPlacement? placementFor({
    required String? fromName,
    required String? toName,
  }) {
    if (toName == null || toName == fromName) return null;
    if (!isMainScreen(toName)) return null;
    return InterstitialPlacement.openMainScreen;
  }

  /// Records [placement] and returns whether an ad may be shown now.
  bool noteEligible(InterstitialPlacement placement, DateTime now) {
    lastSkipReason = null;

    if (sessionCap > 0 && shownThisSession >= sessionCap) {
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
    final int n = everyN < 1 ? 1 : everyN;
    if (n > 1 && eligibleEvents % n != 0) {
      lastSkipReason = 'every_n';
      return false;
    }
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

  void clearLastShown() {
    lastShownAt = null;
    lastAttemptAt = null;
    lastSkipReason = null;
  }

  int cooldownLeftAt(DateTime now) {
    if (lastShownAt == null) return 0;
    final Duration left = timeFloor - now.difference(lastShownAt!);
    return left.isNegative ? 0 : left.inSeconds;
  }
}
