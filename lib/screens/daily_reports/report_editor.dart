import '../../widgets/motion.dart';
import '../../widgets/mentions.dart';
import 'checklist.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/students_service.dart';
import '../../state/mobile_navigation.dart';
import '../../state/app_state.dart';
import 'report_ui.dart';

final _dayFormat = DateFormat('EEE d MMM');
final _dayYearFormat = DateFormat('EEE d MMM y');
final _timeFormat = DateFormat('HH:mm');

/// "Mon 16 Nov" (with the year when it isn't this year).
String taskDay(DateTime d, {DateTime? today}) {
  final now = today ?? DateTime.now();
  return d.year == now.year ? _dayFormat.format(d) : _dayYearFormat.format(d);
}

/// "Mon 16 Nov, 14:32".
String taskStamp(DateTime d) => '${taskDay(d)}, ${_timeFormat.format(d)}';

/// When it was submitted, in words: "Submitted Mon 16 Nov, 14:32".
String submittedLabel(ActivityReport r) {
  final at = r.submittedAt;
  if (at != null) return 'Submitted ${taskStamp(at)}';
  final day = r.date;
  return day == null ? '' : 'Submitted ${taskDay(day)}';
}

Color statusColor(ReportStatus s, ThemeData theme) => switch (s) {
  ReportStatus.done => Dt.statusGreen(theme.brightness),
  ReportStatus.inProgress => Dt.existingBlue(theme.brightness),
  ReportStatus.toDo => theme.colorScheme.onSurfaceVariant,
  ReportStatus.blocked => theme.colorScheme.error,
  ReportStatus.waiting => waitingTag(theme).fg,
};

Color reviewColor(ReviewState r, ThemeData theme) => switch (r) {
  ReviewState.approved => Dt.statusGreen(theme.brightness),
  ReviewState.submitted => Clarity.of(theme).warningFg,
  ReviewState.returned => theme.colorScheme.error,
  ReviewState.none => theme.colorScheme.onSurfaceVariant,
};

/// Whether [meta]'s person may approve or return [task] (the server checks
/// again).
bool canReviewTask(ReportsMeta meta, ActivityReport task) =>
    task.userId != meta.myId &&
    (task.assignedBy == meta.myId ||
        meta.scope == ReportScope.all ||
        (meta.scope == ReportScope.department &&
            task.departmentId == meta.myDepartmentId));

/// Whether [meta]'s person may delete [task] (the server checks again):
/// never while it waits for review; whoever gave it or an admin; its
/// owner when they added it themselves and it hasn't been sent.
bool canDeleteTask(
  ReportsMeta meta,
  ActivityReport task, {
  required bool admin,
}) =>
    task.review != ReviewState.submitted &&
    (task.assignedBy == meta.myId ||
        admin ||
        (task.userId == meta.myId &&
            !task.isAssigned &&
            task.review != ReviewState.approved));

/// A short message at the bottom of the screen, with Undo when [onUndo]
/// is set. It goes away by itself.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> reportSnack(
  ScaffoldMessengerState messenger,
  String text, {
  VoidCallback? onUndo,
}) {
  // A new message replaces the last (a queue would show Undo too late).
  messenger.clearSnackBars();
  return messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      duration: Duration(seconds: onUndo == null ? 4 : 6),
      persist: false,
      action: onUndo == null
          ? null
          : SnackBarAction(
              key: const ValueKey('report-undo'),
              label: 'Undo',
              onPressed: onUndo,
            ),
    ),
  );
}

/// What was saved, in words.
String savedMessage(ActivityReport saved) => saved.pending
    ? 'Saved on this device. It’s sent when you’re back online.'
    : saved.isSubmitted
    ? 'Sent for review'
    : 'Added to your list';

/// The task actions that offer Undo afterwards instead of asking first.
/// Holds what it needs, so Undo still works after the page or dialog that
/// started it has closed.
class TaskActions {
  TaskActions(BuildContext context, WidgetRef ref)
    : messenger = ScaffoldMessenger.of(context),
      _service = ref.read(dailyReportsProvider),
      _outbox = ref.read(reportOutboxProvider.notifier),
      _hidden = ref.read(reportHiddenProvider.notifier);

  final ScaffoldMessengerState messenger;
  final DailyReportsService _service;
  final ReportOutboxNotifier _outbox;
  final ReportHiddenNotifier _hidden;

  void snack(String text, {VoidCallback? onUndo}) =>
      reportSnack(messenger, text, onUndo: onUndo);

  void error(Object e) => snack(describeReportError(e));

  Future<SaveOutcome> save(ActivityReport t, {bool submit = false}) =>
      _outbox.save(t, submit: submit);

  /// "#12 submitted · Undo". [created]: it was new, so Undo deletes it;
  /// otherwise Undo takes the submission back.
  void submitted(SaveOutcome o, {bool created = false}) =>
      snack(savedMessage(o.task), onUndo: () => undo(o, created: created));

  /// "Added #12 · Undo" for a new task.
  void added(SaveOutcome o) =>
      snack(savedMessage(o.task), onUndo: () => undo(o, created: true));

