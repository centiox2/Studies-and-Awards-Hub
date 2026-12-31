import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import 'grid_move_dialog.dart';

/// Days without a difference before a table can move over to the app.
const gridCleanDaysNeeded = 7;

/// Admins: how [table]'s copy from Airtable is doing, and copying it again.
Future<void> showGridImport(BuildContext context, GridTable table) =>
    showAppDialog<void>(
      page: true,
      context: context,
      builder: (_) => _ImportDialog(table: table),
    );

/// "today, 3:05 am", "21 Dec, 3:05 am".
String gridWhen(DateTime t, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final time = DateFormat('h:mm a').format(t);
  return DateUtils.isSameDay(n, t)
      ? 'today, $time'
      : '${DateFormat(t.year == n.year ? 'd MMM' : 'd MMM y').format(t)}, $time';
}

/// Why a file wasn't copied to Drive, in a few words.
String _fileError(String code) => switch (code) {
  'file_missing' => 'not in Airtable any more',
  'file_too_big' => 'over 60 MB',
  'drive_reconnect' ||
  'drive_not_connected' => 'Google Drive needs connecting again',
  'airtable_unreachable' => 'Airtable didn’t answer',
  _ => 'it is tried again',
};

class _ImportDialog extends ConsumerStatefulWidget {
  const _ImportDialog({required this.table});
  final GridTable table;

  @override
  ConsumerState<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends ConsumerState<_ImportDialog> {
  bool _asking = false;
  String? _error;

  /// Looks again while a copy that was asked for is on its way.
  Timer? _look;
  int _looks = 0;

  @override
  void dispose() {
    _look?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    setState(() {
      _asking = true;
      _error = null;
    });
    try {
      await ref.read(gridServiceProvider).importNow(widget.table.id);
      ref.invalidate(gridImportStatusProvider);
      await ref.read(gridImportStatusProvider.future);
      _looks = 0;
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  void _follow(GridImportStatus? s) {
    if (s?.waiting != true || _look != null || _looks >= 20) return;
    _look = Timer(const Duration(seconds: 10), () async {
      _looks++;
      ref.invalidate(gridImportStatusProvider);
      GridImportStatus? now;
      try {
        now = (await ref.read(
          gridImportStatusProvider.future,
        ))[widget.table.id];
      } catch (_) {
        // Shown by the dialog; looks again when it's back.
      }
      _look = null;
      if (!mounted) return;
      // Done: the table behind the dialog shows what's new.
      if (now != null && !now.waiting) {
        ref.read(gridDataProvider(widget.table.id).notifier).refresh().ignore();
      }
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final async = ref.watch(gridImportStatusProvider);
    final s = async.value?[widget.table.id];
    _follow(s);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final number = NumberFormat.decimalPattern('en');

    final Widget body;
    if (s == null) {
      body = async.hasError
          ? PanelEmpty(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t read how the copy is doing',
              message: describeGridError(async.error!),
              actions: [
                ('Try again', () => ref.invalidate(gridImportStatusProvider)),
              ],
            )
          : const Skeleton(lines: 4);
    } else {
      final data = gridDataShown(ref.watch(gridDataProvider(widget.table.id)));
      final days = s.cleanDays.clamp(0, gridCleanDaysNeeded);
      final different = s.differences ?? 0;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'This table is in Airtable and here. What is changed in one goes '
            'to the other. Every night all of it is copied again and '
            'compared, cell by cell.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          GridFacts([
            (
              'Last copied',
              s.copiedAt == null ? 'Not yet' : gridWhen(s.copiedAt!),
            ),
            if (s.records != null)
              ('Records compared', number.format(s.records)),
            if (s.cells != null) ('Cells compared', number.format(s.cells)),
            if (s.differences != null)
              (
                'Differences',
                different == 0 ? 'None' : number.format(different),
              ),
            if (s.files > 0)
              (
                'Files in Google Drive',
                '${number.format(s.files - s.filesLeft)} of '
                    '${number.format(s.files)}',
              ),
          ]),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Days in a row without a difference',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              Text(
                '$days of $gridCleanDaysNeeded',
                style: Dt.tab(theme.textTheme.bodyMedium!)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(Dt.rPill),
            child: LinearProgressIndicator(
              value: days / gridCleanDaysNeeded,
              minHeight: 6,
              color: c.positiveFg,
              backgroundColor: c.neutralBg,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'After $gridCleanDaysNeeded, the table is ready to move from '
            'Airtable to the app.',
            style: muted,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppButton(
              'Move it to the app',
              key: const ValueKey('grid-import-move'),
              icon: Icons.drive_file_move_outline,
              onPressed: () {
                final nav = Navigator.of(context);
                nav.pop();
                showGridMove(nav.context, widget.table);
              },
            ),
          ),
          if (s.error != null) ...[
            const SizedBox(height: 14),
            NoticeBox(
              title: 'The last copy didn’t work',
              message: describeGridImportError(s.error!),
            ),
          ],
          if (s.sample.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('What differed', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final x in s.sample)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${switch (data?.rowByRec[x.rec]) {
                    final r? => const GridWords().name(data!, r),
                    _ => x.rec,
                  }} · ${x.column}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
          if (s.filesLeft > 0) ...[
            const SizedBox(height: 14),
            Text(
              s.drive
                  ? 'The other files are copied a few at a time. Until then '
                        'they open from Airtable.'
                  : 'Files are copied once Google Drive is connected in '
                        'Settings › Connections. Until then they open from '
                        'Airtable.',
              key: const ValueKey('grid-import-files'),
              style: muted,
            ),
          ],
          if (s.filesFailed.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Files not copied yet', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final x in s.filesFailed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${switch (data?.rowByRec[x.rec]) {
                    final r? => '${const GridWords().name(data!, r)} · ',
                    _ => '',
                  }}${x.name}: ${_fileError(x.error)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ],
        ],
      );
    }
    final waiting = s?.waiting ?? false;
    return AppDialog(
      key: const ValueKey('grid-import-dialog'),
      title: Text('${widget.table.name} in Airtable'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: body)),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
        FilledButton.icon(
          key: const ValueKey('grid-import-now'),
          onPressed: s == null || waiting || _asking ? null : _copy,
          icon: waiting || _asking
              ? const LogoLoading(size: 14)
              : const Icon(Icons.sync, size: 16),
          label: Text(waiting ? 'Copying soon…' : 'Copy again now'),
        ),
      ],
    );
  }
}

/// What there is to know about a copy: a label and its value on each line.
class GridFacts extends StatelessWidget {
  const GridFacts(this.facts, {super.key});

  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (label, value)) in facts.indexed)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: i == 0
                  ? null
                  : Border(top: BorderSide(color: c.borderSubtle)),
            ),
            // Large text on a small phone: the value under its label.
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                Text(label, style: theme.textTheme.bodyMedium),
                Text(
                  value,
                  style: Dt.tab(theme.textTheme.bodyMedium!)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
