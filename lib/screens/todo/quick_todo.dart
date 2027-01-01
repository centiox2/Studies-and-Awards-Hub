import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/app_theme.dart';
import '../../services/alert_sound.dart';
import '../../services/app_links.dart' show AppLink;
import '../../services/desktop_alerts.dart';
import '../../services/phone_alerts.dart';
import '../../services/todo_service.dart';
import '../../state/app_state.dart';
import '../settings/notifications_section.dart' show todoRemindersOn;
import '../../state/app_visibility.dart';
import '../../state/mobile_navigation.dart';
import 'todo_editor.dart' show todoDayLabel;
import 'todo_send.dart' show canSendTodos;
import '../../services/spell_check.dart';
import '../../l10n/words.dart';
import '../../services/usage/usage.dart';

/// Adds a to-do from anywhere (the + in the top bar, the T key, a client's
/// card). [title] starts the box; [clientKey]/[clientName] link a client.
Future<void> showQuickTodo(
  BuildContext context, {
  String title = '',
  String? clientKey,
  String? clientName,
  String notes = '',
}) async {
  final ref = ProviderScope.containerOf(context, listen: false);
  if (!ref.read(availableAppTabsProvider).contains(AppTab.todo)) return;
  await Usage.form(
    'quick-todo',
    () => showAppDialog<void>(
      context: context,
      builder: (_) => _QuickTodo(
        title: title,
        clientKey: clientKey,
        clientName: clientName,
        notes: notes,
      ),
    ),
  );
}

class _QuickTodo extends ConsumerStatefulWidget {
  const _QuickTodo({
    required this.title,
    this.clientKey,
    this.clientName,
    this.notes = '',
  });
  final String title;

  /// Kept with the to-do (an article's link, say).
  final String notes;
  final String? clientKey;
  final String? clientName;

  @override
  ConsumerState<_QuickTodo> createState() => _QuickTodoState();
}

class _QuickTodoState extends ConsumerState<_QuickTodo> {
  late final _text = TextEditingController(text: widget.title);

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// What the line means. The words it opened with (an article's title, a
  /// message) are only words: "Visa rules change on Monday" isn't a day.
  TodoDraft _read(String line) {
    final team = ref.read(todoListProvider.notifier).teamName != null;
    final given = widget.title.trim();
    if (given.isEmpty || !line.startsWith(given)) {
      return parseTodoLine(line, allowTeam: team);
    }
    final rest = line.substring(given.length).trim();
    if (rest.isEmpty) return TodoDraft(title: line);
    // (A word before it, so that all of what was added can be a day.)
    final d = parseTodoLine('· $rest', allowTeam: team);
    final own = d.title.substring(1).trim();
    return TodoDraft(
      title: own.isEmpty ? given : '$given $own',
      day: d.day,
      later: d.later,
      due: d.due,
      dueTime: d.dueTime,
      starred: d.starred,
      repeat: d.repeat,
      team: d.team,
    );
  }

