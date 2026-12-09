/// Central place for every remote endpoint and tunable constant.
///
/// All providers used by default are free and require **no API key**, so the
/// app works the moment you install it. If you later buy a paid plan, drop the
/// key into [exchangeRateApiKey] / [metalsApiKey] and the repository will
/// automatically prefer the keyed endpoints.
class AppConfig {
  const AppConfig._();

  static const String appName = 'CurrencyPro';
  static const String appVersion = '1.6.30';
  /// Play `versionCode` / iOS build number. Must match pubspec `+`.
  static const int buildNumber = 306;
  static const String supportEmail = 'app@theoccess.com';
  static const String githubRepo = 'https://github.com/theoccess/currency-pro';
  static const String privacyPolicyUrl =
      'https://sites.google.com/view/mob-apps-inc/privacy-policy';

  /// Android Play package. iOS uses [iosBundleId].
  static const String androidApplicationId =
      'com.mai.calculator.currency.converter.app';
  static const String iosBundleId = 'com.ol.currency.converter.app';
  static const String androidStoreUrl =
      'https://play.google.com/store/apps/details?id=$androidApplicationId';
  static const String iosStoreUrl =
      'https://apps.apple.com/search?term=CurrencyPro';

  /// Adjust app / event tokens. iOS and Android use the same dashboard:
  /// app `3xsqwfivifi8`, `start_trial` `8vleqp`, `ad_revenue_adjust` `h09t4e`.
  static const String androidAdjustAppToken = '3xsqwfivifi8';
  static const String androidAdjustStartTrialEvent = '8vleqp';
  static const String androidAdjustAdRevenueEvent = 'h09t4e';
  static const String iosAdjustAppToken = androidAdjustAppToken;
  static const String iosAdjustStartTrialEvent = androidAdjustStartTrialEvent;
  static const String iosAdjustAdRevenueEvent = androidAdjustAdRevenueEvent;

  /// Lifetime non-consumable. Monthly / yearly are auto-renewing Play/App
  /// Store subscriptions in the same entitlement family.
  ///
  /// Create these exact product IDs in Play Console and App Store Connect:
  /// monthly `currencypro_premium_monthly`, yearly `currencypro_premium_yearly`,
  /// lifetime `currencypro_premium`.
  static const String premiumProductId = 'currencypro_premium';
  static const String premiumMonthlyId = 'currencypro_premium_monthly';
  static const String premiumYearlyId = 'currencypro_premium_yearly';
  static const String premiumLifetimeId = premiumProductId;

  static const Set<String> premiumProductIds = <String>{
    premiumMonthlyId,
    premiumYearlyId,
    premiumLifetimeId,
  };

  /// Auto-renewing Play / App Store subscriptions. Lifetime is a one-time SKU.
  static const Set<String> premiumSubscriptionIds = <String>{
    premiumMonthlyId,
    premiumYearlyId,
  };

  /// Xcode debug / profile Lifetime only. TestFlight and App Store
  /// Lifetime never expires.
  static const Duration testerLifetime = Duration(minutes: 30);

  /// Shown until Play / App Store returns localized prices.
  static const Map<String, String> premiumFallbackPrices = <String, String>{
    premiumMonthlyId: r'$0.99',
    premiumYearlyId: r'$9.99',
    premiumLifetimeId: r'$4.99',
  };

  static int premiumRank(String productId) {
    if (productId == premiumLifetimeId) return 3;
    if (productId == premiumYearlyId) return 2;
    if (productId == premiumMonthlyId) return 1;
    return 0;
  }

  static String? bestPremiumProduct(Iterable<String> productIds) {
    String? best;
    int rank = 0;
    for (final String id in productIds) {
      final int next = premiumRank(id);
      if (next > rank) {
        rank = next;
        best = id;
      }
    }
    return best;
  }

  // ---------------------------------------------------------------------
  // Live exchange rates
  // ---------------------------------------------------------------------

  /// Primary provider — open.er-api.com. Free, no key, 160+ currencies.
  /// Response: { result, base_code, time_last_update_unix, rates: {...} }
  static const String erApiBase = 'https://open.er-api.com/v6/latest';

  /// Optional: https://v6.exchangerate-api.com with a personal key.
  /// Leave empty to stay on the free open endpoint.
  static const String exchangeRateApiKey = '';

  static String erApiUrl(String base) {
    if (exchangeRateApiKey.isEmpty) return '$erApiBase/$base';
    return 'https://v6.exchangerate-api.com/v6/$exchangeRateApiKey/latest/$base';
  }

  /// Secondary provider — European Central Bank reference rates.
  /// Fewer currencies, but a completely independent source, so it is used
  /// as an automatic fallback and for historical charts.
  static const String frankfurterBase = 'https://api.frankfurter.dev/v1';
  static const String frankfurterAppBase = 'https://api.frankfurter.app';

