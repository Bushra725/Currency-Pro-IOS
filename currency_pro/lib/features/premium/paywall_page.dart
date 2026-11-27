import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ads/ads_service.dart';
import '../../core/analytics/app_analytics.dart';
import '../../core/analytics/screen_tracker.dart';
import '../../core/app_config.dart';
import '../../core/notifications/local_notification_service.dart';
import '../../core/remote/remote_config_service.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_palette.dart';
import '../../core/utils/links.dart';
import '../../core/utils/store_environment.dart';
import '../../core/widgets/app_drawer.dart';
import '../../core/widgets/screen_title.dart';
import '../../core/widgets/section_card.dart';
import '../../routes.dart';
import '../../state/premium_billing.dart';
import '../../state/premium_controller.dart';

/// Paid-content screen: store purchase, unlocks, and restore.
class PaywallPage extends StatefulWidget {
  const PaywallPage({super.key});

  @override
  State<PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends State<PaywallPage> {
  @override
  void dispose() {
    LocalNotificationService.instance.markPaywallDismissed();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    AppAnalytics.paywallShown(source: AppAnalytics.recentTapSource());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_loadCatalogWithRetry());
    });
  }

  /// Google Play's billing connection is often not ready the first time
  /// (cold start, Play Store updating itself). Retry a few times before the
  /// screen settles on "not available".
  Future<void> _loadCatalogWithRetry() async {
    final PremiumController premium = context.read<PremiumController>();
    for (int attempt = 0; attempt < 4; attempt++) {
      if (!mounted) return;
      await premium.reloadCatalog();
      if (premium.catalogFromStore) return;
      await Future<void>.delayed(Duration(seconds: 2 + attempt * 2));
    }
  }

  /// Debug, TestFlight and App Store sandbox builds. Testers see setup
  /// hints ("license tester", "sandbox account"); real users never do.
  bool get _tester => !kReleaseMode || StoreEnvironment.isTester;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    final L10n l10n = L10n.of(context);
    final PremiumController premium = context.watch<PremiumController>();
    final List<String> perks = <String>[
      l10n.premiumPerkAds,
      l10n.premiumPerkAlerts,
      l10n.premiumPerkCharts,
      l10n.premiumPerkExport,
    ];

    return Scaffold(
      drawer: const AppDrawer(current: Routes.premium),
      onDrawerChanged: ScreenTracker.onDrawerChanged,
      appBar: AppBar(
        // Long-press the title to see what the store returned. Works in
        // release builds too, so Internal testing / TestFlight testers can
        // check it without a cable.
        title: GestureDetector(
          key: const Key('premium-diagnostics'),
          behavior: HitTestBehavior.opaque,
          onLongPress: () {
            AppAnalytics.tap('premium_diagnostics');
            _showDiagnostics(context, premium);
          },
          child: ScreenTitle(l10n.premiumTitle.toUpperCase()),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
        children: <Widget>[
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  premium.isPremium
                      ? Icons.workspace_premium
                      : Icons.workspace_premium_outlined,
                  color: p.primary,
                  size: 36,
                ),
                const SizedBox(height: 10),
                Text(
                  premium.isPremium ? l10n.premiumActive : l10n.premiumTitle,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  premium.isPremium
                      ? _planLabel(l10n, premium.activeProductId)
                      : l10n.premiumLead,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          SectionLabel(
            premium.isPremium ? l10n.premiumUnlocked : l10n.premiumWhatUnlocks,
          ),
          SectionCard(
            child: Column(
              children: <Widget>[
                for (int i = 0; i < perks.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 12),
                  _PerkRow(label: perks[i], unlocked: premium.isPremium),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _storeHint(l10n, premium),
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          _PlanButton(
            id: AppConfig.premiumMonthlyId,
            label: l10n.premiumMonthly,
            price: premium.prices[AppConfig.premiumMonthlyId],
            busy: premium.busy,
            filled: premium.activeProductId == AppConfig.premiumMonthlyId,
            onPressed: () {
              AppAnalytics.tap(
                'paywall_buy',
                <String, Object>{'product_id': AppConfig.premiumMonthlyId},
              );
              AppAnalytics.planPicked(
                plan: 'monthly',
                productId: AppConfig.premiumMonthlyId,
              );
              premium.buy(AppConfig.premiumMonthlyId);
            },
          ),
          const SizedBox(height: 8),
          _PlanButton(
            id: AppConfig.premiumYearlyId,
            label: l10n.premiumYearly,
            price: premium.prices[AppConfig.premiumYearlyId],
            busy: premium.busy,
            filled: premium.activeProductId == AppConfig.premiumYearlyId,
            onPressed: () {
              AppAnalytics.tap(
                'paywall_buy',
                <String, Object>{'product_id': AppConfig.premiumYearlyId},
              );
              AppAnalytics.planPicked(
                plan: 'yearly',
                productId: AppConfig.premiumYearlyId,
              );
              premium.buy(AppConfig.premiumYearlyId);
            },
          ),
          const SizedBox(height: 8),
          _PlanButton(
            id: AppConfig.premiumLifetimeId,
            label: l10n.premiumLifetime,
            price: premium.prices[AppConfig.premiumLifetimeId],
            busy: premium.busy,
            filled: premium.activeProductId == null ||
                premium.activeProductId == AppConfig.premiumLifetimeId,
            onPressed: () {
              AppAnalytics.tap(
                'paywall_buy',
                <String, Object>{'product_id': AppConfig.premiumLifetimeId},
              );
              AppAnalytics.planPicked(
                plan: 'lifetime',
                productId: AppConfig.premiumLifetimeId,
              );
              premium.buy(AppConfig.premiumLifetimeId);
            },
          ),
          if (premium.isLifetime) ...<Widget>[
            const SizedBox(height: 14),
            Text(
              l10n.premiumLifetimeNote,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: p.textSecondary,
              ),
            ),
            if (premium.isTesterUnlock &&
                premium.testerLifetimeMinutesLeft > 0) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                l10n.testerLifetimeMinutes(
                  '${premium.testerLifetimeMinutesLeft}',
                ),
                style: TextStyle(fontSize: 12, height: 1.35, color: p.primary),
              ),
            ],
          ] else if (premium.isPremium) ...<Widget>[
            const SizedBox(height: 14),
            OutlinedButton(
              key: const Key('premium-manage'),
              onPressed: () {
                AppAnalytics.tap('paywall_manage_subscription');
                openSubscriptionManagement(sku: premium.activeProductId);
              },
              child: Text(l10n.premiumManageStore),
            ),
          ],
          const SizedBox(height: 4),
          TextButton(
            key: const Key('premium-restore'),
            onPressed: premium.busy
                ? null
                : () {
                    AppAnalytics.tap('paywall_restore');
                    AppAnalytics.restoreClicked();
                    premium.restore();
                  },
            child: Text(l10n.premiumRestore),
          ),
          if (premium.notice != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _notice(l10n, premium.notice!),
              style: TextStyle(fontSize: 12.5, color: p.textPrimary),
            ),
          ],
          const SizedBox(height: 20),
          const SectionLabel('FIREBASE / ADS QA (temporary)'),
          SectionCard(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton(
                  onPressed: () async {
                    await AppAnalytics.enableIosDebugView();
                    await AppAnalytics.pingDebugView();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'DebugView ping sent. On iOS, relaunch once if the device is not listed.',
                        ),
                      ),
                    );
                  },
                  child: const Text('DebugView ping'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await AppAnalytics.triggerTestInAppMessage();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Triggered IAM event test_iam'),
                      ),
                    );
                  },
                  child: const Text('Test IAM'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await context.read<RemoteConfigService>().load(force: true);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Remote Config fetched')),
                    );
                  },
                  child: const Text('Fetch Remote Config'),
                ),
                OutlinedButton(
                  onPressed: () {
                    unawaited(context.read<AdsService>().debugShowAppOpen());
                  },
                  child: const Text('Show App Open'),
                ),
                OutlinedButton(
                  onPressed: () {
                    unawaited(
                      context.read<AdsService>().debugShowInterstitial(),
                    );
                  },
                  child: const Text('Show Interstitial'),
                ),
                OutlinedButton(
                  onPressed: () {
                    unawaited(AppAnalytics.forceTestCrash());
                  },
                  child: const Text('Crash'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showDiagnostics(
    BuildContext context,
    PremiumController premium,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      routeSettings: const RouteSettings(name: 'premium_diagnostics'),
      showDragHandle: true,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext sheetContext, StateSetter setSheet) {
            final StoreDiagnostics? d = premium.diagnostics;
            String setText(Set<String>? ids) =>
                ids == null || ids.isEmpty ? '-' : ids.join(', ');
            final List<String> lines = <String>[
              'Platform: ${defaultTargetPlatform.name}',
              'Tester build: ${StoreEnvironment.isTester}',
              'Store available: ${d?.available ?? 'not checked'}',
              'Found: ${setText(d?.found)}',
              'Missing: ${setText(d?.missing)}',
              'Last buy failure: ${d?.lastBuyFailure ?? '-'}',
              'Last store error: ${d?.lastError ?? '-'}',
              'Offers: ${_offerNotes(d)}',
              'Checked: ${d?.checkedAt?.toLocal().toString() ?? '-'}',
              'Prices from store: ${premium.catalogFromStore}',
              '—',
              // The two things that silence EVERY ad format at once, and
              // both of them survive installing a new build over the old one.
              'ADS MUTED: ${context.read<AdsService>().adsMuted}',
              '  · premium flag: ${premium.isPremium}',
              '  · ad-free left: '
                  '${context.read<AdsService>().adsFreeRemaining.inMinutes} min',
              '  · master enabled: '
                  '${context.read<AdsService>().adsMasterEnabled}',
              '  · sdk ready: ${context.read<AdsService>().sdkReady}',
              '—',
              'Test ad units: ${AdsService.useTestUnits}',
              'Consent canRequestAds: '
                  '${AdsService.lastCanRequestAds ?? 'not checked'}',
              'Consent status: ${AdsService.lastConsentStatus ?? '-'}',
              '—',
              'Banner unit (resolved): ${AdsService.bannerAdUnitId}',
              'Banner last request: ${AdsService.lastBannerUnitId ?? '-'} '
                  '${AdsService.lastBannerSize ?? ''}',
              'Banner last error: ${AdsService.lastBannerError ?? '-'}',
              'Interstitial unit: ${AdsService.interstitialAdUnitId}',
              'Native unit: ${AdsService.nativeAdUnitId}',
              'App open unit: ${AdsService.appOpenAdUnitId}',
              'Demo units in use: ${AdsService.usingDemoUnits}',
            ];
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Store diagnostics',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final String line in lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: SelectableText(
                          line,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        FilledButton(
                          onPressed: () async {
                            AppAnalytics.tap('premium_diagnostics_retry');
                            await premium.reloadCatalog();
                            setSheet(() {});
                          },
                          child: const Text('Retry'),
                        ),
                        if (AdsService.useTestUnits)
                          OutlinedButton(
                            // The rewarded "ad-free for an hour" window
                            // silences every format and survives installing
                            // a new build over the old one. This unsticks a
                            // QA device without an uninstall.
                            onPressed: () async {
                              await context
                                  .read<AdsService>()
                                  .clearAdFreeWindow();
                              setSheet(() {});
                            },
                            child: const Text('Clear ad-free timer'),
                          ),
                        OutlinedButton(
                          onPressed: () async {
                            await AppAnalytics.enableIosDebugView();
                            await AppAnalytics.pingDebugView();
                          },
                          child: const Text('DebugView ping'),
                        ),
                        OutlinedButton(
                          onPressed: () {
                            unawaited(AppAnalytics.triggerTestInAppMessage());
                          },
                          child: const Text('Test IAM'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            await context
                                .read<RemoteConfigService>()
                                .load(force: true);
                            setSheet(() {});
                          },
                          child: const Text('Fetch RC'),
                        ),
                        OutlinedButton(
                          onPressed: () {
                            unawaited(
                              context.read<AdsService>().debugShowAppOpen(),
                            );
                          },
                          child: const Text('App Open'),
                        ),
                        OutlinedButton(
                          onPressed: () {
                            unawaited(
                              context.read<AdsService>().debugShowInterstitial(),
                            );
                          },
                          child: const Text('Interstitial'),
                        ),
                        OutlinedButton(
                          onPressed: () {
                            AppAnalytics.tap('premium_diagnostics_crash');
                            unawaited(AppAnalytics.forceTestCrash());
                          },
                          child: const Text('Crash'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _storeHint(L10n l10n, PremiumController premium) {
    final bool android =
        Theme.of(context).platform == TargetPlatform.android;
    if (android) {
      if (premium.catalogFromStore) return l10n.premiumPlayBilling;
      // Before: real users saw "add this Gmail as a license tester /
      // install from Internal testing" whenever Play had not answered yet.
      return _tester ? l10n.premiumSandbox : l10n.premiumLoadingStore;
    }
    if (_tester) return l10n.premiumSandbox;
    return premium.catalogFromStore
        ? l10n.premiumAppStoreBilling
        : l10n.premiumLoadingStore;
  }

  String _offerNotes(StoreDiagnostics? diagnostics) {
    final Map<String, String>? notes = diagnostics?.offerNotes;
    if (notes == null || notes.isEmpty) return '-';
    return notes.entries
        .map((MapEntry<String, String> e) => '${e.key}=${e.value}')
        .join('; ');
  }

  String _planLabel(L10n l10n, String? productId) {
    if (productId == AppConfig.premiumMonthlyId) return l10n.premiumMonthly;
    if (productId == AppConfig.premiumYearlyId) return l10n.premiumYearly;
    if (productId == AppConfig.premiumLifetimeId) return l10n.premiumLifetime;
    return l10n.premiumUnlocked;
  }

  String _notice(L10n l10n, PremiumNotice notice) {
    switch (notice) {
      case PremiumNotice.restored:
        return l10n.premiumRestored;
      case PremiumNotice.nothing:
        return l10n.premiumNothing;
      case PremiumNotice.failed:
        return l10n.premiumFailed;
      case PremiumNotice.storeUnavailable:
        return l10n.storeUnavailableFor(tester: _tester);
      case PremiumNotice.productNotFound:
        return l10n.premiumProductNotFound;
      case PremiumNotice.cancelPreviousInStore:
        return l10n.premiumCancelPreviousInStore;
    }
  }
}

class _PlanButton extends StatelessWidget {
  const _PlanButton({
    required this.id,
    required this.label,
    required this.price,
    required this.busy,
    required this.onPressed,
    this.filled = false,
  });

  final String id;
  final String label;
  final String? price;
  final bool busy;
  final bool filled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    final Widget child = busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(price == null ? label : '$label · $price');
    final Key key = Key(
      filled ? 'premium-buy' : 'premium-buy-$id',
    );
    return SizedBox(
      width: double.infinity,
      child: filled
          ? FilledButton(
              key: key,
              onPressed: busy ? null : onPressed,
              child: child,
            )
          : OutlinedButton(
              key: key,
              style: OutlinedButton.styleFrom(
                foregroundColor: p.textPrimary,
                backgroundColor: p.surface,
                side: BorderSide(color: p.primary.withOpacity(0.45)),
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: busy ? null : onPressed,
              child: child,
            ),
    );
  }
}

class _PerkRow extends StatelessWidget {
  const _PerkRow({required this.label, required this.unlocked});

  final String label;
  final bool unlocked;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    return Row(
      children: <Widget>[
        Icon(
          unlocked ? Icons.check_circle : Icons.lock_open_outlined,
          size: 18,
          color: unlocked ? p.up : p.primary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 14, color: p.textPrimary),
          ),
        ),
      ],
    );
  }
}
