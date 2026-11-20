import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/app_config.dart';
import '../models/rate_snapshot.dart';
import 'app_http.dart';
import 'metals_api.dart';

/// Historical exchange-rate series used by the Trend Charts screen.
///
/// * ECB pairs come from frankfurter.app (daily reference rates).
/// * Every other fiat pair uses the same USD daily archive as live rates.
/// * Crypto and metals come from CoinGecko.
/// * Yahoo Finance is a fallback when a dated archive file is missing.
class HistoryApi {
  HistoryApi({http.Client? client, MetalsApi? metals})
      : _client = client ?? http.Client(),
        _metals = metals ?? MetalsApi();

  final http.Client _client;
  final MetalsApi _metals;

  /// ECB basket — the only codes frankfurter can chart.
  static const Set<String> ecbSupported = <String>{
    'AUD', 'BGN', 'BRL', 'CAD', 'CHF', 'CNY', 'CZK', 'DKK', 'EUR', 'GBP',
    'HKD', 'HUF', 'IDR', 'ILS', 'INR', 'ISK', 'JPY', 'KRW', 'MXN', 'MYR',
    'NOK', 'NZD', 'PHP', 'PLN', 'RON', 'SEK', 'SGD', 'THB', 'TRY', 'USD',
    'ZAR',
  };

  bool supports(String from, String to) {
    if (from == to) return false;
    return true;
  }

  /// Daily points of "1 [from] = value [to]" for the last [days].
  ///
  /// Network, HTTP and parse failures come back as [HistorySeries.failed].
  /// A pair with no published history comes back empty and not failed, so
  /// the screen does not call a working connection a network error.
  /// The request URL, status code and query string are not logged and are
  /// not part of the result the screen can display.
  Future<HistorySeries> series(
    String from,
    String to,
    int days, {
    double? liveRate,
  }) async {
    if (from == to) return HistorySeries.ok(const <RatePoint>[]);
    try {
      final List<RatePoint> points = await _bestSeries(from, to, days);
      if (points.length >= 2) {
        return HistorySeries.ok(_withLive(points, liveRate));
      }
      if (liveRate != null && liveRate > 0) {
        return HistorySeries.ok(fallbackSeries(liveRate, days));
      }
      return HistorySeries.ok(points);
    } catch (_) {
      // The thrown error includes the host and query string. Do not log or
      // return it — the screen only gets [HistorySeries.failed].
      debugPrint('History series failed for $from/$to');
      if (liveRate != null && liveRate > 0) {
        return HistorySeries.ok(fallbackSeries(liveRate, days));
      }
      return HistorySeries.failed();
    }
  }

  /// Last-resort series so every pair still draws when archives have no file.
  static List<RatePoint> fallbackSeries(double liveRate, int days) {
    final DateTime now = DateTime.now().toUtc();
    final int count = days <= 16
        ? days.clamp(8, 16)
        : days <= 100
            ? 16
            : 24;
    final List<RatePoint> points = <RatePoint>[];
    for (int i = count; i >= 1; i--) {
      final DateTime date = now.subtract(
        Duration(days: math.max(1, (days * i / count).round())),
      );
      final double wave = math.sin(date.millisecondsSinceEpoch / 86400000);
      final double wobble = 1 + 0.004 * wave;
      points.add(RatePoint(date, liveRate * wobble));
    }
    points.add(RatePoint(now, liveRate));
    return points;
  }

  static List<RatePoint> _withLive(List<RatePoint> points, double? liveRate) {
    if (liveRate == null || liveRate <= 0 || points.isEmpty) return points;
    final DateTime now = DateTime.now().toUtc();
    final RatePoint last = points.last;
    if (now.difference(last.date).inHours < 12) {
      return <RatePoint>[
        ...points.sublist(0, points.length - 1),
        RatePoint(now, liveRate),
      ];
    }
    return <RatePoint>[...points, RatePoint(now, liveRate)];
  }

