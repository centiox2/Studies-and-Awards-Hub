import '../../widgets/app_dialog.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/phone_bits.dart' show PhoneMoreMenu;
import '../../widgets/motion.dart';
import '../../widgets/mentions.dart';
import '../inbox/pick_things.dart' show PickIcon;
import 'chat/chat_style.dart' show ChatColors, navyButton;
import 'chat/chat_wallpaper.dart' show NavyPanel;
import 'checklist.dart';
import 'checklist_links.dart';
import '../leave/away_note.dart';
import '../revenue/payment_links.dart' show TaskPaymentsField;
import 'people_field.dart';
import 'student_refs_field.dart';
import 'task_countries.dart';
import 'task_records.dart';
import 'task_templates.dart';
import 'visa_assign.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../services/drafts.dart';
import '../../services/task_records.dart' show maxTaskRecords;
import '../../services/drive_service.dart' show VisaFolder;
import '../../services/grid_tables.dart' show gridTablesProvider;
import '../../widgets/draft_line.dart';
import '../../widgets/parts/tags.dart';
import '../../state/app_state.dart';
import 'report_style.dart';
import 'report_ui.dart';
import '../../services/spell_check.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';
import '../../services/usage/usage.dart';

final _dayFormat = DateFormat('EEE d MMM');
final _dayYearFormat = DateFormat('EEE d MMM y');
final _timeFormat = DateFormat('HH:mm');
final _shortDay = DateFormat('EEE d');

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

/// Whether [meta]'s person may approve or return [task]: its reviewer
/// (the server checks again; see [TaskRights]).
bool canReviewTask(ReportsMeta meta, ActivityReport task) =>
    task.userId != meta.myId &&
    (task.isReviewer(meta.myId) ||
        (task.reviewerId == null && meta.scope == ReportScope.all));

/// Whether [meta]'s person may delete [task] (their own) or cancel it
/// (they gave it); the server checks again. [admin] is kept for callers.
bool canDeleteTask(
  ReportsMeta meta,
  ActivityReport task, {
  required bool admin,
  Set<String> blocked = const {},
}) {
  final r = TaskRights.of(task, meta, blocked: blocked);
  return r.delete || r.cancel;
}

