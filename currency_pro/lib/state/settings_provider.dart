import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_config.dart';
import '../core/theme/app_palette.dart';
import '../core/theme/theme_catalog.dart';
import '../core/utils/formatting.dart';
import '../core/analytics/app_analytics.dart';
import '../core/l10n/l10n.dart';
import '../core/notifications/local_notification_service.dart';
import '../core/notifications/push_service.dart';
import '../data/services/prefs_service.dart';

/// Every user preference in one place, persisted to shared preferences.
class SettingsProvider extends ChangeNotifier {
  SettingsProvider(this._prefs) {
    _load();
  }

  final PrefsService _prefs;

  String _themeId = ThemeCatalog.defaultId;
  int _decimals = 4;
  RoundingMode _rounding = RoundingMode.halfUp;
  bool _grouping = true;
  bool _vibrate = true;
  bool _keySound = true;
  bool _autoRefresh = true;
  bool _onboardingDone = false;
  bool _notificationsEnabled = false;
  bool _notifTipsEnabled = true;
  bool _notifOffersEnabled = true;
  String _localeCode = 'system';
  String _fromCode = 'USD';
  String _toCode = 'EUR';
  String _baseCode = 'USD';
  List<String> _favorites = <String>['USD', 'EUR', 'GBP', 'JPY'];
  List<String> _multiSet = List<String>.from(AppConfig.defaultMultiSet);
  int _multiCount = 4;
  double _bankFeePercent = 0;
  double _tipPercent = 15;

  // -- getters ------------------------------------------------------------
  String get themeId => _themeId;
  AppPalette get palette => ThemeCatalog.byId(_themeId);
  int get decimals => _decimals;
  RoundingMode get rounding => _rounding;
  bool get grouping => _grouping;
  bool get vibrate => _vibrate;
  bool get keySound => _keySound;
  bool get autoRefresh => _autoRefresh;
  bool get onboardingDone => _onboardingDone;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get notifTipsEnabled => _notifTipsEnabled;
  bool get notifOffersEnabled => _notifOffersEnabled;
  String get localeCode => _localeCode;
  String get fromCode => _fromCode;
  String get toCode => _toCode;
  String get baseCode => _baseCode;
  List<String> get favorites => List<String>.unmodifiable(_favorites);
  List<String> get multiSet => List<String>.unmodifiable(_multiSet);
  int get multiCount => _multiCount;
  double get bankFeePercent => _bankFeePercent;
  double get tipPercent => _tipPercent;

  /// The slice of [multiSet] currently displayed (2, 4 or 8 rows).
  List<String> get activeMultiSet =>
      _multiSet.take(_multiCount).toList(growable: false);

