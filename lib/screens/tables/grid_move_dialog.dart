import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/grid_tables.dart';
import '../../services/grid_view_config.dart';
import '../../widgets/parts/parts.dart';
import 'grid_import_dialog.dart';

/// Admins: moves [table] from Airtable to the app, says what still keeps it
/// from that, and once it's moved, how it goes and the way back.
Future<void> showGridMove(BuildContext context, GridTable table) =>
    showAppWindow<void>(
      context: context,
      width: WindowWidth.medium,
      builder: (_) => _MoveWindow(table: table),
    );

/// What keeps a table where it is, in plain words.
String gridMoveBlock(String code, int n) => switch (code) {
  'days' =>
    n == 1
        ? 'Needs one more night without a difference'
        : 'Needs $n more nights without a difference',
  'copy' => 'The last copy from Airtable didn’t work',
  'columns' =>
    n == 1
        ? 'Has a field only Airtable can work out'
        : 'Has $n fields only Airtable can work out',
  'files' =>
    n == 1
        ? 'One file isn’t in Google Drive yet'
        : '$n files aren’t in Google Drive yet',
  'drive' => 'Has files, and Google Drive isn’t connected yet',
  'late' => 'The month to move it back is over',
  'waiting' =>
    n == 1
        ? 'One record hasn’t been sent to Airtable yet'
        : '$n records haven’t been sent to Airtable yet',
  'differences' =>
    n == 1
        ? 'One thing differs from Airtable'
        : '$n things differ from Airtable',
  'compare' => 'The last comparison with Airtable didn’t work',
  'new_columns' =>
    n == 1
        ? 'One field was added here and isn’t in Airtable'
        : '$n fields were added here and aren’t in Airtable',
  'new_files' => 'Files were changed here and aren’t in Airtable',
  _ => 'It isn’t ready yet',
};

class _MoveWindow extends ConsumerStatefulWidget {
  const _MoveWindow({required this.table});
  final GridTable table;

  @override
  ConsumerState<_MoveWindow> createState() => _MoveWindowState();
}

class _MoveWindowState extends ConsumerState<_MoveWindow> {
  static const _every = Duration(seconds: 10);

  /// Reading Airtable takes minutes at most; after these it gives up.
  static const _tries = 60;

  bool _told = false;

  /// Showing what moving it back means.
  bool _back = false;
  bool _working = false;
  String? _error;
  Timer? _again;
  int _tried = 0;