  /// Takes back a save: what's waiting on this device is dropped, a new
  /// task is deleted, a submission withdrawn.
  Future<void> undo(SaveOutcome o, {bool created = false}) async {
    final id = o.task.id;
    if (id == null) return;
    if (o.queued || o.task.pending) {
      _outbox.cancel(id);
      return;
    }
    try {
      if (created) {
        // Work waiting for review can't be deleted (online refuses it):
        // taken back first, then it goes.
        if (o.task.isSubmitted) await _service.withdraw(id);
        await _service.delete(id);
      } else {
        await _service.withdraw(id);
      }
    } catch (e) {
      error(e);
    }
  }

  /// Several at once (Wrap up my day, a pasted list).
  Future<void> undoAll(List<SaveOutcome> all, {bool created = false}) async {
    for (final o in all) {
      await undo(o, created: created);
    }
  }

  /// Hides [t] at once and deletes it when the Undo has gone.
  void delete(ActivityReport t) {
    final id = t.id;
    if (id == null) return;
    if (!t.isSaved) {
      _outbox.cancel(id);
      snack('Removed it.');
      return;
    }
    _hidden.hide(id);
    var undone = false;
    final shown = reportSnack(
      messenger,
      'Task deleted',
      onUndo: () {
        undone = true;
        _hidden.show(id);
      },
    );
    shown.closed.then((_) async {
      if (undone) return;
      try {
        await _service.delete(id);
      } catch (e) {
        _hidden.show(id);
        error(e);
      }
    });
  }

  /// Sets [t]'s status ("#12 is now doing · Undo").
  Future<void> setStatus(ActivityReport t, ReportStatus s) async {
    try {
      final o = await _outbox.save(t.withStatus(s));
      snack(
        o.queued ? savedMessage(o.task) : 'Set to ${s.label}',
        onUndo: () async {
          if (o.queued && !t.isSaved) {
            await _outbox.save(o.task.withStatus(t.status));
          } else if (o.queued) {
            _outbox.cancel(t.id!);
          } else {
            try {
              await _outbox.save(o.task.withStatus(t.status));
            } catch (e) {
              error(e);
            }
          }
        },
      );
    } catch (e) {
      error(e);
    }
  }
}

/// Finishes [task] in one tap: submitted straight away, with Undo. The
/// submit window (what you did, counts) opens instead when the department
/// records counts, or with [details].
Future<void> finishTask(
  BuildContext context,
  WidgetRef ref, {
  required ReportsMeta meta,
  required ActivityReport task,
  bool details = false,
}) async {
  final actions = TaskActions(context, ref);
  final dept = meta.department(task.departmentId ?? meta.myDepartmentId);
  // Returned work always opens it: what was sent is shown to change.
  if (details ||
      task.review == ReviewState.returned ||
      (dept?.outputs.isNotEmpty ?? false)) {
    final o = await showSubmitDialog(context, meta: meta, task: task);
    if (o != null) actions.submitted(o);
    return;
  }
  try {
    final o = await actions.save(
      task.withStatus(ReportStatus.done),
      submit: true,
    );
    actions.submitted(o);
  } catch (e) {
    actions.error(e);
  }
}

/// A small coloured label.
class TaskPill extends StatelessWidget {
  const TaskPill(
    this.text,
    this.color, {
    super.key,
    this.icon,
    this.filled,
    this.trailingIcon,
  });

  final String text;
  final Color color;
  final IconData? icon;

  /// After the text, e.g. a drop-down arrow on a pill that is a menu.
  final IconData? trailingIcon;

  /// A solid background (white text) for the loudest labels.
  final bool? filled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final solid = filled ?? false;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: solid ? color : color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(Dt.rPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: solid ? Colors.white : color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            maxLines: 1,
            style: theme.textTheme.labelSmall?.copyWith(
              color: solid ? Colors.white : color,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          if (trailingIcon != null)
            Icon(trailingIcon, size: 14, color: solid ? Colors.white : color),
        ],
      ),
    );
  }
}

/// The urgency as a pill: grey, blue, orange or red.
class UrgencyPill extends StatelessWidget {
  const UrgencyPill(this.urgency, {super.key});
  final TaskUrgency urgency;

  @override
  Widget build(BuildContext context) {
    final color = urgency.color(Theme.of(context).brightness);
    return TaskPill(
      urgency.label,
      color,
      icon: urgency == TaskUrgency.urgent ? Icons.priority_high : Icons.circle,
      filled: urgency == TaskUrgency.urgent,
    );
  }
}

// -------------------------------------------------------------- Editor ---

/// What a new task of your own starts as: on your list to do, being done
/// now, or finished already (sent for review).
enum TaskMode {
  todo('To do'),
  doing('Doing'),
  done('Done, send for review');

  const TaskMode(this.label);
  final String label;

  /// The one remembered by [name] (To do when unknown).
  static TaskMode named(String? name) =>
      values.where((m) => m.name == name).firstOrNull ?? todo;
}

/// The status a new task of that kind gets.
ReportStatus statusOf(TaskMode m) => switch (m) {
  TaskMode.todo => ReportStatus.toDo,
  TaskMode.doing => ReportStatus.inProgress,
  TaskMode.done => ReportStatus.done,
};

