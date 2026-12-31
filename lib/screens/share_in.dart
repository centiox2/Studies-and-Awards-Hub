import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/words.dart';
import '../design/app_theme.dart';
import '../services/app_links.dart';
import '../services/daily_reports_service.dart';
import '../services/converter/converter_state.dart';
import '../services/handed_over.dart';
import '../services/share_receiver.dart';
import '../state/app_state.dart';
import '../state/mobile_navigation.dart';
import '../widgets/parts/parts.dart';
import 'converter/converter_screen.dart' show converterEndings;
import 'daily_reports/chat/chat_source.dart' show draftKeyOf;
import 'daily_reports/chat/forward_dialog.dart';
import 'daily_reports/report_editor.dart' show reportSnack, showReportEditor;
import 'daily_reports/task_detail.dart' show showReportDetails;
import 'inbox/pick_things.dart' show PickIcon;
import 'open_link.dart';
import 'revenue/scan_payments.dart' show isPhotoFile;
import 'todo/quick_todo.dart' show showQuickTodo;
import 'tools/tools_view.dart';

/// Where something shared into the app can go.
enum ShareGoes {
  chat('A chat', 'To a colleague or a group', Icons.forum_outlined, Tone.blue),
  task('A task', 'A new one, or one there is', AppIcons.task, Tone.purple),
  todo('Your to-do', 'As something to do', Icons.checklist, Tone.neutral),
  converter(
    'The converter',
    'To make a PDF of it, make it smaller…',
    Icons.transform,
    Tone.green,
  ),
  revenue(
    'Revenue',
    'The payments in it are read',
    Icons.payments_outlined,
    Tone.amber,
  );

  const ShareGoes(this.label, this.about, this.icon, this.tone);
  final String label;
  final String about;
  final IconData icon;
  final Tone tone;
}

/// The places [items] can go for someone with [tabs].
List<ShareGoes> sharePlaces(
  SharedItems items, {
  required Set<AppTab> tabs,
  required bool revenue,
}) {
  final files = items.files;
  bool converts(SharedFile f) =>
      converterEndings.contains(f.name.split('.').last.toLowerCase());
  return [
    if (tabs.contains(AppTab.inbox)) ShareGoes.chat,
    if (tabs.contains(AppTab.dailyReports)) ShareGoes.task,
    if (files.isEmpty && tabs.contains(AppTab.todo)) ShareGoes.todo,
    if (files.isNotEmpty &&
        files.every(converts) &&
        tabs.contains(AppTab.converter))
      ShareGoes.converter,
    if (revenue && files.every((f) => isPhotoFile(f.path))) ShareGoes.revenue,
  ];
}

/// Text as a task: its first line, and the rest as details.
(String, String) sharedAsTask(String text) {
  final words = text.trim();
  final line = words.split('\n').first.trim();
  return line.length <= 120
      ? (line, words == line ? '' : words)
      : ('${line.characters.take(117)}…', words);
}

