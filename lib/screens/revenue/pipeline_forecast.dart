import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/table_export.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';
import '../../models/dates.dart';

/// One part of the open pipeline.
class ForecastStage {
  const ForecastStage({
    required this.label,
    required this.open,
    required this.chance,
    required this.lagDays,
  });

  final String label;

  /// Open applications at this point (no COE yet).
  final int open;

  /// How many reached a COE before, from this point (0–1).
  final double chance;

  /// Typical days from this point to the COE.
  final int lagDays;

  double get expectedCoes => open * chance;
}

/// What the open applications should bring in: each one's chance of a
/// COE (from how earlier applications ended), when (from how long it
/// took them), and the money a COE has brought in over the last year.
class PipelineForecast {
  const PipelineForecast({
    required this.stages,
    required this.months,
    required this.later,
    required this.perCoeCents,
    required this.perCoeFromHistory,
    required this.yearCents,
    required this.yearCoes,
    required this.finished,
    required this.monthlyAverageCents,
  });

  final List<ForecastStage> stages;

  /// The next months, this one first: expected COEs in each.
  final List<(DateTime, double)> months;

  /// Expected COEs after those months.
  final double later;

  /// The money one COE stands for (null: no COEs in the last year and none
  /// set by hand).
  final int? perCoeCents;
  final bool perCoeFromHistory;

  /// The last 12 months: money in and COEs.
  final int yearCents;
  final int yearCoes;

  /// Finished applications the chances come from.
  final int finished;

  /// Money in per month over the last three whole months.
  final int monthlyAverageCents;

  double get expectedCoes =>
      stages.fold<double>(0, (s, x) => s + x.expectedCoes);
  double get monthsCoes => months.fold<double>(0, (s, m) => s + m.$2);
  int get open => stages.fold(0, (s, x) => s + x.open);

  int? cents(double coes) =>
      perCoeCents == null ? null : (coes * perCoeCents!).round();
}

/// How earlier applications ended counts once they're finished: a COE,
/// archived, withdrawn, a visa decision.
bool _finished(Application a) {
  final s = a.status.trim().toLowerCase();
  return a.coeDate != null ||
      s.contains('archiv') ||
      s.contains('withdrawn') ||
      s.contains('drop out') ||
      s.contains('refunded') ||
      s.contains('visa');
}

int _median(List<int> xs, int fallback) {
  if (xs.isEmpty) return fallback;
  final s = [...xs]..sort();
  return s[s.length ~/ 2];
}

DateTime _d(DateTime t) => midnightOf(t);

PipelineForecast pipelineForecast(
  List<Application> apps,
  List<RevenueEntry> money, {
  required DateTime today,
  int horizon = 3,
  int? perCoeOverride,
  bool withOnHold = false,
}) {
  final t = _d(today);
  final yearAgo = DateTime(t.year - 1, t.month, t.day);
  bool lastYear(DateTime? d) =>
      d != null && d.isAfter(yearAgo) && !d.isAfter(t);

  // History: the last two years of finished applications.
  final since = DateTime(t.year - 2, t.month, t.day);
  final done = [
    for (final a in apps)
      if (_finished(a) &&
          (a.lastStep ?? a.updatedAt ?? t).isAfter(since) &&
          (a.appDate != null || a.offerDate != null))
        a,
  ];
  final withOffer = done.where((a) => a.offerDate != null).toList();
  double share(Iterable<Application> xs) =>
      xs.isEmpty ? 0 : xs.where((a) => a.coeDate != null).length / xs.length;
  final fromOffer = share(withOffer);
  final fromApplied = share(done);
  final offerLag = _median([
    for (final a in done)
      if (a.offerDate != null && a.coeDate != null)
        math.max(0, a.coeDate!.difference(a.offerDate!).inDays),
  ], 45);
  final appliedLag = _median([
    for (final a in done)
      if (a.appDate != null && a.coeDate != null)
        math.max(0, a.coeDate!.difference(a.appDate!).inDays),
  ], 75);

  // The open ones: being worked on (and, if asked, on hold), no COE yet.
  bool open(Application a) =>
      a.coeDate == null &&
      (a.inProgress ||
          (withOnHold && a.status.trim().toLowerCase() == 'on hold'));
  final offered = [
    for (final a in apps)
      if (open(a) && a.offerDate != null) a,
  ];
  final applied = [
    for (final a in apps)
      if (open(a) && a.offerDate == null) a,
  ];

  // When: from the offer (or application) date plus the usual wait; any
  // already past it is expected this month.
  final firstMonth = DateTime(t.year, t.month);
  final months = [
    for (var i = 0; i < horizon; i++)
      (DateTime(firstMonth.year, firstMonth.month + i), 0.0),
  ];
  var later = 0.0;
  // Many share a day: which month that comes to is worked out once.
  final monthOf = <(DateTime, int), int>{};
  void place(DateTime? from, int lag, double chance) {
    final i = monthOf.putIfAbsent((from ?? t, lag), () {
      var at = (from ?? t).add(Duration(days: lag));
      if (at.isBefore(t)) at = t;
      return (at.year - firstMonth.year) * 12 + at.month - firstMonth.month;
    });
    if (i < horizon) {
      months[i] = (months[i].$1, months[i].$2 + chance);
    } else {
      later += chance;
    }
  }

  for (final a in offered) {
    place(a.offerDate, offerLag, fromOffer);
  }
  for (final a in applied) {
    place(a.appDate ?? a.docDate, appliedLag, fromApplied);
  }

  final yearCents = money
      .where((e) => lastYear(e.date))
      .fold<int>(0, (s, e) => s + e.amountCents);
  final yearCoes = apps.where((a) => lastYear(a.coeDate)).length;
  final fromHistory = yearCoes == 0 ? null : yearCents ~/ yearCoes;

  final threeStart = DateTime(t.year, t.month - 3);
  final threeEnd = DateTime(t.year, t.month, 0);
  final threeCents = money
      .where((e) => !e.date.isBefore(threeStart) && !e.date.isAfter(threeEnd))
      .fold<int>(0, (s, e) => s + e.amountCents);

  return PipelineForecast(
    stages: [
      ForecastStage(
        label: 'Offer, waiting for the COE',
        open: offered.length,
        chance: fromOffer,
        lagDays: offerLag,
      ),
      ForecastStage(
        label: 'Applied, waiting for an offer',
        open: applied.length,
        chance: fromApplied,
        lagDays: appliedLag,
      ),
    ],
    months: months,
    later: later,
    perCoeCents: perCoeOverride ?? fromHistory,
    perCoeFromHistory: perCoeOverride == null,
    yearCents: yearCents,
    yearCoes: yearCoes,
    finished: done.length,
    monthlyAverageCents: threeCents ~/ 3,
  );
}