  // -- loading ------------------------------------------------------------
  void _load() {
    final bool migratedTheme =
        _prefs.getBool(PrefsService.kDefaultThemeV2) ?? false;
    if (!migratedTheme) {
      final String? stored = _prefs.getString(PrefsService.kThemeId);
      if (stored == null || stored == 'amber_night') {
        _themeId = ThemeCatalog.defaultId;
        _prefs.setString(PrefsService.kThemeId, _themeId);
      } else {
        _themeId = stored;
      }
      _prefs.setBool(PrefsService.kDefaultThemeV2, true);
    } else {
      _themeId = _prefs.getString(PrefsService.kThemeId) ?? _themeId;
    }
    final bool migratedSydney =
        _prefs.getBool(PrefsService.kDefaultThemeV3) ?? false;
    if (!migratedSydney) {
      final String? stored = _prefs.getString(PrefsService.kThemeId);
      if (stored == null ||
          stored == 'paper_white' ||
          stored == 'amber_night') {
        _themeId = ThemeCatalog.defaultId;
        _prefs.setString(PrefsService.kThemeId, _themeId);
      }
      _prefs.setBool(PrefsService.kDefaultThemeV3, true);
    }
    _localeCode = _prefs.getString(PrefsService.kLocaleCode) ?? _localeCode;
    _decimals = _prefs.getInt(PrefsService.kDecimals) ?? _decimals;
    if (_decimals < 4) {
      _decimals = 4;
      _prefs.setInt(PrefsService.kDecimals, _decimals);
    }
    final int roundingIndex = _prefs.getInt(PrefsService.kRounding) ?? 0;
    _rounding = RoundingMode.values[
        roundingIndex.clamp(0, RoundingMode.values.length - 1)];
    _grouping = _prefs.getBool(PrefsService.kGrouping) ?? _grouping;
    _vibrate = _prefs.getBool(PrefsService.kVibrate) ?? _vibrate;
    _keySound = _prefs.getBool(PrefsService.kKeySound) ?? _keySound;
    _autoRefresh = _prefs.getBool(PrefsService.kAutoRefresh) ?? _autoRefresh;
    final bool migratedFeedback =
        _prefs.getBool(PrefsService.kFeedbackDefaultsV2) ?? false;
    if (!migratedFeedback) {
      _autoRefresh = true;
      _vibrate = true;
      _keySound = true;
      _prefs.setBool(PrefsService.kAutoRefresh, true);
      _prefs.setBool(PrefsService.kVibrate, true);
      _prefs.setBool(PrefsService.kKeySound, true);
      _prefs.setBool(PrefsService.kFeedbackDefaultsV2, true);
    }
    _onboardingDone =
        _prefs.getBool(PrefsService.kOnboardingDone) ?? _onboardingDone;
    _notificationsEnabled = _prefs.getBool(PrefsService.kNotificationsEnabled) ??
        _notificationsEnabled;
    _notifTipsEnabled =
        _prefs.getBool(PrefsService.kNotifTipsEnabled) ?? _notifTipsEnabled;
    _notifOffersEnabled =
        _prefs.getBool(PrefsService.kNotifOffersEnabled) ?? _notifOffersEnabled;
    _fromCode = _prefs.getString(PrefsService.kFromCode) ?? _fromCode;
    _toCode = _prefs.getString(PrefsService.kToCode) ?? _toCode;
    _baseCode = _prefs.getString(PrefsService.kBaseCode) ?? _baseCode;

    final List<String> favs = _prefs.getStringList(PrefsService.kFavorites);
    if (favs.isNotEmpty) _favorites = favs;

    final List<String> multi = _prefs.getStringList(PrefsService.kMultiSet);
    if (multi.length >= 8) _multiSet = multi;

    _multiCount = _prefs.getInt(PrefsService.kMultiCount) ?? _multiCount;
    _bankFeePercent =
        _prefs.getDouble(PrefsService.kBankFeePercent) ?? _bankFeePercent;
    _tipPercent = _prefs.getDouble(PrefsService.kTipPercent) ?? _tipPercent;
    final AppPalette loaded = ThemeCatalog.byId(_themeId);
    final LocaleOption locale = AppLocales.optionFor(_localeCode);
    AppAnalytics.setProfile(
      theme: '${loaded.city} ${loaded.name}',
      language: locale.isSystem ? locale.englishName : locale.nativeName,
    );
  }

  // -- setters ------------------------------------------------------------
  Future<void> setTheme(String id) async {
    _themeId = id;
    notifyListeners();
    await _prefs.setString(PrefsService.kThemeId, id);
    await _prefs.setBool(PrefsService.kDefaultThemeV2, true);
    await _prefs.setBool(PrefsService.kDefaultThemeV3, true);
    final AppPalette chosen = ThemeCatalog.byId(id);
    AppAnalytics.theme(
      id,
      name: '${chosen.city} ${chosen.name}',
    );
  }

  Future<void> setLocaleCode(String code) async {
    _localeCode = code;
    notifyListeners();
    await _prefs.setString(PrefsService.kLocaleCode, code);
    final LocaleOption option = AppLocales.optionFor(code);
    unawaited(PushService.instance.setLanguage(code));
    AppAnalytics.language(
      code,
      name: option.isSystem ? option.englishName : option.nativeName,
      englishName: option.englishName,
    );
  }

