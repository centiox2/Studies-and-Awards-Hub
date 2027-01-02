import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../daily_reports/task_detail.dart' show showReportDetails;
import 'receipt_preview.dart' show receiptsAvailable, showPaymentReceipt;
import 'revenue_screen.dart' show payerOf;
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../models/dates.dart';

/// Every transaction ↔ task link this person may see, by transaction id.
/// Read again whenever a task changes (linking one counts).
final paymentLinksProvider =
    FutureProvider.autoDispose<Map<int, List<PaymentTaskLink>>>((ref) async {
      ref.watch(reportsChangedProvider);
      if (!ref.watch(accountsEnabledProvider) ||
          !ref.watch(seesTransactionsProvider)) {
        return const {};
      }
      final out = <int, List<PaymentTaskLink>>{};
      for (final l in await ref.read(dailyReportsProvider).paymentLinks()) {
        out.putIfAbsent(l.revenueId, () => []).add(l);
      }
      return out;
    });

/// Opens task [reportId] over the current page.
Future<void> openLinkedTask(
  BuildContext context,
  WidgetRef ref,
  int reportId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final service = ref.read(dailyReportsProvider);
  try {
    final meta = ref.read(reportStartProvider)?.meta ?? await service.meta();
    final found = await service.list(
      ReportFilter(search: '#$reportId', limit: 1),
    );
    final task = found.where((t) => t.id == reportId).firstOrNull;
    if (!context.mounted) return;
    if (task == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('That task was deleted, or isn’t one you can see.'),
        ),
      );
      return;
    }
    await showReportDetails(context, meta: meta, report: task);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(describeReportError(e))));
  }
}

/// A short name for a payment: amount, day and who paid.
String paymentLabel(RevenueEntry e, String currency) => [
  formatMoney(e.amountCents, currency),
  Dates.dayMonth.format(e.date),
  if ((payerOf(e.note) ?? '').isNotEmpty) payerOf(e.note)!,
].join(' · ');

/// One payment, whole: what it was, who for, and its receipt. Opened from
/// a student's payments and their timeline.
Future<void> showPaymentDetails(BuildContext context, RevenueEntry entry) =>
    showAppDialog<void>(
      context: context,
      builder: (_) => _PaymentDetails(entry: entry),
    );