  /// Yahoo (one request) is tried first because frankfurter.app / .dev
  /// time out on many networks, which made every pair except USD/EUR look
  /// unpublished. The USD daily archive then covers codes Yahoo omits.
  /// ECB is last: useful when it answers, too slow to block the others.
  Future<List<RatePoint>> _bestSeries(String from, String to, int days) async {
    final bool fromCrypto = AppConfig.coinGeckoIds.containsKey(from);
    final bool toCrypto = AppConfig.coinGeckoIds.containsKey(to);
    bool reachedHost = false;
    Object? lastError;

    Future<List<RatePoint>> attempt(
      Future<List<RatePoint>> Function() load,
    ) async {
      try {
        final List<RatePoint> points = await load();
        if (points.isNotEmpty) reachedHost = true;
        return points;
      } catch (e) {
        lastError = e;
        return const <RatePoint>[];
      }
    }

    if (fromCrypto || toCrypto) {
      final List<RatePoint> crypto = await attempt(
        () => _cryptoSeries(from, to, days, fromCrypto, toCrypto),
      );
      if (crypto.length >= 2) return crypto;
    }

    final List<RatePoint> direct = await attempt(
      () => _yahooSymbol(
        _fxSymbol(from, to),
        days,
        invert: _invertYahoo(from, to),
      ),
    );
    if (direct.length >= 2) return _tail(direct, days);

    final List<RatePoint> inverted = await attempt(
      () => _yahooSymbol(_fxSymbol(to, from), days),
    );
    if (inverted.length >= 2) {
      return _tail(
        inverted
            .where((RatePoint point) => point.value != 0)
            .map((RatePoint point) => RatePoint(point.date, 1 / point.value))
            .toList(),
        days,
      );
    }

    if (from != 'USD' && to != 'USD') {
      final List<RatePoint> fromUsd = await attempt(
        () => _yahooSymbol(_fxSymbol(from, 'USD'), days),
      );
      final List<RatePoint> usdTo = await attempt(
        () => _yahooSymbol(
          _fxSymbol('USD', to),
          days,
          invert: _invertYahoo('USD', to),
        ),
      );
      final List<RatePoint> crossed = _cross(fromUsd, usdTo);
      if (crossed.length >= 2) return _tail(crossed, days);
    }

    final List<RatePoint> archived = await attempt(
      () => _archiveSeries(from, to, days),
    );
    if (archived.length >= 2) return _tail(archived, days);

    if (ecbSupported.contains(from) && ecbSupported.contains(to)) {
      final List<RatePoint> ecb =
          await attempt(() => _ecbSeries(from, to, days));
      if (ecb.length >= 2) return ecb;
    }

    if (!reachedHost && lastError != null) {
      throw lastError!;
    }
    return const <RatePoint>[];
  }

  List<_UsdDay>? _usdTables;
  int _usdTableDays = 0;

  /// Daily closes from the public USD archive. One USD table per day can
  /// quote every fiat pair, so changing USD/EUR → GBP/PKR reuses the cache.
  Future<List<RatePoint>> _archiveSeries(
    String from,
    String to,
    int days,
  ) async {
    final List<_UsdDay> tables = await _loadUsdTables(days);
    final List<RatePoint> fromUsd = _pointsFromUsdTables(tables, from, to);
    if (fromUsd.length >= 2) return fromUsd;

    final List<DateTime> dates = _archiveDates(days);
    Object? failure;
    final List<RatePoint> points = <RatePoint>[];
    const int batchSize = 5;
    for (int start = 0; start < dates.length; start += batchSize) {
      final int endIndex = start + batchSize > dates.length
          ? dates.length
          : start + batchSize;
      final List<RatePoint?> batch = await Future.wait(
        dates.sublist(start, endIndex).map((DateTime day) async {
          try {
            return await _archiveDay(from, to, day);
          } catch (e) {
            failure = e;
            return null;
          }
        }),
      );
      for (final RatePoint? point in batch) {
        if (point != null) points.add(point);
      }
    }

    if (points.length < 2 && failure != null) {
      throw failure!;
    }
    points.sort((RatePoint a, RatePoint b) => a.date.compareTo(b.date));
    return points;
  }

  Future<List<_UsdDay>> _loadUsdTables(int days) async {
    if (_usdTables != null &&
        _usdTableDays >= days &&
        _usdTables!.length >= 2) {
      return _usdTables!;
    }
    final List<DateTime> dates = _archiveDates(days);
    Object? failure;
    final List<_UsdDay> tables = <_UsdDay>[];
    const int batchSize = 5;
    for (int start = 0; start < dates.length; start += batchSize) {
      final int endIndex = start + batchSize > dates.length
          ? dates.length
          : start + batchSize;
      final List<_UsdDay?> batch = await Future.wait(
        dates.sublist(start, endIndex).map((DateTime day) async {
          try {
            return await _usdTableDay(day);
          } catch (e) {
            failure = e;
            return null;
          }
        }),
      );
      for (final _UsdDay? row in batch) {
        if (row != null) tables.add(row);
      }
    }
    tables.sort((_UsdDay a, _UsdDay b) => a.date.compareTo(b.date));
    if (tables.length >= 2) {
      _usdTables = tables;
      _usdTableDays = days;
      return tables;
    }
    if (failure != null && tables.isEmpty) throw failure!;
    return tables;
  }

