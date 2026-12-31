import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/exchange_rates.dart';
import '../../services/news_service.dart' show NewsCountry;
import '../../state/app_state.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../news/country_flag.dart';
import 'rate_chart.dart';

/// How long the graph goes back.
enum RateSpan {
  month('Month', '1 mo', 'in a month', 30),
  quarter('3 months', '3 mo', 'in 3 months', 91),
  year('Year', '1 yr', 'in a year', 365),
  years('5 years', '5 yr', 'in 5 years', null);

  const RateSpan(this.label, this.short, this.words, this.days);
  final String label;

  /// Where [label] has no room (a phone).
  final String short;
  final String words;
  final int? days;
}

/// The flag of the country (or union) whose money it is.
class MoneyFlag extends StatelessWidget {
  const MoneyFlag(this.money, {super.key, this.height = 14});

  final Money money;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: switch (money) {
      Money.eur => EuroFlag(height: height),
      Money.kes => CountryFlag(NewsCountry.kenya, height: height),
      Money.aud => CountryFlag(NewsCountry.australia, height: height),
      Money.gbp => CountryFlag(NewsCountry.uk, height: height),
      Money.nzd => CountryFlag(NewsCountry.newZealand, height: height),
      Money.cad => CountryFlag(NewsCountry.canada, height: height),
    },
  );
}

/// Two currencies in the order that gives a rate one can say: 1 AUD is
/// KSh 84, not 1 KSh is AUD 0.0119.
(Money, Money) sayable(RateHistory rates, Money a, Money b) =>
    rates.rate(a, b) >= 1 ? (a, b) : (b, a);

/// How much the last rate is above (or, below zero, under) the first.
double rateChange(List<RatePoint> points) =>
    points.isEmpty ? 0 : points.last.rate / points.first.rate - 1;

/// Revenue › Currencies: one amount turned from one currency into another,
/// how that rate has moved, and the same amount in all the others.
class CurrenciesView extends ConsumerStatefulWidget {
  const CurrenciesView({super.key});

  @override
  ConsumerState<CurrenciesView> createState() => _CurrenciesViewState();
}

class _CurrenciesViewState extends ConsumerState<CurrenciesView> {
  final _give = TextEditingController(text: '100,000');
  final _get = TextEditingController();

  /// The box typed in last; the other one follows it.
  bool _typedGet = false;
  late Money _from;
  late Money _to;
  late RateSpan _span;