class _PaymentDetails extends ConsumerWidget {
  const _PaymentDetails({required this.entry});
  final RevenueEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final currency = ref.watch(currencyProvider);
    // Changed or taken away meanwhile (on another device, say).
    ref.watch(dataVersionProvider);
    final now = ref.read(revenueRepositoryProvider).entry(entry.id);
    final p = now ?? entry;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.clarity.textMuted,
    );
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(84),
            child: TrText(label, style: muted),
          ),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
    return AppDialog(
      key: const ValueKey('timeline-payment'),
      title: TrText(p.isRefund ? 'Refund' : 'Payment'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (now == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TrText(
                    'This payment was removed on the Revenue page.',
                    style: muted,
                  ),
                ),
              line('Amount', formatMoney(p.amountCents, currency)),
              line('Day', Dates.longDayYear.format(p.date)),
              if (p.purpose.isNotEmpty) line('For', p.purpose),
              if (!p.student.isNone) line('Student', p.student.name),
              if (p.note.isNotEmpty) line('Payer', p.note),
            ],
          ),
        ),
      ),
      actions: [
        if (now != null && !p.isRefund && receiptsAvailable(ref))
          TextButton.icon(
            key: const ValueKey('payment-receipt'),
            onPressed: () => showPaymentReceipt(context, p),
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            label: const TrText('Receipt'),
          ),
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

/// The tasks a payment is linked to, as small chips (tap one to open it).
class LinkedTaskChips extends StatelessWidget {
  const LinkedTaskChips({super.key, required this.links, required this.onOpen});

  final List<PaymentTaskLink> links;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final l in links)
          Tooltip(
            message: [
              l.description,
              if (l.userName.isNotEmpty) l.userName,
              '#${l.reportId}',
            ].join(' · '),
            child: InkWell(
              key: ValueKey('payment-task-${l.revenueId}-${l.reportId}'),
              borderRadius: BorderRadius.circular(Dt.rPill),
              onTap: () => onOpen(l.reportId),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 260),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: c.selectedBg,
                  borderRadius: BorderRadius.circular(Dt.rPill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.task_alt, size: 13, color: c.textSecondary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        l.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: c.text,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Links payment [entry] to tasks (or unlinks them): search the tasks this
/// person can see, starting with the payer's name.
Future<void> showLinkTaskDialog(
  BuildContext context,
  WidgetRef ref,
  RevenueEntry entry,
) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => _LinkTaskDialog(entry: entry),
);

class _LinkTaskDialog extends ConsumerStatefulWidget {
  const _LinkTaskDialog({required this.entry});
  final RevenueEntry entry;

  @override
  ConsumerState<_LinkTaskDialog> createState() => _LinkTaskDialogState();
}

class _LinkTaskDialogState extends ConsumerState<_LinkTaskDialog> {
  late final _query = TextEditingController(
    text: payerOf(widget.entry.note) ?? '',
  );
  Timer? _debounce;
  List<ActivityReport>? _tasks;
  String? _error;

  /// Task ids being linked or unlinked now.
  final _busy = <int>{};

  /// Linked here, before the links are read again.
  final _changed = <int, bool>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final q = _query.text.trim();
    try {
      final found = await ref
          .read(dailyReportsProvider)
          .list(ReportFilter(search: q.isEmpty ? null : q, limit: 25));
      if (!mounted || _query.text.trim() != q) return;
      setState(() {
        _tasks = found.where((t) => t.isSaved && !t.pending).toList();
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    }
  }

  void _search(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _load);
  }

  Future<void> _toggle(ActivityReport t, bool on) async {
    final id = t.id!;
    final providers = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy.add(id));
    try {
      await ref
          .read(dailyReportsProvider)
          .linkPayment(id, widget.entry.id, on: on);
      // The Revenue list shows it straight away, also when this was closed
      // before it was saved.
      providers.invalidate(paymentLinksProvider);
      if (mounted) setState(() => _changed[id] = on);
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final currency = ref.watch(currencyProvider);
    final tasks = _tasks;
    bool linked(ActivityReport t) =>
        _changed[t.id] ?? t.paymentIds.contains(widget.entry.id);
    return AppDialog(
      title: const Text('Link to a task'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              paymentLabel(widget.entry, currency),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            SearchField(
              key: const ValueKey('link-task-search'),
              controller: _query,
              autofocus: true,
              onChanged: _search,
              hint: 'Search tasks: words, a name or #123',
            ),
            const SizedBox(height: 8),
            if (_error != null && tasks != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            Flexible(
              child: tasks == null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: switch (_error) {
                        final error? => LoadFailed(
                          error,
                          key: const ValueKey('link-task-failed'),
                          centered: true,
                          onRetry: _load,
                        ),
                        null => const AppLoading(),
                      },
                    )
                  : tasks.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'No tasks match. Try other words or a task number.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: ListView.builder(
                        key: const ValueKey('link-task-list'),
                        shrinkWrap: true,
                        itemCount: tasks.length,
                        itemBuilder: (context, i) {
                          final t = tasks[i];
                          final on = linked(t);
                          final busy = _busy.contains(t.id);
                          return ListTile(
                            key: ValueKey('link-task-${t.id}'),
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Dt.rSm),
                            ),
                            title: Text(
                              t.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                if (t.userName.isNotEmpty) t.userName,
                                '#${t.id}',
                                t.status.label,
                              ].join(' · '),
                            ),
                            trailing: busy
                                ? const LogoLoading(size: 18)
                                : on
                                ? TextButton.icon(
                                    onPressed: () => _toggle(t, false),
                                    icon: const Icon(Icons.check, size: 16),
                                    label: const Text('Linked'),
                                  )
                                : OutlinedButton(
                                    onPressed: () => _toggle(t, true),
                                    child: const Text('Link'),
                                  ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('link-task-done'),
          onPressed: () => Navigator.pop(context),
          child: const TrText('Done'),
        ),
      ],
    );
  }
}

/// A task's payments: a chip for each linked transaction (tap ✕ to unlink)
/// and "Link a payment". People who don't see transactions get a count.
class TaskPaymentsField extends ConsumerWidget {
  const TaskPaymentsField({
    super.key,
    required this.ids,
    required this.enabled,
    required this.onLink,
    this.reference = '',
    this.keyPrefix = 'detail',
  });

  /// The linked transactions.
  final List<int> ids;
  final bool enabled;

  /// The task's students (the picker starts with the first one's name).
  final String reference;

  /// `<keyPrefix>-payment-chip-<id>`, `<keyPrefix>-link-payment`.
  final String keyPrefix;

  /// Links ([on]) or unlinks transaction [revenueId].
  final void Function(int revenueId, bool on) onLink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    if (!ref.watch(seesTransactionsProvider)) {
      return Text(
        ids.length == 1 ? '1 linked payment' : '${ids.length} linked payments',
        key: ValueKey('$keyPrefix-payments-count'),
        style: theme.textTheme.bodyLarge?.copyWith(color: c.textMuted),
      );
    }
    ref.watch(dataVersionProvider);
    final repo = ref.read(revenueRepositoryProvider);
    final currency = ref.watch(currencyProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ids.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final id in ids)
                InputChip(
                  key: ValueKey('$keyPrefix-payment-chip-$id'),
                  avatar: Icon(
                    Icons.payments_outlined,
                    size: 16,
                    color: c.textSecondary,
                  ),
                  label: Text(switch (repo.entry(id)) {
                    final e? => paymentLabel(e, currency),
                    // Removed on the Revenue page, or not synced yet.
                    null => 'Payment no longer on Revenue',
                  }),
                  labelStyle: theme.textTheme.bodyMedium?.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w500,
                  ),
                  backgroundColor: c.surface,
                  side: BorderSide(color: c.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Dt.rPill),
                  ),
                  visualDensity: VisualDensity.compact,
                  onDeleted: enabled ? () => onLink(id, false) : null,
                  deleteButtonTooltipMessage: 'Unlink this payment',
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (enabled)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('$keyPrefix-link-payment'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () async {
                final picked = await pickPayment(
                  context,
                  chosen: ids.toSet(),
                  reference: reference,
                );
                if (picked != null) onLink(picked.id, true);
              },
              icon: const Icon(Icons.add_link, size: 16),
              label: const Text('Link a payment'),
            ),
          )
        else if (ids.isEmpty)
          Text(
            'None',
            style: theme.textTheme.bodyLarge?.copyWith(color: c.textMuted),
          ),
      ],
    );
  }
}