/// Asks where [items] go, and takes them there. The copies of the files
/// are deleted once they've been read.
Future<void> takeShared(
  BuildContext context,
  WidgetRef ref,
  SharedItems items, {
  required bool revenue,
  required Future<void> Function() toRevenue,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  // (Revenue reads the photos where they are.)
  var kept = false;
  try {
    final left = items.leftOut;
    if (left > 0) {
      reportSnack(
        messenger,
        '${left == 1 ? 'One file' : '$left files'} couldn’t be taken: too big '
        '(over 50 MB), too many at once, or not readable.',
      );
    }
    if (items.files.isEmpty && items.text == null) return;
    final places = sharePlaces(
      items,
      tabs: ref.read(availableAppTabsProvider).toSet(),
      revenue: revenue,
    );
    if (places.isEmpty) {
      reportSnack(messenger, 'There’s no page of yours this can go to.');
      return;
    }
    final to = await showAppWindow<ShareGoes>(
      context: context,
      width: WindowWidth.small,
      builder: (_) => _ShareWindow(items: items, places: places),
    );
    if (to == null || !context.mounted) return;
    switch (to) {
      case ShareGoes.chat:
        final chat = await pickChat(context, title: 'Send it to');
        if (chat == null || !context.mounted) return;
        final files = await _read(items, messenger);
        if (!context.mounted) return;
        ref
            .read(handedOverProvider.notifier)
            .give(draftKeyOf(chat: chat.id), items.text ?? '', files);
        await openAppLink(context, ref, AppLink.chat(chat.id));
      case ShareGoes.task:
        await _toTask(context, ref, items, messenger);
      case ShareGoes.todo:
        final (title, notes) = sharedAsTask(items.text!);
        await showQuickTodo(context, title: title, notes: notes);
      case ShareGoes.converter:
        final files = [
          for (final f in items.files)
            (
              name: f.name,
              path: null,
              size: await sharedSize(f),
              read: () => readShared(f),
            ),
        ];
        if (!context.mounted) return;
        openTool(ref, ToolsView.converter);
        await ref.read(converterProvider.notifier).add(files);
      case ShareGoes.revenue:
        kept = true;
        await toRevenue();
    }
  } catch (e) {
    reportSnack(messenger, describeReportError(e));
  } finally {
    if (!kept) await deleteSharedCopies(items.paths);
  }
}

/// The files themselves; those too big to send are left out, and said.
Future<List<(String, Uint8List)>> _read(
  SharedItems items,
  ScaffoldMessengerState messenger,
) async {
  final files = <(String, Uint8List)>[];
  final problems = <String>[];
  for (final f in items.files) {
    try {
      if (await sharedSize(f) > ReportFile.maxDriveBytes) {
        problems.add('${f.name} is too big to send.');
      } else {
        files.add((f.name, await readShared(f)));
      }
    } catch (_) {
      problems.add('${f.name} couldn’t be read.');
    }
  }
  if (problems.isNotEmpty) reportSnack(messenger, problems.join('\n'));
  return files;
}

Future<void> _toTask(
  BuildContext context,
  WidgetRef ref,
  SharedItems items,
  ScaffoldMessengerState messenger,
) async {
  final service = ref.read(dailyReportsProvider);
  final meta = ref.read(reportStartProvider)?.meta ?? await service.meta();
  if (!context.mounted) return;
  final picked = await pickTask(context, title: 'Which task?');
  if (picked == null || !context.mounted) return;
  final text = items.text;
  var task = picked.task;
  final fresh = task == null;
  if (task == null) {
    final (title, details) = text == null ? ('', '') : sharedAsTask(text);
    final made = await showReportEditor(
      context,
      meta: meta,
      title: title,
      details: details,
    );
    if (made == null || !context.mounted) return;
    task = made;
    if (items.files.isEmpty) {
      reportSnack(messenger, 'Added to Tasks');
      return;
    }
    if (task.id == null) {
      // Offline: it has no conversation to put them in yet.
      reportSnack(
        messenger,
        'The task is added when you’re online. Share the files again then.',
      );
      return;
    }
  }
  final files = await _read(items, messenger);
  if (!context.mounted) return;
  ref
      .read(handedOverProvider.notifier)
      .give(draftKeyOf(task: task.id), fresh ? '' : text ?? '', files);
  await showReportDetails(context, meta: meta, report: task, talk: true);
}

/// What was shared, and the places it can go.
class _ShareWindow extends StatelessWidget {
  const _ShareWindow({required this.items, required this.places});

  final SharedItems items;
  final List<ShareGoes> places;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = [for (final f in items.files) f.name];
    final more = names.length - 3;
    return AppWindow(
      key: const ValueKey('share-in'),
      title: 'Where should this go?',
      width: WindowWidth.small,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            names.isEmpty
                ? items.text!
                : [
                    ...names.take(more == 1 ? 4 : 3),
                    if (more > 1) 'and $more more',
                  ].join('\n'),
            key: const ValueKey('share-in-what'),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.clarity.textMuted,
            ),
          ),
          const SizedBox(height: Dt.s12),
          AppRows(
            children: [
              for (final p in places)
                AppListRow(
                  key: ValueKey('share-in-${p.name}'),
                  leading: PickIcon(p.icon, p.tone),
                  title: tr(p.label),
                  second: tr(p.about),
                  onTap: () => Navigator.of(context).pop(p),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
