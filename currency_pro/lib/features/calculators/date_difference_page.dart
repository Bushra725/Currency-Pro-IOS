import 'package:flutter/material.dart';

import '../../core/analytics/app_analytics.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/app_palette.dart';
import '../../core/utils/formatting.dart';
import '../../core/widgets/screen_title.dart';
import '../../core/widgets/section_card.dart';

/// Days between two dates, and date ± a number of days.
class DateDifferencePage extends StatefulWidget {
  const DateDifferencePage({super.key});

  @override
  State<DateDifferencePage> createState() => _DateDifferencePageState();
}

class _DateDifferencePageState extends State<DateDifferencePage> {
  DateTime _start = DateTime.now();
  DateTime _end = DateTime.now().add(const Duration(days: 30));
  bool _includeEndDay = false;

  DateTime _addBase = DateTime.now();
  int _addDays = 90;

  @override
  void initState() {
    super.initState();
    AppAnalytics.calculator('date_diff');
  }

  Future<void> _pick(void Function(DateTime) apply, DateTime initial) async {
    AppAnalytics.tap('date_diff_pick_date');
    final DateTime? picked = await showDatePicker(
      context: context,
      routeSettings: const RouteSettings(name: 'date_picker'),
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (picked != null) {
      AppAnalytics.amountEntered();
      setState(() => apply(picked));
    }
  }

  int get _days {
    final int raw = DateTime(_end.year, _end.month, _end.day)
        .difference(DateTime(_start.year, _start.month, _start.day))
        .inDays;
    return _includeEndDay ? raw + 1 : raw;
  }

  int get _weekdays {
    int count = 0;
    DateTime cursor = DateTime(_start.year, _start.month, _start.day);
    final DateTime stop = DateTime(_end.year, _end.month, _end.day);
    while (cursor.isBefore(stop) || (_includeEndDay && !cursor.isAfter(stop))) {
      if (cursor.weekday <= DateTime.friday) count++;
      cursor = cursor.add(const Duration(days: 1));
      if (count > 100000) break;
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.palette;
    final L10n l10n = L10n.of(context);
    final int days = _days;
    final DateTime result = _addBase.add(Duration(days: _addDays));

    return Scaffold(
      appBar: AppBar(title: ScreenTitle(l10n.dateDiff)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
        children: <Widget>[
          SectionLabel(l10n.dateDiffSub, padding: EdgeInsets.zero),
          SectionCard(
            child: Column(
              children: <Widget>[
                _dateRow(p, l10n.fromLabel, _start,
                    () => _pick((DateTime d) => _start = d, _start)),
                const SizedBox(height: 12),
                _dateRow(p, l10n.toLabel, _end,
                    () => _pick((DateTime d) => _end = d, _end)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _includeEndDay,
                  onChanged: (bool v) {
                    AppAnalytics.tap('date_diff_include_end_day', <String, Object>{'value': '$v'});
                    setState(() => _includeEndDay = v);
                  },
                  title: Text(
                    l10n.includeEndDay,
                    style: TextStyle(fontSize: 13, color: p.textPrimary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            color: p.primary.withOpacity(0.12),
            borderColor: p.primary.withOpacity(0.5),
            child: Column(
              children: <Widget>[
                Text(
                  '${days.abs()}',
                  style: TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w800,
                    color: p.primary,
                  ),
                ),
                Text(
                  days.abs() == 1 ? l10n.oneDay : l10n.days,
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
                Divider(height: 22, color: p.outline),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: <Widget>[
                    _mini(p, Fmt.amount(days / 7, decimals: 1), l10n.weeks),
                    _mini(p, Fmt.amount(days / 30.4375, decimals: 1),
                        l10n.months),
                    _mini(p, Fmt.amount(days / 365.2425, decimals: 2),
                        l10n.years),
                    _mini(p, '$_weekdays', l10n.weekdays),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SectionLabel(l10n.addSubtractDays, padding: EdgeInsets.zero),
          SectionCard(
            child: Column(
              children: <Widget>[
                _dateRow(p, l10n.startDate, _addBase,
                    () => _pick((DateTime d) => _addBase = d, _addBase)),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    FieldLabel(l10n.daysLabel, width: 120),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, size: 22),
                      onPressed: () {
                        AppAnalytics.tap('date_diff_days_minus');
                        setState(() => _addDays--);
                      },
                    ),
                    Expanded(
                      child: Text(
                        '${_addDays >= 0 ? '+' : ''}$_addDays',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: p.primary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline, size: 22),
                      onPressed: () {
                        AppAnalytics.tap('date_diff_days_plus');
                        setState(() => _addDays++);
                      },
                    ),
                  ],
                ),
                Slider(
                  value: _addDays.toDouble().clamp(-365.0, 365.0),
                  min: -365,
                  max: 365,
                  divisions: 146,
                  onChanged: (double v) =>
                      setState(() => _addDays = v.round()),
                  onChangeEnd: (double value) => AppAnalytics.slid('date_diff_days_slider', value),
                ),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    children: <Widget>[
                      Text(
                        '${Fmt.weekday(result)}, ${Fmt.date(result)}',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateRow(
      AppPalette p, String label, DateTime value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Row(
        children: <Widget>[
          FieldLabel(label, width: 120),
          Expanded(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    '${Fmt.weekday(value)}, ${Fmt.date(value)}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Icon(Icons.edit_calendar_outlined,
                      size: 16, color: p.textSecondary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mini(AppPalette p, String value, String label) {
    return Column(
      children: <Widget>[
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        Text(label,
            style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
      ],
    );
  }
}