  void _add() {
    final line = _text.text.trim();
    if (line.isEmpty) return;
    final list = ref.read(todoListProvider.notifier);
    final d = _read(line);
    final item = list.add(
      TodoItem(
        id: 0,
        title: cutText(d.title, 300),
        team: d.team,
        day: d.later ? null : (d.day ?? todoToday()),
        later: d.later,
        due: d.due,
        dueTime: d.dueTime,
        starred: d.starred,
        repeat: d.repeat,
        clientKey: widget.clientKey,
        clientName: widget.clientName,
        notes: widget.notes,
      ),
    );
    final messenger = ScaffoldMessenger.of(context);
    final actions = ref.read(appActionsProvider);
    final onTodo = ref.read(navTabProvider) == AppTab.todo;
    Usage.saved('quick-todo');
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('Added “${item.title}” to your to-do list'),
        persist: false,
        action: onTodo
            ? null
            : SnackBarAction(
                key: const ValueKey('quick-todo-open'),
                label: 'Open',
                onPressed: () => actions.selectTab(AppTab.todo),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final line = _text.text.trim();
    final d = line.isEmpty ? null : _read(line);
    return AppDialog(
      title: const TrText('Add a to-do'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.clientName != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(Icons.school_outlined, size: 16, color: c.textMuted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Linked to ${widget.clientName}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            TextField(
              key: const ValueKey('quick-todo-input'),
              controller: _text,
              autofocus: true,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              decoration: const InputDecoration(
                hintText: 'e.g. Call the embassy tomorrow 3pm !',
                counterText: '',
              ),
              onSubmitted: (_) => _add(),
            ),
            const SizedBox(height: 6),
            Text(
              d != null && d.understood
                  ? [
                      if (d.team) 'Team list',
                      if (d.later) 'Later',
                      if (d.day != null) todoDayLabel(d.day!),
                      if (d.due != null) 'with a deadline',
                      if (d.repeat != TodoRepeat.none) d.repeat.label,
                      if (d.starred) 'starred',
                    ].join(' · ')
                  : 'Words like tomorrow, friday, 3pm, by monday, daily, '
                        'later and ! are understood.',
              key: const ValueKey('quick-todo-understood'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: d != null && d.understood
                    ? theme.colorScheme.primary
                    : c.textMuted,
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('quick-todo-add'),
          onPressed: _text.text.trim().isEmpty ? null : _add,
          child: const TrText('Add'),
        ),
      ],
    );
  }
}

/// The + in the top bar: add a to-do from any page.
class QuickTodoButton extends StatelessWidget {
  const QuickTodoButton({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('quick-todo'),
    tooltip: 'Add a to-do (T)',
    visualDensity: compact ? VisualDensity.compact : null,
    onPressed: () => showQuickTodo(context),
    icon: Icon(Icons.add_task, size: compact ? 21 : 20),
  );
}

/// Reminds the person when a to-do's time comes, and once a day, at the
/// time they chose, offers to send what they finished to Daily reports.
/// [show] puts a message up with one action.
class TodoReminder {
  TodoReminder(this.ref, this.show);
  final WidgetRef ref;
  final void Function(String text, String action, VoidCallback onAction) show;
  Timer? _timer;

  void start() {
    _stopped = false;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => check());
  }

  /// Stopped (signed out, the shell gone): a check already waiting on
  /// storage doesn't carry on with a [ref] that's no longer there.
  bool _stopped = false;

  void stop() {
    _stopped = true;
    _timer?.cancel();
  }

  Future<void> check() async {
    await _checkDue();
    if (_stopped) return;
    await _checkSend();
  }

  /// A to-do with a time: a message when that time comes (once).
  Future<void> _checkDue() async {
    if (!ref.read(availableAppTabsProvider).contains(AppTab.todo)) return;
    // Switched off in Settings › Your account › Notifications.
    if (!todoRemindersOn(ref.read(uiPrefProvider))) return;
    // Minimised: on Windows a notification says it now; on Android, Android
    // shows it when the time comes (PhoneAlerts); elsewhere it is kept until
    // the window is back, so it isn't missed.
    final visible = ref.read(appVisibleProvider);
    final toaster =
        visible ||
            PhoneAlerts.enabled ||
            !desktopAlertsOn(ref.read(uiPrefProvider))
        ? null
        : ref.read(desktopToasterProvider).value;
    // Android, in the background: Android says it when the time comes.
    final android = !visible && PhoneAlerts.enabled;
    if (!visible && toaster == null && !android) return;
    final user = ref.read(currentUserProvider)?.id;
    final key = 'todo_due_reminded_${user ?? 'device'}';
    final items = ref.read(todoListProvider);
    final prefs = await SharedPreferences.getInstance();
    if (_stopped) return;
    final reminded = prefs.getStringList(key) ?? const <String>[];
    final due = dueReminders(items, reminded.toSet(), now: todoClock());
    if (due.isEmpty) return;
    Future<void> markSaid() => prefs.setStringList(key, () {
      final kept = [...reminded, for (final t in due) dueReminderId(t)];
      return kept.length > 100 ? kept.sublist(kept.length - 100) : kept;
    }());
    if (android) {
      // Said by Android: not again in the app when it's opened. (With
      // notifications not allowed, it waits for the app instead.)
      if (await PhoneAlerts.showsReminders()) await markSaid();
      return;
    }
    unawaited(
      ref.read(alertSoundsProvider).alert(front: ref.read(appInFrontProvider)),
    );
    // Said here: Android doesn't say it again.
    for (final t in due) {
      unawaited(PhoneAlerts.cancelTodo(t));
    }
    await markSaid();
    if (_stopped) return;
    final first = due.first;
    if (toaster != null) {
      try {
        await toaster(
          800000 + first.hashCode % 100000,
          'To-do: it’s time',
          due.length == 1
              ? first.title
              : '${first.title}, and ${due.length - 1} more',
          link: AppLink.page(AppTab.todo).url,
        );
      } catch (_) {
        // Windows refused it: shown in the app when it's back.
      }
      if (_stopped) return;
    }
    show(
      due.length == 1
          ? 'It’s time: ${first.title}'
          : 'It’s time: ${first.title}, and ${due.length - 1} more',
      'Open',
      () {
        ref.read(appActionsProvider).selectTab(AppTab.todo);
        ref.read(todoOpenRequestProvider.notifier).request(first.key);
      },
    );
  }

  Future<void> _checkSend() async {
    if (!canSendTodos(ref)) return;
    final minutes = ref.read(todoPrefsProvider).reminderMinutes;
    if (minutes == null) return;
    final now = todoClock();
    if (now.hour * 60 + now.minute < minutes) return;
    final today = todoToday();
    final ready = [
      for (final t in ref.read(todoListProvider))
        if (!t.team &&
            t.done &&
            !t.sent &&
            t.doneAt != null &&
            dateOnly(t.doneAt!) == today)
          t,
    ];
    if (ready.isEmpty) return;
    final user = ref.read(currentUserProvider)?.id;
    final key = 'todo_reminded_${user ?? 'device'}';
    final prefs = await SharedPreferences.getInstance();
    if (_stopped) return;
    final stamp = today.toIso8601String().substring(0, 10);
    if (prefs.getString(key) == stamp) return;
    await prefs.setString(key, stamp);
    show(
      'You finished ${ready.length} thing${ready.length == 1 ? '' : 's'} '
          'today. Send ${ready.length == 1 ? 'it' : 'them'} to My week?',
      'Review',
      () {
        ref.read(appActionsProvider).selectTab(AppTab.todo);
        ref.read(todoSendRequestProvider.notifier).request();
      },
    );
  }
}

/// How many to-dos colleagues gave this person that they haven't looked at:
/// part of the count on Tasks in the menu.
final todoNewCountProvider = Provider<int>(
  (ref) => ref.watch(todoListProvider).where((t) => t.isNew).length,
);
