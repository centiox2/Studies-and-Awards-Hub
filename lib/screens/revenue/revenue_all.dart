import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../inbox/share_things.dart';
import 'payment_links.dart';
import 'receipt_preview.dart';
import 'revenue_download.dart';
import 'revenue_screen.dart'
    show
        RevenueEntryRow,
        deleteRevenueWithUndo,
        payerOf,
        showEditRevenueDialog,
        studentOpener;
import 'scan_payments.dart' show revenueEarliestDate;
import '../../l10n/words.dart';

/// Every transaction, a month at a time (newest first, grouped by day), or
/// everything matching a search on any date. Tap one to change its amount,
/// date, time, purpose or note; older payments are fixed here.
class AllRevenue extends ConsumerStatefulWidget {
  const AllRevenue({
    super.key,
    required this.readOnly,
    required this.padding,
    required this.header,
    required this.onOpenDay,
  });

  final bool readOnly;
  final EdgeInsets padding;
  final Widget header;

  /// Opens a day on the Day view; null: day headings aren't links.
  final ValueChanged<DateTime>? onOpenDay;

  @override
  ConsumerState<AllRevenue> createState() => _AllRevenueState();
}

class _AllRevenueState extends ConsumerState<AllRevenue> {
  final _query = TextEditingController();
  late DateTime _month = _thisMonth();

  /// Codes entered twice, looked for once per change to the payments (it
  /// reads them all), not at every letter of a search.
  List<List<RevenueEntry>> _duplicates = const [];
  int? _duplicatesOf;