/// Adds a task (or changes [existing]).
///
/// - Your own new task: [mode] Done today submits it straight away (that's
///   "Add activity"); To do puts it on your list.
/// - [assign]: a director, manager or head gives a task to one or more
///   people ([assignTo] chosen first, if known).
///
/// With [template], a new task starts as a copy of it. Returns the last one
/// saved.
Future<ActivityReport?> showReportEditor(
  BuildContext context, {
  required ReportsMeta meta,
  ActivityReport? existing,
  ActivityReport? template,
  bool assign = false,
  int? assignTo,
  TaskMode? mode,
  ReportDraft? draft,
  String? title,
  String? details,
}) => showAppDialog<ActivityReport>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ReportEditor(
    host: context,
    meta: meta,
    existing: existing,
    template: template,
    assign: assign,
    assignTo: assignTo,
    mode: mode,
    draft: draft,
    title: title,
    details: details,
  ),
);

/// What was typed in the editor when it was closed, to bring it back with
/// Undo.
class ReportDraft {
  const ReportDraft({
    required this.task,
    required this.mode,
    required this.people,
    required this.assign,
    this.existing,
  });

  final ActivityReport task;
  final TaskMode mode;
  final Set<int> people;
  final bool assign;
  final ActivityReport? existing;
}

class _ReportEditor extends ConsumerStatefulWidget {
  const _ReportEditor({
    required this.host,
    required this.meta,
    this.existing,
    this.template,
    this.assign = false,
    this.assignTo,
    this.mode,
    this.draft,
    this.title,
    this.details,
  });

  /// Where it was opened from (to open it again with Undo).
  final BuildContext host;
  final ReportsMeta meta;
  final ActivityReport? existing;
  final ActivityReport? template;
  final bool assign;
  final int? assignTo;

  /// Null: To do.
  final TaskMode? mode;
  final ReportDraft? draft;

  /// What a new task's title starts as (typed in the add box).
  final String? title;

  /// What a new task's details start as (a shared article's link).
  final String? details;

  @override
  ConsumerState<_ReportEditor> createState() => _ReportEditorState();
}

class _ReportEditorState extends ConsumerState<_ReportEditor> {
  late final ReportDraft? _draft = widget.draft;
  late final ActivityReport? _e = _draft?.existing ?? widget.existing;
  // What it starts from: a draft brought back, the task, or a copy.
  late final ActivityReport? _from = _draft?.task ?? _e ?? widget.template;
  late final ActivityReport? _full = _draft?.task ?? _e;
  late final bool _assign = (_draft?.assign ?? widget.assign) && _e == null;
  late final ReportChoices _choices = ref.read(reportChoicesProvider);
  // A copy of finished work ("Do again") is finished work too.
  late TaskMode _mode =
      _draft?.mode ??
      widget.mode ??
      (widget.template?.status == ReportStatus.done
          ? TaskMode.done
          : TaskMode.todo);
  late final _title = TextEditingController(
    text: _from?.description ?? widget.title,
  );
  late final _details = MentionController(
    text: _full?.details ?? widget.details,
  );
  late final _refs = TaskRefs.parse(_from?.reference ?? '');
  late final _refApplication = TextEditingController(text: _refs.application);
  late final _refTracker = TextEditingController(text: _refs.tracker);
  late final _blocker = TextEditingController(text: _full?.blocker);

  /// Its checklist (sent with it; a task already sent keeps its own).
  late List<CheckItem> _checklist = _full?.checklist ?? const [];
  final _refApplicationFocus = FocusNode();
  final _refTrackerFocus = FocusNode();

  /// Both references, as saved.
  String get _reference => TaskRefs(
    application: _refApplication.text,
    tracker: _refTracker.text,
  ).text;
  late final Set<int> _people = {...?_draft?.people, ?widget.assignTo};
  late ReportStatus _status = _full?.status.isOpen == true
      ? _full!.status
      : ReportStatus.toDo;
  late TaskUrgency _urgency =
      _from?.urgency ??
      (_isNew && !_assign ? _choices.urgency : TaskUrgency.normal);
  late DateTime? _due = _full?.dueDate;

  /// The time it's due by on [_due] (null: 5 pm).
  late int? _dueMinute = _full?.dueMinute;
  late TaskRepeat? _repeat = _full?.repeat;
  late final Department? _dept = widget.meta.department(
    _e?.departmentId ?? (_assign ? null : widget.meta.myDepartmentId),
  );
  late final Map<String, int> _outputs = {
    for (final o in _dept?.outputs ?? const <OutputField>[])
      o.key: _full?.outputs[o.key] ?? 0,
  };

  bool _busy = false;
  String? _error;

  /// Saved with "Save & add another", shown under the title.
  final List<ActivityReport> _added = [];

  bool get _isNew => _e == null;

  /// A new task of your own, done already: it's submitted on save.
  bool get _submitting => _isNew && !_assign && _mode == TaskMode.done;

  late final String _opened = _snapshot;

  String get _snapshot => [
    _title.text,
    _details.text,
    _reference,
    _blocker.text,
    _status,
    _urgency,
    _due,
    _dueMinute,
    _repeat,
    _people.join(','),
    _mode,
    _outputs.values.join(','),
    for (final i in _checklist) '${i.done}${i.text}',
  ].join('\u0000');

