import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/inbox_service.dart';
import '../../widgets/panels.dart';
import '../../widgets/motion.dart' show Skeleton;
import '../../widgets/parts/parts.dart';

/// Settings › Data › Room for chat files (admins): how much the photos and
/// files of the Inbox take, and clearing old ones.
class ChatStorageSection extends ConsumerStatefulWidget {
  const ChatStorageSection({super.key});

  @override
  ConsumerState<ChatStorageSection> createState() => _ChatStorageSectionState();
}

class _ChatStorageSectionState extends ConsumerState<ChatStorageSection> {
  /// Files older than so many months are being cleared.
  int? _clearing;
  String? _problem;
  String? _done;

  static String _age(int months) => months == 12 ? 'a year' : '$months months';

  static String _files(int n) => '$n ${n == 1 ? 'file' : 'files'}';

  /// Why files aren't moving, from the job's word for it.
  static String _why(String word) => switch (word) {
    'refused' =>
      'It refused them. Check at the storage that the key still works and '
          'that no limit is reached. Nothing is lost: new files stay here '
          'until then.',
    'no_bucket' =>
      'The bucket wasn’t found. Check its name at the storage. Nothing is '
          'lost: new files stay here until then.',
    'not_set_up' =>
      'It isn’t set up yet. Nothing is lost: new files stay here until then.',
    _ =>
      'It couldn’t be reached the last time. The app tries again every few '
          'minutes, and new files stay here until then.',
  };

  Future<void> _clear(({int months, int size, int files}) old) async {
    final sure = await askToDelete(
      context,
      title: 'Clear chat files older than ${_age(old.months)}?',
      what:
          '${_files(old.files)} (${ReportFile.sizeWords(old.size)}) are '
          'deleted for everyone, for good: photos, documents and voice '
          'messages. The messages stay and say what was there.',
      action: 'Clear ${_files(old.files)}',
    );
    if (!sure || !mounted) return;
    setState(() {
      _clearing = old.months;
      _problem = _done = null;
    });
    try {
      await ref.read(inboxServiceProvider).clearStorage(old.months);
      if (!mounted) return;
      ref.invalidate(inboxStorageProvider);
      setState(() => _done = 'Cleared ${ReportFile.sizeWords(old.size)}');
    } catch (e) {
      if (mounted) setState(() => _problem = describeInboxError(e));
    } finally {
      if (mounted) setState(() => _clearing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final asked = ref.watch(inboxStorageProvider);
    final s = asked.value;
    final Widget body;
    if (s == null) {
      body = asked.hasError && !asked.isLoading
          ? AppNote(
              title: 'Couldn’t load this',
              text: describeInboxError(asked.error!),
              tone: Tone.red,
              action: AppButton(
                'Try again',
                size: ButtonSize.small,
                onPressed: () => ref.invalidate(inboxStorageProvider),
              ),
            )
          : const Skeleton(lines: 2);
    } else {
      final other = s.used - s.photos - s.voice;
      final old = [
        for (final o in s.old)
          if (o.files > 0) o,
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (s.part >= .9) ...[
            AppNote(
              key: const ValueKey('chat-storage-full'),
              tone: Tone.amber,
              title: s.left == 0
                  ? 'No room left for chat files'
                  : 'Nearly full: ${ReportFile.sizeWords(s.left)} left',
              text:
                  'When it’s full, no one can send photos or files in the '
                  'Inbox. Clear old ones to make room.',
            ),
            const SizedBox(height: Dt.s16),
          ],
          ProgressLine(
            'Used',
            key: const ValueKey('chat-storage-used'),
            value: s.used,
            of: s.limit,
            says:
                '${ReportFile.sizeWords(s.used)} of '
                '${ReportFile.sizeWords(s.limit)}',
          ),
          const SizedBox(height: Dt.s8),
          Text(
            s.files == 0
                ? 'No files in the chats yet.'
                : [
                    _files(s.files),
                    if (s.photos > 0)
                      'photos ${ReportFile.sizeWords(s.photos)}',
                    if (s.voice > 0)
                      'voice messages ${ReportFile.sizeWords(s.voice)}',
                    if (other > 0) 'documents ${ReportFile.sizeWords(other)}',
                  ].join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
          if (s.away case final away?) ...[
            const SizedBox(height: Dt.s4),
            Text(
              away.files == 0
                  ? 'Files move to the file storage a few minutes after '
                        'they’re sent, and then take no room here.'
                  : '${_files(away.files)} from chats, tasks and forms '
                        '(${ReportFile.sizeWords(away.size)}) are in the file '
                        'storage and take no room here.',
              key: const ValueKey('chat-storage-away'),
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
            if (away.problem case final word?) ...[
              const SizedBox(height: Dt.s12),
              AppNote(
                key: const ValueKey('chat-storage-stopped'),
                tone: Tone.amber,
                title: 'Files aren’t moving to the file storage',
                text: _why(word),
              ),
            ],
          ],
          if (_problem case final problem?) ...[
            const SizedBox(height: Dt.s12),
            AppNote(title: problem, tone: Tone.red),
          ],
          if (_done case final done?) ...[
            const SizedBox(height: Dt.s12),
            AppNote(
              key: const ValueKey('chat-storage-done'),
              title: done,
              tone: Tone.green,
            ),
          ],
          if (old.isNotEmpty) ...[
            const SizedBox(height: Dt.s16),
            AppRows(
              children: [
                for (final o in old)
                  AppListRow(
                    key: ValueKey('chat-storage-old-${o.months}'),
                    title: 'Older than ${_age(o.months)}',
                    second:
                        '${_files(o.files)} · ${ReportFile.sizeWords(o.size)}',
                    button: AppButton(
                      'Clear',
                      key: ValueKey('chat-storage-clear-${o.months}'),
                      kind: ButtonKind.delete,
                      size: ButtonSize.small,
                      working: _clearing == o.months,
                      onPressed: _clearing == null ? () => _clear(o) : null,
                    ),
                  ),
              ],
            ),
          ],
        ],
      );
    }
    return AppPanel(
      key: const ValueKey('chat-storage-section'),
      title: 'Room for chat files',
      icon: Icons.sd_storage_outlined,
      subtitle:
          'Photos, documents and voice messages sent in the Inbox share '
          'this room.',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: body,
      ),
    );
  }
}
