import 'package:currency_pro/core/analytics/screen_analytics_observer.dart';
import 'package:currency_pro/core/l10n/l10n.dart';
import 'package:currency_pro/core/theme/theme_catalog.dart';
import 'package:currency_pro/routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every named route maps to the Firebase screen_name', () {
    expect(Routes.analyticsName('/'), 'converter');
    expect(Routes.analyticsName(null), 'unknown');
    expect(Routes.table().keys, isNotEmpty);
    for (final String route in Routes.table().keys) {
      expect(Routes.analyticsName(route), isNot('unknown'));
    }
    expect(Routes.analyticsName(Routes.multi), 'multi_currency');
    expect(Routes.analyticsName(Routes.charts), 'trend_chart');
    expect(Routes.analyticsName(Routes.assets), 'metals');
    expect(Routes.analyticsName(Routes.rateList), 'rate_list');
    expect(Routes.analyticsName(Routes.premium), 'premium');
    expect(Routes.analyticsName(Routes.theme), 'theme');
    expect(Routes.analyticsName(Routes.language), 'language');
    expect(Routes.analyticsName('/trip-detail'), 'trip_detail');
    expect(Routes.analyticsName('/unit-length'), 'unit_length');
    expect(
      analyticsScreenName(const RouteSettings(name: '/rate-list')),
      'rate_list',
    );
  });

  test('theme catalog ids used in theme_changed exist', () {
    final chosen = ThemeCatalog.byId('sydney_coral');
    expect(chosen.name, isNotEmpty);
    expect(chosen.city, isNotEmpty);
  });

  test('language optionFor returns the selected language names', () {
    expect(AppLocales.optionFor('ur').englishName, 'Urdu');
    expect(AppLocales.optionFor('ur').nativeName, 'اردو');
    expect(AppLocales.optionFor('en').englishName, 'English');
    expect(AppLocales.optionFor('system').englishName, 'Follow device');
  });
}