  @override
  void initState() {
    super.initState();
    _opened;
  }

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    _refApplication.dispose();
    _refTracker.dispose();
    _blocker.dispose();
    _refApplicationFocus.dispose();
    _refTrackerFocus.dispose();
    super.dispose();
  }

  /// Closes it. What was typed isn't asked about: Undo brings it back.
  void _close() {
    if (_busy) return;
    final changed = _snapshot != _opened && _title.text.trim().isNotEmpty;
    final draft = ReportDraft(
      task: _build(),
      mode: _mode,
      people: {..._people},
      assign: _assign,
      existing: _e,
    );
    final messenger = ScaffoldMessenger.of(context);
    final host = widget.host;
    final meta = widget.meta;
    Navigator.of(context).pop(_added.lastOrNull);
    if (!changed) return;
    reportSnack(
      messenger,
      _isNew ? 'Not saved.' : 'Changes not saved.',
      onUndo: () {
        if (host.mounted) showReportEditor(host, meta: meta, draft: draft);
      },
    );
  }

  DateTime get _today => widget.meta.today;

  /// One-tap due dates: today, tomorrow, Friday, next Monday.
  List<(String, DateTime)> get _quickDues {
    final t = _today;
    DateTime day(int add) => DateTime(t.year, t.month, t.day + add);
    final toFriday = (DateTime.friday - t.weekday) % 7;
    final toMonday = (DateTime.monday - t.weekday + 7) % 7;
    return [
      ('Today', t),
      ('Tomorrow', day(1)),
      if (toFriday > 1) ('Friday', day(toFriday)),
      ('Next Monday', day(toMonday == 0 ? 7 : toMonday)),
      ('In 2 weeks', day(14)),
    ];
  }

  Future<void> _pickDue() async {
    final initial = _due ?? _today.add(const Duration(days: 1));
    final first = DateTime(_today.year - 1);
    final last = DateTime(_today.year + 2);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: initial.isAfter(last) ? initial : last,
      helpText: 'Due date',
    );
    if (picked != null) setState(() => _due = picked);
  }

  Future<void> _pickDueTime() async {
    final m = _dueMinute ?? ActivityReport.defaultDueMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: 'Due by',
    );
    if (picked != null) {
      setState(() => _dueMinute = picked.hour * 60 + picked.minute);
    }
  }

  ReportStatus get _savedStatus => _isNew && !_assign
      ? statusOf(_mode)
      : _assign
      ? ReportStatus.toDo
      : _status;

  ActivityReport _build({int? forUser}) => ActivityReport(
    id: _e?.id,
    pending: _e?.pending ?? false,
    userId: forUser ?? _e?.userId,
    description: _title.text,
    details: _details.text,
    reference: _reference,
    checklist: _submitting ? const [] : _checklist,
    outputs: {
      for (final e in (_e?.outputs ?? const <String, int>{}).entries)
        if (!_outputs.containsKey(e.key)) e.key: e.value,
      for (final e in _outputs.entries)
        if (e.value > 0) e.key: e.value,
    },
    status: _savedStatus,
    blocker: _savedStatus.needsReason ? _blocker.text : '',
    urgency: _urgency,
    dueDate: _submitting ? null : _due,
    dueMinute: _submitting || _due == null ? null : _dueMinute,
    repeat: _submitting ? null : _repeat,
  );

  Future<void> _save({bool another = false}) async {
    String? error;
    if (_assign && _people.isEmpty) {
      error = 'Choose who the task is for.';
    } else if (_title.text.trim().isEmpty) {
      error = 'Give the task a title.';
    } else if (_savedStatus.needsReason && _blocker.text.trim().isEmpty) {
      error = _savedStatus == ReportStatus.waiting
          ? 'Say who or what it’s waiting on.'
          : 'Say what is blocking it, so someone can help.';
    }
    setState(() => _error = error);
    if (error != null || _busy) return;
    setState(() => _busy = true);
    final service = ref.read(dailyReportsProvider);
    final outbox = ref.read(reportOutboxProvider.notifier);
    if (_isNew && !_assign) {
      unawaited(
        ref.read(reportChoicesProvider.notifier).remember(urgency: _urgency),
      );
    }
    try {
      ActivityReport? last;
      if (_assign) {
        // One at a time: whoever got it is taken off the list, so a failure
        // part-way says how far it got and a retry never assigns twice.
        final total = _people.length;
        final everyone = [..._people];
        for (final person in everyone) {
          try {
            last = await service.save(_build(forUser: person));
          } catch (e) {
            final done = total - _people.length;
            if (done == 0) rethrow;
            if (mounted) {
              setState(() {
                _busy = false;
                _error =
                    'Assigned to $done of $total. The rest weren’t '
                    '(${describeReportError(e)}); press Assign to try them '
                    'again.';
              });
            }
            return;
          }
          _people.remove(person);
        }
        // All done: the same people stay picked for "Add another".
        _people.addAll(everyone);
      } else {
        last = (await outbox.save(_build(), submit: _submitting)).task;
      }
      if (!mounted) return;
      if (another && last != null) {
        setState(() {
          _added.add(last!);
          _busy = false;
          _title.clear();
          _details.clear();
          _refApplication.clear();
          _refTracker.clear();
          _blocker.clear();
          for (final k in _outputs.keys) {
            _outputs[k] = 0;
          }
          _due = null;
        });
        return;
      }
      Navigator.of(context).pop(last);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeReportError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
        },
        child: _dialog(context, theme),
      ),
    );
  }

  Widget _label(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(
      text,
      style: theme.textTheme.titleSmall?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _dialog(BuildContext context, ThemeData theme) {
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final dept = _dept;
    final showOutputs = dept != null && dept.outputs.isNotEmpty && !_assign;
    final showDue = !_submitting;
    final blocked = !_isNew && !_assign && _status.needsReason;
    final waiting = _status == ReportStatus.waiting;
    final title = _assign
        ? 'Assign a task'
        : !_isNew
        ? 'Edit task'
        : 'Add a task';
    final primary = _assign
        ? (_people.length > 1 ? 'Assign to ${_people.length}' : 'Assign')
        : !_isNew
        ? 'Save'
        : _mode == TaskMode.done
        ? 'Send for review'
        : 'Add task';

    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_added.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.positiveBg,
                  borderRadius: BorderRadius.circular(Dt.rSm),
                ),
                child: Text(
                  'Added ${_added.length == 1 ? '“${_added.single.description}”' : '${_added.length} tasks'}. '
                  'Add the next one, or close when you’re done.',
                  key: const ValueKey('added-list'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.positiveFg,
                  ),
                ),
              ),
            if (_assign) ..._peoplePicker(theme, muted),
            TextField(
              key: const ValueKey('report-description'),
              controller: _title,
              autofocus: !_assign,
              enabled: !_busy,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Task title',
                counterText: '',
                hintText: _mode == TaskMode.done && !_assign
                    ? 'What you did, e.g. Followed up 12 applications'
                    : 'What needs doing, e.g. Follow up the pending COEs',
              ),
            ),
            const SizedBox(height: 12),
            MentionAutocomplete(
              controller: _details,
              people: widget.meta.mentionable,
              keyPrefix: 'report-mention',
              child: TextField(
                key: const ValueKey('report-details'),
                controller: _details,
                enabled: !_busy,
                minLines: 2,
                maxLines: 6,
                maxLength: 4000,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Details (optional)',
                  alignLabelWithHint: true,
                  counterText: '',
                  hintText: _submitting
                      ? 'What was done, for the reviewer'
                      : _assign
                      ? 'Instructions, what “done” looks like'
                      : 'Anything to remember about it',
                ),
              ),
            ),
            if (!_submitting) ...[
              const SizedBox(height: 14),
              ChecklistEditor(
                key: const ValueKey('report-checklist'),
                items: _checklist,
                enabled: !_busy,
                compactHeader: true,
                onChanged: (items) => setState(() => _checklist = items),
              ),
            ],
            if (!_assign) ...[
              _label(theme, 'Status'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _isNew
                    ? [
                        for (final m in TaskMode.values)
                          FilterPill(
                            key: ValueKey('task-mode-${m.name}'),
                            label: m.label,
                            selected: _mode == m,
                            onTap: _busy
                                ? () {}
                                : () => setState(() => _mode = m),
                          ),
                      ]
                    : [
                        for (final s in ReportStatus.working)
                          FilterPill(
                            key: ValueKey('status-${s.code}'),
                            label: s.label,
                            selected: _status == s,
                            onTap: _busy
                                ? () {}
                                : () => setState(() => _status = s),
                          ),
                      ],
              ),
              if (_submitting)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Dated today (${taskDay(_today, today: _today)}) and '
                    'sent to your manager to review.',
                    style: muted,
                  ),
                ),
            ],
            if (blocked) ...[
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('report-blocker'),
                controller: _blocker,
                enabled: !_busy,
                minLines: 1,
                maxLines: 3,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: waiting
                      ? 'Waiting on who or what? (required)'
                      : 'Why is it blocked? (required)',
                  hintText: waiting
                      ? 'A person, a reply, a document… No due-time alert meanwhile.'
                      : 'The problem, and the help you need',
                  counterText: '',
                ),
              ),
            ],
            _label(theme, 'Urgency'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final u in TaskUrgency.values)
                  FilterPill(
                    key: ValueKey('urgency-${u.code}'),
                    avatar: UrgencyIcon(u, labelled: false),
                    label: u.label,
                    selected: _urgency == u,
                    onTap: _busy ? () {} : () => setState(() => _urgency = u),
                  ),
              ],
            ),
            if (showDue) ...[
              _label(theme, 'Due date'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (label, day) in _quickDues)
                    FilterPill(
                      key: ValueKey('due-$label'),
                      label: label,
                      selected: _due == day,
                      onTap: _busy
                          ? () {}
                          : () =>
                                setState(() => _due = _due == day ? null : day),
                    ),
                  FilterPill(
                    key: const ValueKey('report-due'),
                    label: _due == null || _quickDues.any((q) => q.$2 == _due)
                        ? 'Pick a date…'
                        : taskDay(_due!, today: _today),
                    selected:
                        _due != null && !_quickDues.any((q) => q.$2 == _due),
                    onTap: _busy ? () {} : _pickDue,
                  ),
                  if (_due != null)
                    FilterPill(
                      key: const ValueKey('report-due-time'),
                      avatar: const Icon(Icons.schedule, size: 16),
                      label:
                          'By ${dueTimeText(_dueMinute ?? ActivityReport.defaultDueMinute)}',
                      selected: _dueMinute != null,
                      onTap: _busy ? () {} : _pickDueTime,
                    ),
                  if (_due != null && _dueMinute != null)
                    IconButton(
                      key: const ValueKey('report-due-time-clear'),
                      tooltip: 'Back to 5 pm',
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => setState(() => _dueMinute = null),
                      icon: const Icon(Icons.close, size: 16),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _due == null
                      ? 'No due date'
                      : 'Due ${_dayYearFormat.format(_due!)} by '
                            '${dueTimeText(_dueMinute ?? ActivityReport.defaultDueMinute)}. '
                            'If it isn’t sent for review by then, you'
                            '${_assign || (_e?.isAssigned ?? false) ? ' both' : ''} '
                            'get a notification.',
                  style: muted,
                ),
              ),
              _label(theme, 'Repeats'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in <TaskRepeat?>[null, ...TaskRepeat.values])
                    FilterPill(
                      key: ValueKey('repeat-${r?.code ?? 'never'}'),
                      label: r?.label ?? 'Never',
                      selected: _repeat == r,
                      onTap: _busy ? () {} : () => setState(() => _repeat = r),
                    ),
                ],
              ),
              if (_repeat != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'When it’s done, the next one is added to the list, due '
                    '${_repeat == TaskRepeat.weekly ? 'a week' : 'a month'} '
                    'after this one.',
                    style: muted,
                  ),
                ),
            ],
            if (showOutputs) ...[
              _label(theme, 'Department counts'),
              for (final o in dept.outputs)
                CountStepper(
                  key: ValueKey('output-${o.key}'),
                  label: o.label,
                  value: _outputs[o.key] ?? 0,
                  enabled: !_busy,
                  onChanged: (v) => setState(() => _outputs[o.key] = v),
                ),
            ],
            const SizedBox(height: 8),
            // Which application and which student it's about, each with
            // suggestions from its page.
            _referenceField(
              key: 'report-reference',
              label: 'Application (optional)',
              controller: _refApplication,
              focus: _refApplicationFocus,
              names: _students,
              icon: AppTab.applications.icon,
            ),
            const SizedBox(height: 8),
            _referenceField(
              key: 'report-reference-tracker',
              label: 'Student tracker (optional)',
              controller: _refTracker,
              focus: _refTrackerFocus,
              names: _trackerStudents,
              icon: AppTab.students.icon,
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const ValueKey('report-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : _close,
          child: Text(_added.isEmpty ? 'Cancel' : 'Close'),
        ),
        if (_isNew)
          OutlinedButton(
            key: const ValueKey('report-save-another'),
            onPressed: _busy ? null : () => _save(another: true),
            child: const Text('Save and add another'),
          ),
        FilledButton(
          key: const ValueKey('report-save'),
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(primary),
        ),
      ],
    );
  }

  /// Student names from Applications, for whoever may open it.
  late final List<String> _students = () {
    final user = ref.read(currentUserProvider);
    if (!(user?.mayOpen(AppTab.applications.name) ?? true)) {
      return const <String>[];
    }
    try {
      final names = <String>{
        for (final a in ref.read(applicationRepositoryProvider).all())
          if (a.student.trim().isNotEmpty) a.student.trim(),
      };
      return names.toList()..sort();
    } catch (_) {
      return const <String>[];
    }
  }();

  /// Student names in Student tracker (as last read), for whoever may
  /// open it.
  late final List<String> _trackerStudents = () {
    if (!ref.read(availableAppTabsProvider).contains(AppTab.students)) {
      return const <String>[];
    }
    final data = ref.read(studentsCacheProvider);
    if (data == null) {
      // Not read yet on this device: read it for next time.
      ref
          .read(studentsProvider)
          .read()
          .then((d) {
            if (mounted) ref.read(studentsCacheProvider.notifier).put(d);
          })
          .catchError((_) {});
      return const <String>[];
    }
    return <String>{
      for (final s in data.students)
        if (s.name.trim().isNotEmpty) s.name.trim(),
    }.toList()..sort();
  }();

  Widget _referenceField({
    required String key,
    required String label,
    required TextEditingController controller,
    required FocusNode focus,
    required List<String> names,
    required IconData icon,
  }) => RawAutocomplete<String>(
    textEditingController: controller,
    focusNode: focus,
    optionsBuilder: (value) {
      final q = value.text.trim().toLowerCase();
      if (q.length < 2 || names.isEmpty) return const [];
      return names
          .where((n) => n.toLowerCase().contains(q) && n.toLowerCase() != q)
          .take(6);
    },
    fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
      key: ValueKey(key),
      controller: controller,
      focusNode: focus,
      enabled: !_busy,
      maxLength: 90,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 18),
        counterText: '',
      ),
    ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240, maxWidth: 420),
          child: ListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            children: [
              for (final o in options)
                ListTile(
                  key: ValueKey('reference-option-$o'),
                  dense: true,
                  leading: Icon(icon, size: 18),
                  title: Text(o),
                  onTap: () => onSelected(o),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Everyone they can give work to, by department then name.
  List<ReportPerson> get _assignable {
    final meta = widget.meta;
    String dept(ReportPerson p) => meta.department(p.departmentId)?.name ?? '~';
    return [
      for (final p in meta.people)
        if (p.active && p.id != meta.myId) p,
    ]..sort((a, b) {
      final d = dept(a).compareTo(dept(b));
      return d != 0 ? d : a.fullName.compareTo(b.fullName);
    });
  }

  /// Opens the list of people under the field; picking one adds them.
  Future<void> _pickPerson(BuildContext field) async {
    final box = field.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(field).overlay!.context.findRenderObject()! as RenderBox;
    final below = box.localToGlobal(
      Offset(0, box.size.height + 4),
      ancestor: overlay,
    );
    final picked = await showMenu<int>(
      context: field,
      position: RelativeRect.fromRect(
        below & Size(box.size.width, 0),
        Offset.zero & overlay.size,
      ),
      constraints: BoxConstraints(
        minWidth: box.size.width,
        maxWidth: box.size.width,
      ),
      items: [
        _PeopleMenu(
          people: [
            for (final p in _assignable)
              if (!_people.contains(p.id)) p,
          ],
          meta: widget.meta,
          search: _assignable.length > 8,
        ),
      ],
    );
    if (picked != null && mounted) setState(() => _people.add(picked));
  }

  List<Widget> _peoplePicker(ThemeData theme, TextStyle? muted) {
    final meta = widget.meta;
    final chosen = [
      for (final p in _assignable)
        if (_people.contains(p.id)) p,
    ];
    final left = _assignable.length - chosen.length;
    return [
      Text('FOR', style: microLabel(theme)),
      const SizedBox(height: 6),
      Builder(
        builder: (field) => InkWell(
          key: const ValueKey('assign-person'),
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: _busy || left == 0 ? null : () => _pickPerson(field),
          child: InputDecorator(
            isEmpty: true,
            decoration: InputDecoration(
              isDense: true,
              enabled: !_busy && left > 0,
              prefixIcon: const Icon(Icons.person_add_alt, size: 18),
              hintText: chosen.isEmpty ? 'Choose a person' : 'Add another',
              suffixIcon: const Icon(Icons.expand_more, size: 20),
            ),
          ),
        ),
      ),
      if (chosen.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          key: const ValueKey('assign-chosen'),
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in chosen)
              InputChip(
                key: ValueKey('assigned-${p.id}'),
                label: Text(
                  [
                    p.fullName,
                    meta.department(p.departmentId)?.name,
                  ].nonNulls.join(' · '),
                ),
                onDeleted: _busy
                    ? null
                    : () => setState(() => _people.remove(p.id)),
                deleteButtonTooltipMessage: 'Remove ${p.fullName}',
              ),
          ],
        ),
      ],
      const SizedBox(height: 6),
      Text(
        'Choose one or more people. Each gets their own copy on their list, '
        'marked as from you, and a notification. When they submit it, it '
        'comes to you for review.',
        style: muted,
      ),
      const SizedBox(height: 10),
    ];
  }
}

