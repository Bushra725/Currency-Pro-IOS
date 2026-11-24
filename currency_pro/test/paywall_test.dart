import 'dart:async';

import 'package:currency_pro/core/app_config.dart';
import 'package:currency_pro/core/theme/app_palette.dart';
import 'package:currency_pro/core/theme/app_theme.dart';
import 'package:currency_pro/data/services/prefs_service.dart';
import 'package:currency_pro/features/premium/paywall_page.dart';
import 'package:currency_pro/state/premium_billing.dart';
import 'package:currency_pro/state/premium_controller.dart';
import 'package:currency_pro/state/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBilling implements PremiumBilling {
  _FakeBilling({
    this.grantOnBuy = true,
    this.grantOnRestore = false,
    this.fromTester = false,
    this.restoreProductId = AppConfig.premiumLifetimeId,
  });

  final StreamController<PremiumUpdate> _updates =
      StreamController<PremiumUpdate>.broadcast();
  bool grantOnBuy;
  bool grantOnRestore;
  bool fromTester;
  String restoreProductId;

  @override
  Stream<PremiumUpdate> get updates => _updates.stream;

  @override
  void attach() {}

  @override
  Future<String?> loadPrice(String productId) async => r'US$4.99';

  @override
  Future<Map<String, String>> loadPrices() async => <String, String>{
        AppConfig.premiumMonthlyId: r'US$0.99',
        AppConfig.premiumYearlyId: r'US$9.99',
        AppConfig.premiumLifetimeId: r'US$4.99',
      };

  @override
  Future<bool> buy(String productId) async {
    if (!grantOnBuy) return false;
    _updates.add(PremiumUpdate(
      productId,
      PremiumUpdateKind.purchased,
      fromTester: fromTester,
    ));
    return true;
  }

  @override
  Future<void> restore() async {
    if (!grantOnRestore) {
      _updates.add(const PremiumUpdate('', PremiumUpdateKind.expired));
      return;
    }
    _updates.add(PremiumUpdate(
      restoreProductId,
      PremiumUpdateKind.restored,
      fromTester: fromTester,
    ));
  }

  @override
  void dispose() {
    _updates.close();
  }
}

