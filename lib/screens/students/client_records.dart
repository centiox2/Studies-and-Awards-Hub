import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/client_file.dart';
import '../../services/grid_tables.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart' show isAdminProvider;
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/report_editor.dart' show reportSnack;
import '../tables/grid_record.dart' show showGridRecord;
import 'client_columns.dart';

/// "Country: UK · App submitted date: 2 Mar 2026".
String _cells(ClientRecord r) => [
  for (final (column, type, text) in r.cells)
    '$column: ${switch (type) {
      'date' || 'datetime' => switch (DateTime.tryParse(text)) {
        final d? => DateFormat('d MMM y').format(d.toLocal()),
        null => text,
      },
      _ => text,
    }}',
].join(' · ');

/// Everything in the tables that is about one client.
class ClientRecordsSection extends ConsumerStatefulWidget {
  const ClientRecordsSection({
    super.key,
    required this.rec,
    required this.name,
  });

  /// Their record in the student tracker.
  final String rec;
  final String name;

  @override
  ConsumerState<ClientRecordsSection> createState() =>
      _ClientRecordsSectionState();
}

class _ClientRecordsSectionState extends ConsumerState<ClientRecordsSection> {
  String? _busy;

  /// The record over their page, as on Tables: that reads the whole table.
  Future<void> _open(ClientRecord r) async {
    if (_busy != null) return;
    final messenger = ScaffoldMessenger.of(context);
    final table = gridDataProvider(r.table);
    setState(() => _busy = r.rec);
    try {
      if (ref.exists(table) && ref.read(table).hasError) ref.invalidate(table);
      await ref.read(table.future);
      if (!mounted) return;
      setState(() => _busy = null);
      await showGridRecord(context, table: r.table, rec: r.rec);
    } catch (e) {
      reportSnack(messenger, describeGridError(e));
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _apart(ClientRecord r) async {
    final sure = await askToDelete(
      context,
      title: 'Not ${widget.name}?',
      what:
          'This record in ${r.tableName} is taken off their page. Nothing in '
          'the table changes, and it isn’t suggested for them again.',
      action: 'It’s someone else’s',
      actionKey: const ValueKey('client-apart-sure'),
    );
    if (!sure || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = r.rec);
    try {
      await ref.read(clientFilesProvider).apart(r);
      container.invalidate(clientFileProvider(widget.rec));
      reportSnack(messenger, 'Taken off ${widget.name}’s page');
    } catch (e) {
      reportSnack(messenger, describeStudentsError(e));
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(clientFileProvider(widget.rec));
    final file = asked.value;
    if (file == null) {
      return asked.hasError
          ? LoadFailed(
              describeStudentsError(asked.error!),
              onRetry: () => ref.refresh(clientFileProvider(widget.rec).future),
            )
          : const Padding(
              padding: EdgeInsets.symmetric(vertical: Dt.s16),
              child: Skeleton(lines: 5),
            );
    }
    return Column(
      key: const ValueKey('client-records'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _TakeBack(),
        for (final ask in file.asks) ...[
          ClientAskCard(
            ask,
            key: ValueKey('client-ask-${ask.a}-${ask.b}'),
            onAnswered: () => ref.invalidate(clientFileProvider(widget.rec)),
          ),
          const SizedBox(height: Dt.s12),
        ],
        if (file.records.isEmpty)
          const PanelEmpty(
            icon: Icons.table_rows_outlined,
            title: 'No records yet',
            message:
                'They’re found by the full name. One name alone is too '
                'little to go on.',
          )
        else ...[
          AppRows(
            children: [
              for (final r in file.records)
                AppListRow(
                  key: ValueKey('client-record-${r.table}-${r.rec}'),
                  leading: SizedBox.square(
                    dimension: 20,
                    child: _busy == r.rec
                        ? const Center(child: LogoLoading())
                        : Icon(
                            Icons.table_chart_outlined,
                            size: 20,
                            color: context.clarity.textMuted,
                          ),
                  ),
                  title: r.tableName,
                  second: [
                    if (r.name.isNotEmpty && r.name != widget.name) r.name,
                    _cells(r),
                    if (r.said && r.by.isNotEmpty) 'linked by ${r.by}',
                  ].where((t) => t.isNotEmpty).join(' · '),
                  button:
                      file.mine &&
                          file.records.length > 1 &&
                          r.rec != widget.rec
                      ? AppIconButton(
                          Icons.link_off,
                          key: ValueKey('client-apart-${r.table}-${r.rec}'),
                          name: 'Someone else’s',
                          small: true,
                          onPressed: _busy == null ? () => _apart(r) : null,
                        )
                      : null,
                  onTap: r.opens ? () => _open(r) : null,
                ),
            ],
          ),
          const SizedBox(height: Dt.s12),
          Text(
            'Found by the full name, in the tables you can open. Nothing in '
            'the tables is changed.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (ref.watch(isAdminProvider)) ...[
          const SizedBox(height: Dt.s8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppButton(
              'What the columns mean',
              key: const ValueKey('client-columns-open'),
              kind: ButtonKind.quiet,
              size: ButtonSize.small,
              onPressed: () => showClientColumns(context),
            ),
          ),
        ],
      ],
    );
  }
}

void _readAgain(ProviderContainer container) => container
  ..invalidate(clientQuestionsProvider)
  ..invalidate(clientFileProvider);

/// Two names put together just now, for as long as the page that asked is
/// open: what [ClientFiles.undo] takes.
final _lastPutTogether = NotifierProvider.autoDispose<_PutTogether, int?>(
  _PutTogether.new,
);

class _PutTogether extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int? merge) {
    if (ref.mounted) state = merge;
  }
}

/// "One client from now on", with Undo: on the page itself, as a message
/// under it can't be pressed while a window is open.
class _TakeBack extends ConsumerStatefulWidget {
  const _TakeBack();

  @override
  ConsumerState<_TakeBack> createState() => _TakeBackState();
}

class _TakeBackState extends ConsumerState<_TakeBack> {
  bool _busy = false;
  String? _error;

  Future<void> _undo(int merge) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final last = ref.read(_lastPutTogether.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(clientFilesProvider).undo(merge);
      last.set(null);
      _readAgain(container);
    } catch (e) {
      if (mounted) setState(() => _error = describeStudentsError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final merge = ref.watch(_lastPutTogether);
    if (merge == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Dt.s12),
      child: AppNote(
        key: const ValueKey('client-put-together'),
        title: 'One client from now on',
        text: _error,
        tone: _error == null ? Tone.green : Tone.red,
        icon: _error == null ? Icons.check_circle_outline : null,
        action: AppButton(
          'Undo',
          key: const ValueKey('client-undo'),
          size: ButtonSize.small,
          working: _busy,
          onPressed: _busy ? null : () => _undo(merge),
        ),
      ),
    );
  }
}

/// "Is this the same person?", with both beside each other.
class ClientAskCard extends ConsumerStatefulWidget {
  const ClientAskCard(this.ask, {super.key, required this.onAnswered});

  final ClientAsk ask;
  final VoidCallback onAnswered;

  @override
  ConsumerState<ClientAskCard> createState() => _ClientAskCardState();
}

class _ClientAskCardState extends ConsumerState<ClientAskCard> {
  SamePerson? _busy;
  String? _error;

  Future<void> _answer(SamePerson answer) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final last = ref.read(_lastPutTogether.notifier);
    setState(() {
      _busy = answer;
      _error = null;
    });
    try {
      final merge = await ref
          .read(clientFilesProvider)
          .answer(widget.ask, answer);
      last.set(merge);
      if (mounted) widget.onAnswered();
      _readAgain(container);
    } catch (e) {
      if (mounted) setState(() => _error = describeStudentsError(e));
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final ask = widget.ask;
    Widget side(List<ClientRecord> records) {
      final name = records.firstOrNull?.name ?? '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: theme.textTheme.titleSmall),
          for (final r in records.take(3)) ...[
            const SizedBox(height: Dt.s4),
            Text(
              [r.tableName, _cells(r)].where((t) => t.isNotEmpty).join('\n'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (records.length > 3)
            Text(
              'and ${records.length - 3} more',
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
        ],
      );
    }

    Widget button(SamePerson answer, String label, ButtonKind kind) =>
        AppButton(
          label,
          key: ValueKey('client-${answer.name}'),
          kind: kind,
          size: ButtonSize.small,
          working: _busy == answer,
          onPressed: _busy == null ? () => _answer(answer) : null,
        );
    return ClarityCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Is this the same person?', style: theme.textTheme.titleSmall),
          const SizedBox(height: Dt.s2),
          Text(switch (ask.why) {
            'same' => 'The same name, but something differs',
            'spaces' => 'The same letters, with a space elsewhere',
            'short' => 'One has a name more',
            'phone' => 'The same phone number',
            _ => 'A letter or two differ',
          }, style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted)),
          const SizedBox(height: Dt.s12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: side(ask.left)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Dt.s12),
                  child: ColoredBox(
                    color: c.border,
                    child: const SizedBox(width: 1),
                  ),
                ),
                Expanded(child: side(ask.right)),
              ],
            ),
          ),
          const SizedBox(height: Dt.s16),
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              button(SamePerson.same, 'Same person', ButtonKind.main),
              button(SamePerson.different, 'Someone else', ButtonKind.second),
              button(SamePerson.unsure, 'Not sure', ButtonKind.quiet),
            ],
          ),
          if (_error case final error?) ...[
            const SizedBox(height: Dt.s12),
            AppNote(title: error, tone: Tone.red),
          ],
        ],
      ),
    );
  }
}

