import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../widgets/app_dialog.dart';
import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/app_select.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../daily_reports/report_style.dart';
import '../daily_reports/task_countries.dart';
import '../daily_reports/task_detail.dart' show showReportDetails;
import '../daily_reports/visa_assign.dart' show visaCountryName;
import 'visa_board_data.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';

/// Opens the visa board: every open visa task the person may see, with
/// how far each checklist has got.
Future<void> showVisaBoard(BuildContext context, {required ReportsMeta meta}) =>
    showAppDialog<void>(
      context: context,
      page: true,
      builder: (_) => VisaBoard(meta: meta),
    );

/// The Team header's way in.
class VisaBoardButton extends StatelessWidget {
  const VisaBoardButton({super.key, required this.meta});

  final ReportsMeta meta;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('visa-board-open'),
    tooltip: 'Visa checklists',
    onPressed: () => showVisaBoard(context, meta: meta),
    icon: const Icon(Icons.badge_outlined, size: 20),
  );
}

/// Every open visa task: client, country and visa type, who it's with,
/// steps ticked of all (and which are still to do), the last Drive check
/// and the due day. Tap one to open the task.
class VisaBoard extends ConsumerStatefulWidget {
  const VisaBoard({super.key, required this.meta});

  final ReportsMeta meta;

  @override
  ConsumerState<VisaBoard> createState() => _VisaBoardState();
}

class _VisaBoardState extends ConsumerState<VisaBoard> {
  final _search = TextEditingController();
  var _view = const VisaBoardView();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(VisaBoardItem item) async {
    await showReportDetails(context, meta: widget.meta, report: item.task);
    // A change is picked up through reportsChangedProvider; a task that
    // was only looked at needs nothing.
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final size = MediaQuery.sizeOf(context);
    final page = !AppLayout.sidebar(context);
    final async = ref.watch(visaBoardProvider);
    final all = async.value ?? const <VisaBoardItem>[];
    final shown = arrangeVisaBoard(all, _view);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(page ? 16 : 24, page ? 4 : 20, 12, 0),
      child: _Header(
        // The totals of what the filters show.
        items: shown,
        capped: all.length >= visaBoardLimit,
        loading: async.isLoading,
        page: page,
        onRefresh: () => ref.invalidate(visaBoardProvider),
      ),
    );
    final filters = Padding(
      padding: EdgeInsets.fromLTRB(page ? 16 : 24, 14, page ? 16 : 24, 12),
      child: _Filters(
        items: all,
        view: _view,
        search: _search,
        onChanged: (v) => setState(() => _view = v),
      ),
    );
    final divider = Divider(height: 1, color: c.border);
    // Phones: the header and filters scroll away with the list, so the
    // tasks get the screen. Wider: they stay put above it.
    final leading = page ? [header, filters, divider] : const <Widget>[];