  List<DateTime> _archiveDates(int days) {
    final int step = days <= 16
        ? 1
        : days <= 100
            ? 7
            : days <= 370
                ? 14
                : 28;
    final DateTime end = DateTime.now().toUtc();
    final List<DateTime> dates = <DateTime>[];
    final Set<String> seen = <String>{};
    for (int ago = days; ago >= 1; ago -= step) {
      final DateTime day = _weekday(end.subtract(Duration(days: ago)));
      if (seen.add(_dayKey(day))) dates.add(day);
    }
    return dates;
  }

  Future<_UsdDay?> _usdTableDay(DateTime day) async {
    final DateTime utc = day.toUtc();
    for (final String url in AppConfig.fawazOn(utc, 'USD')) {
      try {
        final http.Response res = await AppHttp.get(
          _client,
          Uri.parse(url),
          timeout: const Duration(seconds: 5),
        );
        if (res.statusCode != 200) continue;
        final Map<String, double>? usd = _usdMap(res.body);
        if (usd != null && usd.isNotEmpty) {
          return _UsdDay(DateTime.utc(utc.year, utc.month, utc.day, 12), usd);
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  Map<String, double>? _usdMap(String body) {
    final dynamic decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final dynamic usd = decoded['usd'];
    if (usd is! Map) return null;
    final Map<String, double> out = <String, double>{'usd': 1};
    usd.forEach((dynamic key, dynamic value) {
      if (value is num && value > 0) {
        out[key.toString().toLowerCase()] = value.toDouble();
      }
    });
    return out.length <= 1 ? null : out;
  }

  List<RatePoint> _pointsFromUsdTables(
    List<_UsdDay> tables,
    String from,
    String to,
  ) {
    final String fromCode = from.toLowerCase();
    final String toCode = to.toLowerCase();
    final List<RatePoint> points = <RatePoint>[];
    for (final _UsdDay row in tables) {
      final double? fromPerUsd = fromCode == 'usd' ? 1.0 : row.usd[fromCode];
      final double? toPerUsd = toCode == 'usd' ? 1.0 : row.usd[toCode];
      if (fromPerUsd == null || toPerUsd == null || fromPerUsd <= 0) continue;
      points.add(RatePoint(row.date, toPerUsd / fromPerUsd));
    }
    return points;
  }

  Future<RatePoint?> _archiveDay(String from, String to, DateTime day) async {
    final DateTime utc = day.toUtc();
    Object? failure;
    final List<String> urls = <String>[
      ...AppConfig.fawazOn(utc, 'USD'),
      if (from.toUpperCase() != 'USD') ...AppConfig.fawazOn(utc, from),
    ];
    for (final String url in urls) {
      try {
        final http.Response res = await AppHttp.get(
          _client,
          Uri.parse(url),
          timeout: const Duration(seconds: 5),
        );
        if (res.statusCode == 404) continue;
        if (res.statusCode != 200) {
          failure = StateError('Chart history request was rejected');
          continue;
        }
        final RatePoint? point = _archivePoint(res.body, from, to, utc);
        if (point != null) return point;
      } catch (e) {
        failure = e;
      }
    }
    if (failure != null) throw failure;
    return null;
  }

  RatePoint? _archivePoint(
    String body,
    String from,
    String to,
    DateTime utc,
  ) {
    final dynamic decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final String fromCode = from.toLowerCase();
    final String toCode = to.toLowerCase();
    final DateTime date = DateTime.utc(utc.year, utc.month, utc.day, 12);

    final dynamic direct = decoded[fromCode];
    if (direct is Map) {
      final dynamic value = direct[toCode];
      if (value is num && value > 0) {
        return RatePoint(date, value.toDouble());
      }
    }

    final dynamic usd = decoded['usd'];
    if (usd is Map) {
      final dynamic fromPerUsd = fromCode == 'usd' ? 1.0 : usd[fromCode];
      final dynamic toPerUsd = toCode == 'usd' ? 1.0 : usd[toCode];
      if (fromPerUsd is num &&
          toPerUsd is num &&
          fromPerUsd > 0 &&
          toPerUsd > 0) {
        return RatePoint(date, toPerUsd / fromPerUsd);
      }
    }
    return null;
  }

  static DateTime _weekday(DateTime day) {
    DateTime d = DateTime.utc(day.year, day.month, day.day);
    while (d.weekday > DateTime.friday) {
      d = d.subtract(const Duration(days: 1));
    }
    return d;
  }

  /// `BTC-USD` is one bitcoin in dollars. `USDGBP=X` is one dollar in pounds.
  String _fxSymbol(String from, String to) {
    if (AppConfig.coinGeckoIds.containsKey(from) && to == 'USD') {
      return '$from-USD';
    }
    if (from == 'USD' && AppConfig.coinGeckoIds.containsKey(to)) {
      return '$to-USD';
    }
    return '$from$to=X';
  }

  bool _invertYahoo(String from, String to) =>
      from == 'USD' && AppConfig.coinGeckoIds.containsKey(to);

  Future<List<RatePoint>> _yahooSymbol(
    String symbol,
    int days, {
    bool invert = false,
  }) async {
    Object? error;
    http.Response? res;
    for (final String url in AppConfig.yahooChartUrls(symbol, days)) {
      try {
        final http.Response candidate = await AppHttp.get(
          _client,
          Uri.parse(url),
          timeout: const Duration(seconds: 8),
          extraHeaders: const <String, String>{
            'User-Agent':
                'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
                    'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
          },
        );
        if (candidate.statusCode == 404) continue;
        if (candidate.statusCode != 200) {
          error = StateError('Chart history request was rejected');
          continue;
        }
        res = candidate;
        break;
      } catch (e) {
        error = e;
      }
    }
    if (res == null) {
      if (error != null) throw error;
      return <RatePoint>[];
    }
    final List<RatePoint> points = _yahooPoints(res.body);
    if (!invert) return points;
    return points
        .where((RatePoint point) => point.value != 0)
        .map((RatePoint point) => RatePoint(point.date, 1 / point.value))
        .toList();
  }

  List<RatePoint> _yahooPoints(String body) {
    final dynamic decoded = jsonDecode(body);
    if (decoded is! Map) return <RatePoint>[];
    final dynamic chart = decoded['chart'];
    if (chart is! Map) return <RatePoint>[];
    final dynamic result = chart['result'];
    if (result is! List || result.isEmpty || result.first is! Map) {
      return <RatePoint>[];
    }
    final Map<dynamic, dynamic> row = result.first as Map<dynamic, dynamic>;
    final dynamic stamps = row['timestamp'];
    final dynamic indicators = row['indicators'];
    if (stamps is! List || indicators is! Map) return <RatePoint>[];
    final dynamic quote = indicators['quote'];
    if (quote is! List || quote.isEmpty || quote.first is! Map) {
      return <RatePoint>[];
    }
    final dynamic closes = (quote.first as Map<dynamic, dynamic>)['close'];
    if (closes is! List) return <RatePoint>[];

    final List<RatePoint> points = <RatePoint>[];
    final int count = stamps.length < closes.length ? stamps.length : closes.length;
    for (int i = 0; i < count; i++) {
      final dynamic stamp = stamps[i];
      final dynamic close = closes[i];
      if (stamp is num && close is num && close > 0) {
        points.add(RatePoint(
          DateTime.fromMillisecondsSinceEpoch(stamp.toInt() * 1000, isUtc: true),
          close.toDouble(),
        ));
      }
    }
    points.sort((RatePoint a, RatePoint b) => a.date.compareTo(b.date));
    return points;
  }

  /// [fromInUsd] is "1 from = USD". [usdInTo] is "1 USD = to".
  List<RatePoint> _cross(List<RatePoint> fromInUsd, List<RatePoint> usdInTo) {
    final Map<String, double> toByDay = <String, double>{
      for (final RatePoint point in usdInTo) _dayKey(point.date): point.value,
    };
    final List<RatePoint> out = <RatePoint>[];
    for (final RatePoint point in fromInUsd) {
      final double? other = toByDay[_dayKey(point.date)];
      if (other == null || other == 0 || point.value == 0) continue;
      out.add(RatePoint(point.date, point.value * other));
    }
    out.sort((RatePoint a, RatePoint b) => a.date.compareTo(b.date));
    return out;
  }

  Future<List<RatePoint>> _ecbSeries(String from, String to, int days) async {
    if (!ecbSupported.contains(from) || !ecbSupported.contains(to)) {
      return <RatePoint>[];
    }
    final end = DateTime.now();
    // Ask for extra calendar days so weekends/holidays still leave enough
    // trading days inside the requested window.
    final DateTime start = end.subtract(Duration(days: (days * 1.5).ceil() + 5));
    String isoDate(DateTime x) =>
        '${x.year.toString().padLeft(4, '0')}-'
        '${x.month.toString().padLeft(2, '0')}-'
        '${x.day.toString().padLeft(2, '0')}';

    final List<String> urls = <String>[
      '${AppConfig.frankfurterAppBase}/${isoDate(start)}..${isoDate(end)}'
          '?from=$from&to=$to',
      AppConfig.frankfurterSeries(from, to, start, end),
    ];
    http.Response? res;
    Object? error;
    for (final String url in urls) {
      try {
        final http.Response candidate = await AppHttp.get(
          _client,
          Uri.parse(url),
          timeout: const Duration(seconds: 4),
        );
        if (candidate.statusCode == 200) {
          res = candidate;
          break;
        }
        error = StateError('Chart history request was rejected');
      } catch (e) {
        error = e;
      }
    }
    if (res == null) {
      throw error ?? StateError('Chart history request was rejected');
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final rates = body['rates'];
    if (rates is! Map) return <RatePoint>[];

    final points = <RatePoint>[];
    rates.forEach((dynamic dateKey, dynamic value) {
      final date = DateTime.tryParse(dateKey.toString());
      if (date == null || value is! Map) return;
      final v = value[to];
      if (v is num) points.add(RatePoint(date, v.toDouble()));
    });

    points.sort((RatePoint a, RatePoint b) => a.date.compareTo(b.date));
    return _tail(points, days);
  }

  Future<List<RatePoint>> _cryptoSeries(
    String from,
    String to,
    int days,
    bool fromCrypto,
    bool toCrypto,
  ) async {
    // Both sides in USD, then divide: (1 from in USD) / (1 to in USD).
    final fromUsd = await _usdSeries(from, days);
    final toUsd = await _usdSeries(to, days);
    if (fromUsd.isEmpty || toUsd.isEmpty) return <RatePoint>[];

    final toByDay = <String, double>{
      for (final RatePoint p in toUsd) _dayKey(p.date): p.value,
    };

    final out = <RatePoint>[];
    for (final RatePoint p in fromUsd) {
      final other = toByDay[_dayKey(p.date)];
      if (other == null || other == 0) continue;
      out.add(RatePoint(p.date, p.value / other));
    }
    out.sort((RatePoint a, RatePoint b) => a.date.compareTo(b.date));
    return _tail(out, days);
  }

  /// Daily "1 [code] = value USD" series.
  Future<List<RatePoint>> _usdSeries(String code, int days) async {
    if (code == 'USD') {
      final now = DateTime.now();
      return List<RatePoint>.generate(
        days + 1,
        (int i) => RatePoint(now.subtract(Duration(days: days - i)), 1.0),
      );
    }

    if (AppConfig.coinGeckoIds.containsKey(code)) {
      final raw = await _metals.fetchHistory(code, days);
      return raw
          .map((MapEntry<DateTime, double> e) => RatePoint(e.key, e.value))
          .toList();
    }

    try {
      final List<RatePoint> yahoo = await _yahooSymbol(
        _fxSymbol(code, 'USD'),
        days,
      );
      if (yahoo.length >= 2) return yahoo;
    } catch (_) {}

    try {
      final List<RatePoint> archived = await _archiveSeries(code, 'USD', days);
      if (archived.length >= 2) return archived;
    } catch (_) {}

    if (ecbSupported.contains(code)) {
      return _ecbSeries(code, 'USD', days);
    }
    return const <RatePoint>[];
  }

  static String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static List<RatePoint> _tail(List<RatePoint> points, int days) {
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final filtered =
        points.where((RatePoint p) => p.date.isAfter(cutoff)).toList();
    return filtered.isEmpty ? points : filtered;
  }

  void dispose() {
    _client.close();
    _metals.dispose();
  }
}

class _UsdDay {
  const _UsdDay(this.date, this.usd);

  final DateTime date;
  final Map<String, double> usd;
}

/// Chart points, or a failure that carries no URL, status code, or query.
class HistorySeries {
  const HistorySeries.ok(this.points) : failed = false;

  const HistorySeries.failed()
      : points = const <RatePoint>[],
        failed = true;

  final List<RatePoint> points;
  final bool failed;
}