  /// Community market table — updated frequently, 200+ codes including metals.
  static const String fawazLatest =
      'https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json';
  static const String fawazPagesLatest =
      'https://latest.currency-api.pages.dev/v1/currencies/usd.min.json';

  /// One published day from the same archive, for chart history.
  ///
  /// The pages.dev host is the one live rates already use. The jsDelivr copy
  /// is only a fallback when that host has no file for the day.
  static List<String> fawazOn(DateTime day, String code) {
    final String date = '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    final String file = '/v1/currencies/${code.toLowerCase()}.min.json';
    return <String>[
      'https://$date.currency-api.pages.dev$file',
      'https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@$date$file',
    ];
  }

  /// Coinbase mid-market majors, refreshed continuously while online.
  static const String coinbaseUsdRates =
      'https://api.coinbase.com/v2/exchange-rates?currency=USD';

  /// Yahoo Finance USD crosses — same mid-market feed Google Finance uses.
  static const List<String> yahooUsdMajors = <String>[
    'EUR', 'GBP', 'JPY', 'CNY', 'INR', 'PKR', 'AED', 'SAR', 'CAD', 'AUD',
    'CHF', 'TRY', 'KRW', 'BRL', 'MXN', 'ZAR', 'THB', 'MYR', 'SGD', 'NZD',
    'HKD', 'PHP', 'IDR', 'VND', 'EGP', 'BDT', 'NGN', 'KWD', 'QAR', 'OMR',
    'RUB', 'PLN', 'SEK', 'NOK', 'DKK', 'HUF', 'CZK', 'ILS', 'CLP', 'ARS',
  ];

  static String yahooUsdQuoteUrl() {
    final String symbols =
        yahooUsdMajors.map((String code) => 'USD$code=X').join(',');
    return 'https://query1.finance.yahoo.com/v8/finance/spark'
        '?symbols=$symbols&range=1d&interval=1d';
  }

  /// Daily chart for one Yahoo symbol, such as `USDGBP=X` or `BTC-USD`.
  static String yahooChart(String symbol, int days) =>
      yahooChartUrls(symbol, days).first;

  /// query1 is the public chart host; query2 is the same feed on a
  /// second edge, which iOS sometimes reaches when query1 stalls.
  static List<String> yahooChartUrls(String symbol, int days) {
    final String range = days <= 10
        ? '10d'
        : days <= 30
            ? '1mo'
            : days <= 90
                ? '3mo'
                : days <= 180
                    ? '6mo'
                    : days <= 365
                        ? '1y'
                        : '2y';
    final String path =
        '/v8/finance/chart/$symbol?interval=1d&range=$range';
    return <String>[
      'https://query1.finance.yahoo.com$path',
      'https://query2.finance.yahoo.com$path',
    ];
  }

  static String frankfurterLatest(String base) =>
      '$frankfurterBase/latest?base=$base';

  static String frankfurterSeries(
    String from,
    String to,
    DateTime start,
    DateTime end,
  ) {
    String d(DateTime x) =>
        '${x.year.toString().padLeft(4, '0')}-'
        '${x.month.toString().padLeft(2, '0')}-'
        '${x.day.toString().padLeft(2, '0')}';
    return '$frankfurterBase/${d(start)}..${d(end)}?base=$from&symbols=$to';
  }

  // ---------------------------------------------------------------------
  // Crypto and precious metals
  // ---------------------------------------------------------------------

  /// CoinGecko public API — free, no key, generous rate limit.
  static const String coinGeckoBase = 'https://api.coingecko.com/api/v3';

  /// Maps an asset ticker used inside the app to a CoinGecko coin id.
  ///
  /// PAXG and KAG are fully backed tokens that track one troy ounce of gold
  /// and silver respectively, which makes them a reliable free proxy for the
  /// XAU / XAG spot price.
  static const Map<String, String> coinGeckoIds = <String, String>{
    'BTC': 'bitcoin',
    'ETH': 'ethereum',
    'USDT': 'tether',
    'BNB': 'binancecoin',
    'SOL': 'solana',
    'XRP': 'ripple',
    'XAU': 'pax-gold',
    'XAG': 'kinesis-silver',
  };

  static String coinGeckoPrices(Iterable<String> ids) =>
      '$coinGeckoBase/simple/price?ids=${ids.join(',')}&vs_currencies=usd'
      '&include_24hr_change=true';

  static String coinGeckoChart(String id, int days) =>
      '$coinGeckoBase/coins/$id/market_chart?vs_currency=usd&days=$days'
      '&interval=daily';

  /// Optional metals-api.com / goldapi.io key for XPT and XPD spot prices.
  static const String metalsApiKey = '';

  // ---------------------------------------------------------------------
  // Behaviour
  // ---------------------------------------------------------------------

  /// How often the in-app timer pulls a new live table while the app is open.
  static const Duration rateFreshness = Duration(minutes: 5);

  /// Network timeout for a single request.
  static const Duration requestTimeout = Duration(seconds: 20);

