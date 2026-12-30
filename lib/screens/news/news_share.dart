import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/news_service.dart';
import '../../services/todo_model.dart' show cutText;
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../daily_reports/report_editor.dart' show showReportEditor;
import '../inbox/share_things.dart';
import '../todo/quick_todo.dart' show showQuickTodo;

/// What an article becomes when it's shared to a task or a to-do: its
/// title, then where it's from and the link, so it can be opened later.
String newsShareNotes(NewsArticle a) => [
  a.title,
  if (a.source.isNotEmpty) 'Source: ${a.source}',
  a.url.toString(),
].join('\n');

/// "Add to…": the article as a personal to-do or a Daily reports task, with
/// its title and link filled in, or shared to a chat. Shows only what the signed-in
/// person has.
class NewsShareButton extends ConsumerWidget {
  const NewsShareButton({super.key, required this.article});

  final NewsArticle article;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabs = ref.watch(availableAppTabsProvider);
    final todo = tabs.contains(AppTab.todo);
    final task = tabs.contains(AppTab.dailyReports);
    final chat = tabs.contains(AppTab.inbox);
    if (!todo && !task && !chat) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      key: const ValueKey('news-share'),
      tooltip: 'Add to a to-do or a task, or share it',
      position: PopupMenuPosition.under,
      onSelected: (v) => switch (v) {
        'chat' => shareToChat(context, newsCard(article)),
        'todo' => _toTodo(context),
        _ => _toTask(context, ref),
      },
      itemBuilder: (_) => [
        if (chat)
          const PopupMenuItem(
            key: ValueKey('news-share-chat'),
            height: Dt.menuRow,
            value: 'chat',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.forum_outlined, size: 18),
              title: Text('A chat in the Inbox'),
            ),
          ),
        if (todo)
          const PopupMenuItem(
            key: ValueKey('news-share-todo'),
            height: Dt.menuRow,
            value: 'todo',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.checklist, size: 18),
              title: Text('My to-do'),
            ),
          ),
        if (task)
          const PopupMenuItem(
            key: ValueKey('news-share-task'),
            height: Dt.menuRow,
            value: 'task',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.assignment_outlined, size: 18),
              title: Text('A task in My week'),
            ),
          ),
      ],
      // Looks like the dialog's other outlined buttons.
      child: IgnorePointer(
        child: OutlinedButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.add_task, size: 18),
          label: const Text('Add to…'),
        ),
      ),
    );
  }

  Future<void> _toTodo(BuildContext context) => showQuickTodo(
    context,
    title: 'Read: ${article.title}',
    notes: newsShareNotes(article),
  );

  Future<void> _toTask(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    var meta = ref.read(reportStartProvider)?.meta;
    if (meta == null) {
      await ref.read(reportStartProvider.notifier).refresh();
      meta = ref.read(reportStartProvider)?.meta;
    }
    if (meta == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Couldn’t open your tasks. Check the internet.'),
        ),
      );
      return;
    }
    if (!context.mounted) return;
    final saved = await showReportEditor(
      context,
      meta: meta,
      title: cutText(article.title, 200),
      details: newsShareNotes(article),
    );
    if (saved == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          saved.isSubmitted
              ? 'Added to My week as done'
              : 'Added to your tasks',
        ),
        persist: false,
        action: SnackBarAction(
          key: const ValueKey('news-share-open'),
          label: 'Open',
          onPressed: () =>
              ref.read(appActionsProvider).selectTab(AppTab.dailyReports),
        ),
      ),
    );
  }
}