/// "Forecast from the pipeline" on Revenue › Insights.
class PipelineForecastPanel extends ConsumerStatefulWidget {
  const PipelineForecastPanel({super.key, required this.phone});
  final bool phone;

  @override
  ConsumerState<PipelineForecastPanel> createState() =>
      _PipelineForecastPanelState();
}

class _PipelineForecastPanelState extends ConsumerState<PipelineForecastPanel> {
  static const _feePref = 'revenue.forecast.per_coe';
  static const _holdPref = 'revenue.forecast.on_hold';

  Future<void> _editPerCoe(String currency, int? fromHistory) async {
    final prefs = ref.read(uiPrefProvider);
    final current = int.tryParse(prefs.get(_feePref) ?? '');
    final controller = TextEditingController(
      text: current == null ? '' : (current ~/ 100).toString(),
    );
    final result = await showAppDialog<String>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('forecast-fee-dialog'),
        title: const Text('Money per COE'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                fromHistory == null
                    ? 'No COEs in the last 12 months to work it out from. '
                          'Enter what a COE usually brings in.'
                    : 'From the last 12 months: '
                          '${formatMoney(fromHistory, currency)}. Enter your '
                          'own figure to use instead, or leave it empty.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              AppField(
                'Amount ($currency)',
                child: TextField(
                  key: const ValueKey('forecast-fee'),
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(isDense: true),
                  onSubmitted: (v) => Navigator.of(context).pop(v),
                ),
              ),
            ],
          ),
        ),
        actions: [
          DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
          FilledButton(
            key: const ValueKey('forecast-fee-save'),
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Use this'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    final whole = int.tryParse(result.trim());
    if (whole == null || whole <= 0) {
      prefs.remove(_feePref);
    } else {
      prefs.set(_feePref, '${whole * 100}');
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    ref.watch(dataVersionProvider);
    final prefs = ref.watch(uiPrefProvider);
    final currency = ref.watch(currencyProvider);
    final apps = ref.read(applicationRepositoryProvider).all();
    final now = DateTime.now();
    final withOnHold = prefs.get(_holdPref) == '1';
    final money = ref
        .read(revenueRepositoryProvider)
        .entriesBetween(DateTime(now.year - 2, now.month), now);
    final override = int.tryParse(prefs.get(_feePref) ?? '');
    final f = pipelineForecast(
      apps,
      money,
      today: now,
      perCoeOverride: override,
      withOnHold: withOnHold,
    );
    final fromHistory = f.yearCoes == 0 ? null : f.yearCents ~/ f.yearCoes;
    String m(int cents) => formatMoney(cents, currency);
    String coes(double x) => x < 10 ? x.toStringAsFixed(1) : '${x.round()}';
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);

    if (apps.isEmpty) {
      return const AppPanel(
        key: ValueKey('revenue-forecast'),
        title: 'Forecast from the pipeline',
        icon: Icons.insights_outlined,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: InlineEmpty(
            'The forecast needs the applications. They show here once the '
            'Applications tracker has been read on this device.',
            icon: Icons.school_outlined,
          ),
        ),
      );
    }

    final expected = f.cents(f.monthsCoes);
    final headline = expected == null
        ? 'About ${coes(f.monthsCoes)} COEs expected in the next '
              '${f.months.length} months'
        : 'About ${m(expected)} expected in the next ${f.months.length} months';
    final top = f.months.fold<double>(0, (s, x) => math.max(s, x.$2));

    Future<void> download() => saveTableAsExcel(
      context,
      ExportTable(
        title: 'Revenue forecast from the pipeline',
        filters: [
          withOnHold
              ? 'On-hold applications counted'
              : 'On-hold applications left out',
          f.perCoeCents == null
              ? 'Money per COE: not known'
              : 'Money per COE: ${m(f.perCoeCents!)}'
                    '${f.perCoeFromHistory ? ' (last 12 months)' : ' (set by hand)'}',
        ],
        sheet: 'Forecast',
        headers: const ['Month', 'Expected COEs', 'Expected money'],
        rows: [
          for (final (month, x) in f.months)
            [
              Dates.longMonthYear.format(month),
              double.parse(x.toStringAsFixed(2)),
              f.cents(x) == null ? '' : f.cents(x)! / 100,
            ],
          [
            'Later',
            double.parse(f.later.toStringAsFixed(2)),
            f.cents(f.later) == null ? '' : f.cents(f.later)! / 100,
          ],
          const [],
          const ['Stage', 'Open', 'Chance of a COE', 'Expected COEs'],
          for (final s in f.stages)
            [
              s.label,
              s.open,
              '${(s.chance * 100).round()}%',
              double.parse(s.expectedCoes.toStringAsFixed(2)),
            ],
        ],
        widths: const {0: 32, 1: 16, 2: 18, 3: 16},
      ),
      fileBase: 'revenue_forecast',
    );

    return AppPanel(
      key: const ValueKey('revenue-forecast'),
      title: 'Forecast from the pipeline',
      icon: Icons.insights_outlined,
      trailingWidget: ref.watch(mayDoProvider(ActionRight.exportMoney))
          ? TextButton.icon(
              key: const ValueKey('forecast-excel'),
              onPressed: download,
              icon: const Icon(Icons.download_outlined, size: 16),
              label: Text(widget.phone ? 'Excel' : 'Download Excel'),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              headline,
              key: const ValueKey('forecast-headline'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 2),
            Text(
              'From ${f.open} open applications: about '
              '${coes(f.expectedCoes)} COEs in all'
              '${f.later >= 0.05 ? ', ${coes(f.later)} of them later' : ''}.'
              '${f.monthlyAverageCents > 0 ? ' For comparison, the last three months averaged ${m(f.monthlyAverageCents)} a month.' : ''}',
              style: muted,
            ),
            const SizedBox(height: 16),
            SizedBox(
              // The words over and under the bars grow with the text.
              height: 90 + MediaQuery.textScalerOf(context).scale(60),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (i, (month, x)) in f.months.indexed) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(
                      child: ChartTip(
                        message:
                            '${Dates.longMonthYear.format(month)}: about '
                            '${coes(x)} COEs'
                            '${f.cents(x) == null ? '' : ', ${m(f.cents(x)!)}'}',
                        child: Column(
                          key: ValueKey('forecast-month-$i'),
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              f.cents(x) == null
                                  ? coes(x)
                                  : formatMoneyShort(f.cents(x)!, currency),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Expanded(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: FractionallySizedBox(
                                  heightFactor: top == 0
                                      ? 0.03
                                      : (x / top).clamp(0.03, 1.0),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: i == 0
                                          ? c.positiveFg
                                          : c.positiveFg.withValues(
                                              alpha: 0.55,
                                            ),
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(Dt.rTag),
                                      ),
                                    ),
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              i == 0
                                  ? 'This month'
                                  : DateFormat('MMM y').format(month),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            for (final s in f.stages)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.borderSubtle)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.label, style: theme.textTheme.bodyMedium),
                          Text(
                            '${s.open} open · '
                            '${(s.chance * 100).round()}% reached a COE · '
                            'usually ${s.lagDays} days',
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                    Text(
                      f.cents(s.expectedCoes) == null
                          ? '≈ ${coes(s.expectedCoes)} COEs'
                          : '≈ ${m(f.cents(s.expectedCoes)!)}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.borderSubtle)),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    f.perCoeCents == null
                        ? 'Money per COE isn’t known yet.'
                        : 'Money per COE: ${m(f.perCoeCents!)}'
                              '${f.perCoeFromHistory ? ' (last 12 months: ${m(f.yearCents)} ÷ ${f.yearCoes} COEs)' : ' (your figure)'}',
                    style: muted,
                  ),
                  TextButton(
                    key: const ValueKey('forecast-fee-edit'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 32),
                    ),
                    onPressed: () => _editPerCoe(currency, fromHistory),
                    child: const TrText('Change'),
                  ),
                  FilterChip(
                    key: const ValueKey('forecast-on-hold'),
                    label: const Text('Count on-hold applications'),
                    selected: withOnHold,
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) => setState(
                      () => v
                          ? prefs.set(_holdPref, '1')
                          : prefs.remove(_holdPref),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'An estimate, not a promise: chances and waits come from '
              '${f.finished} finished applications in the last two years.',
              style: muted?.copyWith(fontStyle: FontStyle.italic),
            ),
          ],
        ),
      ),
    );
  }
}