/// Every name the signed-in person is asked about, one after the other.
Future<void> showClientQuestions(BuildContext context) => showAppWindow<void>(
  context: context,
  builder: (_) => const _QuestionsWindow(),
);

class _QuestionsWindow extends ConsumerWidget {
  const _QuestionsWindow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asked = ref.watch(clientQuestionsProvider);
    return AppWindow(
      key: const ValueKey('client-questions'),
      title: 'Names that look alike',
      cancel: 'Close',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [const _TakeBack(), _asked(context, ref, asked)],
      ),
    );
  }

  Widget _asked(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<ClientAsk>> asked,
  ) {
    final asks = asked.value;
    return asks == null
        ? asked.hasError
              ? LoadFailed(
                  describeStudentsError(asked.error!),
                  onRetry: () => ref.refresh(clientQuestionsProvider.future),
                )
              : const Skeleton(lines: 6)
        : asks.isEmpty
        ? const PanelEmpty(
            icon: Icons.check,
            title: 'Nothing to answer',
            message: 'When two names look like one person, you’re asked here.',
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Your answer puts their records on one page. Nothing in the '
                'tables changes, and you can take it back.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              for (final ask in asks) ...[
                const SizedBox(height: Dt.s12),
                ClientAskCard(
                  ask,
                  key: ValueKey('client-ask-${ask.a}-${ask.b}'),
                  onAnswered: () {},
                ),
              ],
            ],
          );
  }
}