  static final _money = NumberFormat('#,##0.00', 'en');

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(uiPrefProvider);
    final pair = (prefs.get('rates.pair') ?? '').split('-');
    _from = Money.of(pair.first) ?? Money.kes;
    _to = Money.of(pair.last) ?? Money.aud;
    if (_from == _to) {
      _from = Money.kes;
      _to = Money.aud;
    }
    _span = prefs.pick('rates.span', RateSpan.values, RateSpan.quarter);
    _follow(ref.read(ratesProvider(RateReach.year)).rates);
  }

  @override
  void dispose() {
    _give.dispose();
    _get.dispose();
    super.dispose();
  }

  static double? _amount(TextEditingController c) {
    final cents = RevenueRepository.parseAmount(c.text);
    return cents == null ? null : cents / 100;
  }

  /// Writes the amount that follows from the one typed.
  void _follow(RateHistory? rates) {
    if (rates == null) return;
    final typed = _amount(_typedGet ? _get : _give);
    (_typedGet ? _give : _get).text = typed == null
        ? ''
        : _money.format(
            _typedGet
                ? rates.convert(typed, _to, _from)
                : rates.convert(typed, _from, _to),
          );
  }

  RateHistory? get _rates => ref.read(ratesProvider(RateReach.year)).rates;

  void _typed({required bool get}) => setState(() {
    _typedGet = get;
    _follow(_rates);
  });

  void _pair(Money from, Money to) {
    setState(() {
      // The one chosen on the other side already: they change places.
      if (from == to) (from, to) = (_to, _from);
      _from = from;
      _to = to;
      _follow(_rates);
    });
    ref.read(uiPrefProvider).set('rates.pair', '${_from.code}-${_to.code}');
  }

  /// Round the other way: what came out is what goes in.
  void _turn() {
    final (give, get) = (_give.text, _get.text);
    _give.text = get;
    _get.text = give;
    _typedGet = !_typedGet;
    _pair(_to, _from);
  }

  void _setSpan(RateSpan s) {
    setState(() => _span = s);
    ref.read(uiPrefProvider).set('rates.span', s.name);
  }

  void _refresh() {
    ref.read(ratesProvider(RateReach.year).notifier).refresh();
    if (_span == RateSpan.years) {
      ref.read(ratesProvider(RateReach.years).notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(ratesProvider(RateReach.year), (was, now) {
      if (now.rates != was?.rates) setState(() => _follow(now.rates));
    });
    final state = ref.watch(ratesProvider(RateReach.year));
    // Only read once it's looked at.
    final long = _span == RateSpan.years
        ? ref.watch(ratesProvider(RateReach.years))
        : null;
    final rates = state.rates;
    final convert = _convert(context, state);
    if (rates == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          convert,
          const SizedBox(height: Dt.gap),
          if (state.failed)
            AppNote(
              key: const ValueKey('rates-failed'),
              title: 'Couldn’t get the rates',
              text: 'Check the connection.',
              tone: Tone.red,
              action: AppButton(
                'Try again',
                size: ButtonSize.small,
                onPressed: _refresh,
              ),
            )
          else
            const AppPanel(
              title: 'Rate',
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Skeleton(lines: 5),
              ),
            ),
        ],
      );
    }
    final chart = _chart(context, rates, long);
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(900);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: convert),
                  const SizedBox(width: Dt.gap),
                  Expanded(flex: 3, child: chart),
                ],
              )
            else ...[
              convert,
              const SizedBox(height: Dt.gap),
              chart,
            ],
            const SizedBox(height: Dt.gap),
            _others(context, rates),
          ],
        );
      },
    );
  }

  // ---- One into another ------------------------------------------------------

  Widget _convert(BuildContext context, RatesState state) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final rates = state.rates;
    final typed = _typedGet ? _get : _give;
    final wrong = typed.text.trim().isNotEmpty && _amount(typed) == null;
    Widget box(
      String label,
      TextEditingController controller,
      Money money, {
      required bool get,
    }) => _MoneyBox(
      label,
      name: get ? 'get' : 'give',
      controller: controller,
      money: money,
      wrong: wrong && get == _typedGet,
      onChanged: () => _typed(get: get),
      onMoney: (m) => get ? _pair(_from, m) : _pair(m, _to),
    );
    return AppPanel(
      key: const ValueKey('currency-converter'),
      title: 'Convert',
      compactHeader: true,
      trailingWidget: AppIconButton(
        AppIcons.refresh,
        key: const ValueKey('rates-refresh'),
        name: 'Read the rates again',
        small: true,
        onPressed: state.loading ? null : _refresh,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    box('From', _give, _from, get: false),
                    const SizedBox(height: Dt.s8),
                    box('To', _get, _to, get: true),
                  ],
                ),
                // On the line where the two meet.
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.borderStrong),
                    boxShadow: c.shadowCard,
                  ),
                  child: AppIconButton(
                    AppIcons.sort,
                    key: const ValueKey('converter-turn'),
                    name: 'Turn round',
                    onPressed: _turn,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Dt.s12),
            if (wrong)
              Semantics(
                liveRegion: true,
                child: TrText(
                  'Like 1500 or 1,500.50',
                  style: theme.textTheme.bodySmall?.copyWith(color: c.red.fg),
                ),
              )
            else if (rates != null)
              Text(
                '1 ${_from.short} = ${rateText(rates.rate(_from, _to))} '
                '${_to.short}   ·   '
                '1 ${_to.short} = ${rateText(rates.rate(_to, _from))} '
                '${_from.short}',
                key: const ValueKey('converter-rate'),
                style: Dt.tab(theme.textTheme.bodySmall!),
              ),
            if (rates != null) ...[
              const SizedBox(height: Dt.s4),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Dt.s4,
                children: [
                  Text(
                    _when(state, rates),
                    key: const ValueKey('rates-when'),
                    style: theme.textTheme.bodySmall,
                  ),
                  AppButton(
                    'Where they’re from',
                    kind: ButtonKind.quiet,
                    size: ButtonSize.small,
                    onPressed: () => launchUrl(
                      ratesSource,
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _when(RatesState state, RateHistory rates) {
    final day = DateFormat('d MMM').format(rates.days.last);
    return state.failed
        ? 'Offline: rates of $day.'
        : 'Central banks’ rates of $day. A bank’s own differ a little.';
  }

  // ---- How it moved ------------------------------------------------------------

  Widget _chart(BuildContext context, RateHistory rates, RatesState? long) {
    final theme = Theme.of(context);
    final (one, other) = sayable(rates, _from, _to);
    final now = rates.points(one, other).last;
    final List<RatePoint>? points;
    if (_span.days case final int days) {
      points = rates.points(
        one,
        other,
        since: now.day.subtract(Duration(days: days)),
      );
    } else {
      // Weeks, then today.
      final weeks = long?.rates?.points(one, other);
      points = weeks == null
          ? null
          : [
              for (final p in weeks)
                if (p.day.isBefore(now.day)) p,
              now,
            ];
    }
    final ready = points != null && points.length > 1;
    final change = ready ? rateChange(points) : 0.0;
    return AppPanel(
      key: const ValueKey('rate-chart'),
      title: '1 ${one.short} in ${other.short}',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Dt.s12,
              runSpacing: Dt.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${other.short} ${rateText(now.rate)}',
                  key: const ValueKey('rate-now'),
                  style: Dt.tab(theme.textTheme.displaySmall!),
                ),
                if (ready) RateChangeTag(change, words: _span.words),
              ],
            ),
            const SizedBox(height: Dt.s12),
            LayoutBuilder(
              builder: (context, box) {
                final room = MediaQuery.textScalerOf(context).scale(420);
                return AppSegments<RateSpan>(
                  expand: true,
                  options: [
                    for (final s in RateSpan.values)
                      (
                        s,
                        box.maxWidth < room ? s.short : s.label,
                        ValueKey('rate-span-${s.name}'),
                      ),
                  ],
                  selected: _span,
                  onChanged: _setSpan,
                );
              },
            ),
            const SizedBox(height: Dt.s16),
            if (ready) ...[
              RateChart(
                points: points,
                unit: other.short,
                name: '1 ${one.short} in ${other.short} ${_span.words}',
              ),
              const SizedBox(height: Dt.s16),
              _Figures(points, unit: other.short),
            ] else
              SizedBox(
                height: 240,
                child: long != null && long.failed
                    ? Center(
                        child: AppNote(
                          key: const ValueKey('rates-long-failed'),
                          title: 'Couldn’t get the older rates',
                          text: 'Check the connection.',
                          tone: Tone.red,
                          action: AppButton(
                            'Try again',
                            size: ButtonSize.small,
                            onPressed: _refresh,
                          ),
                        ),
                      )
                    : const Skeleton(lines: 6),
              ),
          ],
        ),
      ),
    );
  }

  // ---- All at a glance -----------------------------------------------------------

  Widget _others(BuildContext context, RateHistory rates) {
    final amount = _amount(_give);
    final since = rates.days.last.subtract(const Duration(days: 30));
    return AppPanel(
      key: const ValueKey('currency-others'),
      title: amount == null
          ? 'In every currency'
          : '${_from.short} ${_money.format(amount)} in every currency',
      subtitle: 'The lines show the last month. Press one to convert to it.',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: LayoutBuilder(
          builder: (context, box) {
            final least = MediaQuery.textScalerOf(context).scale(200);
            final others = [
              for (final m in Money.values)
                if (m != _from) m,
            ];
            // All in one row, or two or three rows without one left alone
            // on a wide screen.
            final fit = math.max(
              1,
              (box.maxWidth + Dt.s12) ~/ (least + Dt.s12),
            );
            final across = fit >= others.length
                ? others.length
                : math.min(fit, 3);
            final width = (box.maxWidth - Dt.s12 * (across - 1)) / across;
            return Wrap(
              spacing: Dt.s12,
              runSpacing: Dt.s12,
              children: [
                for (final m in others)
                  SizedBox(
                    width: width,
                    child: _Tile(
                      key: ValueKey('converter-${m.code}'),
                      money: m,
                      from: _from,
                      amount: amount == null
                          ? '–'
                          : _money.format(rates.convert(amount, _from, m)),
                      rates: rates,
                      since: since,
                      chosen: m == _to,
                      onTap: () => _pair(_from, m),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// "▲ 2.3% in a month". The arrow and the words say it too, not the colour
/// alone.
class RateChangeTag extends StatelessWidget {
  const RateChangeTag(
    this.change, {
    super.key,
    this.words = '',
    this.small = false,
  });

  final double change;
  final String words;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final percent = (change.abs() * 100).toStringAsFixed(1);
    final still = percent == '0.0';
    final up = change > 0;
    return Semantics(
      label:
          '${still
              ? 'The same'
              : up
              ? 'Up $percent%'
              : 'Down $percent%'} $words',
      excludeSemantics: true,
      child: AppTag(
        [still ? '0%' : '$percent%', if (words.isNotEmpty) words].join(' '),
        icon: still ? null : (up ? AppIcons.up : AppIcons.down),
        tone: still
            ? Tone.neutral
            : up
            ? Tone.green
            : Tone.red,
        small: small,
      ),
    );
  }
}

/// An amount and its currency in one box, both to change.
class _MoneyBox extends StatefulWidget {
  const _MoneyBox(
    this.label, {
    required this.name,
    required this.controller,
    required this.money,
    required this.wrong,
    required this.onChanged,
    required this.onMoney,
  });

  final String label;
  final String name;
  final TextEditingController controller;
  final Money money;
  final bool wrong;
  final VoidCallback onChanged;
  final ValueChanged<Money> onMoney;

  @override
  State<_MoneyBox> createState() => _MoneyBoxState();
}

class _MoneyBoxState extends State<_MoneyBox> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focused);
  }

  /// Ready to be typed over.
  void _focused() {
    if (_focus.hasFocus) {
      widget.controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.controller.text.length,
      );
    }
    setState(() {});
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Widget _choice(Money m, {required bool long}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      MoneyFlag(m),
      const SizedBox(width: Dt.s8),
      Flexible(
        child: Text(
          long ? '${m.short}  ${m.label}' : m.short,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final on = _focus.hasFocus;
    final still = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onTap: _focus.requestFocus,
      child: AnimatedContainer(
        duration: still ? Duration.zero : Motion.press,
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        decoration: BoxDecoration(
          color: c.sunk,
          borderRadius: BorderRadius.circular(Dt.rMd),
          border: Border.all(
            color: widget.wrong
                ? c.red.solid
                : on
                ? c.accent
                : c.control,
          ),
          boxShadow: on ? [BoxShadow(color: c.focus, spreadRadius: 2)] : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: TrText(widget.label, style: theme.textTheme.bodySmall),
            ),
            const SizedBox(height: Dt.s2),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: '${tr(widget.label)}, ${widget.money.label}',
                    child: TextField(
                      key: ValueKey('converter-${widget.name}'),
                      controller: widget.controller,
                      focusNode: _focus,
                      // Large text on a phone: smaller, so an amount fits.
                      style: Dt.tab(
                        MediaQuery.textScalerOf(context).scale(14) > 20
                            ? theme.textTheme.titleMedium!
                            : theme.textTheme.headlineSmall!,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                        LengthLimitingTextInputFormatter(16),
                      ],
                      decoration: const InputDecoration(
                        filled: false,
                        isCollapsed: true,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: '0.00',
                      ),
                      onChanged: (_) => widget.onChanged(),
                    ),
                  ),
                ),
                const SizedBox(width: Dt.s12),
                AppSelect<Money>(
                  key: ValueKey('converter-${widget.name}-money'),
                  bare: true,
                  value: widget.money,
                  style: theme.textTheme.titleSmall,
                  items: [
                    for (final m in Money.values)
                      DropdownMenuItem(value: m, child: _choice(m, long: true)),
                  ],
                  selectedItemBuilder: (_) => [
                    for (final m in Money.values) _choice(m, long: false),
                  ],
                  onChanged: (m) {
                    if (m != null) widget.onMoney(m);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The lowest, the highest and the usual rate of the graph.
class _Figures extends StatelessWidget {
  const _Figures(this.points, {required this.unit});

  final List<RatePoint> points;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var low = points.first, high = points.first, sum = 0.0;
    for (final p in points) {
      if (p.rate < low.rate) low = p;
      if (p.rate > high.rate) high = p;
      sum += p.rate;
    }
    final day = DateFormat(
      points.last.day.difference(points.first.day).inDays > 366
          ? 'MMM yyyy'
          : 'd MMM',
    );
    Widget cell(String label, double rate, String? when) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrText(label, style: theme.textTheme.bodySmall),
          const SizedBox(height: Dt.s2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$unit ${rateText(rate)}',
              style: Dt.tab(theme.textTheme.titleSmall!),
            ),
          ),
          if (when != null) Text(when, style: theme.textTheme.bodySmall),
        ],
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        cell('Lowest', low.rate, day.format(low.day)),
        const SizedBox(width: Dt.s12),
        cell('Highest', high.rate, day.format(high.day)),
        const SizedBox(width: Dt.s12),
        cell('Average', sum / points.length, null),
      ],
    );
  }
}

/// The amount in one currency, and how that rate moved in a month.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.money,
    required this.from,
    required this.amount,
    required this.rates,
    required this.since,
    required this.chosen,
    required this.onTap,
  });

  final Money money;
  final Money from;
  final String amount;
  final RateHistory rates;
  final DateTime since;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final (one, other) = sayable(rates, from, money);
    final points = rates.points(one, other, since: since);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Dt.rMd),
      side: BorderSide(color: chosen ? c.accent : c.border),
    );
    return Semantics(
      button: true,
      selected: chosen,
      child: Material(
        color: chosen ? c.fill : c.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Dt.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    MoneyFlag(money),
                    const SizedBox(width: Dt.s8),
                    Expanded(
                      child: Text(
                        money.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Dt.s8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    '${money.short} $amount',
                    style: Dt.tab(theme.textTheme.titleLarge!),
                  ),
                ),
                const SizedBox(height: Dt.s2),
                Text(
                  '1 ${one.short} = ${rateText(rates.rate(one, other))} '
                  '${other.short}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Dt.tab(theme.textTheme.bodySmall!),
                ),
                const SizedBox(height: Dt.s12),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: RateSpark(
                          points,
                          color: Dt.money(theme.brightness),
                        ),
                      ),
                    ),
                    const SizedBox(width: Dt.s12),
                    RateChangeTag(rateChange(points), small: true),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