  int get _id => widget.table.id;

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _move(GridMove m, {required bool back}) async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final done = await ref.read(gridServiceProvider).move(_id, [
        for (final t in m.group) t.id,
      ], back: back);
      if (!mounted) return;
      if (!done) {
        // Airtable is read first: asked again until that's done.
        if (++_tried >= _tries) {
          setState(() {
            _working = false;
            _tried = 0;
            _error =
                'Airtable is taking long. Nothing was moved. Try again '
                'later.';
          });
          return;
        }
        _again = Timer(_every, () => _move(m, back: back));
        return;
      }
      setState(() {
        _working = false;
        _back = false;
        _told = false;
        _tried = 0;
      });
      ref
        ..invalidate(gridTablesProvider)
        ..invalidate(gridMovesProvider)
        ..invalidate(gridImportStatusProvider)
        ..invalidate(gridMoveProvider(_id));
      for (final t in m.group) {
        if (ref.exists(gridDataProvider(t.id))) {
          ref.read(gridDataProvider(t.id).notifier).refresh().ignore();
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _tried = 0;
        _error = describeGridError(e);
      });
      ref.invalidate(gridMoveProvider(_id));
    }
  }

  Future<void> _compare() async {
    setState(() => _error = null);
    try {
      await ref.read(gridServiceProvider).moveCheck(_id);
      ref.invalidate(gridMoveProvider(_id));
    } catch (e) {
      if (mounted) setState(() => _error = describeGridError(e));
    }
  }

  /// Looks again while Airtable is being compared.
  void _follow(GridMove? m) {
    if (m == null || !m.checking || _working || (_again?.isActive ?? false)) {
      return;
    }
    _again = Timer(_every, () {
      if (mounted) {
        ref
          ..invalidate(gridMoveProvider(_id))
          ..invalidate(gridMovesProvider);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(gridMoveProvider(_id));
    final m = async.value;
    _follow(m);
    final name = widget.table.name;
    final title = m == null || (!m.moved)
        ? 'Move $name to the app'
        : _back
        ? 'Move $name back to Airtable'
        : '$name was moved to the app';
    final Widget body;
    Widget? main, extra;
    if (m == null) {
      body = async.hasError
          ? LoadFailed(
              describeGridError(async.error!),
              onRetry: () async => ref.invalidate(gridMoveProvider(_id)),
            )
          : const AppLoading();
    } else if (!m.moved || _back) {
      body = _before(m);
      final ready = m.blocks.isEmpty && _told;
      main = AppButton(
        _back ? 'Move it back' : 'Move to the app',
        key: const ValueKey('grid-move-go'),
        kind: ButtonKind.main,
        working: _working,
        whyOff: m.blocks.isNotEmpty
            ? 'It isn’t ready yet'
            : !_told
            ? 'Tick the box first'
            : null,
        onPressed: ready && !_working ? () => _move(m, back: _back) : null,
      );
    } else {
      body = _after(m);
      extra = AppButton(
        'Move it back',
        key: const ValueKey('grid-move-back'),
        kind: ButtonKind.quiet,
        onPressed: () => setState(() {
          _back = true;
          _told = false;
          _error = null;
        }),
      );
      main = AppButton(
        m.checking ? 'Comparing soon…' : 'Compare again',
        key: const ValueKey('grid-move-check'),
        kind: ButtonKind.main,
        onPressed: m.checking ? null : _compare,
      );
    }
    return AppWindow(
      key: const ValueKey('grid-move-window'),
      title: title,
      main: main,
      extra: extra,
      cancel: m != null && m.moved && !_back ? 'Close' : 'Cancel',
      onClose: _back && !_working ? () => setState(() => _back = false) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          body,
          if (_working) ...[
            const SizedBox(height: Dt.s16),
            const AppNote(
              key: ValueKey('grid-move-working'),
              title: 'Reading Airtable one last time',
              text: 'This can take a few minutes. Keep this window open.',
            ),
          ],
          if (_error case final e?) ...[
            const SizedBox(height: Dt.s16),
            AppNote(title: 'That didn’t work', text: e, tone: Tone.red),
          ],
        ],
      ),
    );
  }

  /// Before it's moved, there or back: what that means, or what's missing.
  Widget _before(GridMove m) {
    final day = DateFormat('d MMMM');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _back
              ? 'Airtable is in charge of this table again. It can still be '
                    'changed in both.'
              : 'The app is in charge of this table from then on, and nobody '
                    'needs Airtable for it.',
        ),
        if (m.group.length > 1) ...[
          const SizedBox(height: Dt.s16),
          const GroupHeading('Linked, so they move together'),
          const SizedBox(height: Dt.s8),
          AppRows(
            children: [
              for (final t in m.group)
                AppListRow(
                  title: t.name,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
            ],
          ),
        ],
        const SizedBox(height: Dt.s16),
        if (m.blocks.isNotEmpty)
          AppNote(
            key: const ValueKey('grid-move-blocks'),
            title: 'Not ready yet',
            text: [
              for (final b in m.blocks)
                m.group.length > 1
                    ? '${b.table}: ${gridMoveBlock(b.code, b.n)}.'
                    : '${gridMoveBlock(b.code, b.n)}.',
            ].join('\n'),
            tone: Tone.amber,
          )
        else ...[
          for (final (icon, text) in [
            (
              Icons.inventory_2_outlined,
              'A full copy of the table is kept first.',
            ),
            if (_back)
              (
                Icons.restore_rounded,
                'Records deleted here are still in Airtable, so they come '
                    'back.',
              )
            else ...[
              (
                Icons.north_east_rounded,
                'For a month, what changes here is also sent to Airtable. '
                    'Nothing is deleted there.',
              ),
              (
                Icons.edit_off_outlined,
                'What someone types in Airtable no longer comes here.'
                    '${switch (m.changedThere) {
                      final t? => ' Last change there: ${day.format(t)}.',
                      _ => '',
                    }}',
              ),
              (Icons.undo_rounded, 'Within that month you can move it back.'),
            ],
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: Dt.s12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 18, color: context.clarity.textMuted),
                  const SizedBox(width: Dt.s12),
                  Expanded(child: Text(text)),
                ],
              ),
            ),
          TickLine(
            _back
                ? 'The team knows it’s in Airtable again'
                : 'The team knows to stop using Airtable for this',
            key: const ValueKey('grid-move-told'),
            on: _told,
            onChanged: _working ? null : (on) => setState(() => _told = on),
          ),
        ],
      ],
    );
  }

  /// Since it was moved: what's sent, and whether the two still agree.
  Widget _after(GridMove m) {
    final number = NumberFormat.decimalPattern('en');
    final day = DateFormat('d MMMM');
    final data = gridDataShown(ref.watch(gridDataProvider(_id)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridFacts([
          if (m.at case final t?)
            ('Moved', '${gridWhen(t)}${m.who.isEmpty ? '' : ' by ${m.who}'}'),
          if (m.until case final t?) ('Sent to Airtable until', day.format(t)),
          (
            'Waiting to be sent',
            m.waiting == 0 ? 'Nothing' : number.format(m.waiting),
          ),
          ('Records in the copy that is kept', number.format(m.kept)),
          (
            'Last compared',
            m.checkedAt == null ? 'Not yet' : gridWhen(m.checkedAt!),
          ),
          if (m.differences case final n?)
            ('Differences', n == 0 ? 'None' : number.format(n)),
        ]),
        if (m.error ?? m.checkError case final e?) ...[
          const SizedBox(height: Dt.s16),
          AppNote(
            title: m.error != null
                ? 'Sending to Airtable stopped for now'
                : 'The last comparison didn’t work',
            text: '${describeGridImportError(e)} Nothing is lost here.',
            tone: Tone.amber,
          ),
        ],
        if (m.refused > 0) ...[
          const SizedBox(height: Dt.s16),
          AppNote(
            title: m.refused == 1
                ? 'Airtable didn’t take one record'
                : 'Airtable didn’t take ${m.refused} records',
            text:
                'They are safe here, and tried again tomorrow or when they '
                'change.',
            tone: Tone.amber,
          ),
        ],
        if (m.sample.isNotEmpty) ...[
          const SizedBox(height: Dt.s16),
          const GroupHeading('What differs'),
          const SizedBox(height: Dt.s8),
          for (final x in m.sample)
            Padding(
              padding: const EdgeInsets.only(bottom: Dt.s4),
              child: Text(
                '${switch (data?.rowByRec[x.rec]) {
                  final r? => const GridWords().name(data!, r),
                  _ => x.rec,
                }} · ${x.column}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: Dt.s4),
          Text(
            'Someone may still be typing in Airtable. The app keeps what it '
            'has: copy over what is right.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.clarity.textMuted),
          ),
        ],
      ],
    );
  }
}