  /// Codes shown on the dashboard card.
  static const List<String> dashboardAssets = <String>['USD', 'BTC', 'XAU', 'XAG'];

  /// Currencies a fresh install starts with in the multi-converter.
  static const List<String> defaultMultiSet = <String>[
    'USD',
    'EUR',
    'GBP',
    'JPY',
    'INR',
    'PKR',
    'AED',
    'CNY',
  ];

  // ---------------------------------------------------------------------
  // Ads (AdMob)
  // ---------------------------------------------------------------------
  //
  // Android production units: AdMob app ~6205423802, package
  // com.mai.calculator.currency.converter.app (google-services.json).
  // iOS production units: AdMob app ~5715532468, bundle
  // com.ol.currency.converter.app (GoogleService-Info.plist).

  /// UMP hashed test device IDs compiled into the app (Remote Config
  /// `ump_test_device_ids` adds more without a rebuild). Only used by
  /// debug / TestFlight / sandbox builds to force the EEA consent form.
  /// Get each ID from the device console: the UMP SDK logs
  /// "To enable debug mode for this device, set:
  ///  UMPDebugSettings.testDeviceIdentifiers = @[ "<ID>" ]" on iOS and
  /// "addTestDeviceHashedId("<ID>")" on Android.
  static const List<String> umpTestDeviceIds = <String>[];

  static const String androidAdMobAppId =
      'ca-app-pub-9297250663056879~6205423802';
  static const String iosAdMobAppId =
      'ca-app-pub-9297250663056879~5715532468';

  static const String androidInterstitialAdUnitId =
      'ca-app-pub-9297250663056879/4421628563';
  static const String iosInterstitialAdUnitId =
      'ca-app-pub-9297250663056879/3151067978';
  static const String iosInterstitialAdUnitId2 =
      'ca-app-pub-9297250663056879/9078182078';

  static const String androidRewardedAdUnitId =
      'ca-app-pub-9297250663056879/9482383550';
  static const String iosRewardedAdUnitId =
      'ca-app-pub-9297250663056879/6452018735';

  static const String androidRewardedInterstitialAdUnitId =
      'ca-app-pub-9297250663056879/8561640933';
  static const String iosRewardedInterstitialAdUnitId =
      'ca-app-pub-9297250663056879/6065005925';

  static const String androidBannerAdUnitId =
      'ca-app-pub-9297250663056879/1893298457';
  static const String iosBannerAdUnitId =
      'ca-app-pub-9297250663056879/2704345416';
  static const String iosBannerAdUnitId2 =
      'ca-app-pub-9297250663056879/6459757598';

  static const String androidNativeAdUnitId =
      'ca-app-pub-9297250663056879/6411413373';
  static const String iosNativeAdUnitId =
      'ca-app-pub-9297250663056879/6587750101';

  static const String androidAppOpenAdUnitId =
      'ca-app-pub-9297250663056879/6954053441';
  static const String iosAppOpenAdUnitId =
      'ca-app-pub-9297250663056879/6676762906';

  // Store build: both platforms request live AdMob units.
  static const bool useTestAdUnits = false;
  static const bool iosUseTestAdUnits = false;

  static const String testBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';
  static const String iosTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/2934735716';
  static const String testInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/1033173712';
  static const String iosTestInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/4411468910';
  static const String testRewardedAdUnitId =
      'ca-app-pub-3940256099942544/5224354917';
  static const String iosTestRewardedAdUnitId =
      'ca-app-pub-3940256099942544/1712485313';
  static const String testRewardedInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/5354046379';
  static const String iosTestRewardedInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/6978759866';
  static const String testNativeAdUnitId =
      'ca-app-pub-3940256099942544/2247696110';
  static const String iosTestNativeAdUnitId =
      'ca-app-pub-3940256099942544/3986624511';
  static const String testAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';
  static const String iosTestAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/5575463023';

  /// Locked bottom banner slot. Never 300×250 / medium rectangle.
  static const double bannerAdSlotHeight = 50;
  static const int bannerAdMaxHeightDp = 50;

  /// AdMob iOS native video requires MediaView of at least 120x120 pt.
  static const double nativeAdMediaMinSize = 120;

  /// Google's medium native template is 320×355. The iOS factory MediaView
  /// is 200 pt tall, so the Flutter card must be at least this high or the
  /// platform view shrinks the video below AdMob's 120 pt minimum.
  static const double nativeAdCardHeight = 355;

  /// How long a rewarded video hides ads.
  static const Duration rewardedAdFree = Duration(hours: 1);

  /// Minimum gap between full-screen ads (Play / AdMob policy).
  static const Duration interstitialGap = Duration.zero;

  /// Minimum gap between app-open ads.
  static const Duration appOpenGap = Duration(seconds: 10);

  /// Time in the background before an app-open ad may show.
  static const Duration appOpenBackground = Duration(seconds: 2);
}
