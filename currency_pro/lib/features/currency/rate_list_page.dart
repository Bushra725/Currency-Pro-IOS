import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ads/native_ad_card.dart';
import '../../core/analytics/app_analytics.dart';
import '../../core/analytics/screen_tracker.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_palette.dart';
import '../../core/utils/formatting.dart';
import '../../core/widgets/app_drawer.dart';
import '../../core/widgets/flag_avatar.dart';
import '../../core/widgets/rate_app_bar.dart';
import '../../core/widgets/section_card.dart';
import '../../data/currency_catalog.dart';
import '../../data/currency_lookup.dart';
import '../../data/models/currency.dart';
import '../../routes.dart';
import '../../state/rates_provider.dart';
import '../../state/settings_provider.dart';
import 'currency_picker.dart';

/// "1 [base] = …" for every currency the app knows about.
class RateListPage extends StatefulWidget {
  const RateListPage({super.key});

  @override
  State<RateListPage> createState() => _RateListPageState();
}

class _RateListPageState extends State<RateListPage> {
  final TextEditingController _amount = TextEditingController(text: '1');
  final TextEditingController _search = TextEditingController();
  bool _favoritesOnly = false;
  double _baseAmount = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RatesProvider>().ensureFresh();
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _search.dispose();
    super.dispose();
  }

  void _apply() {
    setState(() => _baseAmount = Fmt.parse(_amount.text) ?? 1);
    FocusScope.of(context).unfocus();
    AppAnalytics.rateList(
      base: context.read<SettingsProvider>().baseCode,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    final L10n l10n = L10n.of(context);
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final RatesProvider rates = context.watch<RatesProvider>();
    final Currency base = CurrencyLookup.of(settings.baseCode);

    List<Currency> pool = _favoritesOnly
        ? settings.favorites.map(CurrencyLookup.of).toList()
        : kAllCurrencies;
    pool = CurrencyLookup.search(_search.text, source: pool)
        .where((Currency c) => c.code != base.code && rates.has(c.code))
        .toList();

    return Scaffold(
      drawer: const AppDrawer(current: Routes.rateList),
      onDrawerChanged: ScreenTracker.onDrawerChanged,
      appBar: RateAppBar(
        title: l10n.rateList,
        actions: <Widget>[
          IconButton(
            tooltip: _favoritesOnly ? l10n.showAll : l10n.favoritesOnly,
            icon: Icon(
              _favoritesOnly ? Icons.star : Icons.star_border,
              size: 20,
              color: _favoritesOnly ? p.primary : null,
            ),
            onPressed: () {
              AppAnalytics.tap('rate_list_favorites_only');
              setState(() => _favoritesOnly = !_favoritesOnly);
            },
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          const OfflineBanner(),
          SectionCard(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                Material(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const Key('rate-list-base'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      AppAnalytics.tap('rate_list_pick_base');
                      final Currency? picked = await CurrencyPicker.show(
                        context,
                        title: L10n.read(context).baseCurrency,
                      );
                      if (picked != null) {
                        await settings.setBaseCode(picked.code);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              l10n.baseCurrency,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: p.textSecondary,
                              ),
                            ),
                          ),
                          FlagAvatar(base, size: 22),
                          const SizedBox(width: 6),
                          Text(
                            base.code,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                          Icon(Icons.expand_more,
                              size: 18, color: p.textSecondary),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    FieldLabel(l10n.baseAmount, width: 104),
                    Expanded(
                      child: TextField(
                        controller: _amount,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        textAlign: TextAlign.right,
                        onSubmitted: (_) => _apply(),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: AppAnalytics.tapped(
                        'rate_list_apply',
                        _apply,
                      ),
                      child: Text(l10n.apply),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: l10n.filterCurrencies,
                prefixIcon: const Icon(Icons.search, size: 19),
              ),
            ),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: p.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                FlagAvatar(base, size: 20),
                const SizedBox(width: 8),
                Text(
                  '${settings.format(_baseAmount)} ${base.code} (${base.name})',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.arrow_downward, size: 14, color: p.primary),
              ],
            ),
          ),
          Expanded(
            child: pool.isEmpty
                ? EmptyState(
                    icon: Icons.search_off,
                    title: l10n.nothingToShow,
                    message: l10n.tryAnotherFilter,
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                    itemCount: pool.length + (pool.length >= 4 ? 1 : 0),
                    itemBuilder: (BuildContext context, int index) {
                      const int adAt = 3;
                      if (pool.length >= 4 && index == adAt) {
                        return const NativeAdCard();
                      }
                      final int dataIndex =
                          pool.length >= 4 && index > adAt ? index - 1 : index;
                      final Currency c = pool[dataIndex];
                      final double? value =
                          rates.convert(_baseAmount, base.code, c.code);
                      final bool fav = settings.isFavorite(c.code);

                      // Spaced cards instead of a rule under every name.
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Material(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              AppAnalytics.tap('rate_list_select_pair', <String, Object>{'currency': c.code});
                              settings.setPair(
                              from: base.code,
                              to: c.code,
                            );
                            },
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(12, 9, 4, 9),
                              child: Row(
                                children: <Widget>[
                                  FlagAvatar(c, size: 24),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          c.code,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          c.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: p.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    value == null
                                        ? '—'
                                        : settings.formatConversion(value),
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: p.primary,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      fav
                                          ? Icons.star_rounded
                                          : Icons.star_outline_rounded,
                                      size: 19,
                                      color: fav ? p.primary : p.textSecondary,
                                    ),
                                    onPressed: () {
                                      AppAnalytics.tap('rate_list_favorite', <String, Object>{'currency': c.code});
                                      settings.toggleFavorite(c.code);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
