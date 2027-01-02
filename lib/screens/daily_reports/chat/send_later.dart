import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../database/fast_dates.dart' show midnightOf;
import '../../../l10n/words.dart';
import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart';
import '../../../services/cloud/cloud_api.dart' show CloudException;
import '../../../services/inbox_service.dart';
import '../../../widgets/motion.dart' show Skeleton;
import '../../../widgets/parts/parts.dart';
import '../../../widgets/phone_bits.dart';
import 'chat_shared_card.dart' show sharedTitle;
import 'chat_style.dart' show sharedName;
import '../../../models/dates.dart';

/// "today at 17:00", "tomorrow at 08:00", "Monday 4 January at 08:00".
String timeWords(DateTime at, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final time = Dates.time.format(at);
  if (DateUtils.isSameDay(at, n)) return 'today at $time';
  if (DateUtils.isSameDay(at, DateTime(n.year, n.month, n.day + 1))) {
    return 'tomorrow at $time';
  }
  return '${DateFormat(at.year == n.year ? 'EEEE d MMMM' : 'EEEE d MMMM y').format(at)} at $time';
}

/// Times offered to send at, from [now]: each with what it's called.
List<(String, DateTime)> sendTimes(DateTime now) {
  DateTime at(int days, int hour) =>
      DateTime(now.year, now.month, now.day + days, hour);
  final toMonday = 8 - now.weekday;
  return [
    ('In an hour', now.add(const Duration(hours: 1))),
    if (now.hour < 13) ('This afternoon', at(0, 14)),
    if (now.hour < 16) ('At the end of the day', at(0, 17)),
    ('Tomorrow morning', at(1, 8)),
    if (toMonday > 1) ('Monday morning', at(toMonday, 8)),
  ];
}

/// Asks for a time from now on: one of [times], or any day and time. Null:
/// cancelled.
Future<DateTime?> pickTimeAhead(
  BuildContext context, {
  required String title,
  required List<(String, DateTime)> times,
  String? text,
}) => showAppWindow<DateTime>(
  context: context,
  width: WindowWidth.small,
  builder: (context) => AppWindow(
    key: const ValueKey('time-ahead'),
    title: title,
    width: WindowWidth.small,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (text != null) ...[
          Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.clarity.textMuted),
          ),
          const SizedBox(height: Dt.s12),
        ],
        AppRows(
          children: [
            for (final (i, (name, at)) in times.indexed)
              AppListRow(
                key: ValueKey('time-ahead-$i'),
                title: tr(name),
                second: timeWords(at),
                leading: Icon(
                  AppIcons.time,
                  size: context.sizes.icon,
                  color: context.clarity.textSecondary,
                ),
                onTap: () => Navigator.of(context).pop(at),
              ),
            AppListRow(
              key: const ValueKey('time-ahead-other'),
              title: tr('Another day and time'),
              leading: Icon(
                AppIcons.date,
                size: context.sizes.icon,
                color: context.clarity.textSecondary,
              ),
              onTap: () async {
                final at = await _other(context);
                if (at != null && context.mounted) {
                  Navigator.of(context).pop(at);
                }
              },
            ),
          ],
        ),
      ],
    ),
  ),
);

Future<DateTime?> _other(BuildContext context) async {
  final now = DateTime.now();
  final day = await showDatePicker(
    context: context,
    firstDate: midnightOf(now),
    lastDate: DateTime(now.year + 1, now.month, now.day - 1),
    initialDate: now,
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: (now.hour + 1) % 24, minute: 0),
  );
  if (time == null) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  // (A time that has gone by today is said by the online database.)
  return at;
}

/// What a message that waits says, in a line.
String laterWords(LaterMessage m) => [
  if (m.card case final card?) '${sharedName(card)}: ${sharedTitle(card)}',
  for (final f in m.files) f.isVoice ? 'Voice message' : f.name,
  if (m.body.trim().isNotEmpty) m.body.replaceAll(RegExp(r'\s+'), ' ').trim(),
].join(' · ');

