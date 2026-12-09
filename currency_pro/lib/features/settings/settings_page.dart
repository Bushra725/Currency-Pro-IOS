import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ads/ads_service.dart';
import '../../core/analytics/screen_tracker.dart';
import '../../core/app_config.dart';
import '../../core/l10n/l10n.dart';
import '../../core/notifications/notification_permission.dart';
import '../../core/theme/app_palette.dart';
import '../../core/utils/formatting.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/links.dart';
import '../../core/widgets/app_drawer.dart';
import '../../core/widgets/app_dropdown.dart';
import '../../core/widgets/screen_title.dart';
import '../../core/widgets/section_card.dart';
import '../../data/currency_lookup.dart';
import '../../data/models/currency.dart';
import '../../routes.dart';
import '../../state/premium_controller.dart';
import '../../state/rates_provider.dart';
import '../../state/settings_provider.dart';
import '../currency/currency_picker.dart';
import '../../core/analytics/app_analytics.dart';

/// Number formatting, feedback, data source and reset.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    final L10n l10n = L10n.of(context);
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final RatesProvider rates = context.watch<RatesProvider>();
    final Currency base = CurrencyLookup.of(settings.baseCode);

    return Scaffold(
      drawer: const AppDrawer(current: Routes.settings),
      onDrawerChanged: ScreenTracker.onDrawerChanged,
      appBar: AppBar(title: ScreenTitle(l10n.appSettings.toUpperCase())),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
        children: <Widget>[
          SectionLabel(l10n.rateSource),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                ListTile(
                  leading: Icon(Icons.dns_outlined, color: p.primary),
                  title: Text(l10n.currencyServer),
                  subtitle: Text(
                    rates.hasData
                        ? l10n.serverUpdated(
                            rates.provider,
                            Fmt.ago(rates.snapshot.fetchedAt),
                          )
                        : l10n.noDataYet,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onTap: () {
                    AppAnalytics.tap('settings_refresh_rates');
                    _refreshRates(context);
                  },
                  trailing: rates.isLoading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : FilledButton(
                          onPressed: () {
                            AppAnalytics.tap('settings_refresh_rates_button');
                            _refreshRates(context);
                          },
                          child: Text(l10n.update),
                        ),
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                ListTile(
                  leading: Icon(Icons.flag_outlined, color: p.primary),
                  title: Text(l10n.baseCurrency),
                  subtitle: Text(
                    '${base.code} — ${base.name}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onTap: () async {
                    AppAnalytics.tap('settings_base_currency');
                    final Currency? picked =
                        await CurrencyPicker.show(context,
                            title: l10n.baseCurrency);
                    if (picked != null) {
                      await settings.setBaseCode(picked.code);
                    }
                  },
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                SwitchListTile(
                  secondary: Icon(Icons.autorenew, color: p.primary),
                  title: Text(l10n.autoRefresh),
                  subtitle: Text(
                    l10n.autoRefreshSub,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  value: settings.autoRefresh,
                  onChanged: (bool v) {
                    AppAnalytics.tap('settings_auto_refresh', <String, Object>{'value': '$v'});
                    settings.setAutoRefresh(v);
                    if (v) {
                      rates.startAutoRefresh();
                    } else {
                      rates.stopAutoRefresh();
                    }
                  },
                ),
              ],
            ),
          ),
          SectionLabel(l10n.numberFormat),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                ListTile(
                  leading: Icon(Icons.numbers, color: p.primary),
                  title: Text(l10n.decimalPlaces),
                  subtitle: Text(
                    l10n.exampleValue(settings.format(1234.56789)),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: AppDropdown<int>(
                    value: settings.decimals,
                    entries: List<AppDropdownEntry<int>>.generate(
                      5,
                      (int i) => AppDropdownEntry<int>(
                        value: i + 4,
                        label: '${i + 4}',
                      ),
                    ),
                    onChanged: (int value) {
                      AppAnalytics.tap('settings_decimals', <String, Object>{'value': '$value'});
                      settings.setDecimals(value);
                    },
                  ),
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                ListTile(
                  leading: Icon(Icons.swap_vert_circle_outlined,
                      color: p.primary),
                  title: Text(l10n.roundingMode),
                  subtitle: Text(
                    _roundingLabel(l10n, settings.rounding),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onTap: () async {
                    AppAnalytics.tap('settings_rounding_open');
                    final RoundingMode? picked =
                        await showModalBottomSheet<RoundingMode>(
                      context: context,
                      routeSettings: const RouteSettings(name: 'rounding_sheet'),
                      builder: (BuildContext sheetContext) {
                        final L10n sheetL10n = L10n.read(sheetContext);
                        return SafeArea(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: RoundingMode.values
                                .map((RoundingMode m) => ListTile(
                                      title: Text(
                                        _roundingLabel(sheetL10n, m),
                                      ),
                                      trailing: m == settings.rounding
                                          ? Icon(Icons.check,
                                              color: p.primary)
                                          : null,
                                      onTap: () {
                                        AppAnalytics.tap('settings_rounding_select', <String, Object>{'value': m.name});
                                        Navigator.of(sheetContext).pop(m);
                                      },
                                    ))
                                .toList(),
                          ),
                        );
                      },
                    );
                    if (picked != null) await settings.setRounding(picked);
                  },
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                SwitchListTile(
                  secondary: Icon(Icons.format_list_numbered,
                      color: p.primary),
                  title: Text(l10n.thousandsSeparator),
                  subtitle: Text(
                    l10n.thousandsSeparatorSub,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  value: settings.grouping,
                  onChanged: (bool value) {
                    AppAnalytics.tap('settings_grouping', <String, Object>{'value': '$value'});
                    settings.setGrouping(value);
                  },
                ),
              ],
            ),
          ),
          SectionLabel(l10n.keypad),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                SwitchListTile(
                  secondary: Icon(Icons.vibration, color: p.primary),
                  title: Text(l10n.vibrateOnKey),
                  value: settings.vibrate,
                  onChanged: (bool v) {
                    AppAnalytics.tap('settings_vibrate', <String, Object>{'value': '$v'});
                    settings.setVibrate(v);
                    if (v) Haptics.tap(vibrate: true, sound: false);
                  },
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                SwitchListTile(
                  secondary: Icon(Icons.volume_up_outlined, color: p.primary),
                  title: Text(l10n.typingSound),
                  value: settings.keySound,
                  onChanged: (bool v) {
                    AppAnalytics.tap('settings_key_sound', <String, Object>{'value': '$v'});
                    settings.setKeySound(v);
                    if (v) Haptics.tap(vibrate: false, sound: true);
                  },
                ),
              ],
            ),
          ),
          SectionLabel(l10n.alerts),
          const _NotificationSettingsCard(),
          SectionLabel(l10n.appearance),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                ListTile(
                  leading: const Icon(Icons.language_outlined,
                      color: Color(0xFF2F80ED)),
                  title: Text(l10n.language),
                  subtitle: Text(
                    settings.localeCode == AppLocales.systemCode
                        ? '${l10n.systemDefault} · ${AppLocales.nativeName(Localizations.localeOf(context).languageCode)}'
                        : AppLocales.nativeName(settings.localeCode),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    AppAnalytics.tap('settings_open_language');
                    Navigator.of(context).pushNamed(Routes.language);
                  },
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                ListTile(
                  leading: Icon(Icons.palette_outlined, color: p.primary),
                  title: Text(l10n.selectTheme),
                  subtitle: Text(
                    '${settings.palette.city} — ${settings.palette.name}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    AppAnalytics.tap('settings_open_theme');
                    Navigator.of(context).pushNamed(Routes.theme);
                  },
                ),
              ],
            ),
          ),
          SectionLabel(l10n.defaults),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                ListTile(
                  leading: Icon(Icons.restaurant_outlined, color: p.primary),
                  title: Text(l10n.defaultTip),
                  subtitle: Text(
                    '${settings.tipPercent.toStringAsFixed(0)} %',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                Slider(
                  value: settings.tipPercent.clamp(0.0, 30.0),
                  max: 30,
                  divisions: 60,
                  onChanged: settings.setTipPercent,
                  onChangeEnd: (double value) => AppAnalytics.slid('settings_tip_percent', value),
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                ListTile(
                  leading: Icon(Icons.account_balance_outlined,
                      color: p.primary),
                  title: Text(l10n.defaultBankSpread),
                  subtitle: Text(
                    '${settings.bankFeePercent.toStringAsFixed(2)} %',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                Slider(
                  value: settings.bankFeePercent.clamp(0.0, 10.0),
                  max: 10,
                  divisions: 200,
                  onChanged: settings.setBankFeePercent,
                  onChangeEnd: (double value) => AppAnalytics.slid('settings_bank_fee', value),
                ),
              ],
            ),
          ),
          SectionLabel(l10n.premiumTitle),
          SectionCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: Icon(Icons.workspace_premium_outlined, color: p.primary),
              title: Text(
                context.watch<PremiumController>().isPremium
                    ? l10n.premiumActive
                    : l10n.premiumTitle,
              ),
              subtitle: Text(
                l10n.premiumLead,
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: Icon(Icons.chevron_right, color: p.textSecondary),
              onTap: () {
                AppAnalytics.tap('settings_open_premium');
                Navigator.of(context).pushNamedAndRemoveUntil(
                  Routes.premium,
                  (Route<dynamic> r) => r.isFirst,
                );
              },
            ),
          ),
          SectionLabel(l10n.ads),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Builder(
              builder: (BuildContext context) {
                final AdsService ads = context.watch<AdsService>();
                final Duration left = ads.adsFreeRemaining;
                final String subtitle = left > Duration.zero
                    ? l10n.adsHiddenFor('${left.inMinutes}')
                    : l10n.adsWatchToHide;
                return Column(
                  children: <Widget>[
                    ListTile(
                      leading: Icon(Icons.ondemand_video_outlined,
                          color: p.primary),
                      title: Text(
                        left > Duration.zero
                            ? l10n.adsPaused
                            : l10n.hideAdsHour,
                      ),
                      subtitle: Text(
                        subtitle,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      trailing: left > Duration.zero
                          ? Icon(Icons.check_circle, color: p.up)
                          : const Icon(Icons.play_circle_outline),
                      onTap: AppAnalytics.tapped(
                        'settings_watch_ad_remove_ads',
                        left > Duration.zero
                          ? null
                          : () async {
                              final bool earned = await ads.watchToHideAds();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    earned
                                        ? L10n.read(context).adsHiddenHour
                                        : L10n.read(context).adNotReady,
                                  ),
                                ),
                              );
                            },
                      ),
                    ),
                    if (ads.privacyOptionsRequired) ...<Widget>[
                      Divider(height: 1, color: p.outline.withOpacity(0.5)),
                      ListTile(
                        leading: Icon(Icons.privacy_tip_outlined,
                            color: p.primary),
                        title: Text(l10n.privacySettings),
                        subtitle: Text(
                          l10n.manageConsentSub,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          AppAnalytics.tap('settings_manage_consent');
                          unawaited(ads.showPrivacyOptions());
                        },
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
          SectionLabel(l10n.about),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: <Widget>[
                ListTile(
                  leading: Icon(Icons.info_outline, color: p.primary),
                  title: Text(l10n.aboutThisApp),
                  subtitle: Text(
                    '${AppConfig.appName} v${AppConfig.appVersion}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    AppAnalytics.tap('settings_open_about');
                    Navigator.of(context).pushNamed(Routes.about);
                  },
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                ListTile(
                  leading: Icon(Icons.privacy_tip_outlined, color: p.primary),
                  title: Text(l10n.privacyPolicy),
                  subtitle: Text(
                    l10n.privacyPolicySub,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () {
                    AppAnalytics.tap('settings_privacy_policy');
                    openPrivacyPolicy(); },
                ),
                Divider(height: 1, color: p.outline.withOpacity(0.5)),
                ListTile(
                  leading: Icon(Icons.restart_alt, color: p.down),
                  title: Text(
                    l10n.resetAll,
                    style: TextStyle(color: p.down),
                  ),
                  subtitle: Text(
                    l10n.resetAllSub,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onTap: () async {
                    AppAnalytics.tap('settings_reset_all');
                    final bool? confirm = await showDialog<bool>(
                      context: context,
                      routeSettings: const RouteSettings(name: 'reset_confirm'),
                      builder: (BuildContext context) => AlertDialog(
                        title: Text(l10n.resetEverything),
                        content: Text(l10n.resetEverythingBody),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () {
                              AppAnalytics.tap('settings_reset_cancel');
                              Navigator.of(context).pop(false);
                            },
                            child: Text(l10n.cancel),
                          ),
                          FilledButton(
                            onPressed: () {
                              AppAnalytics.tap('settings_reset_confirm');
                              Navigator.of(context).pop(true);
                            },
                            child: Text(l10n.reset),
                          ),
                        ],
                      ),
                    );
                    if (confirm != true) return;
                    await settings.resetAll();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.settingsReset)),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationSettingsCard extends StatefulWidget {
  const _NotificationSettingsCard();

  @override
  State<_NotificationSettingsCard> createState() =>
      _NotificationSettingsCardState();
}

class _NotificationSettingsCardState extends State<_NotificationSettingsCard>
    with WidgetsBindingObserver {
  bool _osGranted = true;
  bool _awaitingOsGrant = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshOsStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshOsStatus(applyPendingGrant: true));
    }
  }

  Future<void> _refreshOsStatus({bool applyPendingGrant = false}) async {
    final bool granted = await NotificationPermission.isGranted();
    if (!mounted) return;
    final SettingsProvider settings = context.read<SettingsProvider>();
    if (applyPendingGrant && _awaitingOsGrant && granted) {
      _awaitingOsGrant = false;
      if (!settings.notificationsEnabled) {
        await settings.setNotificationsEnabled(true);
      }
    }
    if (mounted) setState(() => _osGranted = granted);
  }

  Future<void> _onToggle(bool enable) async {
    AppAnalytics.tap(
      'settings_notifications',
      <String, Object>{'value': '$enable'},
    );
    final SettingsProvider settings = context.read<SettingsProvider>();
    if (!enable) {
      _awaitingOsGrant = false;
      await settings.setNotificationsEnabled(false);
      return;
    }
    final bool granted =
        await NotificationPermission.request(source: 'settings');
    if (!mounted) return;
    if (granted) {
      _awaitingOsGrant = false;
      await settings.setNotificationsEnabled(true);
      await _refreshOsStatus();
      return;
    }
    if (await NotificationPermission.isPermanentlyDenied()) {
      _awaitingOsGrant = true;
      await NotificationPermission.openSystemSettings();
    }
    await _refreshOsStatus();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    final L10n l10n = L10n.of(context);
    final SettingsProvider settings = context.watch<SettingsProvider>();

    return SectionCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          SwitchListTile(
            secondary: Icon(
              Icons.notifications_active_outlined,
              color: p.primary,
            ),
            title: Text(l10n.rateAlertNotifs),
            subtitle: Text(
              _osGranted ? l10n.rateAlertNotifsSub : l10n.notificationsOsOff,
              style: const TextStyle(fontSize: 11.5),
            ),
            value: settings.notificationsEnabled,
            onChanged: (bool v) => unawaited(_onToggle(v)),
          ),
          if (settings.notificationsEnabled) ...<Widget>[
            Divider(height: 1, color: p.outline.withOpacity(0.5)),
            SwitchListTile(
              secondary: Icon(Icons.tips_and_updates_outlined, color: p.primary),
              title: Text(l10n.notifCategoryReminders),
              subtitle: Text(
                l10n.notifCategoryRemindersSub,
                style: const TextStyle(fontSize: 11.5),
              ),
              value: settings.notifTipsEnabled,
              onChanged: (bool v) {
                AppAnalytics.tap(
                  'settings_notif_tips',
                  <String, Object>{'value': '$v'},
                );
                unawaited(settings.setNotifTipsEnabled(v));
              },
            ),
            Divider(height: 1, color: p.outline.withOpacity(0.5)),
            SwitchListTile(
              secondary: Icon(Icons.local_offer_outlined, color: p.primary),
              title: Text(l10n.notifCategoryOffers),
              subtitle: Text(
                l10n.notifCategoryOffersSub,
                style: const TextStyle(fontSize: 11.5),
              ),
              value: settings.notifOffersEnabled,
              onChanged: (bool v) {
                AppAnalytics.tap(
                  'settings_notif_offers',
                  <String, Object>{'value': '$v'},
                );
                unawaited(settings.setNotifOffersEnabled(v));
              },
            ),
          ],
          if (NotificationPermission.isSupported) ...<Widget>[
            Divider(height: 1, color: p.outline.withOpacity(0.5)),
            ListTile(
              leading: Icon(Icons.battery_saver_outlined, color: p.primary),
              title: Text(l10n.notificationDelivery),
              subtitle: Text(
                l10n.notificationDeliverySub,
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () {
                AppAnalytics.tap('settings_notification_delivery');
                unawaited(NotificationPermission.openSystemSettings());
              },
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _refreshRates(BuildContext context) async {
  final RatesProvider rates = context.read<RatesProvider>();
  final L10n l10n = L10n.read(context);
  await rates.refresh(force: true);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(rates.failureText(l10n) ?? l10n.ratesUpdated)),
  );
}

String _roundingLabel(L10n l10n, RoundingMode mode) {
  switch (mode) {
    case RoundingMode.halfUp:
      return l10n.roundHalfUp;
    case RoundingMode.down:
      return l10n.roundAlwaysDown;
    case RoundingMode.up:
      return l10n.roundAlwaysUp;
  }
}