Future<PremiumController> _open(
  WidgetTester tester, {
  required _FakeBilling billing,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues(<String, Object>{
    PrefsService.kLocaleCode: 'en',
  });
  final PrefsService prefs = await PrefsService.create();
  final SettingsProvider settings = SettingsProvider(prefs);
  final PremiumController premium =
      PremiumController(prefs, billing: billing);
  await premium.start();
  await tester.pumpWidget(
    MultiProvider(
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ChangeNotifierProvider<PremiumController>.value(value: premium),
      ],
      child: MaterialApp(
        theme: AppTheme.build(kFallbackPalette),
        locale: const Locale('en'),
        home: const PaywallPage(),
      ),
    ),
  );
  await tester.pump();
  return premium;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('buying premium shows the unlocked content', (tester) async {
    final PremiumController premium =
        await _open(tester, billing: _FakeBilling());

    expect(find.text('CurrencyPro Premium'), findsOneWidget);
    expect(find.text('WHAT YOU UNLOCK'), findsOneWidget);
    expect(find.text('No ads on any screen'), findsOneWidget);
    expect(find.text('Unlimited rate alerts'), findsOneWidget);
    expect(find.text('Full trend-chart history'), findsOneWidget);
    expect(find.text('Trip budget export'), findsOneWidget);
    expect(
      find.text('Restore Purchases', skipOffstage: false),
      findsOneWidget,
    );
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.text(r'Yearly · US$9.99'), findsOneWidget);
    expect(find.text(r'Lifetime · US$4.99'), findsOneWidget);
    expect(
      find.textContaining('Google Play'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('premium-buy')));
    await tester.pump();

    expect(find.text('Premium is active'), findsOneWidget);
    expect(find.text('Lifetime'), findsOneWidget);
    expect(find.text('BUYING UNLOCKED THESE ON THIS ACCOUNT'), findsOneWidget);
    expect(find.text('No ads on any screen'), findsOneWidget);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.text(r'Yearly · US$9.99'), findsOneWidget);
    expect(find.text(r'Lifetime · US$4.99'), findsOneWidget);
    expect(find.text('Manage subscription'), findsNothing);
    expect(
      find.textContaining('Lifetime is a one-time purchase'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  testWidgets('restore with no purchase says nothing was found', (tester) async {
    final PremiumController premium = await _open(
      tester,
      billing: _FakeBilling(grantOnBuy: false),
    );

    await tester.ensureVisible(
      find.text('Restore Purchases', skipOffstage: false),
    );
    await tester.tap(find.text('Restore Purchases'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(
      find.text('No previous purchase was found for this account'),
      findsOneWidget,
    );
    expect(find.text('Premium is active'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  testWidgets('restore brings premium back', (tester) async {
    final PremiumController premium = await _open(
      tester,
      billing: _FakeBilling(grantOnRestore: true),
    );

    await tester.ensureVisible(
      find.text('Restore Purchases', skipOffstage: false),
    );
    await tester.tap(find.text('Restore Purchases'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(find.text('Premium is active'), findsOneWidget);
    expect(find.text('Purchases restored'), findsOneWidget);
    expect(find.text('No ads on any screen'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  testWidgets('expired store entitlement turns premium off', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      PrefsService.kLocaleCode: 'en',
      PrefsService.kPremium: true,
      PrefsService.kPremiumProductId: AppConfig.premiumYearlyId,
    });
    final PrefsService prefs = await PrefsService.create();
    final PremiumController premium = PremiumController(
      prefs,
      billing: _FakeBilling(grantOnBuy: false),
    );
    await premium.start();
    await tester.pump();
    expect(premium.isPremium, isFalse);
    expect(premium.activeProductId, isNull);
    premium.dispose();
  });

  testWidgets('premium users manage the plan in the store, not in the app',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(<String, Object>{
      PrefsService.kLocaleCode: 'en',
      PrefsService.kPremium: true,
      PrefsService.kPremiumProductId: AppConfig.premiumYearlyId,
    });
    final PrefsService prefs = await PrefsService.create();
    final SettingsProvider settings = SettingsProvider(prefs);
    final PremiumController premium = PremiumController(
      prefs,
      billing: _FakeBilling(
        grantOnRestore: true,
        restoreProductId: AppConfig.premiumYearlyId,
      ),
    );
    await premium.start();
    await tester.pumpWidget(
      MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<PremiumController>.value(value: premium),
        ],
        child: MaterialApp(
          theme: AppTheme.build(kFallbackPalette),
          locale: const Locale('en'),
          home: const PaywallPage(),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('premium-manage')));
    expect(find.text('Manage subscription'), findsOneWidget);
    expect(find.byKey(const Key('premium-manage')), findsOneWidget);
    expect(find.text('Cancel Subscription'), findsNothing);
    expect(find.text('Update Payment Method'), findsNothing);
    expect(find.text('Manage Auto-Renewal'), findsNothing);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.text(r'Yearly · US$9.99'), findsOneWidget);
    expect(find.text(r'Lifetime · US$4.99'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  testWidgets('monthly and yearly buy buttons start a store purchase',
      (tester) async {
    final PremiumController premium =
        await _open(tester, billing: _FakeBilling());

    await tester.tap(find.byKey(const Key('premium-buy-currencypro_premium_monthly')));
    await tester.pump();
    expect(premium.isPremium, isTrue);
    expect(premium.activeProductId, AppConfig.premiumMonthlyId);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  test('lifetime outranks yearly and monthly', () {
    expect(
      AppConfig.premiumProductIds,
      <String>{
        'currencypro_premium_monthly',
        'currencypro_premium_yearly',
        'currencypro_premium',
      },
    );
    expect(
      AppConfig.bestPremiumProduct(<String>[
        AppConfig.premiumMonthlyId,
        AppConfig.premiumYearlyId,
        AppConfig.premiumLifetimeId,
      ]),
      AppConfig.premiumLifetimeId,
    );
    expect(AppConfig.premiumRank(AppConfig.premiumYearlyId), 2);
    expect(
      AppConfig.premiumSubscriptionIds,
      <String>{
        AppConfig.premiumMonthlyId,
        AppConfig.premiumYearlyId,
      },
    );
    expect(
      AppConfig.premiumSubscriptionIds.contains(AppConfig.premiumLifetimeId),
      isFalse,
    );
  });

  testWidgets('lifetime hides Manage subscription because it is not a sub',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues(<String, Object>{
      PrefsService.kLocaleCode: 'en',
      PrefsService.kPremium: true,
      PrefsService.kPremiumProductId: AppConfig.premiumLifetimeId,
    });
    final PrefsService prefs = await PrefsService.create();
    final SettingsProvider settings = SettingsProvider(prefs);
    final PremiumController premium = PremiumController(
      prefs,
      billing: _FakeBilling(
        grantOnBuy: false,
        grantOnRestore: true,
        restoreProductId: AppConfig.premiumLifetimeId,
      ),
    );
    await premium.start();
    await tester.pump();
    await tester.pumpWidget(
      MultiProvider(
        providers: <SingleChildWidget>[
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<PremiumController>.value(value: premium),
        ],
        child: MaterialApp(
          theme: AppTheme.build(kFallbackPalette),
          locale: const Locale('en'),
          home: const PaywallPage(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Lifetime'), findsOneWidget);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.text(r'Yearly · US$9.99'), findsOneWidget);
    expect(find.text(r'Lifetime · US$4.99'), findsOneWidget);
    expect(find.text('Manage subscription'), findsNothing);
    await tester.ensureVisible(
      find.textContaining('Lifetime is a one-time purchase'),
    );
    expect(
      find.textContaining('Lifetime is a one-time purchase'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('premium-manage')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  testWidgets('real lifetime stays active after 30 minutes', (tester) async {
    final PremiumController premium =
        await _open(tester, billing: _FakeBilling());

    await tester.tap(find.byKey(const Key('premium-buy')));
    await tester.pump();
    expect(premium.isPremium, isTrue);

    await tester.pump(const Duration(minutes: 31));
    await tester.pump();

    expect(premium.isPremium, isTrue);
    expect(premium.isLifetime, isTrue);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.text(r'Yearly · US$9.99'), findsOneWidget);
    expect(find.text(r'Lifetime · US$4.99'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });

  testWidgets('sandbox lifetime expires so monthly and yearly return',
      (tester) async {
    final _FakeBilling billing = _FakeBilling(fromTester: true);
    final PremiumController premium =
        await _open(tester, billing: billing);

    await tester.tap(find.byKey(const Key('premium-buy')));
    await tester.pump();
    expect(premium.isPremium, isTrue);
    expect(premium.isTesterUnlock, isTrue);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.textContaining('Sandbox lifetime expires'), findsOneWidget);

    await tester.pump(AppConfig.testerLifetime);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(premium.isPremium, isFalse);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);
    expect(find.text(r'Yearly · US$9.99'), findsOneWidget);
    expect(find.text(r'Lifetime · US$4.99'), findsOneWidget);

    billing.grantOnRestore = true;
    await tester.ensureVisible(
      find.text('Restore Purchases', skipOffstage: false),
    );
    await tester.tap(find.text('Restore Purchases'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(premium.isPremium, isFalse);
    expect(find.text(r'Monthly · US$0.99'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    premium.dispose();
  });
}