    final Widget? state = async.when(
      skipLoadingOnReload: true,
      loading: () => const Padding(
        key: ValueKey('visa-board-loading'),
        padding: EdgeInsets.all(48),
        child: AppLoading(),
      ),
      error: (e, _) => EmptyState(
        key: const ValueKey('visa-board-error'),
        icon: Icons.cloud_off_outlined,
        title: 'Couldn’t load the visa tasks',
        message: 'Check the connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(visaBoardProvider),
      ),
      data: (_) => all.isEmpty
          ? const PanelEmpty(
              key: ValueKey('visa-board-empty'),
              icon: Icons.badge_outlined,
              title: 'No open visa tasks',
              message:
                  'Visa tasks given out from Assign a task › Visa show here '
                  'until they’re done.',
            )
          : shown.isEmpty
          ? PanelEmpty(
              key: const ValueKey('visa-board-none-match'),
              icon: Icons.filter_alt_off_outlined,
              title: 'Nothing matches',
              actions: [
                (
                  'Show all',
                  () => setState(() {
                    _search.clear();
                    _view = VisaBoardView(sort: _view.sort);
                  }),
                ),
              ],
            )
          : null,
    );
    final body = _List(
      leading: leading,
      state: state,
      items: shown,
      today: widget.meta.today,
      onOpen: _open,
    );
    if (page) {
      return ReportTheme(
        child: PhonePageFrame(
          key: const ValueKey('visa-board'),
          title: const TrText('Visa checklists'),
          padding: EdgeInsets.zero,
          fill: true,
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(visaBoardProvider.future),
            child: body,
          ),
        ),
      );
    }
    return ReportTheme(
      child: Dialog(
        key: const ValueKey('visa-board'),
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: math.min(1120, size.width - 48),
          height: size.height * .9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              filters,
              divider,
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.items,
    required this.capped,
    required this.loading,
    required this.page,
    required this.onRefresh,
  });

  final List<VisaBoardItem> items;

  /// As many came back as the board can show: there may be more.
  final bool capped;
  final bool loading;
  final bool page;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = visaBoardTotals(items);
    final pct = t.total == 0 ? 0 : (t.ticked * 100 / t.total).round();
    final stats = [
      ('Open', '${t.tasks}', null, const ValueKey('visa-stat-open')),
      (
        'Steps done',
        '$pct%',
        '${t.ticked} of ${t.total}',
        const ValueKey('visa-stat-docs'),
      ),
      (
        'All done',
        '${t.ready}',
        'every step ticked',
        const ValueKey('visa-stat-ready'),
      ),
      (
        'Folder problems',
        '${t.problems}',
        t.problems == 0 ? 'none' : 'can’t be checked',
        const ValueKey('visa-stat-problems'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // A phone page says it in its bar.
                  if (!page) ...[
                    TrText(
                      'Visa checklists',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    capped
                        ? 'Showing the first ${NumberFormat.decimalPattern().format(visaBoardLimit)} '
                              'open visa tasks you can see.'
                        : 'Every open visa task you can see, and the steps '
                              'still to do.',
                    key: const ValueKey('visa-board-subtitle'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            // Phones pull down.
            if (!page)
              IconButton(
                key: const ValueKey('visa-board-refresh'),
                tooltip: 'Refresh',
                onPressed: loading ? null : onRefresh,
                icon: loading
                    ? const LogoLoading()
                    : const Icon(Icons.refresh, size: 20),
              ),
            if (!page)
              IconButton(
                key: const ValueKey('visa-board-close'),
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
              ),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, box) {
            final two =
                box.maxWidth < MediaQuery.textScalerOf(context).scale(700);
            Widget tile((String, String, String?, Key) s) => Container(
              key: s.$4,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        s.$2,
                        style: Dt.tab(theme.textTheme.titleMedium!).copyWith(
                          fontWeight: FontWeight.w600,
                          color:
                              s.$4 == const ValueKey('visa-stat-problems') &&
                                  s.$2 != '0'
                              ? c.negativeFg
                              : null,
                        ),
                      ),
                      if (s.$3 case final sub?) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            );
            if (two) {
              return Column(
                children: [
                  for (var r = 0; r < 2; r++) ...[
                    if (r > 0) const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: tile(stats[r * 2])),
                        const SizedBox(width: 8),
                        Expanded(child: tile(stats[r * 2 + 1])),
                      ],
                    ),
                  ],
                ],
              );
            }
            return Row(
              children: [
                for (final (i, s) in stats.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: tile(s)),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.items,
    required this.view,
    required this.search,
    required this.onChanged,
  });

  final List<VisaBoardItem> items;
  final VisaBoardView view;
  final TextEditingController search;
  final ValueChanged<VisaBoardView> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final countries = [
      for (final id in taskCountryIds)
        if (items.any((i) => i.country == id)) id,
    ];
    final people = <int, String>{
      for (final i in items) ?i.task.userId: i.task.userName,
    };
    final byName = people.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final problems = items.any((i) => i.checkError != null);

    Widget select<T>(
      Key key,
      T value,
      List<(T, String)> options, {
      required ValueChanged<T> onPick,
    }) => AppSelect<T>(
      key: key,
      value: value,
      isExpanded: true,
      isDense: true,
      decoration: const InputDecoration(isDense: true),
      items: [
        for (final (v, label) in options)
          DropdownMenuItem<T>(
            value: v,
            child: Text(label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) => onPick(v as T),
    );

    final field = TextField(
      key: const ValueKey('visa-board-search'),
      controller: search,
      onChanged: (q) => onChanged(view.copyWith(query: q)),
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 18),
        // As tall as the menus beside it.
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        hintText: 'Client, document, person…',
        suffixIconConstraints: const BoxConstraints(minWidth: 40),
        suffixIcon: search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 16),
                onPressed: () {
                  search.clear();
                  onChanged(view.copyWith(query: ''));
                },
              ),
      ),
    );
    final country = select<String?>(
      const ValueKey('visa-board-country'),
      countries.contains(view.country) ? view.country : null,
      [
        (null, 'All countries'),
        for (final id in countries) (id, visaCountryName(id)),
      ],
      onPick: (v) => onChanged(view.copyWith(country: v)),
    );
    final person = select<int?>(
      const ValueKey('visa-board-person'),
      people.containsKey(view.assignee) ? view.assignee : null,
      [(null, 'Everyone'), for (final e in byName) (e.key, e.value)],
      onPick: (v) => onChanged(view.copyWith(assignee: v)),
    );
    final sort = select<VisaSort>(
      const ValueKey('visa-board-sort'),
      view.sort,
      [for (final s in VisaSort.values) (s, s.label)],
      onPick: (v) => onChanged(view.copyWith(sort: v)),
    );
    final chip = problems || view.problemsOnly
        ? FilterChip(
            key: const ValueKey('visa-board-problems'),
            label: const Text('Folder problems'),
            selected: view.problemsOnly,
            showCheckmark: false,
            avatar: Icon(
              Icons.folder_off_outlined,
              size: 16,
              color: view.problemsOnly ? c.surface : c.negativeFg,
            ),
            selectedColor: c.text,
            labelStyle: TextStyle(
              color: view.problemsOnly ? c.surface : c.text,
              fontWeight: FontWeight.w500,
            ),
            side: BorderSide(color: c.border),
            onSelected: (on) => onChanged(view.copyWith(problemsOnly: on)),
          )
        : null;
    const gap = SizedBox(width: 8, height: 8);
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        // Wide: one line. Tablets: the search, then the menus sharing a
        // line. Phones: the menus two to a line.
        if (box.maxWidth >= 860 * scale) {
          return Row(
            children: [
              Expanded(child: field),
              gap,
              SizedBox(width: 170, child: country),
              gap,
              SizedBox(width: 180, child: person),
              gap,
              SizedBox(width: 170, child: sort),
              if (chip != null) ...[gap, chip],
            ],
          );
        }
        if (box.maxWidth >= 520 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: field),
                  if (chip != null) ...[gap, chip],
                ],
              ),
              gap,
              Row(
                children: [
                  Expanded(child: country),
                  gap,
                  Expanded(child: person),
                  gap,
                  Expanded(child: sort),
                ],
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field,
            gap,
            Row(
              children: [
                Expanded(child: country),
                gap,
                Expanded(child: person),
              ],
            ),
            gap,
            Row(
              children: [
                Expanded(child: sort),
                gap,
                Expanded(
                  child: chip == null
                      ? const SizedBox.shrink()
                      : Align(alignment: Alignment.centerLeft, child: chip),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _List extends StatelessWidget {
  const _List({
    required this.leading,
    required this.state,
    required this.items,
    required this.today,
    required this.onOpen,
  });

  /// Scrolled with the list (phones).
  final List<Widget> leading;

  /// Loading, empty or an error, in place of the cards.
  final Widget? state;
  final List<VisaBoardItem> items;
  final DateTime today;
  final ValueChanged<VisaBoardItem> onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= MediaQuery.textScalerOf(context).scale(900);
      final pad = box.maxWidth < 600 ? 12.0 : 20.0;
      final cards = state == null ? items.length : 0;
      return ListView.builder(
        key: const ValueKey('visa-board-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: leading.length + (state == null ? cards : 1),
        itemBuilder: (context, i) {
          if (i < leading.length) return leading[i];
          if (state case final s?) return s;
          final n = i - leading.length;
          return Padding(
            padding: EdgeInsets.fromLTRB(pad, n == 0 ? 12 : 8, pad, 0),
            child: _Card(
              item: items[n],
              today: today,
              wide: wide,
              onTap: () => onOpen(items[n]),
            ),
          );
        },
      );
    },
  );
}

class _Card extends StatelessWidget {
  const _Card({
    required this.item,
    required this.today,
    required this.wide,
    required this.onTap,
  });

  final VisaBoardItem item;
  final DateTime today;
  final bool wide;
  final VoidCallback onTap;

  static final _day = DateFormat('d MMM');
  static final _time = DateFormat('HH:mm');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final task = item.task;
    final v = item.visa;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);

    final client = Row(
      children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.chrome,
            borderRadius: BorderRadius.circular(Dt.rMd),
            border: Border.all(color: c.borderSubtle),
          ),
          child: item.country == null
              ? Icon(Icons.badge_outlined, size: 16, color: c.textMuted)
              : TaskFlags([item.country!], height: 13, named: false),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                v.client.isEmpty ? task.description : v.client,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                [
                  if (item.country != null) visaCountryName(item.country!),
                  if (v.type.isNotEmpty) v.type,
                  if (task.id != null) '#${task.id}',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ],
          ),
        ),
      ],
    );

    final person = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Initial(task.userName, size: 22),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            task.userName.isEmpty ? 'No one' : task.userName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary),
          ),
        ),
      ],
    );

    final progress = _Progress(item: item);

    final missing = item.missing;
    final missingLine = item.total == 0
        ? Text('No steps yet', style: muted)
        : missing.isEmpty
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_outline, size: 15, color: c.positiveFg),
              const SizedBox(width: 6),
              Text(
                'Every step is done',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.positiveFg,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          )
        : Text.rich(
            key: ValueKey('visa-missing-${task.id}'),
            TextSpan(
              children: [
                TextSpan(
                  text: 'Missing: ',
                  style: TextStyle(color: c.textMuted),
                ),
                TextSpan(text: missing.take(3).join(', ')),
                if (missing.length > 3)
                  TextSpan(
                    text: ' +${missing.length - 3} more',
                    style: TextStyle(color: c.textMuted),
                  ),
              ],
            ),
            maxLines: wide ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary),
          );

    final Widget check;
    if (!item.hasFolder) {
      check = Text('Ticked by hand', style: muted);
    } else if (item.checkError case final err?) {
      check = Tooltip(
        message: err == 'no_access'
            ? 'This folder isn’t a folder of a client everyone on the task '
                  'can see, so it isn’t checked.'
            : 'This folder isn’t in the clients folder in Drive any more '
                  '(moved or deleted).',
        child: ToneTag(
          err == 'no_access' ? 'Not their folder' : 'Folder missing',
          key: ValueKey('visa-check-error-${task.id}'),
          tone: Tone.red,
          icon: Icons.folder_off_outlined,
        ),
      );
    } else if (item.checkedAt case final at?) {
      final local = at.toLocal();
      final sameDay = DateUtils.isSameDay(local, DateTime.now());
      check = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.folder_outlined, size: 15, color: c.textMuted),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Checked ${sameDay ? _time.format(local) : _day.format(local)}',
              key: ValueKey('visa-checked-${task.id}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          ),
        ],
      );
    } else {
      check = ToneTag(
        'Not checked yet',
        key: ValueKey('visa-unchecked-${task.id}'),
        tone: Tone.amber,
      );
    }

    final due = task.dueDate;
    final overdue = task.isOverdue(today);
    final dueToday = task.isDueToday(today);
    final dueTag = due == null
        ? TrText('No due day', style: muted)
        : ToneTag(
            overdue
                ? 'Overdue · ${_day.format(due)}'
                : dueToday
                ? 'Due today'
                : 'Due ${_day.format(due)}',
            tone: overdue
                ? Tone.red
                : dueToday
                ? Tone.amber
                : Tone.neutral,
          );

    final returned = task.review == ReviewState.returned;
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StateIcon(switch (task.status) {
          ReportStatus.inProgress => StateMark.doing,
          ReportStatus.waiting => StateMark.waiting,
          ReportStatus.blocked => StateMark.blocked,
          _ => StateMark.toDo,
        }, size: 13),
        const SizedBox(width: 6),
        Text(
          returned ? 'Returned' : task.status.label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: returned ? c.negativeFg : c.textSecondary,
          ),
        ),
      ],
    );

    final Widget inner;
    if (wide) {
      inner = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(flex: 26, child: client),
          const SizedBox(width: 16),
          Expanded(
            flex: 34,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [progress, const SizedBox(height: 6), missingLine],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 15,
            child: Align(alignment: Alignment.centerLeft, child: person),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 13,
            child: Align(alignment: Alignment.centerLeft, child: check),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 120,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [dueTag, const SizedBox(height: 6), status],
            ),
          ),
        ],
      );
    } else {
      inner = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: client),
              const SizedBox(width: 8),
              dueTag,
            ],
          ),
          const SizedBox(height: 12),
          progress,
          const SizedBox(height: 6),
          missingLine,
          const SizedBox(height: 10),
          Divider(height: 1, color: c.borderSubtle),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [person, status, check],
          ),
        ],
      );
    }

    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rLg),
        side: BorderSide(
          color: item.checkError != null
              ? c.negativeFg.withValues(alpha: 0.45)
              : c.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('visa-card-${task.id}'),
        onTap: onTap,
        child: Semantics(
          button: true,
          label:
              '${v.client.isEmpty ? task.description : v.client}: '
              '${item.ticked} of ${item.total} steps done',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: inner,
          ),
        ),
      ),
    );
  }
}

/// A slim bar with "4 / 9" beside it.
class _Progress extends StatelessWidget {
  const _Progress({required this.item});

  final VisaBoardItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final done = item.complete;
    final fill = done ? c.positiveFg : c.accent;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Dt.rPill),
            child: SizedBox(
              height: 6,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: c.track),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: item.progress.clamp(0, 1),
                    child: ColoredBox(color: fill),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          '${item.ticked} / ${item.total} steps',
          key: ValueKey('visa-progress-${item.task.id}'),
          style: Dt.tab(theme.textTheme.labelMedium!).copyWith(
            fontWeight: FontWeight.w600,
            color: done ? c.positiveFg : c.text,
          ),
        ),
      ],
    );
  }
}
