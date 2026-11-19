import 'dart:async';

import 'package:flutter/material.dart';

import '../core/analytics/app_analytics.dart';
import '../core/app_config.dart';
import '../core/l10n/l10n.dart';
import '../data/fallback_rates.dart';
import '../data/models/rate_snapshot.dart';
import '../data/repositories/rates_repository.dart';
import '../data/services/metals_api.dart';

enum RatesStatus { idle, loading, ready, error }

/// Why the last rate refresh failed. Shown only through [RatesProvider.failureText].
enum RatesFailure { unreachable }

/// Holds the live rate table and exposes conversion helpers to the UI.
class RatesProvider extends ChangeNotifier {
  RatesProvider(this._repo) {
    _snapshot = _repo.loadCached();
    if (!_snapshot.isEmpty) _status = RatesStatus.ready;
    _usingFallback = _snapshot.provider == FallbackRates.providerName;
  }

  final RatesRepository _repo;

  RateSnapshot _snapshot = RateSnapshot.empty;
  RatesStatus _status = RatesStatus.idle;
  RatesFailure? _failure;
  Timer? _autoTimer;
  bool _lastFetchFailed = false;
  bool _usingFallback = false;
  int _generation = 0;
  int _refreshSeq = 0;

  RateSnapshot get snapshot => _snapshot;
  RatesStatus get status => _status;

  /// A sentence for the user when the last refresh failed.
  String? failureText(L10n l10n) {
    switch (_failure) {
      case RatesFailure.unreachable:
        return l10n.ratesUnreachable;
      case null:
        return null;
    }
  }

  bool get isLoading => _status == RatesStatus.loading;
  bool get hasData => !_snapshot.isEmpty;
  bool get isOffline =>
      hasData &&
      _status != RatesStatus.loading &&
      (_lastFetchFailed || _usingFallback);
  DateTime get updatedAt => _snapshot.fetchedAt;
  String get provider => _snapshot.provider;
  Map<String, AssetQuote> get quotes => _repo.quotes;
  int get generation => _generation;

  /// Always tries the network. Use this on launch and resume so an online
  /// session never sits on yesterday's table. [refresh] still keeps the last
  /// successful download when the device is offline.
  Future<void> ensureFresh() async {
    if (_status == RatesStatus.loading) return;
    await refresh();
  }

  Future<void> refresh({bool force = false}) async {
    if (_status == RatesStatus.loading && !force) return;
    final int seq = ++_refreshSeq;
    _status = RatesStatus.loading;
    _failure = null;
    notifyListeners();
    try {
      final RateSnapshot next = await _repo.refresh();
      if (seq != _refreshSeq) return;
      _snapshot = next;
      _status = RatesStatus.ready;
      _lastFetchFailed = false;
      _usingFallback = _snapshot.provider == FallbackRates.providerName;
      _generation++;
      AppAnalytics.ratesUpdated(provider: _snapshot.provider);
    } catch (e, stack) {
      debugPrint('Rate refresh failed: $e\n$stack');
      if (seq != _refreshSeq) return;
      _failure = RatesFailure.unreachable;
      _lastFetchFailed = true;
      _usingFallback = _snapshot.provider == FallbackRates.providerName;
      _status = hasData ? RatesStatus.ready : RatesStatus.error;
      AppAnalytics.ratesFailed(reason: e.toString());
    }
    notifyListeners();
  }

  /// Refreshes while the app is open. [every] comes from Remote Config.
  void startAutoRefresh({Duration? every}) {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(
      every ?? AppConfig.rateFreshness,
      (_) => refresh(),
    );
  }

  void stopAutoRefresh() {
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  // -- conversion ---------------------------------------------------------

  /// `amount` of [from] expressed in [to]; null when a code has no rate.
  double? convert(double amount, String from, String to) =>
      _snapshot.convert(amount, from, to);

  /// Price of one [from] in [to].
  double? pairRate(String from, String to) => _snapshot.pairRate(from, to);

  bool has(String code) => _snapshot.has(code);

  /// USD price of one unit of a crypto asset or one troy ounce of a metal.
  double? assetPriceUsd(String code) {
    final AssetQuote? q = quotes[code];
    if (q != null) return q.priceUsd;
    final double? rate = _snapshot.rateOf(code);
    if (rate == null || rate == 0) return null;
    return 1 / rate;
  }

  double? assetChange24h(String code) => quotes[code]?.changePercent24h;

  @override
  void dispose() {
    _autoTimer?.cancel();
    _repo.dispose();
    super.dispose();
  }
}