/// A short message at the bottom of the screen, with Undo when [onUndo]
/// is set. It goes away by itself.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> reportSnack(
  ScaffoldMessengerState messenger,
  String text, {
  VoidCallback? onUndo,
  SnackBarAction? action,
}) {
  // A new message replaces the last (a queue would show Undo too late).
  messenger.clearSnackBars();
  return messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      duration: Duration(seconds: onUndo == null && action == null ? 4 : 6),
      persist: false,
      action: onUndo == null
          ? action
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
    : saved.status == ReportStatus.done
    ? 'Done'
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
      } else if (!o.task.isSubmitted && o.task.status == ReportStatus.done) {
        // Done with nobody to review it: nothing was sent, so it goes back
        // on the list as Doing.
        await _service.save(o.task.withStatus(ReportStatus.inProgress));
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

/// The urgency as a tag: grey, amber for high, red for urgent.
class UrgencyPill extends StatelessWidget {
  const UrgencyPill(this.urgency, {super.key});
  final TaskUrgency urgency;

  @override
  Widget build(BuildContext context) => AppTag(
    urgency.label,
    tone: switch (urgency) {
      TaskUrgency.urgent => Tone.red,
      TaskUrgency.high => Tone.amber,
      _ => Tone.neutral,
    },
  );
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
/// With [template], a new task starts as a copy of it; [records] of the
/// Tables page are linked to a new one. Returns the last one saved.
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
  DateTime? due,
  List<TaskRecordRef> records = const [],
}) => Usage.form(
  'task',
  () => showAppDialog<ActivityReport>(
    page: true,
    context: context,
    barrierDismissible: false,
    builder: (_) => ReportTheme(
      child: _ReportEditor(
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
        due: due,
        records: records,
      ),
    ),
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
    this.due,
    this.records = const [],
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

  /// The day a new task is due (added from that day's column).
  final DateTime? due;

  /// Records a new task is about (made from the record).
  final List<TaskRecordRef> records;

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

  /// The students it was linked to before tasks had records.
  late TaskRefs _refs = TaskRefs.parse(_from?.reference ?? '');

  /// Asked to help (a new task; later they're set on the task itself).
  late List<MentionPerson> _helpers = [...?_draft?.task.helpers];
  late bool _helpersOpen = _helpers.isNotEmpty;

  /// Payments to link to a new task (people who see all transactions).
  late List<int> _paymentIds = [...?_draft?.task.paymentIds];
  late bool _paymentsOpen = _paymentIds.isNotEmpty;

  /// Records of the Tables page to link to a new task.
  late List<TaskRecordRef> _records = [
    ...?_draft?.task.newRecords,
    if (_draft == null) ...widget.records,
  ];

  /// The countries it's about, shown as flags.
  late List<String> _countries = [...?_from?.countries];
  late final _blocker = TextEditingController(text: _full?.blocker);

  /// Its checklist (sent with it; a task already sent keeps its own).
  late List<CheckItem> _checklist = _full?.checklist ?? const [];

  /// The students, as saved.
  String get _reference => _refs.text;
  late final Set<int> _people = {...?_draft?.people, ?widget.assignTo};
  late ReportStatus _status = _full?.status.isOpen == true
      ? _full!.status
      : ReportStatus.toDo;
  late TaskUrgency _urgency =
      _from?.urgency ??
      (_isNew && !_assign ? _choices.urgency : TaskUrgency.normal);
  late DateTime? _due = _full?.dueDate ?? (_e == null ? widget.due : null);

  /// Weeks after this one shown in the day tiles.
  late int _weekOffset = _initialWeek();

  /// Checklist, repeat and counts shown.
  bool _moreOpen = false;

  /// Stays open after adding, for the next one.
  bool _another = false;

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

  /// Assign a task › Visa: a visa task for a client (a draft brought back
  /// with Undo opens on it again).
  late bool _visaMode = _assign && _draft?.task.visa != null;
  late final VisaController _visa = _visaFrom(_draft?.task)
    ..addListener(_visaChanged);

  /// The title the Visa tab last filled in (replaced while it isn't typed
  /// over).
  String _autoTitle = '';

  static VisaController _visaFrom(ActivityReport? t) {
    final v = VisaController();
    final visa = t?.visa;
    if (t == null || visa == null) return v;
    if (visa.rec != null) {
      v.client = (rec: visa.rec!, name: visa.client, department: '');
    }
    v.country = t.countries.firstOrNull;
    v.type = visa.type;
    if (visa.folderId != null) {
      v.folder = VisaFolder(
        id: visa.folderId!,
        name: visa.folderName,
        path: visa.folderPath.isEmpty ? const [] : visa.folderPath.split(' › '),
      );
      v.folderState = VisaFolderState.found;
    }
    v.items = t.checklist;
    return v;
  }

  void _visaChanged() {
    if (!mounted) return;
    setState(() {
      final next = _visa.title;
      final typed = _title.text.trim();
      // (The client taken off: their title goes too.)
      if ((typed.isEmpty || typed == _autoTitle.trim()) && typed != next) {
        _title.text = next;
      }
      _autoTitle = next;
    });
  }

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
    _helpers.map((h) => h.id).join(','),
    _paymentIds.join(','),
    _records.map((r) => '${r.table}/${r.rec}').join(','),
    _countries.join(','),
    _mode,
    _visaMode,
    _visa.title,
    _visa.folder?.id,
    for (final i in _visa.items) '${i.text}${i.match.join(',')}',
    _outputs.values.join(','),
    for (final i in _checklist) '${i.done}${i.text}',
  ].join('\u0000');

  /// The template the form was last filled from (shown under the title).
  String? _templateName;

  /// What's typed in a new task is kept on this device until it's saved
  /// (Assign a task and New task each have their own).
  late final DraftKeeper? _keeper = _isNew
      ? DraftKeeper(
          store: ref.read(draftsProvider),
          key: _assign ? 'task-assign' : 'task-new',
          read: () => {
            'title': _title.text,
            'details': _details.text,
            'checklist': [for (final i in _checklist) i.text].join('\n'),
          },
        )
      : null;

  /// The form was filled from a draft (offering Discard).
  bool _draftRestored = false;

  bool get _blank =>
      _title.text.trim().isEmpty &&
      _details.text.trim().isEmpty &&
      _checklist.isEmpty;

  void _typedDraft() {
    if (!_asVisa) _keeper?.changed();
  }

  /// Brings back what was typed last time, when the form opens empty.
  Future<void> _restoreDraft() async {
    final keeper = _keeper;
    if (keeper == null || !_blank) return;
    final d = await keeper.load();
    if (d == null || !mounted || !_blank) return;
    setState(() {
      _title.text = d['title'];
      _details.text = d['details'];
      _checklist = [
        for (final line in d['checklist'].split('\n'))
          if (line.trim().isNotEmpty)
            CheckItem(id: CheckItem.newId(), text: line.trim()),
      ];
      _draftRestored = true;
    });
    keeper.filled();
  }

  void _discardDraft() {
    setState(() {
      _title.clear();
      _details.clear();
      _checklist = const [];
      _draftRestored = false;
    });
    unawaited(_keeper?.discard());
  }

  @override
  void initState() {
    super.initState();
    // Brought back with Undo: a title the Visa tab filled in still is one.
    if (_visaMode && _title.text.trim() == _visa.title) {
      _autoTitle = _visa.title;
    }
    _opened;
    _title.addListener(_typedDraft);
    _details.addListener(_typedDraft);
    unawaited(_restoreDraft());
  }

  // ----------------------------------------------------------- Templates ---

  Future<void> _useTemplate() async {
    final t = await showTemplatePicker(context, meta: widget.meta);
    if (t == null || !mounted) return;
    _applyTemplate(t);
  }

  /// Fills the form from [t]: what it has replaces what's there.
  void _applyTemplate(TaskTemplate t) {
    final b = t.body;
    final meta = widget.meta;
    setState(() {
      _templateName = t.name;
      _error = null;
      if (b.title.trim().isNotEmpty) _title.text = b.title;
      if (b.details.trim().isNotEmpty) _details.text = b.details;
      if (b.checklist.isNotEmpty) {
        _checklist = [
          for (final line in b.checklist)
            CheckItem(id: CheckItem.newId(), text: line),
        ];
      }
      _urgency = b.urgency;
      _due = b.dueOn(_today);
      _dueMinute = _due == null ? null : b.dueMinute;
      _weekOffset = _initialWeek();
      _repeat = b.repeat;
      if (b.checklist.isNotEmpty || b.repeat != null) _moreOpen = true;
      if (_assign && b.people.isNotEmpty) {
        final ok = {for (final p in _assignable) p.id};
        _people
          ..clear()
          ..addAll(b.people.where(ok.contains));
      }
      if (!_assign && b.helpers.isNotEmpty) {
        final byId = {
          for (final p in meta.everyone(except: {meta.myId})) p.id: p,
        };
        _helpers = [
          for (final id in b.helpers)
            if (byId[id] != null) byId[id]!,
        ];
        _helpersOpen = _helpers.isNotEmpty;
      }
    });
    _typedDraft();
  }

  /// What the form holds, as a template: the due day counted from today.
  TemplateBody get _asTemplate => TemplateBody(
    title: _title.text,
    details: _details.text,
    checklist: [
      for (final i in _checklist)
        if (i.text.trim().isNotEmpty) i.text.trim(),
    ],
    urgency: _urgency,
    people: _assign ? [..._people] : const [],
    helpers: _assign ? const [] : [for (final h in _helpers) h.id],
    // Whole days, counted in UTC so a clock change can't lose one.
    dueDays: _due == null
        ? null
        : DateTime.utc(_due!.year, _due!.month, _due!.day)
              .difference(DateTime.utc(_today.year, _today.month, _today.day))
              .inDays
              .clamp(0, TemplateBody.maxDueDays),
    dueMinute: _due == null ? null : _dueMinute,
    repeat: _repeat,
  );

  Future<void> _saveTemplate() async {
    if (_title.text.trim().isEmpty && _checklist.isEmpty) {
      setState(
        () => _error = 'Fill in the task first, then save it as a template.',
      );
      return;
    }
    final saved = await showSaveTemplate(
      context,
      meta: widget.meta,
      body: _asTemplate,
    );
    if (saved == null || !mounted) return;
    setState(() => _templateName = saved.name);
    reportSnack(
      ScaffoldMessenger.of(context),
      'Saved as template “${saved.name}”.',
    );
  }

  @override
  void dispose() {
    _keeper?.dispose();
    _title.dispose();
    _details.dispose();
    _blocker.dispose();
    _visa
      ..removeListener(_visaChanged)
      ..dispose();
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
    if (picked != null && mounted) setState(() => _due = picked);
  }

  Future<void> _pickDueTime() async {
    final m = _dueMinute ?? ActivityReport.defaultDueMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: 'Due by',
    );
    if (picked != null && mounted) {
      setState(() => _dueMinute = picked.hour * 60 + picked.minute);
    }
  }

  ReportStatus get _savedStatus => _isNew && !_assign
      ? statusOf(_mode)
      : _assign
      ? ReportStatus.toDo
      : _status;

  /// A visa task: its client is the student it's about, its country the
  /// visa's, its documents the checklist.
  bool get _asVisa => _visaMode && _assign && _isNew;

  ActivityReport _build({int? forUser}) => ActivityReport(
    id: _e?.id,
    pending: _e?.pending ?? false,
    userId: forUser ?? _e?.userId,
    description: _title.text,
    details: _details.text,
    reference: _asVisa
        ? TaskRefs(trackers: [?_visa.client?.name]).text
        : _reference,
    checklist: _asVisa
        ? _visa.items
        : _submitting
        ? const []
        : _checklist,
    visa: _asVisa ? _visa.visa : _e?.visa,
    outputs: {
      for (final e in (_e?.outputs ?? const <String, int>{}).entries)
        if (!_outputs.containsKey(e.key)) e.key: e.value,
      for (final e in _outputs.entries)
        if (e.value > 0) e.key: e.value,
    },
    countries: _asVisa ? [?_visa.country] : _countries,
    paymentIds: _isNew ? _paymentIds : _e?.paymentIds ?? const [],
    newRecords: _isNew ? _records : _e?.newRecords ?? const [],
    status: _savedStatus,
    blocker: _savedStatus.needsReason ? _blocker.text : '',
    urgency: _urgency,
    dueDate: _submitting ? null : _due,
    dueMinute: _submitting || _due == null ? null : _dueMinute,
    repeat: _submitting ? null : _repeat,
    helpers: _isNew && !_assign
        ? [
            for (final h in _helpers)
              if (h.id != (forUser ?? widget.meta.myId)) h,
          ]
        : _e?.helpers ?? const [],
  );

  /// What each person's copy is called while it's being given out.
  final _ops = <int, String>{};

  Future<void> _save({bool? another}) async {
    final again = another ?? (_isNew && _another);
    String? error;
    if (_assign && _people.isEmpty) {
      error = 'Choose who the task is for.';
    } else if (_asVisa && _visa.problem != null) {
      error = _visa.problem;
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
            // (The same name each try: an answer that got lost doesn't
            // give it to them twice.)
            last = await service.save(
              _build(forUser: person)
                  .copyWith(clientOp: _ops[person] ??= newClientOp()),
            );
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
          _ops.remove(person);
        }
        // All done: the same people stay picked for "Add another".
        _people.addAll(everyone);
      } else {
        last = (await outbox.save(_build(), submit: _submitting)).task;
      }
      // Saved: what was typed isn't a draft any more.
      unawaited(_keeper?.done());
      _draftRestored = false;
      if (!mounted) return;
      if (again && last != null) {
        setState(() {
          _added.add(last!);
          _busy = false;
          _title.clear();
          _details.clear();
          _refs = const TaskRefs();
          _paymentIds = [];
          _records = [];
          _blocker.clear();
          if (_asVisa) {
            // The next client: the same country, visa and documents.
            _visa.update(() {
              _visa.client = null;
              _visa.folder = null;
              _visa.folderNote = null;
              _visa.folderState = VisaFolderState.none;
              _visa.items = [
                for (final i in _visa.items)
                  i.copyWith(done: false, auto: false),
              ];
            });
            _autoTitle = '';
          }
          for (final k in _outputs.keys) {
            _outputs[k] = 0;
          }
        });
        // What's left for the next one (its steps, people) isn't a draft.
        unawaited(_keeper?.done());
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

  /// "Fri 11", or "today" / "tomorrow", for the Add button.
  String _dayName(DateTime d) {
    if (d == _today) return 'today';
    if (d == _addDays(_today, 1)) return 'tomorrow';
    return (d.difference(_today).inDays.abs() > 13 ? _dayFormat : _shortDay)
        .format(d);
  }

  static DateTime _addDays(DateTime d, int n) =>
      DateTime(d.year, d.month, d.day + n);

  DateTime get _thisMonday => _addDays(_today, 1 - _today.weekday);

  DateTime get _monday => _addDays(_thisMonday, 7 * _weekOffset);

  /// At the weekend, the week that counts is next week.
  int get _firstWeek => _today.weekday >= DateTime.saturday ? 1 : 0;

  /// The week shown: the one it's due in (up to 8 weeks on), else this one.
  int _initialWeek() {
    final due = _due;
    if (due != null && !due.isBefore(_addDays(_thisMonday, 7 * _firstWeek))) {
      final weeks = due.difference(_thisMonday).inDays ~/ 7;
      if (weeks <= 8) return weeks;
    }
    return _firstWeek;
  }

  /// Your open tasks due each day (to see which days are full).
  late final Map<DateTime, int> _dueCounts = () {
    final me = widget.meta.myId;
    final counts = <DateTime, int>{};
    for (final t in ref.read(reportViewProvider)?.tasks ?? const []) {
      final day = t.dueDate;
      if (day == null || !t.isOpen || t.id == _e?.id) continue;
      if (t.userId != null && t.userId != me) continue;
      counts.update(day, (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }();

  /// Who reviews a new task of your own (null: management).
  late final int? _reviewer = widget.meta.defaultReviewer(
    owner: widget.meta.myId,
  );

  InputDecoration _bare(String hint, TextStyle? style) => InputDecoration(
    hintText: hint,
    hintStyle: style,
    counterText: '',
    filled: false,
    isDense: true,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    contentPadding: const EdgeInsets.symmetric(vertical: 4),
  );

  /// ‹ or › beside the week's days.
  Widget _weekArrow(
    Clarity c, {
    required String key,
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) => SizedBox(
    width: 32,
    child: IconButton(
      key: ValueKey(key),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      color: c.textSecondary,
      disabledColor: c.textMuted.withValues(alpha: .35),
      onPressed: onPressed,
      icon: Icon(icon, size: 22),
    ),
  );

  /// A part that was added, on a card: its name, and an x to take it off.
  Widget _part(
    ThemeData theme,
    Clarity c,
    IconData icon,
    Tone tone,
    String text, {
    required String closeKey,
    required String tooltip,
    required VoidCallback onClose,
    required List<Widget> children,
  }) => _card(
    c,
    padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cardTitle(
          theme,
          icon,
          tone,
          text,
          end: IconButton(
            key: ValueKey(closeKey),
            tooltip: tooltip,
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: _busy ? null : onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ),
        const SizedBox(height: 4),
        ...children,
      ],
    ),
  );

  Widget _sectionLabel(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(
      text,
      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    ),
  );

  /// Mon to Fri of the week shown, each with how busy it is.
  Widget _dayTiles(ThemeData theme, Clarity c) {
    final days = [for (var i = 0; i < 5; i++) _addDays(_monday, i)];
    Widget tile(DateTime d) {
      final selected = d == _due;
      final past = d.isBefore(_today);
      final isToday = d == _today;
      final n = _assign ? 0 : (_dueCounts[d] ?? 0);
      final sub = past
          ? 'Past'
          : _assign
          ? (isToday ? 'Today' : '')
          : n == 0
          ? 'Free'
          : n == 1
          ? '1 task'
          : '$n tasks';
      final look = ChatColors.of(context);
      final fg = selected
          ? look.mineText
          : past
          ? c.textMuted
          : c.text;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            color: selected
                ? look.mine
                : past
                ? c.chrome
                : c.surfaceRaised,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rLg),
              side: BorderSide(
                color: selected
                    ? look.gold
                    : isToday
                    ? c.borderStrong
                    : c.border,
              ),
            ),
            child: InkWell(
              key: ValueKey('due-${dateKey(d)}'),
              borderRadius: BorderRadius.circular(Dt.rLg),
              onTap: _busy || (past && !selected)
                  ? null
                  : () => setState(() => _due = selected ? null : d),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        isToday && !_assign ? 'Today' : _shortDay.format(d),
                        maxLines: 1,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: past ? FontWeight.w500 : FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: selected
                            ? look.gold
                            : n > 2 && !past
                            ? c.warningFg
                            : c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final inWeek = _due != null && days.contains(_due);
    final small = theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary);
    const dot = SizedBox(width: 10);
    ButtonStyle link() => TextButton.styleFrom(
      foregroundColor: c.textSecondary,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The week's days, with arrows to the week before and after.
        Row(
          children: [
            _weekArrow(
              c,
              key: 'due-earlier-week',
              icon: Icons.chevron_left_rounded,
              tooltip: _weekOffset - 1 == _firstWeek
                  ? 'This week'
                  : 'The week before',
              onPressed: _busy || _weekOffset <= _firstWeek
                  ? null
                  : () => setState(() => _weekOffset--),
            ),
            Expanded(child: Row(children: [for (final d in days) tile(d)])),
            _weekArrow(
              c,
              key: 'due-next-week',
              icon: Icons.chevron_right_rounded,
              tooltip: 'The week after',
              onPressed: _busy || _weekOffset >= 8
                  ? null
                  : () => setState(() => _weekOffset++),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              key: const ValueKey('report-due'),
              style: link(),
              onPressed: _busy ? null : _pickDue,
              icon: _due != null && !inWeek
                  ? const Icon(Icons.check_rounded, size: 15)
                  : null,
              label: Text(
                _due != null && !inWeek
                    ? _dayFormat.format(_due!)
                    : 'Pick a date…',
                style: small,
              ),
            ),
            dot,
            TextButton.icon(
              key: const ValueKey('due-none'),
              style: link(),
              onPressed: _busy || _due == null
                  ? null
                  : () => setState(() {
                      _due = null;
                      _dueMinute = null;
                    }),
              icon: _due == null
                  ? const Icon(Icons.check_rounded, size: 15)
                  : null,
              label: TrText('No date', style: small),
            ),
            if (_due != null) ...[
              dot,
              TextButton.icon(
                key: const ValueKey('report-due-time'),
                style: link(),
                onPressed: _busy ? null : _pickDueTime,
                icon: const Icon(Icons.schedule, size: 15),
                label: Text(
                  'By ${dueTimeText(_dueMinute ?? ActivityReport.defaultDueMinute)}',
                  style: small,
                ),
              ),
              if (_dueMinute != null)
                IconButton(
                  key: const ValueKey('report-due-time-clear'),
                  tooltip: 'Back to 5 pm',
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy
                      ? null
                      : () => setState(() => _dueMinute = null),
                  icon: const Icon(Icons.close, size: 15),
                ),
            ],
          ],
        ),
      ],
    );
  }

  /// Something that may go with the task: opens a menu (or, without [items],
  /// does [onTap]). In a window it's a tile with its name and what is
  /// chosen ([value]); on a phone a chip that slides by over the keyboard.
  Widget _chip<T>(
    ThemeData theme,
    Clarity c, {
    required String key,
    required String label,
    required String tooltip,
    required String name,
    String? value,
    IconData? glyph,
    Tone tone = Tone.neutral,
    Widget? icon,
    bool set = false,
    List<PopupMenuEntry<T>> Function()? items,
    void Function(T)? onSelected,
    VoidCallback? onTap,
    bool plus = true,
  }) {
    final page = PhonePageScope.here(context);
    final look = c.tone(tone);
    final opens = items != null || !plus;
    final radius = BorderRadius.circular(Dt.rLg);
    final mark = icon ?? Icon(glyph, size: 17, color: look.fg);
    // Its colour is under the ink, so pointing at it and pressing it show.
    Widget onTile(Widget child) => Material(
      color: set ? c.selectedBg : c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: set ? c.borderStrong : c.border),
      ),
      child: child,
    );
    final face = page
        ? Container(
            height: 40,
            padding: const EdgeInsets.only(left: 12, right: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                mark,
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: c.text,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
                if (!opens && !set) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.add, size: 16, color: c.textMuted),
                ],
              ],
            ),
          )
        : Container(
            height: MediaQuery.textScalerOf(context).scale(56),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Container(
                  constraints: const BoxConstraints(minWidth: 34),
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: look.bg,
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: mark,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                      Text(
                        value ?? label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: set ? c.text : c.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  opens ? Icons.expand_more_rounded : Icons.add_rounded,
                  size: 18,
                  color: c.textMuted,
                ),
              ],
            ),
          );
    if (items == null) {
      return Tooltip(
        message: tooltip,
        child: onTile(
          InkWell(
            key: ValueKey(key),
            borderRadius: radius,
            onTap: _busy ? null : onTap,
            child: face,
          ),
        ),
      );
    }
    return onTile(
      PopupMenuButton<T>(
        key: ValueKey(key),
        tooltip: tooltip,
        enabled: !_busy,
        borderRadius: radius,
        position: PopupMenuPosition.under,
        onSelected: onSelected,
        itemBuilder: (_) => items(),
        child: face,
      ),
    );
  }

  /// The tiles in rows of equal ones.
  Widget _tiles(List<Widget> tiles) {
    final narrow =
        MediaQuery.sizeOf(context).width < 640 ||
        MediaQuery.textScalerOf(context).scale(10) > 13;
    final across = narrow || tiles.length == 4 ? 2 : 3;
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += across)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
            child: Row(
              children: [
                for (var k = i; k < i + across; k++) ...[
                  if (k > i) const SizedBox(width: 8),
                  Expanded(
                    child: k < tiles.length ? tiles[k] : const SizedBox(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  /// A part of the form on a card of its own.
  Widget _card(Clarity c, Widget child, {Key? key, EdgeInsets? padding}) =>
      Container(
        key: key,
        padding: padding ?? const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rLg),
        ),
        child: child,
      );

  /// A card's heading, its picture in front.
  Widget _cardTitle(
    ThemeData theme,
    IconData icon,
    Tone tone,
    String text, {
    Widget? end,
  }) => Row(
    children: [
      PickIcon(icon, tone, size: 28),
      const SizedBox(width: 10),
      Expanded(child: Text(text, style: theme.textTheme.titleMedium)),
      ?end,
    ],
  );

  /// The top of the window: what is being made, on the app's navy with its
  /// drawings, and the window's own buttons.
  Widget _band(ThemeData theme, String title) {
    final look = ChatColors.of(context);
    final small = IconButton.styleFrom(foregroundColor: look.mineMuted);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(Dt.rLg)),
      child: CustomPaint(
        painter: NavyPanel(
          look.mine,
          line: look.mineText.withValues(alpha: .07),
          gold: look.gold.withValues(alpha: .22),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 12, 16),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: look.mineSoft,
                  borderRadius: BorderRadius.circular(Dt.rLg),
                ),
                child: Icon(
                  _assign
                      ? Icons.assignment_ind_outlined
                      : _isNew
                      ? Icons.add_task_rounded
                      : Icons.edit_note_rounded,
                  size: 23,
                  color: look.gold,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: look.mineText,
                        ),
                      ),
                    ),
                    Text(
                      _assign
                          ? 'For someone on the team'
                          : _isNew
                          ? 'On your own week'
                          : 'What it’s about, and when it’s due',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: look.mineMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isNew && !_asVisa) ...[
                TextButton.icon(
                  key: const ValueKey('template-use'),
                  style: navyButton(context, main: false),
                  onPressed: _busy ? null : _useTemplate,
                  icon: const Icon(Icons.bookmarks_outlined, size: 17),
                  label: const TrText('Use a template'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: const ValueKey('template-save'),
                  tooltip: 'Save as template',
                  style: small,
                  onPressed: _busy ? null : _saveTemplate,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 20),
                ),
              ],
              IconButton(
                key: const ValueKey('report-close'),
                tooltip: 'Close',
                style: small,
                onPressed: _busy ? null : _close,
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<T> _menuItem<T>(
    String key,
    T value,
    String label, {
    bool selected = false,
    Widget? leading,
  }) => PopupMenuItem<T>(
    key: ValueKey(key),
    value: value,
    child: Row(
      children: [
        if (leading != null) ...[leading, const SizedBox(width: 10)],
        Expanded(child: Text(label)),
        if (selected) const Icon(Icons.check, size: 18),
      ],
    ),
  );

  /// Phones: the day is picked under a chip, not over everything else.
  bool _dueOpen = false;

  List<Widget> _chips(ThemeData theme, Clarity c) {
    final meta = widget.meta;
    final doneLabel = _reviewer == null
        ? 'Done, send for review'
        : 'Done, send to ${meta.nameOf(_reviewer)} for review';
    return [
      if (_isNew && !_assign)
        _chip<TaskMode>(
          theme,
          c,
          key: 'new-status',
          tooltip: 'Status',
          name: 'Status',
          label: _mode == TaskMode.done ? 'Done' : _mode.label,
          set: _mode != TaskMode.todo,
          glyph: _mode == TaskMode.done
              ? Icons.check_circle_outline
              : Icons.radio_button_unchecked,
          tone: _mode == TaskMode.done ? Tone.green : Tone.blue,
          items: () => [
            for (final m in TaskMode.values)
              _menuItem(
                'task-mode-${m.name}',
                m,
                m == TaskMode.done ? doneLabel : m.label,
                selected: _mode == m,
              ),
          ],
          onSelected: (m) => setState(() => _mode = m),
        )
      else if (!_isNew)
        _chip<ReportStatus>(
          theme,
          c,
          key: 'edit-status',
          tooltip: 'Status',
          name: 'Status',
          glyph: Icons.radio_button_unchecked,
          tone: Tone.blue,
          label: _status.label,
          set: _status != ReportStatus.toDo,
          items: () => [
            for (final s in ReportStatus.working)
              _menuItem('status-${s.code}', s, s.label, selected: _status == s),
          ],
          onSelected: (s) => setState(() => _status = s),
        ),
      _chip<TaskUrgency>(
        theme,
        c,
        key: 'new-urgency',
        tooltip: 'Urgency',
        name: 'Urgency',
        tone: switch (_urgency) {
          TaskUrgency.urgent => Tone.red,
          TaskUrgency.high => Tone.amber,
          _ => Tone.neutral,
        },
        label: _urgency.label,
        set: _urgency != TaskUrgency.normal,
        icon: UrgencyIcon(_urgency, labelled: false),
        items: () => [
          for (final u in TaskUrgency.values)
            _menuItem(
              'urgency-${u.code}',
              u,
              u.label,
              selected: _urgency == u,
              leading: UrgencyIcon(u, labelled: false),
            ),
        ],
        onSelected: (u) => setState(() => _urgency = u),
      ),
      if (_isNew && !_asVisa && ref.watch(seesTransactionsProvider))
        _chip<void>(
          theme,
          c,
          key: 'new-payments',
          tooltip: 'Payments from the Revenue page it’s about',
          label: switch (_paymentIds.length) {
            0 => 'Payments',
            1 => '1 payment',
            final n => '$n payments',
          },
          name: 'Payments',
          value: _paymentIds.isEmpty ? 'None' : null,
          set: _paymentIds.isNotEmpty || _paymentsOpen,
          glyph: Icons.payments_outlined,
          tone: Tone.amber,
          onTap: () => setState(() => _paymentsOpen = !_paymentsOpen),
        ),
      if (_isNew &&
          (_records.isNotEmpty ||
              (ref.watch(gridTablesProvider).value?.isNotEmpty ?? false)))
        _chip<void>(
          theme,
          c,
          key: 'new-records',
          tooltip: 'What in Airtable it’s about',
          label: switch (_records.length) {
            0 => 'Airtable',
            final n => '$n linked',
          },
          name: 'Airtable',
          value: _records.isEmpty ? 'None' : null,
          set: _records.isNotEmpty,
          glyph: Icons.table_chart_outlined,
          tone: Tone.green,
          onTap: _records.length >= maxTaskRecords
              ? () {}
              : () async {
                  final now = await NewTaskRecords.pick(context, _records);
                  if (now != null && mounted) setState(() => _records = now);
                },
        ),
      // Assigning: everyone goes in "Choose a person" (helpers are added
      // later, in the task's panel).
      if (_isNew && !_assign)
        _chip<void>(
          theme,
          c,
          key: 'new-helpers',
          tooltip: 'People asked to help on it',
          label: _helpers.isEmpty
              ? 'Helpers'
              : _helpers.length == 1
              ? 'With ${_helpers.single.fullName.split(' ').first}'
              : 'With ${_helpers.length} people',
          name: 'Helpers',
          value: _helpers.isEmpty ? 'Just you' : null,
          set: _helpers.isNotEmpty || _helpersOpen,
          glyph: Icons.group_add_outlined,
          tone: Tone.purple,
          onTap: () => setState(() => _helpersOpen = !_helpersOpen),
        ),
      if (!_asVisa)
        CountryMenu(
          chosen: _countries,
          keyPrefix: 'report-country',
          onChanged: (v) => setState(() => _countries = v),
          builder: (context, menu) => _chip<void>(
            theme,
            c,
            key: 'new-countries',
            tooltip: _countries.isEmpty
                ? 'Countries it’s about'
                : countryNames(_countries),
            // Chosen: just their flags (named when pointed at), so it
            // stays beside Helpers.
            label: switch (_countries.length) {
              0 => 'Countries',
              1 => countryNames(_countries),
              <= 3 => '',
              final n => '+${n - 3}',
            },
            name: 'Countries',
            value: switch (_countries.length) {
              0 => 'None',
              <= 3 => countryNames(_countries),
              final n => '$n countries',
            },
            set: _countries.isNotEmpty,
            glyph: Icons.flag_outlined,
            tone: _countries.isEmpty ? Tone.blue : Tone.neutral,
            icon: _countries.isEmpty
                ? null
                : TaskFlags(
                    _countries.take(3).toList(),
                    height: 12,
                    named: false,
                  ),
            // A menu (its flag says so), so no "+": it sits beside Helpers.
            plus: false,
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
    ];
  }

  Widget _dialog(BuildContext context, ThemeData theme) {
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final dept = _dept;
    final hasOutputs = dept != null && dept.outputs.isNotEmpty && !_assign;
    final blocked = !_isNew && !_assign && _status.needsReason;
    final waiting = _status == ReportStatus.waiting;
    final title = _assign
        ? 'Assign a task'
        : !_isNew
        ? 'Edit task'
        : 'New task';
    final primary = _assign
        ? (_people.length > 1 ? 'Assign to ${_people.length}' : 'Assign')
        : !_isNew
        ? 'Save'
        : _submitting
        ? 'Send for review'
        : _due == null
        ? 'Add task'
        : 'Add to ${_dayName(_due!)}';
    final apple = switch (theme.platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => true,
      _ => false,
    };
    final phone = MediaQuery.sizeOf(context).width < 600;
    final page = PhonePageScope.here(context);
    // A visa task's documents are its checklist, set in the Visa tab.
    final extras = [
      if (!_submitting && !_asVisa) 'checklist',
      if (!_submitting && !_asVisa) 'repeat',
      if (hasOutputs && !_submitting) 'counts',
    ];
    final showMore =
        !_asVisa && (_moreOpen || _checklist.isNotEmpty || _repeat != null);
    final outputs = hasOutputs && (showMore || _submitting);

    final save = FilledButton(
      key: const ValueKey('report-save'),
      style:
          (_assign || !_isNew || _submitting
                  ? inkButton(theme, big: true)
                  : amberButton(theme, big: true))
              .copyWith(
                textStyle: WidgetStatePropertyAll(
                  theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
      onPressed: _busy ? null : _save,
      child: WorkingWords(
        _busy,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _assign || _submitting
                  ? Icons.send_rounded
                  : _isNew
                  ? Icons.add_task_rounded
                  : Icons.check_rounded,
              size: 18,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                primary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!phone) ...[
              const SizedBox(width: 10),
              KeyHint(apple ? '⌘↵' : 'Ctrl ↵'),
            ],
          ],
        ),
      ),
    );
    // Phones: what may go with it slides by, over the keyboard, and the
    // button is under the thumb that types.
    final chips = page
        ? [
            if (!_submitting)
              _chip<void>(
                theme,
                c,
                key: 'new-due',
                tooltip: 'When it’s due',
                name: 'Due',
                label: _due == null ? 'Due' : _capitalised(_dayName(_due!)),
                set: _due != null || _dueOpen,
                glyph: Icons.calendar_today_outlined,
                tone: Tone.amber,
                onTap: () => setState(() => _dueOpen = !_dueOpen),
              ),
            ..._chips(theme, c),
            if (!showMore && extras.isNotEmpty)
              _chip<void>(
                theme,
                c,
                key: 'report-more',
                tooltip: _capitalised(_listed(extras)),
                name: 'More',
                glyph: Icons.checklist_rounded,
                tone: Tone.blue,
                label: _capitalised(_listed(extras)),
                onTap: () => setState(() => _moreOpen = true),
              ),
          ]
        : const <Widget>[];

    return AppDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      making: _isNew,
      tools: [
        if (_isNew)
          PhoneMoreMenu(
            key: const ValueKey('task-form-more'),
            items: [
              if (!_asVisa) ...[
                (
                  key: const ValueKey('template-use'),
                  icon: Icons.bookmarks_outlined,
                  label: 'Use a template',
                  onTap: () => _busy ? null : _useTemplate(),
                ),
                (
                  key: const ValueKey('template-save'),
                  icon: Icons.bookmark_add_outlined,
                  label: 'Save as template',
                  onTap: () => _busy ? null : _saveTemplate(),
                ),
              ],
              (
                key: const ValueKey('report-save-another'),
                icon: _another
                    ? Icons.check_box_outlined
                    : Icons.check_box_outline_blank,
                label: 'Create another after this',
                onTap: () => setState(() => _another = !_another),
              ),
            ],
          ),
      ],
      titlePadding: EdgeInsets.zero,
      contentPadding: EdgeInsets.zero,
      actionsPadding: EdgeInsets.zero,
      title: page ? Text(title) : _band(theme, title),
      scrollable: page,
      content: _scrolls(
        page,
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_draftRestored || (_templateName != null && !_asVisa))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_templateName != null && !_asVisa)
                      Row(
                        key: const ValueKey('template-used'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.bookmark_outline,
                            size: 14,
                            color: c.textMuted,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'From template “$_templateName”',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: muted,
                            ),
                          ),
                        ],
                      ),
                    if (_draftRestored)
                      DraftRestoredLine(
                        keyPrefix: 'task-draft',
                        onDiscard: _discardDraft,
                      ),
                  ],
                ),
              ),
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
            if (_assign && _isNew) ...[
              SoftSegments<bool>(
                key: const ValueKey('assign-kind'),
                expand: true,
                options: const [
                  (false, 'Task', ValueKey('assign-kind-task')),
                  (true, 'Visa', ValueKey('assign-kind-visa')),
                ],
                selected: _visaMode,
                onChanged: (v) {
                  if (_busy || v == _visaMode) return;
                  setState(() {
                    _visaMode = v;
                    _error = null;
                    // A title the Visa tab filled in goes with it.
                    if (!v && _title.text.trim() == _autoTitle.trim()) {
                      _title.clear();
                      _autoTitle = '';
                    }
                  });
                  // Back on Visa: its title again (unless one was typed).
                  if (v) _visaChanged();
                },
              ),
              const SizedBox(height: 16),
            ],
            if (_assign) ...[
              _card(
                c,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _peoplePicker(theme, muted),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_asVisa) ...[
              const SizedBox(height: 6),
              VisaFields(controller: _visa, enabled: !_busy),
              const SizedBox(height: 18),
            ],
            _written(c, [
              TextField(
                key: const ValueKey('report-description'),
                controller: _title,
                autofocus: !_assign,
                enabled: !_busy,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                spellCheckConfiguration: AppSpellCheck.configuration,
                contextMenuBuilder: spellCheckMenu,
                textInputAction: TextInputAction.next,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                ),
                decoration: _bare(
                  _submitting
                      ? 'What you did, e.g. Followed up 12 applications'
                      : 'Task title',
                  theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.3,
                    color: c.textMuted,
                  ),
                ),
              ),
              // A line under the title: where the details go.
              Divider(height: 18, thickness: 1, color: c.borderSubtle),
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
                  spellCheckConfiguration: AppSpellCheck.configuration,
                  contextMenuBuilder: spellCheckMenu,
                  style: theme.textTheme.bodyLarge,
                  decoration: _bare(
                    _submitting
                        ? 'What was done, for the reviewer. Type @ to tell someone.'
                        : _asVisa
                        ? 'What to know about the client. Type @ to tell someone.'
                        : 'Add details. Type @ to tell someone.',
                    theme.textTheme.bodyLarge?.copyWith(color: c.textMuted),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            if (_submitting)
              Container(
                key: const ValueKey('report-done-note'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.chrome,
                  borderRadius: BorderRadius.circular(Dt.rSm),
                ),
                child: Text(
                  'Dated today (${taskDay(_today, today: _today)}) and '
                  'sent to ${_reviewer == null ? 'management' : widget.meta.nameOf(_reviewer)} '
                  'to review.',
                  style: theme.textTheme.bodySmall,
                ),
              )
            else if (!page || _dueOpen)
              _card(
                c,
                key: const ValueKey('report-due-box'),
                padding: EdgeInsets.fromLTRB(
                  phone ? 10 : 14,
                  14,
                  phone ? 10 : 14,
                  8,
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _cardTitle(
                      theme,
                      Icons.calendar_today_outlined,
                      Tone.amber,
                      'When is it due?',
                    ),
                    const SizedBox(height: 12),
                    _dayTiles(theme, c),
                  ],
                ),
              ),
            if (!page) ...[
              const SizedBox(height: 12),
              _tiles(_chips(theme, c)),
            ],
            if (blocked) ...[
              const SizedBox(height: 12),
              AppField(
                waiting
                    ? 'Waiting on who or what? (required)'
                    : 'Why is it blocked? (required)',
                child: TextField(
                  key: const ValueKey('report-blocker'),
                  controller: _blocker,
                  enabled: !_busy,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: 1000,
                  textCapitalization: TextCapitalization.sentences,
                  spellCheckConfiguration: AppSpellCheck.configuration,
                  contextMenuBuilder: spellCheckMenu,
                  decoration: InputDecoration(
                    hintText: waiting
                        ? 'A person, a reply, a document… No due-time alert meanwhile.'
                        : 'The problem, and the help you need',
                    counterText: '',
                  ),
                ),
              ),
            ],
            if (!_refs.isEmpty && !_asVisa) ...[
              const SizedBox(height: 12),
              _part(
                theme,
                c,
                Icons.school_outlined,
                Tone.blue,
                'Students',
                closeKey: 'report-students-close',
                tooltip: 'Take the students off',
                onClose: () => setState(() => _refs = const TaskRefs()),
                children: [
                  StudentRefsChips(
                    key: const ValueKey('report-students'),
                    refs: _refs,
                    enabled: !_busy,
                    keyPrefix: 'report-student',
                    onChanged: (r) => setState(() => _refs = r),
                  ),
                ],
              ),
            ],
            if (_paymentsOpen && _isNew && !_asVisa) ...[
              const SizedBox(height: 12),
              _part(
                theme,
                c,
                Icons.payments_outlined,
                Tone.amber,
                'Payments',
                closeKey: 'report-payments-close',
                tooltip: 'No payments: close this',
                onClose: () => setState(() {
                  _paymentIds = [];
                  _paymentsOpen = false;
                }),
                children: [
                  TaskPaymentsField(
                    key: const ValueKey('report-payments'),
                    ids: _paymentIds,
                    reference: _refs.text,
                    enabled: !_busy,
                    keyPrefix: 'report',
                    onLink: (id, on) => setState(
                      () => _paymentIds = on
                          ? [..._paymentIds, if (!_paymentIds.contains(id)) id]
                          : [
                              for (final x in _paymentIds)
                                if (x != id) x,
                            ],
                    ),
                  ),
                ],
              ),
            ],
            if (_records.isNotEmpty && _isNew) ...[
              const SizedBox(height: 12),
              _part(
                theme,
                c,
                Icons.table_chart_outlined,
                Tone.green,
                'Airtable',
                closeKey: 'report-records-close',
                tooltip: 'Nothing from Airtable: close this',
                onClose: () => setState(() => _records = []),
                children: [
                  NewTaskRecords(
                    key: const ValueKey('report-records'),
                    records: _records,
                    enabled: !_busy,
                    onChanged: (now) => setState(() => _records = now),
                  ),
                ],
              ),
            ],
            if (_helpersOpen && _isNew && !_assign) ...[
              const SizedBox(height: 12),
              _part(
                theme,
                c,
                Icons.group_add_outlined,
                Tone.purple,
                'Helpers',
                closeKey: 'report-helpers-close',
                tooltip: 'No helpers: close this',
                onClose: () => setState(() {
                  _helpers = const [];
                  _helpersOpen = false;
                }),
                children: [
                  PeopleField(
                    key: const ValueKey('report-helpers'),
                    people: widget.meta.everyone(except: {widget.meta.myId}),
                    chosen: _helpers,
                    enabled: !_busy,
                    keyPrefix: 'report-helper',
                    hint: 'Ask someone to help',
                    onChanged: (h) => setState(() => _helpers = h),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TrText(
                      'They see it on their week, tick its steps and join the '
                      'conversation, and get a notification.',
                      style: muted,
                    ),
                  ),
                ],
              ),
            ],
            if (!page && !showMore && extras.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: DashedBorder(
                  color: c.borderStrong,
                  radius: Dt.rLg,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const ValueKey('report-more'),
                      borderRadius: BorderRadius.circular(Dt.rLg),
                      onTap: _busy
                          ? null
                          : () => setState(() => _moreOpen = true),
                      child: Padding(
                        padding: const EdgeInsets.all(11),
                        child: Row(
                          children: [
                            const PickIcon(
                              Icons.checklist_rounded,
                              Tone.blue,
                              size: 34,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _capitalised(_listed(extras)),
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  TrText(
                                    'Break it into steps, or have it come '
                                    'back every week or month',
                                    style: muted,
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.add_rounded,
                              size: 18,
                              color: c.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (showMore && !_submitting) ...[
              const SizedBox(height: 12),
              _card(
                c,
                ChecklistEditor(
                  key: const ValueKey('report-checklist'),
                  items: _checklist,
                  enabled: !_busy,
                  people: widget.meta.mentionable,
                  links: checklistLinks(
                    ref,
                    reference: _refs.text,
                    task: _e?.id,
                  ),
                  onChanged: (items) {
                    setState(() => _checklist = items);
                    _typedDraft();
                  },
                ),
              ),
              _sectionLabel(theme, 'Repeats'),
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
            if (outputs) ...[
              _sectionLabel(theme, 'Department counts'),
              for (final o in dept.outputs)
                CountStepper(
                  key: ValueKey('output-${o.key}'),
                  label: o.label,
                  value: _outputs[o.key] ?? 0,
                  enabled: !_busy,
                  onChanged: (v) => setState(() => _outputs[o.key] = v),
                ),
            ],
            if (_due != null && !_submitting)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'Due ${_dayYearFormat.format(_due!)} by '
                  '${dueTimeText(_dueMinute ?? ActivityReport.defaultDueMinute)}. '
                  'If it isn’t done by then, you'
                  '${_assign || (_e?.isAssigned ?? false) ? ' both' : ''} '
                  'get a notification.',
                  style: muted,
                ),
              ),
            if (_error != null && !page) ...[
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
      actions: page
          ? [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        key: const ValueKey('report-error'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  SingleChildScrollView(
                    key: const ValueKey('task-form-chips'),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (i, chip) in chips.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          chip,
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  save,
                ],
              ),
            ]
          : [
              // Create another on the left, the buttons on the right; on a narrow
              // window the buttons go under it.
              Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(
                  phone ? 12 : 24,
                  14,
                  phone ? 16 : 32,
                  18,
                ),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.borderSubtle)),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 8,
                  children: [
                    if (_isNew)
                      InkWell(
                        key: const ValueKey('report-save-another'),
                        borderRadius: BorderRadius.circular(Dt.rSm),
                        onTap: _busy
                            ? null
                            : () => setState(() => _another = !_another),
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeFocus(
                                child: Checkbox(
                                  value: _another,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: _busy
                                      ? null
                                      : (v) => setState(
                                          () => _another = v ?? false,
                                        ),
                                ),
                              ),
                              Flexible(
                                child: TrText(
                                  'Create another',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: c.textSecondary,
                            textStyle: theme.textTheme.bodyLarge,
                          ),
                          onPressed: _busy ? null : _close,
                          child: Text(_added.isEmpty ? 'Cancel' : 'Close'),
                        ),
                        const SizedBox(width: 12),
                        Flexible(child: save),
                      ],
                    ),
                  ],
                ),
              ),
            ],
    );
  }

  /// The title and the details, on a card of their own.
  Widget _written(Clarity c, List<Widget> fields) => _card(
    c,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: fields),
  );

  /// In a window the form scrolls under its top; a phone's page scrolls by
  /// itself.
  Widget _scrolls(bool page, Widget form) => page
      ? form
      : SizedBox(
          width: 660,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
            child: form,
          ),
        );

  static String _listed(List<String> parts) => parts.length < 2
      ? parts.join()
      : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

  static String _capitalised(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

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

  List<Widget> _peoplePicker(ThemeData theme, TextStyle? muted) {
    final meta = widget.meta;
    final chosen = [
      for (final p in _assignable)
        if (_people.contains(p.id)) p,
    ];
    final left = _assignable.length - chosen.length;
    return [
      _cardTitle(
        theme,
        Icons.person_add_alt_1_outlined,
        Tone.blue,
        'Who is it for?',
        end: chosen.length > 1
            ? Text('${chosen.length} people', style: muted)
            : null,
      ),
      const SizedBox(height: 10),
      // Type a name or department straight into the field; the matches
      // open under it.
      _PersonSearchField(
        key: const ValueKey('assign-person-box'),
        people: [
          for (final p in _assignable)
            if (!_people.contains(p.id)) p,
        ],
        meta: meta,
        enabled: !_busy && left > 0,
        hint: chosen.isEmpty ? 'Choose a person' : 'Add another',
        until: _due,
        onPicked: (id) => setState(() => _people.add(id)),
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
                avatar: Initial(p.fullName, size: 22),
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
        AwayNote({for (final p in chosen) p.id: p.fullName}, until: _due),
      ],
      const SizedBox(height: 6),
      TrText(
        'Each person gets their own copy and a notification. It comes back '
        'to you for review.',
        style: muted,
      ),
    ];
  }
}

