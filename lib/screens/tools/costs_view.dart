import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/client_files.dart';
import '../../services/converter/converter_files.dart' show saveConverted;
import '../../services/converter/converter_jobs.dart' show ConvertedFile;
import '../../services/converter/converter_problem.dart';
import '../../services/cost_sheets.dart';
import '../../services/exchange_rates.dart';
import '../../widgets/amount_field.dart';
import '../../widgets/app_select.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import 'cost_slip.dart';
import 'cost_windows.dart';
import 'tools_view.dart';
import '../../state/cost_work.dart';

/// What would be kept with [w] now, besides its lines.
CostExtra _extraOf(CostWork w) =>
    CostExtra(rate: w.rate, years: w.years, bankToo: w.bankToo, typed: w.typed);

/// Changed since it was opened or saved. (What a saved one had of its own,
/// its rate say, isn't a change.)
bool costsChanged(CostWork w) {
  final CostWork(:sheet, :from) = w;
  final now = _extraOf(w);
  return !listEquals(sheet.lines, from.lines) ||
      sheet.client != from.client ||
      sheet.money != from.money ||
      sheet.name != from.name ||
      sheet.place != from.place ||
      now.rate != from.extra.rate ||
      !mapEquals(now.typed, from.extra.typed) ||
      // (Looking at another length of a new or an office course isn't
      // work to lose; on a client's own it is.)
      (from.id != null && !from.office && now != from.extra);
}

/// Opens [sheet] with everything that was kept with it.
void openCosts(CostWorkNotifier work, CostSheet sheet) {
  work.open(sheet);
  _putBack(work, sheet.extra);
}

/// Tools › Costs, to choose a course for [client]. What's being worked out
/// there for someone else isn't lost without asking.
Future<void> workOutCostsFor(
  BuildContext context,
  WidgetRef ref,
  String client,
) async {
  final work = ref.read(costWorkProvider.notifier);
  final w = ref.read(costWorkProvider);
  if (w != null && costsChanged(w)) {
    final who = w.sheet.client.isEmpty ? w.sheet.name : w.sheet.client;
    final sure = await askToDelete(
      context,
      title: 'Leave the other costs without saving?',
      what: who.isEmpty
          ? 'Costs you’re working out in Tools go.'
          : 'What you changed for “$who” in Tools goes.',
      action: 'Leave',
      actionKey: const ValueKey('cost-leave-sure'),
    );
    if (!sure || !context.mounted) return;
  }
  work.close();
  ref.read(costClientProvider.notifier).ask(client);
  Navigator.of(context).popUntil((r) => r.isFirst);
  openTool(ref, ToolsView.costs);
}

void _putBack(CostWorkNotifier work, CostExtra extra) {
  work
    ..rate(extra.rate)
    ..years(extra.years)
    ..bankToo(extra.bankToo);
  for (final e in extra.typed.entries) {
    work.bank(e.key, e.value);
  }
}

/// Tools › Costs: what a course costs a client. A course is chosen, its
/// costs are put on, taken off or changed, and the client gets a clean copy.
class CostsView extends ConsumerWidget {
  const CostsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(costWorkProvider.select((w) => w != null));
    return FadeThroughSwitcher(
      child: open
          ? const _Working(key: ValueKey('cost-working'))
          : const _Courses(key: ValueKey('cost-courses')),
    );
  }
}