/// Picks a payment on this device (not one of [chosen]); the search starts
/// with the first student in [reference] (a task's students).
Future<RevenueEntry?> pickPayment(
  BuildContext context, {
  Set<int> chosen = const {},
  String reference = '',
}) => showAppDialog<RevenueEntry>(
  page: true,
  context: context,
  builder: (_) => _PickPaymentDialog(chosen: chosen, initial: reference),
);

/// A payment from the Revenue page on this device: the latest first, or
/// those matching a search.
class _PickPaymentDialog extends ConsumerStatefulWidget {
  const _PickPaymentDialog({required this.chosen, required this.initial});
  final Set<int> chosen;

  /// The task's students, to start the search with the first one.
  final String initial;

  @override
  ConsumerState<_PickPaymentDialog> createState() => _PickPaymentDialogState();
}

class _PickPaymentDialogState extends ConsumerState<_PickPaymentDialog> {
  late final _query = TextEditingController(
    text: TaskRefs.parse(widget.initial).names.firstOrNull ?? '',
  );

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final currency = ref.watch(currencyProvider);
    final repo = ref.read(revenueRepositoryProvider);
    final q = _query.text.trim();
    final List<RevenueEntry> found;
    if (q.isEmpty) {
      final now = DateTime.now();
      final today = midnightOf(now);
      found = repo
          .entriesBetween(today.subtract(const Duration(days: 60)), today)
          .reversed
          .take(40)
          .toList();
    } else {
      found = repo.search(q, limit: 40);
    }
    final shown = [
      for (final e in found)
        if (!widget.chosen.contains(e.id)) e,
    ];
    return AppDialog(
      title: const Text('Link a payment'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchField(
              key: const ValueKey('pick-payment-search'),
              controller: _query,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              hint: 'Name, M-Pesa code, amount…',
              // Enter links the only one left.
              onSubmitted: (_) {
                if (shown.length == 1) Navigator.pop(context, shown.single);
              },
            ),
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  q.isEmpty
                      ? 'No payments in the last two months.'
                      : 'No payments match. Try part of a name or a code.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              )
            else
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.builder(
                    key: const ValueKey('pick-payment-list'),
                    shrinkWrap: true,
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final e = shown[i];
                      return ListTile(
                        key: ValueKey('pick-payment-${e.id}'),
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Dt.rSm),
                        ),
                        title: Text(
                          e.note.isEmpty ? 'Transaction' : e.note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            Dates.dayMonthYearTime.format(e.createdAt),
                            if (e.purpose.isNotEmpty) e.purpose,
                          ].join(' · '),
                        ),
                        trailing: Text(
                          formatMoney(e.amountCents, currency),
                          style: Dt.tab(theme.textTheme.bodyMedium!)
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                        onTap: () => Navigator.pop(context, e),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
