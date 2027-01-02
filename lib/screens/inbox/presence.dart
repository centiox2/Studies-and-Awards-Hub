import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/inbox.dart';
import '../../services/inbox_service.dart';
import '../../widgets/motion.dart' show Skeleton;
import '../../widgets/parts/parts.dart';
import '../daily_reports/chat/send_later.dart' show pickTimeAhead;
import '../../l10n/words.dart';
import '../../models/dates.dart';

/// "With a client until 15:00", "Working from home until 4 January".
String statusWords(PersonStatus status, [DateTime? now]) {
  final until = status.until;
  if (until == null) return status.text;
  final n = now ?? DateTime.now();
  final at = DateUtils.isSameDay(until, n)
      ? Dates.time.format(until)
      : DateFormat(until.year == n.year ? 'd MMMM' : 'd MMMM y').format(until);
  return '${status.text} until $at';
}

/// "Online", "Last seen today at 14:05", "Last seen 4 January at 09:10".
String seenWords(DateTime at, [DateTime? now]) {
  final n = now ?? DateTime.now();
  // (The app says it's there about once a minute.)
  if (n.difference(at) < const Duration(seconds: 130)) return 'Online';
  final time = Dates.time.format(at);
  if (DateUtils.isSameDay(at, n)) return 'Last seen today at $time';
  if (DateUtils.isSameDay(at, DateTime(n.year, n.month, n.day - 1))) {
    return 'Last seen yesterday at $time';
  }
  return 'Last seen '
      '${DateFormat(at.year == n.year ? 'd MMMM' : 'd MMMM y').format(at)} '
      'at $time';
}

/// What this person is doing now, for the others to see, and whether they
/// see when this person was last here.
Future<void> showStatusWindow(BuildContext context) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (_) => const _StatusWindow(),
);

enum _Until {
  none('No end'),
  hour('In an hour'),
  day('End of the day'),
  other('Another time');

  const _Until(this.label);
  final String label;
}

class _StatusWindow extends ConsumerStatefulWidget {
  const _StatusWindow();

  @override
  ConsumerState<_StatusWindow> createState() => _StatusWindowState();
}

class _StatusWindowState extends ConsumerState<_StatusWindow> {
  static const _often = [
    'With a client',
    'In a meeting',
    'At lunch',
    'Working from home',
    'Out of the office',
  ];

  final _text = TextEditingController();
  _Until _until = _Until.none;
  DateTime? _at;
  bool _show = true;
  bool _hadStatus = false;
  bool _read = false;
  bool _working = false;
  String? _problem;
  String? _tooLong;

  InboxService get _service => ref.read(inboxServiceProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    try {
      final now = await _service.presence();
      if (!mounted) return;
      setState(() {
        _read = true;
        _hadStatus = now.status != null;
        _show = !now.hideSeen;
        _text.text = now.status?.text ?? '';
        _at = now.status?.until;
        _until = _at == null ? _Until.none : _Until.other;
      });
    } catch (e) {
      if (mounted) setState(() => _problem = describeInboxError(e));
    }
  }

  Future<void> _pick(_Until to) async {
    final now = DateTime.now();
    final evening = DateTime(now.year, now.month, now.day, 17);
    DateTime? at;
    switch (to) {
      case _Until.none:
        break;
      case _Until.hour:
        at = now.add(const Duration(hours: 1));
      case _Until.day:
        // Late already: until the day is over.
        at = now.isBefore(evening)
            ? evening
            : DateTime(now.year, now.month, now.day, 23, 59);
      case _Until.other:
        at = await pickTimeAhead(
          context,
          title: 'Until when?',
          times: [
            for (final hours in const [2, 3])
              ('In $hours hours', now.add(Duration(hours: hours))),
            ('Tomorrow morning', DateTime(now.year, now.month, now.day + 1, 8)),
          ],
        );
        if (at == null || !mounted) return;
    }
    setState(() {
      _until = to;
      _at = at;
      _problem = null;
    });
  }

  Future<void> _save({bool clear = false}) async {
    if (_working || !_read) return;
    final text = clear ? '' : _text.text.trim();
    if (text.length > 60) {
      setState(() => _tooLong = 'A status takes 60 letters at most.');
      return;
    }
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      await _service.setPresence(
        status: text,
        until: text.isEmpty ? null : _at,
        hideSeen: !_show,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _problem = describeInboxError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final words = _text.text.trim();
    return AppWindow(
      key: const ValueKey('status-window'),
      title: 'Your status',
      width: WindowWidth.small,
      extra: _hadStatus
          ? AppButton(
              'Clear status',
              key: const ValueKey('status-clear'),
              kind: ButtonKind.quiet,
              onPressed: _working ? null : () => _save(clear: true),
            )
          : null,
      main: AppButton(
        'Save',
        key: const ValueKey('status-save'),
        kind: ButtonKind.main,
        working: _working,
        onPressed: _read ? _save : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_problem case final problem?) ...[
            AppNote(
              title: problem,
              tone: Tone.red,
              action: _read
                  ? null
                  : AppButton(
                      'Try again',
                      size: ButtonSize.small,
                      onPressed: _load,
                    ),
            ),
            const SizedBox(height: Dt.s12),
          ],
          if (!_read)
            const Skeleton(lines: 3)
          else ...[
            AppTextField(
              'What are you doing?',
              key: const ValueKey('status-text'),
              controller: _text,
              optional: true,
              example: 'With a client',
              error: _tooLong,
              onChanged: (_) => setState(() => _tooLong = _problem = null),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: Dt.s8),
            Wrap(
              spacing: Dt.s6,
              runSpacing: Dt.s6,
              children: [
                for (final (i, s) in _often.indexed)
                  AppChip(
                    s,
                    key: ValueKey('status-often-$i'),
                    selected: words == s,
                    onTap: () => setState(() {
                      _tooLong = null;
                      _text.text = s;
                      _problem = null;
                    }),
                  ),
              ],
            ),
            if (words.isNotEmpty) ...[
              const SizedBox(height: Dt.s16),
              TrText('Until', style: theme.textTheme.labelMedium),
              const SizedBox(height: Dt.s8),
              Wrap(
                spacing: Dt.s6,
                runSpacing: Dt.s6,
                children: [
                  for (final u in _Until.values)
                    AppChip(
                      u.label,
                      key: ValueKey('status-until-${u.name}'),
                      selected: _until == u,
                      onTap: () => _pick(u),
                    ),
                ],
              ),
              const SizedBox(height: Dt.s8),
              Text(
                'Others see: ${statusWords(PersonStatus(words, until: _at))}',
                key: const ValueKey('status-says'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ],
            const SizedBox(height: Dt.s16),
            SwitchListTile(
              key: const ValueKey('status-seen'),
              contentPadding: EdgeInsets.zero,
              title: const TrText('Show when I was last here'),
              subtitle: const TrText(
                'Turned off, you don’t see when others were here either.',
              ),
              value: _show,
              onChanged: (v) => setState(() => _show = v),
            ),
          ],
        ],
      ),
    );
  }
}
