import 'package:flutter/material.dart';

import 'core/ads/interstitial_exit.dart';
import 'core/ads/interstitial_policy.dart';
import 'core/analytics/analytics_page.dart';
import 'features/alerts/rate_alert_page.dart';
import 'features/calculators/age_calculator_page.dart';
import 'features/calculators/bmi_calculator_page.dart';
import 'features/calculators/calculator_hub_page.dart';
import 'features/calculators/date_difference_page.dart';
import 'features/calculators/discount_calculator_page.dart';
import 'features/calculators/loan_calculator_page.dart';
import 'features/calculators/percentage_calculator_page.dart';
import 'features/calculators/scientific_calculator_page.dart';
import 'features/converters/converter_hub_page.dart';
import 'features/converters/height_converter_page.dart';
import 'features/converters/number_base_page.dart';
import 'features/currency/converter_page.dart';
import 'features/currency/currency_profile_page.dart';
import 'features/currency/metals_page.dart';
import 'features/currency/multi_currency_page.dart';
import 'features/currency/rate_adjustment_page.dart';
import 'features/currency/rate_list_page.dart';
import 'features/currency/simulation_page.dart';
import 'features/currency/trend_chart_page.dart';
import 'features/premium/paywall_page.dart';
import 'features/settings/about_page.dart';
import 'features/settings/language_page.dart';
import 'features/settings/settings_page.dart';
import 'features/settings/theme_page.dart';
import 'features/tools/tip_calculator_page.dart';
import 'features/tools/world_clock_page.dart';
import 'features/travel/travel_budget_page.dart';

/// Every named route in the app.
class Routes {
  const Routes._();

  static const String home = '/';
  static const String multi = '/multi';
  static const String charts = '/charts';
  static const String assets = '/assets';
  static const String rateList = '/rate-list';
  static const String simulation = '/simulation';
  static const String adjustment = '/adjustment';
  static const String alerts = '/alerts';
  static const String travel = '/travel';
  static const String clock = '/clock';
  static const String tip = '/tip';
  static const String profile = '/profile';
  static const String calculators = '/calculators';
  static const String scientific = '/scientific';
  static const String age = '/age';
  static const String dateDiff = '/date-diff';
  static const String discount = '/discount';
  static const String bmi = '/bmi';
  static const String loan = '/loan';
  static const String percentage = '/percentage';
  static const String converters = '/converters';
  static const String height = '/height';
  static const String numberBase = '/number-base';
  static const String premium = '/premium';
  static const String settings = '/settings';
  static const String theme = '/theme';
  static const String language = '/language';
  static const String about = '/about';

  static const Map<String, String> _analyticsNames = <String, String>{
    home: 'converter',
    multi: 'multi_currency',
    charts: 'trend_chart',
    assets: 'metals',
    rateList: 'rate_list',
    simulation: 'simulation',
    adjustment: 'rate_adjustment',
    alerts: 'rate_alerts',
    travel: 'travel_budget',
    clock: 'world_clock',
    tip: 'tip_calculator',
    profile: 'currency_profile',
    calculators: 'calculators',
    scientific: 'scientific',
    age: 'age',
    dateDiff: 'date_diff',
    discount: 'discount',
    bmi: 'bmi',
    loan: 'loan',
    percentage: 'percentage',
    converters: 'converters',
    height: 'height',
    numberBase: 'number_base',
    premium: 'premium',
    settings: 'settings',
    theme: 'theme',
    language: 'language',
    about: 'about',
  };

  static String analyticsName(String? routeName) {
    if (routeName == home || routeName == '/') return 'converter';
    if (routeName == null || routeName.isEmpty) return 'unknown';
    final String? mapped = _analyticsNames[routeName];
    if (mapped != null) return mapped;
    final String stripped =
        routeName.startsWith('/') ? routeName.substring(1) : routeName;
    return stripped.replaceAll('-', '_');
  }

  static Widget _screen(String name, Widget child) =>
      AnalyticsPage(name: name, child: child);

  static Widget _dwell(InterstitialPlacement placement, Widget child) =>
      InterstitialExitScope(placement: placement, child: child);

  static Map<String, WidgetBuilder> table() => <String, WidgetBuilder>{
        home: (_) => _screen('converter', const ConverterPage()),
        multi: (_) => _screen('multi_currency', const MultiCurrencyPage()),
        charts: (_) => _screen(
              'trend_chart',
              _dwell(
                InterstitialPlacement.exitTrendChart,
                const TrendChartPage(),
              ),
            ),
        assets: (_) => _screen('metals', const MetalsPage()),
        rateList: (_) => _screen(
              'rate_list',
              _dwell(
                InterstitialPlacement.exitRateList,
                const RateListPage(),
              ),
            ),
        simulation: (_) => _screen('simulation', const SimulationPage()),
        adjustment: (_) =>
            _screen('rate_adjustment', const RateAdjustmentPage()),
        alerts: (_) => _screen('rate_alerts', const RateAlertPage()),
        travel: (_) => _screen(
              'travel_budget',
              _dwell(
                InterstitialPlacement.exitTravel,
                const TravelBudgetPage(),
              ),
            ),
        clock: (_) => _screen('world_clock', const WorldClockPage()),
        tip: (_) => _screen('tip_calculator', const TipCalculatorPage()),
        profile: (_) => _screen(
              'currency_profile',
              _dwell(
                InterstitialPlacement.exitProfile,
                const CurrencyProfilePage(),
              ),
            ),
        calculators: (_) =>
            _screen('calculators', const CalculatorHubPage()),
        scientific: (_) =>
            _screen('scientific', const ScientificCalculatorPage()),
        age: (_) => _screen('age', const AgeCalculatorPage()),
        dateDiff: (_) =>
            _screen('date_diff', const DateDifferencePage()),
        discount: (_) =>
            _screen('discount', const DiscountCalculatorPage()),
        bmi: (_) => _screen('bmi', const BmiCalculatorPage()),
        loan: (_) => _screen('loan', const LoanCalculatorPage()),
        percentage: (_) =>
            _screen('percentage', const PercentageCalculatorPage()),
        converters: (_) =>
            _screen('converters', const ConverterHubPage()),
        height: (_) => _screen('height', const HeightConverterPage()),
        numberBase: (_) =>
            _screen('number_base', const NumberBasePage()),
        premium: (_) => _screen('premium', const PaywallPage()),
        settings: (_) => _screen('settings', const SettingsPage()),
        theme: (_) => _screen('theme', const ThemePage()),
        language: (_) => _screen('language', const LanguagePage()),
        about: (_) => _screen('about', const AboutPage()),
      };
}