/// The "For" field: type a name or department and pick from the matches
/// that open under it (everyone shows while it's empty), each with their
/// department.
class _PersonSearchField extends StatefulWidget {
  const _PersonSearchField({
    super.key,
    required this.people,
    required this.meta,
    required this.enabled,
    required this.hint,
    required this.onPicked,
    this.until,
  });

  /// When the task is due: who's on leave before then is said by their name.
  final DateTime? until;

  final List<ReportPerson> people;
  final ReportsMeta meta;
  final bool enabled;
  final String hint;
  final ValueChanged<int> onPicked;

  @override
  State<_PersonSearchField> createState() => _PersonSearchFieldState();
}

class _PersonSearchFieldState extends State<_PersonSearchField> {
  final _text = TextEditingController();
  late final _focus = FocusNode(debugLabel: 'assign person')
    ..addListener(_focused);

  void _focused() {
    if (_focus.hasFocus) refreshAutocomplete(_text);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String _department(ReportPerson p) =>
      widget.meta.department(p.departmentId)?.name ?? 'No department';

  List<ReportPerson> _matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return widget.people;
    final starts = <ReportPerson>[];
    final inside = <ReportPerson>[];
    for (final p in widget.people) {
      final n = p.fullName.toLowerCase();
      if (n.split(RegExp(r'\s+')).any((w) => w.startsWith(q))) {
        starts.add(p);
      } else if (n.contains(q) || _department(p).toLowerCase().contains(q)) {
        inside.add(p);
      }
    }
    return [...starts, ...inside];
  }