  static DateTime _thisMonth() {
    final n = DateTime.now();
    return DateTime(n.year, n.month);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: revenueEarliestDate,
      lastDate: DateTime.now(),
      helpText: 'Pick any day in the month',
    );
    if (picked != null) {
      setState(() => _month = DateTime(picked.year, picked.month));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final currency = ref.watch(currencyProvider);
    final repo = ref.read(revenueRepositoryProvider);
    final searching = _query.text.trim().isNotEmpty;
    // Online accounts that see all transactions link them to tasks.
    final linking =
        ref.watch(accountsEnabledProvider) &&
        ref.watch(seesTransactionsProvider);
    final links = linking
        ? ref.watch(paymentLinksProvider).value ?? const {}
        : const <int, List<PaymentTaskLink>>{};
    final receipts = receiptsAvailable(ref);

    final List<RevenueEntry> entries;
    if (searching) {
      entries = repo.search(_query.text);
    } else {
      final last = DateTime(_month.year, _month.month + 1, 0);
      entries = repo.entriesBetween(_month, last).reversed.toList();
    }
    final total = entries.fold<int>(0, (s, e) => s + e.amountCents);

    // Grouped by day, newest day first; within a day, latest first.
    final byDay = <DateTime, List<RevenueEntry>>{};
    for (final e in entries) {
      byDay.putIfAbsent(e.date, () => []).add(e);
    }
    final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
    final now = DateTime.now();
    final atThisMonth = _month == _thisMonth();

    // The arrows sit either side of the month's name, so stepping through
    // months doesn't mean reaching across the page.
    final monthBar = Row(
      children: [
        IconButton(
          key: const ValueKey('all-revenue-prev'),
          tooltip: 'Earlier month',
          visualDensity: VisualDensity.compact,
          onPressed: _month.isAfter(revenueEarliestDate)
              ? () => setState(
                  () => _month = DateTime(_month.year, _month.month - 1),
                )
              : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Flexible(
          flex: 100,
          child: InkWell(
            key: const ValueKey('all-revenue-month'),
            onTap: _pickMonth,
            borderRadius: BorderRadius.circular(Dt.rMd),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      DateFormat('MMMM y').format(_month),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(AppIcons.opensList, size: 18, color: muted),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('all-revenue-next'),
          tooltip: 'Later month',
          visualDensity: VisualDensity.compact,
          onPressed: atThisMonth
              ? null
              : () => setState(
                  () => _month = DateTime(_month.year, _month.month + 1),
                ),
          icon: const Icon(Icons.chevron_right),
        ),
        const Spacer(),
        if (!atThisMonth)
          TextButton(
            onPressed: () => setState(() => _month = _thisMonth()),
            child: const TrText('This month'),
          ),
      ],
    );

    final search = TextField(
      key: const ValueKey('all-revenue-search'),
      controller: _query,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: 18),
        hintText: MediaQuery.sizeOf(context).width < 900
            ? 'Name, M-Pesa code, amount…'
            : 'Search any date: name, M-Pesa code, amount, purpose…',
        isDense: true,
        suffixIcon: searching
            ? IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close, size: 16),
                onPressed: () => setState(_query.clear),
              )
            : null,
      ),
    );

    String dayLabel(DateTime d) =>
        DateFormat(d.year == now.year ? 'EEEE d MMM' : 'EEEE d MMM y')
            .format(d);

    // One flat list (day headings and payments), built as it scrolls into
    // view: a long search or a busy month no longer builds every row.
    final items = <Object>[];
    for (final d in days) {
      final dayItems = byDay[d]!
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      items.add(d);
      for (var i = 0; i < dayItems.length; i++) {
        items.add((i + 1, dayItems[i]));
      }
    }

    Widget dayHeading(DateTime d) {
      final dayItems = byDay[d]!;
      final dayTotal = dayItems.fold<int>(0, (s, e) => s + e.amountCents);
      final open = widget.onOpenDay;
      return InkWell(
        onTap: open == null ? null : () => open(d),
        child: Container(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.5,
          ),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(dayLabel(d), style: theme.textTheme.labelLarge),
              ),
              Text(
                '${dayItems.length} · ${formatMoney(dayTotal, currency)}',
                style: Dt.tab(theme.textTheme.labelMedium!)
                    .copyWith(color: muted),
              ),
              if (open != null) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 16, color: muted),
              ],
            ],
          ),
        ),
      );
    }

    Widget item(Object it) => switch (it) {
      final DateTime d => dayHeading(d),
      (final int i, final RevenueEntry e) => RevenueEntryRow(
        index: i,
        entry: e,
        currency: currency,
        onEdit: widget.readOnly
            ? null
            : () => showEditRevenueDialog(context, ref, e),
        onDelete: widget.readOnly
            ? null
            : () => deleteRevenueWithUndo(context, ref, e),
        onPayer: payerOf(e.note) == null
            ? null
            : () => setState(() => _query.text = payerOf(e.note)!),
        linked: switch (links[e.id]) {
          final l? when l.isNotEmpty => LinkedTaskChips(
            links: l,
            onOpen: (id) => openLinkedTask(context, ref, id),
          ),
          _ => null,
        },
        onLink: linking ? () => showLinkTaskDialog(context, ref, e) : null,
        onShare: mayShareToChat(ref)
            ? () => shareToChat(context, paymentCard(e))
            : null,
        onReceipt: receipts && !e.isRefund
            ? () => showPaymentReceipt(context, e)
            : null,
        onStudent: studentOpener(context, ref, e),
      ),
      _ => const SizedBox.shrink(),
    };

    final c = context.clarity;
    Widget slice(Widget child, {bool top = false, bool bottom = false}) =>
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
            child: Container(
              width: double.infinity,
              clipBehavior: top || bottom ? Clip.antiAlias : Clip.none,
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(
                  left: BorderSide(color: c.border),
                  right: BorderSide(color: c.border),
                  top: top ? BorderSide(color: c.border) : BorderSide.none,
                  bottom: bottom
                      ? BorderSide(color: c.border)
                      : BorderSide.none,
                ),
                borderRadius: BorderRadius.vertical(
                  top: top ? const Radius.circular(Dt.rMd) : Radius.zero,
                  bottom: bottom ? const Radius.circular(Dt.rMd) : Radius.zero,
                ),
              ),
              child: child,
            ),
          ),
        );
    Widget wide(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
        child: child,
      ),
    );

    final version = ref.watch(dataVersionProvider);
    if (_duplicatesOf != version) {
      _duplicatesOf = version;
      _duplicates = repo.duplicateGroups();
    }
    final duplicates = _duplicates;
    Widget download({bool compact = false}) => RevenueDownloadButton(
      entries: () => [...entries.reversed],
      from: _month,
      to: DateTime(_month.year, _month.month + 1, 0),
      currency: currency,
      title: 'Revenue · ${DateFormat('MMMM y').format(_month)}',
      compact: compact,
    );
    final mayDownload =
        !searching &&
        entries.isNotEmpty &&
        ref.watch(mayDoProvider(ActionRight.exportMoney));
    Widget tools({bool phone = false}) => Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (duplicates.isNotEmpty)
          TextButton.icon(
            key: const ValueKey('revenue-duplicates'),
            onPressed: () =>
                showRevenueDuplicates(context, ref, readOnly: widget.readOnly),
            style: TextButton.styleFrom(foregroundColor: c.warningFg),
            icon: const Icon(Icons.content_copy_outlined, size: 16),
            label: Text(
              '${duplicates.length} '
              '${duplicates.length == 1 ? 'code' : 'codes'} entered twice',
            ),
          ),
        if (mayDownload && !phone) download(),
      ],
    );

    final title = searching ? 'Found' : 'Transactions';
    final trailing = entries.isEmpty
        ? null
        : '${entries.length} · ${formatMoney(total, currency)}';

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            widget.padding.left,
            widget.padding.top,
            widget.padding.right,
            0,
          ),
          sliver: SliverList.list(
            children: [
              wide(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    widget.header,
                    const SizedBox(height: 10),
                    search,
                    if (!searching) ...[
                      const SizedBox(height: 6),
                      // The month and the tools share a line when there is
                      // room; on a phone the download is a button of its own.
                      LayoutBuilder(
                        builder: (context, box) => box.maxWidth >= 640
                            ? Row(
                                children: [
                                  Expanded(child: monthBar),
                                  const SizedBox(width: 8),
                                  tools(),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: monthBar),
                                      if (mayDownload) download(compact: true),
                                    ],
                                  ),
                                  if (duplicates.isNotEmpty)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: tools(phone: true),
                                    ),
                                ],
                              ),
                      ),
                    ] else if (duplicates.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Align(alignment: Alignment.centerRight, child: tools()),
                    ],
                    const SizedBox(height: 10),
                  ],
                ),
              ),
              if (entries.isEmpty)
                wide(
                  AppPanel(
                    title: title,
                    icon: searching
                        ? Icons.search
                        : Icons.receipt_long_outlined,
                    child: PanelEmpty(
                      key: const ValueKey('all-revenue-empty'),
                      icon: searching
                          ? Icons.search_off
                          : Icons.receipt_long_outlined,
                      title: searching
                          ? 'Nothing matches that search'
                          : 'No payments in '
                                '${DateFormat('MMMM y').format(_month)}',
                      message: searching
                          ? 'Try part of a name, an amount or a code.'
                          : null,
                      actions: [
                        if (searching)
                          ('Clear the search', () => setState(_query.clear))
                        else if (_month.isAfter(revenueEarliestDate))
                          (
                            'See the month before',
                            () => setState(
                              () => _month = DateTime(
                                _month.year,
                                _month.month - 1,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                )
              else
                slice(
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              title,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ),
                        if (trailing != null)
                          Text(
                            trailing,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  top: true,
                ),
            ],
          ),
        ),
        if (entries.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: widget.padding.left),
            sliver: SliverList.builder(
              key: const ValueKey('all-revenue-list'),
              itemCount: items.length,
              itemBuilder: (context, i) => slice(item(items[i])),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            widget.padding.left,
            0,
            widget.padding.right,
            widget.padding.bottom,
          ),
          sliver: SliverList.list(
            children: [
              if (entries.isNotEmpty)
                slice(const SizedBox(height: 8), bottom: true),
              if (!widget.readOnly && entries.isNotEmpty)
                wide(
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Tap a transaction to change it. Tap a day to open it.',
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Payments that share a transaction code: the same message added twice.
/// Each can be opened or removed (with Undo).
Future<void> showRevenueDuplicates(
  BuildContext context,
  WidgetRef ref, {
  required bool readOnly,
}) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => _DuplicatesDialog(readOnly: readOnly),
);

class _DuplicatesDialog extends ConsumerWidget {
  const _DuplicatesDialog({required this.readOnly});
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dataVersionProvider);
    final theme = Theme.of(context);
    final currency = ref.watch(currencyProvider);
    final groups = ref.read(revenueRepositoryProvider).duplicateGroups();
    final receipts = receiptsAvailable(ref);
    return AppDialog(
      title: const Text('Codes entered twice'),
      content: SizedBox(
        width: 560,
        child: groups.isEmpty
            ? const Text('No two payments share a code now.')
            : SingleChildScrollView(
                child: Column(
                  key: const ValueKey('revenue-duplicates-list'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Each code below is on more than one payment. If it’s '
                      'the same payment added twice, remove the extra one.',
                      style: theme.textTheme.bodySmall,
                    ),
                    for (final g in groups) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 4),
                        child: Text(
                          transactionCodeOf(g.first.note) ?? '',
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      for (final (i, e) in g.indexed)
                        RevenueEntryRow(
                          index: i + 1,
                          entry: e,
                          currency: currency,
                          showDate: true,
                          onEdit: readOnly
                              ? null
                              : () => showEditRevenueDialog(context, ref, e),
                          onDelete: readOnly
                              ? null
                              : () => deleteRevenueWithUndo(context, ref, e),
                          onReceipt: receipts && !e.isRefund
                              ? () => showPaymentReceipt(context, e)
                              : null,
                        ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