  Future<void> setDecimals(int value) async {
    _decimals = value.clamp(4, 8);
    notifyListeners();
    await _prefs.setInt(PrefsService.kDecimals, _decimals);
    AppAnalytics.setting('decimals', '$_decimals');
  }

  Future<void> setRounding(RoundingMode mode) async {
    _rounding = mode;
    notifyListeners();
    await _prefs.setInt(PrefsService.kRounding, mode.index);
  }

  Future<void> setGrouping(bool value) async {
    _grouping = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kGrouping, value);
  }

  Future<void> setVibrate(bool value) async {
    _vibrate = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kVibrate, value);
  }

  Future<void> setKeySound(bool value) async {
    _keySound = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kKeySound, value);
  }

  Future<void> setAutoRefresh(bool value) async {
    _autoRefresh = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kAutoRefresh, value);
  }

  Future<void> completeOnboarding() async {
    _onboardingDone = true;
    notifyListeners();
    await _prefs.setBool(PrefsService.kOnboardingDone, true);
    AppAnalytics.onboardingDone();
  }

  Future<void> setNotificationsEnabled(bool value) async {
    _notificationsEnabled = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kNotificationsEnabled, value);
    AppAnalytics.notificationEvent(
      AppAnalytics.notificationSettingsChanged,
      id: 'in_app_toggle',
      type: 'system',
      category: 'settings',
      extra: <String, Object>{'value': value ? 'on' : 'off'},
    );
    unawaited(
      LocalNotificationService.instance.onAppOpened(
        enabled: value,
        bumpLastOpen: false,
      ),
    );
  }

  Future<void> setNotifTipsEnabled(bool value) async {
    _notifTipsEnabled = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kNotifTipsEnabled, value);
    AppAnalytics.notificationEvent(
      AppAnalytics.notificationSettingsChanged,
      id: 'tips_toggle',
      type: 'system',
      category: 'settings',
      extra: <String, Object>{'value': value ? 'on' : 'off'},
    );
    unawaited(
      LocalNotificationService.instance.onAppOpened(
        enabled: _notificationsEnabled,
        bumpLastOpen: false,
      ),
    );
  }

  Future<void> setNotifOffersEnabled(bool value) async {
    _notifOffersEnabled = value;
    notifyListeners();
    await _prefs.setBool(PrefsService.kNotifOffersEnabled, value);
    AppAnalytics.notificationEvent(
      AppAnalytics.notificationSettingsChanged,
      id: 'offers_toggle',
      type: 'system',
      category: 'settings',
      extra: <String, Object>{'value': value ? 'on' : 'off'},
    );
    unawaited(
      LocalNotificationService.instance.onAppOpened(
        enabled: _notificationsEnabled,
        bumpLastOpen: false,
      ),
    );
  }

  Future<void> setPair({String? from, String? to}) async {
    final bool fromChanged = from != null && from != _fromCode;
    final bool toChanged = to != null && to != _toCode;
    if (from != null) _fromCode = from;
    if (to != null) _toCode = to;
    notifyListeners();
    await _prefs.setString(PrefsService.kFromCode, _fromCode);
    await _prefs.setString(PrefsService.kToCode, _toCode);
    if (fromChanged) {
      AppAnalytics.selectedCurrency(code: _fromCode, role: 'from');
    }
    if (toChanged) {
      AppAnalytics.selectedCurrency(code: _toCode, role: 'to');
    }
  }

  Future<void> swapPair() async {
    final String old = _fromCode;
    _fromCode = _toCode;
    _toCode = old;
    notifyListeners();
    await _prefs.setString(PrefsService.kFromCode, _fromCode);
    await _prefs.setString(PrefsService.kToCode, _toCode);
    AppAnalytics.swapped(from: _fromCode, to: _toCode);
  }

  Future<void> setBaseCode(String code) async {
    _baseCode = code;
    notifyListeners();
    await _prefs.setString(PrefsService.kBaseCode, code);
  }

  bool isFavorite(String code) => _favorites.contains(code);

  Future<void> toggleFavorite(String code) async {
    final List<String> next = List<String>.from(_favorites);
    final bool added = !next.remove(code);
    if (added) next.add(code);
    _favorites = next;
    notifyListeners();
    await _prefs.setStringList(PrefsService.kFavorites, next);
    AppAnalytics.favorite(code: code, added: added);
  }

  Future<void> setMultiCount(int count) async {
    _multiCount = count;
    notifyListeners();
    await _prefs.setInt(PrefsService.kMultiCount, count);
  }

  Future<void> setMultiAt(int index, String code) async {
    if (index < 0 || index >= _multiSet.length) return;
    final List<String> next = List<String>.from(_multiSet);
    next[index] = code;
    _multiSet = next;
    notifyListeners();
    await _prefs.setStringList(PrefsService.kMultiSet, next);
  }

  Future<void> setBankFeePercent(double value) async {
    _bankFeePercent = value;
    notifyListeners();
    await _prefs.setDouble(PrefsService.kBankFeePercent, value);
  }

  Future<void> setTipPercent(double value) async {
    _tipPercent = value;
    notifyListeners();
    await _prefs.setDouble(PrefsService.kTipPercent, value);
  }

  /// Formats an amount using the user's decimal / rounding / grouping rules.
  String format(double value, {int? decimals}) => Fmt.amount(
        value,
        decimals: decimals ?? _decimals,
        mode: _rounding,
        grouping: _grouping,
      );

  /// Converter / multi-currency / rate-list result. At least four decimals
  /// so small FX amounts are not rounded to 0.
  String formatConversion(double value) => Fmt.conversion(
        value,
        mode: _rounding,
        grouping: _grouping,
        minDecimals: _decimals < 4 ? 4 : _decimals,
        maxDecimals: 8,
      );

  Future<void> resetAll() async {
    final bool keepOnboarding = _onboardingDone;
    final bool keepNotifications = _notificationsEnabled;
    await _prefs.clearAll();
    _themeId = ThemeCatalog.defaultId;
    _decimals = 4;
    _rounding = RoundingMode.halfUp;
    _grouping = true;
    _vibrate = true;
    _keySound = true;
    _autoRefresh = true;
    _onboardingDone = keepOnboarding;
    _notificationsEnabled = keepNotifications;
    _notifTipsEnabled = true;
    _notifOffersEnabled = true;
    _localeCode = 'system';
    _fromCode = 'USD';
    _toCode = 'EUR';
    _baseCode = 'USD';
    _favorites = <String>['USD', 'EUR', 'GBP', 'JPY'];
    _multiSet = List<String>.from(AppConfig.defaultMultiSet);
    _multiCount = 4;
    _bankFeePercent = 0;
    _tipPercent = 15;
    notifyListeners();
    if (keepOnboarding) {
      await _prefs.setBool(PrefsService.kOnboardingDone, true);
    }
    if (keepNotifications) {
      await _prefs.setBool(PrefsService.kNotificationsEnabled, true);
    }
    await _prefs.setBool(PrefsService.kNotifTipsEnabled, true);
    await _prefs.setBool(PrefsService.kNotifOffersEnabled, true);
    await _prefs.setString(PrefsService.kThemeId, _themeId);
    await _prefs.setBool(PrefsService.kDefaultThemeV2, true);
    await _prefs.setBool(PrefsService.kDefaultThemeV3, true);
    await _prefs.setString(PrefsService.kLocaleCode, _localeCode);
    await _prefs.setBool(PrefsService.kAutoRefresh, true);
    await _prefs.setBool(PrefsService.kVibrate, true);
    await _prefs.setBool(PrefsService.kKeySound, true);
    await _prefs.setBool(PrefsService.kFeedbackDefaultsV2, true);
  }
}