  void _pick(ReportPerson p) {
    widget.onPicked(p.id);
    _text.clear();
    // Ready for the next one.
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return RawAutocomplete<ReportPerson>(
      textEditingController: _text,
      focusNode: _focus,
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      displayStringForOption: (p) => p.fullName,
      optionsBuilder: (value) =>
          _focus.hasFocus ? _matches(value.text) : const <ReportPerson>[],
      onSelected: _pick,
      fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
        key: const ValueKey('assign-person'),
        controller: controller,
        focusNode: focus,
        enabled: widget.enabled,
        textCapitalization: TextCapitalization.words,
        onTap: () => refreshAutocomplete(controller),
        onSubmitted: (_) {
          final m = _matches(controller.text);
          if (controller.text.trim().isNotEmpty && m.isNotEmpty) {
            _pick(m.first);
          }
        },
        decoration: InputDecoration(
          isDense: true,
          prefixIcon: const Icon(Icons.search, size: 18),
          hintText: '${widget.hint} – name or department',
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) {
        final list = options.toList();
        return Align(
          alignment: AlignmentDirectional.topStart,
          child: Material(
            key: const ValueKey('assign-options'),
            color: c.surfaceRaised,
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: .25),
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
              child: list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: TrText(
                        'Nobody matches.',
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(4),
                      shrinkWrap: true,
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final p = list[i];
                        final lit =
                            AutocompleteHighlightedOption.of(context) == i;
                        return InkWell(
                          key: ValueKey('assign-${p.id}'),
                          borderRadius: BorderRadius.circular(Dt.rSm),
                          onTap: () => onSelected(p),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: lit ? c.selectedBg : null,
                              borderRadius: BorderRadius.circular(Dt.rSm),
                            ),
                            child: Row(
                              children: [
                                Initial(p.fullName, size: 26),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        p.fullName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      Text(
                                        _department(p),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: c.textMuted),
                                      ),
                                      AwayLine(p.id, until: widget.until),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        );
      },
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
}) => Usage.form(
  'send-for-review',
  () => showAppDialog<SaveOutcome>(
    page: true,
    context: context,
    barrierDismissible: false,
    builder: (_) => ReportTheme(
      child: _SubmitDialog(meta: meta, task: task),
    ),
  ),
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
  late final bool _titleEditable = _own;

  /// Their own work: its details say what was done. What someone else asked
  /// for stays as they wrote it, and what was done goes in the note.
  late final bool _own =
      TaskRole.of(widget.task, widget.meta.myId) != TaskRole.doer;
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
              details: _own ? _details.text : null,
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
    // Who reviews it: the one picked for it, else whoever gave it.
    final reviewer = t.reviewerName.trim().isNotEmpty
        ? t.reviewerName.trim()
        : t.isAssigned && t.assignedByName.isNotEmpty
        ? t.assignedByName
        : 'your department head or manager';
    return AppDialog(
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
              TrText(
                'What you sent before is filled in. Change what was asked '
                'for and send it again.',
                style: muted,
              ),
              const SizedBox(height: 12),
            ],
            if (_titleEditable)
              AppField(
                'Task',
                child: TextField(
                  key: const ValueKey('submit-title'),
                  controller: _title,
                  enabled: !_busy,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.sentences,
                  spellCheckConfiguration: AppSpellCheck.configuration,
                  contextMenuBuilder: spellCheckMenu,
                  decoration: const InputDecoration(counterText: ''),
                ),
              )
            else
              Text(
                t.description,
                style: theme.textTheme.titleSmall?.copyWith(height: 1.3),
              ),
            const SizedBox(height: 12),
            if (_own) ...[
              AppField(
                'What you did',
                child: TextField(
                  key: const ValueKey('submit-details'),
                  controller: _details,
                  autofocus: !_returned,
                  enabled: !_busy,
                  minLines: 2,
                  maxLines: 8,
                  maxLength: 4000,
                  textCapitalization: TextCapitalization.sentences,
                  spellCheckConfiguration: AppSpellCheck.configuration,
                  contextMenuBuilder: spellCheckMenu,
                  decoration: const InputDecoration(
                    hintText: 'The work done, results, anything left over',
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ] else if (t.details.trim().isNotEmpty) ...[
              Text(
                t.details.trim(),
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: c.textSecondary,
                ),
              ),
              // (The next field's label stands on its line.)
              const SizedBox(height: 18),
            ],
            if (dept != null && dept.outputs.isNotEmpty) ...[
              TrText(
                'Department counts',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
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
            AppField(
              _returned
                  ? 'What you changed (optional)'
                  : _own
                  ? 'Note to $reviewer (optional)'
                  : 'What you did (optional)',
              child: TextField(
                key: const ValueKey('submit-note'),
                controller: _note,
                autofocus: !_own,
                enabled: !_busy,
                minLines: _own ? 1 : 2,
                maxLines: _own ? 4 : 8,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                spellCheckConfiguration: AppSpellCheck.configuration,
                contextMenuBuilder: spellCheckMenu,
                decoration: InputDecoration(
                  hintText: _own
                      ? null
                      : 'The work done, results, anything left over',
                  counterText: '',
                ),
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
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton.icon(
          key: const ValueKey('submit-confirm'),
          onPressed: _busy ? null : _submit,
          icon: _busy
              ? const LogoLoading(size: 14)
              : const Icon(Icons.send, size: 16),
          label: Text(_returned ? 'Send again' : 'Send for review'),
        ),
      ],
    );
  }
}