/// The messages this person has waiting in a chat: another time, now, or
/// never. True: something changed.
Future<bool> showLater(
  BuildContext context, {
  required InboxService service,
  required int chat,
}) async {
  var changed = false;
  await showAppWindow<void>(
    context: context,
    width: WindowWidth.small,
    builder: (_) => _LaterWindow(
      service: service,
      chat: chat,
      onChanged: () => changed = true,
    ),
  );
  return changed;
}

class _LaterWindow extends StatefulWidget {
  const _LaterWindow({
    required this.service,
    required this.chat,
    required this.onChanged,
  });

  final InboxService service;
  final int chat;
  final VoidCallback onChanged;

  @override
  State<_LaterWindow> createState() => _LaterWindowState();
}

class _LaterWindowState extends State<_LaterWindow> {
  List<LaterMessage>? _all;
  String? _problem;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _run(() => widget.service.later(widget.chat), change: false);
  }

  Future<void> _run(
    Future<List<LaterMessage>> Function() what, {
    bool change = true,
  }) async {
    if (_working) return;
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      final all = await what();
      if (change) widget.onChanged();
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _problem = describeInboxError(e));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _time(LaterMessage m) async {
    final at = await pickTimeAhead(
      context,
      title: 'Send it when?',
      times: sendTimes(DateTime.now()),
    );
    if (at != null && mounted) {
      await _run(() => widget.service.laterAt(m.id, at));
    }
  }

  Future<void> _drop(LaterMessage m) async {
    final sure = await askToDelete(
      context,
      title: 'Delete this message?',
      what: 'It hasn’t been sent, and never will be.',
      action: 'Delete message',
    );
    if (sure && mounted) {
      await _run(() => widget.service.laterNow(m.id, drop: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    return AppWindow(
      key: const ValueKey('later-window'),
      title: 'To be sent later',
      width: WindowWidth.small,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_problem case final problem?) ...[
            AppNote(
              title: problem,
              tone: Tone.red,
              action: all != null
                  ? null
                  : AppButton(
                      'Try again',
                      size: ButtonSize.small,
                      onPressed: () => _run(
                        () => widget.service.later(widget.chat),
                        change: false,
                      ),
                    ),
            ),
            const SizedBox(height: Dt.s12),
          ],
          if (all == null && _problem == null)
            const Skeleton(lines: 2)
          else if (all != null && all.isEmpty)
            const EmptyMessage(
              icon: AppIcons.time,
              title: 'Nothing waits here',
              text: 'Write a message, then press + and Send later.',
              compact: true,
            )
          else if (all != null)
            AppRows(
              children: [
                for (final m in all)
                  AppListRow(
                    key: ValueKey('later-${m.id}'),
                    leading: Icon(
                      m.problem == null ? AppIcons.time : AppIcons.problem,
                      size: context.sizes.icon,
                      color: m.problem == null
                          ? context.clarity.textSecondary
                          : context.clarity.tone(Tone.red).fg,
                    ),
                    title: laterWords(m),
                    second: m.problem == null
                        ? 'Goes ${timeWords(m.at)}'
                        : 'Didn’t go: ${describeInboxError(CloudException(m.problem!))}',
                    actions: [
                      PhoneMoreMenu(
                        key: ValueKey('later-more-${m.id}'),
                        items: [
                          (
                            key: ValueKey('later-now-${m.id}'),
                            icon: AppIcons.send,
                            label: 'Send it now',
                            onTap: () =>
                                _run(() => widget.service.laterNow(m.id)),
                          ),
                          (
                            key: ValueKey('later-time-${m.id}'),
                            icon: AppIcons.time,
                            label: 'Another time',
                            onTap: () => _time(m),
                          ),
                          (
                            key: ValueKey('later-drop-${m.id}'),
                            icon: AppIcons.delete,
                            label: 'Delete',
                            onTap: () => _drop(m),
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