/// [children] down a page, no wider than the app's pages are.
class _Page extends StatelessWidget {
  const _Page({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final pad = clarityHPad(context);
    // (All of it built: the client's copy is drawn from what's here.)
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(pad, Dt.s4, pad, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- Courses ---

class _Courses extends ConsumerStatefulWidget {
  const _Courses({super.key});

  @override
  ConsumerState<_Courses> createState() => _CoursesState();
}

class _CoursesState extends ConsumerState<_Courses> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _new() => _open(const CostSheet());

  /// Opens [s], for the client it was asked for (when it isn't one's own).
  void _open(CostSheet s) {
    final work = ref.read(costWorkProvider.notifier);
    final client = ref.read(costClientProvider);
    openCosts(work, s);
    if (client.isNotEmpty && s.client.isEmpty) work.client(client);
    ref.read(costClientProvider.notifier).done();
  }

  Future<void> _delete(CostSheet s) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sure = await askToDelete(
      context,
      title: 'Delete “${s.client.isEmpty ? s.name : s.client}”?',
      what: s.office
          ? 'Nobody in the office can use it any more. This can’t be undone.'
          : 'This can’t be undone.',
      action: 'Delete',
      actionKey: const ValueKey('cost-delete-sure'),
    );
    if (!sure || !mounted) return;
    try {
      await ref.read(costSheetsProvider.notifier).delete(s.id!);
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(describeCostError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final read = ref.watch(costSheetsProvider);
    final all = read.value;
    final forClient = ref.watch(costClientProvider);
    final pad = clarityHPad(context);
    final found = all?.find(_query.text) ?? const <CostSheet>[];
    final mine = [
      for (final s in found)
        if (!s.office) s,
    ];
    final courses = [
      for (final s in found)
        if (s.office) s,
    ];
    final field = TextField(
      key: const ValueKey('cost-search'),
      controller: _query,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        prefixIcon: Icon(AppIcons.search, size: context.sizes.icon),
        hintText: tr('Find a course, a college or a client'),
        suffixIcon: _query.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: Icon(AppIcons.close, size: context.sizes.icon),
                onPressed: () => setState(_query.clear),
              ),
      ),
    );
    final buttons = [
      if (all?.mayShare ?? false)
        AppButton(
          'Office figures',
          key: const ValueKey('cost-figures-open'),
          icon: AppIcons.settings,
          onPressed: () => showCostFigures(context),
        ),
      AppButton(
        'Start empty',
        key: const ValueKey('cost-new'),
        kind: ButtonKind.main,
        icon: AppIcons.add,
        onPressed: _new,
      ),
    ];
    final c = context.clarity;
    final top = LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 640
          ? Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: field,
                    ),
                  ),
                ),
                for (final b in buttons) ...[const SizedBox(width: Dt.s8), b],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                field,
                const SizedBox(height: Dt.s8),
                Wrap(spacing: Dt.s8, runSpacing: Dt.s8, children: buttons),
              ],
            ),
    );
    final instead = all == null
        ? read.hasError
              ? LoadFailed(
                  describeCostError(read.error!),
                  centered: true,
                  onRetry: () async {
                    ref.invalidate(costSheetsProvider);
                    try {
                      await ref.read(costSheetsProvider.future);
                    } catch (_) {}
                  },
                )
              : const AppLoading()
        : found.isNotEmpty
        ? null
        : EmptyMessage(
            icon: Icons.calculate_outlined,
            title: all.all.isEmpty ? 'No courses yet' : 'Nothing found',
            text: all.all.isEmpty
                ? 'Start empty, add the costs, and save them as a course to '
                      'use again.'
                : 'Try fewer letters, or start empty.',
          );
    return LayoutBuilder(
      builder: (context, box) {
        final spare = (box.maxWidth - Dt.contentMaxWidth) / 2;
        final side = EdgeInsets.symmetric(
          horizontal: spare > pad ? spare : pad,
        );
        return CustomScrollView(
          key: const ValueKey('cost-list'),
          slivers: [
            SliverPadding(
              padding: side.copyWith(top: Dt.s4),
              sliver: SliverToBoxAdapter(child: top),
            ),
            if (forClient.isNotEmpty)
              SliverPadding(
                padding: side.copyWith(top: Dt.s16),
                sliver: SliverToBoxAdapter(
                  child: AppNote(
                    key: const ValueKey('cost-for-client'),
                    title: '${tr('Costs for')} $forClient',
                    text: 'Choose their course, or start empty.',
                    action: AppButton(
                      'Not for them',
                      key: const ValueKey('cost-for-nobody'),
                      kind: ButtonKind.quiet,
                      onPressed: ref.read(costClientProvider.notifier).done,
                    ),
                  ),
                ),
              ),
            if (instead != null)
              SliverPadding(
                padding: side.copyWith(top: Dt.s32),
                sliver: SliverToBoxAdapter(child: instead),
              ),
            for (final (name, own) in [
              ('Your saved costs', mine),
              ('Courses', courses),
            ])
              if (own.isNotEmpty) ...[
                SliverPadding(
                  padding: side.copyWith(top: Dt.s24, bottom: Dt.s8),
                  sliver: SliverToBoxAdapter(
                    child: GroupHeading(name, count: own.length),
                  ),
                ),
                // One card, of which only the rows in sight are built.
                SliverPadding(
                  padding: side,
                  sliver: DecoratedSliver(
                    decoration: BoxDecoration(
                      color: c.surface,
                      border: Border.all(color: c.border),
                      borderRadius: BorderRadius.circular(Dt.rMd),
                      boxShadow: c.shadowCard,
                    ),
                    sliver: SliverList.separated(
                      itemCount: own.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        thickness: 1,
                        color: c.borderSubtle,
                        indent: 1,
                        endIndent: 1,
                      ),
                      itemBuilder: (_, i) {
                        final s = own[i];
                        return ClipRRect(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(i == 0 ? Dt.rMd : 0),
                            bottom: Radius.circular(
                              i == own.length - 1 ? Dt.rMd : 0,
                            ),
                          ),
                          child: _CourseRow(
                            s,
                            key: ValueKey('cost-sheet-${s.id}'),
                            rate: s.extra.rate ?? all!.figures.rates[s.money],
                            onOpen: () => _open(s),
                            onDelete: s.mayEdit ? () => _delete(s) : null,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
          ],
        );
      },
    );
  }
}

/// A course in the list.
class _CourseRow extends StatelessWidget {
  const _CourseRow(
    this.sheet, {
    super.key,
    required this.rate,
    required this.onOpen,
    this.onDelete,
  });

  final CostSheet sheet;

  /// The office's; null: the day's is used, so there's no total to show yet.
  final double? rate;
  final VoidCallback onOpen;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = sheet;
    final known =
        rate != null || s.lines.every((l) => !l.on || l.money == Money.kes);
    return Material(
      type: MaterialType.transparency,
      child: AppListRow(
        title: s.client.isEmpty ? s.name : s.client,
        second: [
          if (s.client.isNotEmpty) s.name,
          if (s.place.isNotEmpty) s.place,
        ].join(' · '),
        onTap: onOpen,
        trailing: [
          if (known)
            Text(
              'KSh ${amountText(s.total(rate ?? 0).toDouble())}',
              style: Dt.tab(theme.textTheme.bodyMedium!),
            ),
        ],
        actions: [
          if (onDelete case final delete?)
            AppIconButton(
              AppIcons.delete,
              key: ValueKey('cost-delete-${s.id}'),
              name: 'Delete',
              small: true,
              onPressed: delete,
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------- Working ---

class _Working extends ConsumerStatefulWidget {
  const _Working({super.key});

  @override
  ConsumerState<_Working> createState() => _WorkingState();
}

class _WorkingState extends ConsumerState<_Working> {
  final _slip = GlobalKey();
  late final _client = TextEditingController(
    text: ref.read(costWorkProvider)?.sheet.client,
  );
  bool _busy = false;

  @override
  void dispose() {
    _client.dispose();
    super.dispose();
  }

  CostWorkNotifier get _work => ref.read(costWorkProvider.notifier);

  void _say(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _back(CostWork w) async {
    if (costsChanged(w)) {
      final sure = await askToDelete(
        context,
        title: 'Leave without saving?',
        what: 'What you changed here goes.',
        action: 'Leave',
        actionKey: const ValueKey('cost-leave-sure'),
      );
      if (!sure || !mounted) return;
    }
    _work.close();
  }

  Future<void> _add(Money money) async {
    final line = await showCostLine(context, money: money);
    if (line != null) _work.add(line);
  }

  void _again(CostWork w) {
    _work.again();
    _putBack(_work, w.from.extra);
  }

  Future<void> _save(CostWork w, bool mayShare) async {
    final kept = await showCostSave(
      context,
      w.sheet.withExtra(_extraOf(w)),
      mayShare: mayShare,
    );
    if (kept == null || !mounted) return;
    _work.saved(kept);
    _client.text = kept.client;
    _say(kept.office ? 'Saved the course' : 'Saved in your costs');
  }

  /// Does [what] with the client's copy as a picture.
  Future<void> _out(
    CostWork w,
    double rate,
    Future<void> Function(Uint8List png, String name) what,
  ) async {
    if (_busy) return;
    if (rate <= 0) return _say('Write the exchange rate first.');
    if (!w.sheet.lines.any((l) => l.on)) return _say('Add a cost first.');
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      // (With what was typed last on it.)
      await WidgetsBinding.instance.endOfFrame;
      await what(await slipPicture(_slip), slipName(w.sheet));
    } on ConverterProblem catch (e) {
      if (mounted) _say(e.message);
    } catch (_) {
      if (mounted) _say('That didn’t work. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pdf(Uint8List png, String name) async {
    final pdf = await slipPdf(png, title: name);
    if (await saveConverted(ConvertedFile('$name.pdf', pdf)) != null &&
        mounted) {
      _say('Saved $name.pdf.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = ref.watch(costWorkProvider);
    if (w == null) return const SizedBox.shrink();
    final kept = ref.watch(costSheetsProvider).value;
    final figures = kept?.figures ?? const CostFigures();
    final live = ref.watch(ratesProvider(RateReach.year)).rates;
    final money = w.sheet.money;
    final today = live?.rate(money, Money.kes);
    // The office's rate; else the day's, to the cent as it's shown.
    final usual =
        figures.rates[money] ??
        (today == null ? 0.0 : (today * 100).roundToDouble() / 100);
    final rate = w.rate ?? usual;
    final bank = w.bank(figures, rate);
    final mayShare = kept?.mayShare ?? false;
    final slip = _copyPanel(context, w, rate, bank);
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(980);
        final costs = _costs(context, w, rate, today, figures);
        final needs = _bank(context, w, rate, bank);
        return _Page(
          children: [
            // (Large text on a phone: Save goes under it.)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              children: [
                AppButton(
                  'All courses',
                  key: const ValueKey('cost-back'),
                  kind: ButtonKind.quiet,
                  icon: AppIcons.back,
                  onPressed: () => _back(w),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (costsChanged(w) && w.from.lines.isNotEmpty) ...[
                      AppIconButton(
                        AppIcons.undo,
                        key: const ValueKey('cost-again'),
                        name: 'Back to how it was',
                        onPressed: () => _again(w),
                      ),
                      const SizedBox(width: Dt.s8),
                    ],
                    AppButton(
                      'Save',
                      key: const ValueKey('cost-keep'),
                      onPressed: () => _save(w, mayShare),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Dt.s12),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        costs,
                        const SizedBox(height: Dt.gap),
                        needs,
                      ],
                    ),
                  ),
                  const SizedBox(width: Dt.gap),
                  SizedBox(width: CostSlip.width + 42, child: slip),
                ],
              )
            else ...[
              costs,
              const SizedBox(height: Dt.gap),
              needs,
              const SizedBox(height: Dt.gap),
              slip,
            ],
          ],
        );
      },
    );
  }

  // ---- The costs -------------------------------------------------------------

  Widget _costs(
    BuildContext context,
    CostWork w,
    double rate,
    double? today,
    CostFigures figures,
  ) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final money = w.sheet.money;
    final total = w.sheet.total(rate);
    final lines = [for (final (i, l) in w.sheet.lines.indexed) (w.ids[i], l)];
    final office = figures.rates.containsKey(money);
    return AppPanel(
      key: const ValueKey('cost-panel'),
      title: w.sheet.name.isEmpty ? 'New costs' : w.sheet.name,
      subtitle: w.sheet.place.isEmpty ? null : w.sheet.place,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Dt.s16,
              runSpacing: Dt.s12,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                SizedBox(
                  width: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3)
                      .scale(240),
                  child: AppTextField(
                    'Client',
                    key: const ValueKey('cost-client'),
                    controller: _client,
                    optional: true,
                    example: 'Their name, on their copy',
                    onChanged: (t) =>
                        _work.client(t.trim().characters.take(120).toString()),
                  ),
                ),
                if (w.from.id == null)
                  SizedBox(
                    width: 180,
                    child: AppField(
                      'Paid in',
                      child: AppSelect<Money>(
                        key: const ValueKey('cost-money'),
                        isExpanded: true,
                        value: money,
                        onChanged: (m) => _work.money(m ?? money),
                        items: [
                          for (final m in Money.values)
                            if (m != Money.kes)
                              DropdownMenuItem(value: m, child: Text(m.label)),
                        ],
                      ),
                    ),
                  ),
                SizedBox(
                  width: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3)
                      .scale(240),
                  child: AppField(
                    'Shillings to 1 ${money.short}',
                    hint: [
                      if (w.rate != null)
                        tr('For this client')
                      else if (office)
                        tr('The office’s rate')
                      else if (today != null)
                        tr('Today’s rate'),
                      if (today != null && (w.rate != null || office))
                        '${tr('today')} ${amountText((today * 100).roundToDouble() / 100)}',
                    ].join(', '),
                    child: AmountField(
                      key: const ValueKey('cost-rate'),
                      name: 'Shillings to 1 ${money.short}',
                      value: rate,
                      onChanged: (n) => _work.rate(n == 0 ? null : n),
                    ),
                  ),
                ),
              ],
            ),
            for (final g in CostGroup.values)
              if ([
                    for (final x in lines)
                      if (x.$2.group == g) x,
                  ]
                  case final own when own.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(top: Dt.s20, bottom: Dt.s4),
                  child: Row(
                    children: [
                      Expanded(
                        child: TrText(
                          g.label,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      Text(
                        amountText(
                          own
                              .where((x) => x.$2.on)
                              .fold(0, (n, x) => n + x.$2.shillings(rate))
                              .toDouble(),
                        ),
                        style: Dt.tab(theme.textTheme.bodySmall!)
                            .copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                for (final (id, l) in own)
                  _LineRow(
                    key: ValueKey('cost-line-$id'),
                    id: id,
                    line: l,
                    rate: rate,
                    money: money,
                  ),
              ],
            const SizedBox(height: Dt.s12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                'Add a cost',
                key: const ValueKey('cost-add'),
                kind: ButtonKind.quiet,
                icon: AppIcons.add,
                onPressed: () => _add(money),
              ),
            ),
            const SizedBox(height: Dt.s12),
            // (No rate, and a cost in the course's currency counts as none.)
            if (rate <= 0 &&
                w.sheet.lines.any((l) => l.on && l.money != Money.kes)) ...[
              AppNote(
                key: const ValueKey('cost-no-rate'),
                title: 'Write the exchange rate',
                text:
                    'The total leaves out the costs in ${money.short} until '
                    'there’s a rate.',
                tone: Tone.amber,
              ),
              const SizedBox(height: Dt.s12),
            ],
            Container(
              padding: const EdgeInsets.all(Dt.s16),
              decoration: BoxDecoration(
                color: c.fill,
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Dt.s12,
                runSpacing: Dt.s4,
                children: [
                  TrText('Total', style: theme.textTheme.titleMedium),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      AnimatedValueText(
                        'KSh ${amountText(total.toDouble())}',
                        key: const ValueKey('cost-total'),
                        style: Dt.tab(theme.textTheme.headlineSmall!),
                      ),
                      if (rate > 0)
                        Text(
                          'about ${money.short} '
                          '${amountText((total / rate).roundToDouble())}',
                          style: Dt.tab(theme.textTheme.bodySmall!)
                              .copyWith(color: c.textMuted),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- What the bank needs ---------------------------------------------------

  Widget _bank(BuildContext context, CostWork w, double rate, BankNeeds bank) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final short = w.sheet.money.short;
    Widget row(String label, String id, double value) => Padding(
      padding: const EdgeInsets.only(top: Dt.s8),
      child: Row(
        children: [
          Expanded(child: TrText(label)),
          const SizedBox(width: Dt.s12),
          AmountField(
            key: ValueKey('bank-$id'),
            name: label,
            before: short,
            value: value,
            onChanged: (n) => _work.bank(id, n),
          ),
        ],
      ),
    );
    return AppPanel(
      title: 'Money to show in the bank',
      subtitle: 'For the visa: worked out from the tuition of one semester',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row('Living costs, one year', 'living', bank.living),
            row('Return travel', 'travel', bank.travel),
            row('Health cover, one year', 'cover', bank.cover),
            Padding(
              padding: const EdgeInsets.only(top: Dt.s8),
              child: Row(
                children: [
                  const Expanded(child: TrText('Length of the course')),
                  const SizedBox(width: Dt.s12),
                  SizedBox(
                    width: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.5)
                        .scale(148),
                    child: AppSelect<double>(
                      key: const ValueKey('bank-years'),
                      isExpanded: true,
                      value: bank.years,
                      onChanged: (y) => _work.years(y ?? bank.years),
                      items: [
                        for (var y = .5; y <= 6; y += .5)
                          DropdownMenuItem(
                            value: y,
                            child: Text(
                              y == 1 ? '1 year' : '${amountText(y)} years',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            row('Tuition, first year', 'tuition', bank.tuition),
            row('Tuition paid already', 'paid', bank.paid),
            const SizedBox(height: Dt.s12),
            Divider(height: 1, color: c.borderSubtle),
            const SizedBox(height: Dt.s12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Dt.s12,
              runSpacing: Dt.s4,
              children: [
                TrText('Needed in the bank', style: theme.textTheme.titleSmall),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    AnimatedValueText(
                      'KSh ${amountText((bank.total * rate).roundToDouble())}',
                      key: const ValueKey('bank-total'),
                      style: Dt.tab(theme.textTheme.titleMedium!),
                    ),
                    Text(
                      '$short ${amountText(bank.total)}',
                      style: Dt.tab(theme.textTheme.bodySmall!)
                          .copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Dt.s8),
            TickLine(
              'Show this on the client’s copy',
              key: const ValueKey('bank-too'),
              on: w.bankToo,
              onChanged: _work.bankToo,
            ),
          ],
        ),
      ),
    );
  }

  // ---- The client's copy -----------------------------------------------------

  Widget _copyPanel(
    BuildContext context,
    CostWork w,
    double rate,
    BankNeeds bank,
  ) {
    final c = context.clarity;
    return AppPanel(
      title: 'The client’s copy',
      subtitle: 'Only the costs that are ticked',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              children: [
                AppButton(
                  'Send on WhatsApp',
                  key: const ValueKey('cost-send'),
                  kind: ButtonKind.main,
                  icon: Icons.chat_outlined,
                  working: _busy,
                  onPressed: () => _out(
                    w,
                    rate,
                    (png, name) =>
                        sendToClient(context, '$name.png', png, picture: true),
                  ),
                ),
                if (clientFiles.copies)
                  AppButton(
                    'Copy picture',
                    key: const ValueKey('cost-copy'),
                    icon: Icons.copy_outlined,
                    onPressed: () => _out(w, rate, (png, _) async {
                      final done = await clientFiles.copyPicture(png);
                      if (mounted) {
                        _say(
                          done
                              ? 'Copied. Paste it with Ctrl+V.'
                              : 'It couldn’t be copied. Save it as a PDF.',
                        );
                      }
                    }),
                  ),
                AppButton(
                  'Save PDF',
                  key: const ValueKey('cost-pdf'),
                  icon: AppIcons.download,
                  onPressed: () => _out(w, rate, _pdf),
                ),
              ],
            ),
            const SizedBox(height: Dt.s16),
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    boxShadow: c.shadowFloat,
                  ),
                  child: RepaintBoundary(
                    key: _slip,
                    child: CostSlip(
                      key: const ValueKey('cost-slip'),
                      sheet: w.sheet,
                      rate: rate,
                      day: DateTime.now(),
                      bank: w.bankToo ? bank : null,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One cost: whether it counts, what it is, and how much, to change there.
class _LineRow extends ConsumerWidget {
  const _LineRow({
    super.key,
    required this.id,
    required this.line,
    required this.rate,
    required this.money,
  });

  final int id;
  final CostLine line;
  final double rate;
  final Money money;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final work = ref.read(costWorkProvider.notifier);
    final l = line;
    void toggle() => work.line(id, l.copyWith(on: !l.on));
    // A phone, and large text: the amount goes under its name.
    final narrow =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(560);
    final foreign = l.money != Money.kes && rate > 0;
    final amount = AmountField(
      key: ValueKey('cost-amount-$id'),
      name: l.name,
      before: l.money.short,
      value: l.amount,
      enabled: l.on,
      onChanged: (n) => work.line(id, l.copyWith(amount: n)),
    );
    final about = [
      if (l.to.isNotEmpty) l.to,
      if (foreign) 'KSh ${amountText(l.shillings(rate).toDouble())}',
    ].join(' · ');
    final words = AnimatedDefaultTextStyle(
      duration: Motion.of(context, Motion.fast),
      style: theme.textTheme.bodyMedium!.copyWith(
        color: l.on ? c.text : c.textMuted,
        decoration: l.on ? TextDecoration.none : TextDecoration.lineThrough,
        decorationColor: c.textMuted,
      ),
      child: Text(l.name),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Dt.s4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MergeSemantics(
                  child: Semantics(
                    checked: l.on,
                    child: InkWell(
                      key: ValueKey('cost-on-$id'),
                      borderRadius: BorderRadius.circular(context.sizes.radius),
                      onTap: toggle,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Dt.s6),
                        child: Row(
                          children: [
                            TickMark(on: l.on),
                            const SizedBox(width: Dt.s12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  words,
                                  if (about.isNotEmpty)
                                    Text(
                                      about,
                                      style: Dt.tab(theme.textTheme.bodySmall!)
                                          .copyWith(color: c.textMuted),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (narrow)
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: context.sizes.tick + Dt.s12,
                      bottom: Dt.s6,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: amount,
                    ),
                  ),
              ],
            ),
          ),
          if (!narrow) ...[const SizedBox(width: Dt.s12), amount],
          PhoneMoreMenu(
            key: ValueKey('cost-more-$id'),
            items: [
              (
                key: const ValueKey('cost-line-change'),
                icon: AppIcons.change,
                label: 'Change',
                onTap: () async {
                  final now = await showCostLine(
                    context,
                    now: l,
                    money: l.money == Money.kes ? money : l.money,
                  );
                  if (now != null) work.line(id, now);
                },
              ),
              (
                key: const ValueKey('cost-line-remove'),
                icon: AppIcons.delete,
                label: 'Remove',
                onTap: () => work.remove(id),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