/// The people to choose from, under the "For" field: a search box on top
/// when there are many, then each name with their department.
class _PeopleMenu extends PopupMenuEntry<int> {
  const _PeopleMenu({
    required this.people,
    required this.meta,
    required this.search,
  });

  final List<ReportPerson> people;
  final ReportsMeta meta;
  final bool search;

  @override
  double get height => 320;

  @override
  bool represents(int? value) => false;

  @override
  State<_PeopleMenu> createState() => _PeopleMenuState();
}

class _PeopleMenuState extends State<_PeopleMenu> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.text.trim().toLowerCase();
    final shown = [
      for (final p in widget.people)
        if (q.isEmpty ||
            p.fullName.toLowerCase().contains(q) ||
            (widget.meta.department(p.departmentId)?.name ?? '')
                .toLowerCase()
                .contains(q))
          p,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.search)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
            child: TextField(
              key: const ValueKey('assign-search'),
              controller: _query,
              // Typing straight away on a computer; on a phone the
              // keyboard would cover the list.
              autofocus: switch (theme.platform) {
                TargetPlatform.android || TargetPlatform.iOS => false,
                _ => true,
              },
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Find a person or department',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: shown.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Nobody matches.',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              : ListView(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  children: [
                    for (final p in shown)
                      ListTile(
                        key: ValueKey('assign-${p.id}'),
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        leading: CircleAvatar(
                          radius: 13,
                          child: Text(
                            p.fullName.isEmpty
                                ? '?'
                                : p.fullName.characters.first.toUpperCase(),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        title: Text(p.fullName),
                        subtitle: Text(
                          widget.meta.department(p.departmentId)?.name ??
                              'No department',
                        ),
                        onTap: () => Navigator.of(context).pop(p.id),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------- Submit ---

/// Marks [task] done and sends it for review, after the person says what
/// they did. Returns how it went (it may be waiting to send).
Future<SaveOutcome?> showSubmitDialog(
  BuildContext context, {
  required ReportsMeta meta,
  required ActivityReport task,
}) => showAppDialog<SaveOutcome>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SubmitDialog(meta: meta, task: task),
);

class _SubmitDialog extends ConsumerStatefulWidget {
  const _SubmitDialog({required this.meta, required this.task});
  final ReportsMeta meta;
  final ActivityReport task;

  @override
  ConsumerState<_SubmitDialog> createState() => _SubmitDialogState();
}

class _SubmitDialogState extends ConsumerState<_SubmitDialog> {
  late final _title = TextEditingController(text: widget.task.description);
  late final _details = MentionController(text: widget.task.details);

  /// Your own task's title can be changed here; an assigned one's can't.
  late final bool _titleEditable = !widget.task.isAssigned;
  bool get _returned => widget.task.review == ReviewState.returned;
  final _note = TextEditingController();
  late final Department? _dept = widget.meta.department(
    widget.task.departmentId,
  );
  late final Map<String, int> _outputs = {
    for (final o in _dept?.outputs ?? const <OutputField>[])
      o.key: widget.task.outputs[o.key] ?? 0,
  };
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_titleEditable && _title.text.trim().isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final t = widget.task;
    try {
      final saved = await ref
          .read(reportOutboxProvider.notifier)
          .save(
            submit: true,
            t.copyWith(
              description: _titleEditable ? _title.text.trim() : null,
              details: _details.text,
              outputs: {
                for (final e in t.outputs.entries)
                  if (!_outputs.containsKey(e.key)) e.key: e.value,
                for (final e in _outputs.entries)
                  if (e.value > 0) e.key: e.value,
              },
              status: ReportStatus.done,
            ),
            note: _note.text,
          );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeReportError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final t = widget.task;
    final dept = _dept;
    final reviewer = t.isAssigned && t.assignedByName.isNotEmpty
        ? t.assignedByName
        : 'your department head or manager';
    return AlertDialog(
      title: Text(_returned ? 'Send again' : 'Send for review'),
      scrollable: true,
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_returned && t.lastReviewNote.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.error.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(Dt.rSm),
                ),
                child: Text(
                  'Returned: ${t.lastReviewNote}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'What you sent before is filled in. Change what was asked '
                'for and send it again.',
                style: muted,
              ),
              const SizedBox(height: 12),
            ],
            if (_titleEditable)
              TextField(
                key: const ValueKey('submit-title'),
                controller: _title,
                enabled: !_busy,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Task',
                  counterText: '',
                ),
              )
            else
              Text(
                t.description,
                style: theme.textTheme.titleSmall?.copyWith(height: 1.3),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('submit-details'),
              controller: _details,
              autofocus: !_returned,
              enabled: !_busy,
              minLines: 2,
              maxLines: 8,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'What you did',
                hintText: 'The work done, results, anything left over',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            if (dept != null && dept.outputs.isNotEmpty) ...[
              Text(
                'Department counts',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              for (final o in dept.outputs)
                CountStepper(
                  key: ValueKey('submit-output-${o.key}'),
                  label: o.label,
                  value: _outputs[o.key] ?? 0,
                  enabled: !_busy,
                  onChanged: (v) => setState(() => _outputs[o.key] = v),
                ),
              const SizedBox(height: 8),
            ],
            TextField(
              key: const ValueKey('submit-note'),
              controller: _note,
              enabled: !_busy,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _returned
                    ? 'What you changed (optional)'
                    : 'Note to $reviewer (optional)',
                counterText: '',
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Dated today, ${taskDay(widget.meta.today, today: widget.meta.today)}, '
              'and sent to $reviewer to review.',
              style: muted,
            ),
            if (_error != null)
              Text(
                _error!,
                key: const ValueKey('submit-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('submit-confirm'),
          onPressed: _busy ? null : _submit,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send, size: 16),
          label: Text(_returned ? 'Send again' : 'Send for review'),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------- Review ---

/// Approves [task] (a comment is optional) or returns it ([approve] false:
/// a comment is needed). Returns the reviewed task, or null if cancelled.
Future<ActivityReport?> reviewTask(
  BuildContext context,
  WidgetRef ref, {
  required ActivityReport task,
  required bool approve,
}) => showAppDialog<ActivityReport>(
  context: context,
  builder: (_) => _ReviewDialog(task: task, approve: approve),
);

class _ReviewDialog extends ConsumerStatefulWidget {
  const _ReviewDialog({required this.task, required this.approve});

  final ActivityReport task;
  final bool approve;

  @override
  ConsumerState<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends ConsumerState<_ReviewDialog> {
  // Owned by the dialog, so it outlives the closing animation.
  final _comment = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    if (!widget.approve && _comment.text.trim().isEmpty) {
      setState(() => _error = 'Say what needs fixing.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(dailyReportsProvider)
          .review(
            widget.task.id!,
            approve: widget.approve,
            comment: _comment.text,
          );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeReportError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final task = widget.task;
    final approve = widget.approve;
    return AlertDialog(
      title: Text(approve ? 'Approve ${task.ref}' : 'Return ${task.ref}'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${task.userName}: ${task.description}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 6),
            Text(
              approve
                  ? 'It’s marked approved and ${task.userName.isEmpty ? 'they are' : '${task.userName} is'} notified.'
                  : 'It goes back on ${task.userName.isEmpty ? 'their' : '${task.userName}’s'} list with your comment, to do again and resubmit.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: Dt.textMuted(theme),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('review-comment'),
              controller: _comment,
              autofocus: true,
              enabled: !_busy,
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: approve ? 'Comment (optional)' : 'What needs fixing',
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const ValueKey('review-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('review-confirm'),
          style: approve
              ? null
              : FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                ),
          onPressed: _busy ? null : _go,
          child: Text(approve ? 'Approve' : 'Return'),
        ),
      ],
    );
  }
}
