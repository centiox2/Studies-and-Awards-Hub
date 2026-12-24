import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/app_diagnostic_log.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/drafts.dart';
import '../../services/edit_queue.dart';
import '../../state/app_visibility.dart';
import '../../state/app_state.dart';
import 'checklist.dart';
import 'comment_reactions.dart';
import 'checklist_links.dart';
import 'people_field.dart';
import 'report_editor.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'student_refs_field.dart';
import 'task_countries.dart';
import 'visa_panel.dart';
import 'task_files.dart';
import '../revenue/payment_links.dart' show TaskPaymentsField;
import '../../widgets/app_select.dart';
import '../../widgets/draft_line.dart';
import '../../widgets/mentions.dart';
import '../../services/spell_check.dart';

/// From this width the task opens as a panel on the right; narrower, it
/// fills the screen with a back arrow.
const double _panelFrom = 600;

/// From this panel width the fields sit in a column on the right.
const double _twoColumnsFrom = 820;

/// A task in full: what it is, its steps, files and conversation, and on
/// the right its status, due day, urgency, who it's for and who reviews
/// it. Each person sees what they may change (the rest is plain text with
/// a lock) and one main action. True when it changed.
Future<bool> showReportDetails(
  BuildContext context, {
  required ReportsMeta meta,
  required ActivityReport report,
}) async {
  if (report.id case final id?) {
    noteViewed(
      ProviderScope.containerOf(context, listen: false),
      AppLink.task(id),
      report.description,
      subtitle: [
        if (report.userName.isNotEmpty) report.userName,
        'Task #$id',
      ].join(' · '),
    );
  }
  final phone = MediaQuery.sizeOf(context).width < _panelFrom;
  if (phone) {
    return await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => _TaskDetail(
              key: const ValueKey('task-detail'),
              meta: meta,
              task: report,
              page: true,
            ),
          ),
        ) ??
        false;
  }
  return await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Close',
        barrierColor: const Color(0x730A0E14),
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, _, _) => Align(
          alignment: Alignment.centerRight,
          child: _TaskDetail(
            key: const ValueKey('task-detail'),
            meta: meta,
            task: report,
            page: false,
          ),
        ),
        transitionBuilder: (_, animation, _, child) => SlideTransition(
          position: Tween(begin: const Offset(0.15, 0), end: Offset.zero)
              .animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
          child: FadeTransition(opacity: animation, child: child),
        ),
      ) ??
      false;
}

/// One line of the conversation: a comment (a bubble) or something that
/// happened (a quiet line in the middle).
typedef _Entry = ({
  DateTime at,
  int? userId,
  String who,
  String text,
  ReportComment? comment,
  CommentKind? kind,
  String body,
});

final _dayTime = DateFormat('EEE d MMM, HH:mm');
final _time = DateFormat('HH:mm');
final _longDay = DateFormat('EEE d MMM y');
final _day = DateFormat('EEE d MMM');
final _weekday = DateFormat('EEE');

enum _Saving { idle, saving, saved, failed }

class _TaskDetail extends ConsumerStatefulWidget {
  const _TaskDetail({
    super.key,
    required this.meta,
    required this.task,
    required this.page,
  });

  final ReportsMeta meta;
  final ActivityReport task;

  /// Full screen (phones) rather than a side panel.
  final bool page;

  @override
  ConsumerState<_TaskDetail> createState() => _TaskDetailState();
}

class _TaskDetailState extends ConsumerState<_TaskDetail> {
  late ActivityReport _task = widget.task;
  late final _title = TextEditingController(text: _task.description);

  TextStyle? _titleStyle(ThemeData theme) =>
      theme.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w800,
        fontSize: 26,
        height: 1.2,
        letterSpacing: -0.3,
      );

  /// Already large: past ×1.4 it splits words on a phone.
  TextScaler _titleScale(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4);

  /// The title is shown as text with a pencil; pressing the pencil makes
  /// it a field (until it loses focus).
  late bool _editingTitle = _task.description.trim().isEmpty;
  late final FocusNode _titleFocus = FocusNode()
    ..addListener(() {
      if (!_titleFocus.hasFocus &&
          _editingTitle &&
          _title.text.trim().isNotEmpty &&
          mounted) {
        setState(() => _editingTitle = false);
      }
    });
  late final _details = MentionController(text: _task.details);
  late final _blocker = TextEditingController(text: _task.blocker);
  late Map<String, int> _counts = {..._task.outputs};
  final _comment = MentionController();
  final _returnNote = TextEditingController();

  /// The comment being answered (null: none), and the answer's box.
  int? _replyTo;
  final _reply = MentionController();

  /// The comment box's text is kept on this device until it's sent.
  DraftKeeper? _commentDraft;
  bool _commentRestored = false;

  /// So are an unsent reply (with the comment it answers) and the note for
  /// returning the task.
  DraftKeeper? _replyDraft;
  DraftKeeper? _returnDraft;
  bool _replyRestored = false;

  List<ReportComment>? _comments;
  List<ReportChange>? _history;
  bool _busy = false;
  bool _changed = false;

  /// The task itself was changed here (fields, pickers, steps): there's
  /// something for Confirm changes to confirm.
  bool _edits = false;
  ReportStatus? _blocking;
  bool _returning = false;
  bool _editingDetails = false;
  String? _error;
  String? _returnError;
  _Saving _saving = _Saving.idle;
  Timer? _typing;

  /// The conversation (comments and the changes made) is fetched again
  /// shortly after each save, and every [feedEvery] while it's open, so
  /// changes show without waiting for someone to comment.
  Timer? _feedSoon;
  Timer? _feedLive;
  static const feedEvery = Duration(seconds: 15);

  ReportsMeta get meta => widget.meta;
  DateTime get _today => meta.today;
  Department? get _dept => meta.department(_task.departmentId);
  bool get _admin => ref.read(isAdminProvider);
  TaskRights get _rights =>
      TaskRights.of(_task, meta, blocked: ref.read(blockedActionsProvider));
  bool get _mine => _task.userId == meta.myId;

  /// Why its fields can't be changed now.
  String get _lockedWhy => _task.review == ReviewState.approved
      ? 'Final once approved'
      : 'Locked while it’s with the reviewer';

  String _first(String name) {
    final n = name.trim();
    if (n.isEmpty) return 'Someone';
    return n.split(RegExp(r'\s+')).first;
  }

  String get _doer => _mine ? 'You' : _first(_task.userName);
  String get _assigner => _task.assignedBy == meta.myId
      ? 'you'
      : _first(
          _task.assignedByName.isEmpty
              ? meta.nameOf(_task.assignedBy)
              : _task.assignedByName,
        );
  String get _reviewer {
    final all = _reviewers(_task);
    if (all.isEmpty) return 'Management';
    final names = [
      for (final r in all) r.id == meta.myId ? 'You' : _first(r.fullName),
    ];
    return names.length == 1
        ? names.single
        : '${names.take(names.length - 1).join(', ')} or ${names.last}';
  }

  /// Who it can be given to: everyone active but whoever has it now.
  List<MentionPerson> get _givable => meta.everyone(except: {?_task.userId});

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _details]) {
      c.addListener(_typed);
    }
    _load();
    _keepCommentDraft();
    _keepReplyDraft();
    _keepReturnDraft();
    _feedLive = Timer.periodic(feedEvery, (_) {
      if (mounted && ref.read(appVisibleProvider)) _refreshFeed();
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _feedSoon?.cancel();
    _feedLive?.cancel();
    _titleFocus.dispose();
    _commentDraft?.dispose();
    _replyDraft?.dispose();
    _returnDraft?.dispose();
    _reply.dispose();
    for (final c in [_title, _details, _blocker, _comment, _returnNote]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final id = _task.id;
    if (id == null || !_task.isSaved) {
      setState(() {
        _comments = const [];
        _history = const [];
      });
      return;
    }
    final service = ref.read(dailyReportsProvider);
    // Shown at once from the last time; newer ones replace them below.
    final keptComments = service.cachedComments(id);
    final keptHistory = service.cachedHistory(id);
    if (keptComments != null || keptHistory != null) {
      setState(() {
        _comments ??= keptComments;
        _history ??= keptHistory;
      });
    }
    // Given to you and opened for the first time: no longer new. The
    // reviewer opening it sent: it can't be taken back from then.
    if (_task.isNewFor(meta.myId) ||
        (_task.isSubmitted && _rights.review && _task.reviewSeenAt == null)) {
      service.open(id).catchError((_) {});
    }
    service
        .comments(id)
        .then((c) {
          if (mounted) setState(() => _comments = c);
        })
        .catchError((_) {
          if (mounted) setState(() => _comments ??= const []);
        });
    service
        .history(id)
        .then((h) {
          if (mounted) setState(() => _history = h);
        })
        .catchError((_) {
          if (mounted) setState(() => _history ??= const []);
        });
  }

  /// Fetches the comments and changes again; on failure the ones shown
  /// stay.
  Future<void> _refreshFeed() async {
    final id = _task.id;
    if (id == null || !_task.isSaved || _task.pending) return;
    final service = ref.read(dailyReportsProvider);
    final before = _comments;
    try {
      final (comments, history) = await (
        service.comments(id),
        service.history(id),
      ).wait;
      if (!mounted || _task.id != id) return;
      setState(() {
        // One sent (or a reaction) meanwhile may not be in what was read:
        // what's shown stays until the next time.
        if (identical(_comments, before)) _comments = comments;
        _history = history;
      });
    } catch (_) {
      // Offline or a hiccup: try again next time.
    }
  }

  /// Fetches the conversation again once a burst of saves is over.
  void _feedAfterSave() {
    _feedSoon?.cancel();
    _feedSoon = Timer(const Duration(milliseconds: 600), _refreshFeed);
  }

  void _snack(String text) => reportSnack(ScaffoldMessenger.of(context), text);

  Future<void> _close() async {
    // Counts can be changed by whoever does it, who may not edit the rest:
    // one just pressed is still to be saved.
    final counting = _typing?.isActive ?? false;
    _typing?.cancel();
    // What's typed isn't saved (or saving it just failed): asked first,
    // so it isn't lost without a word.
    if (_rights.editContent
        ? !await _autosave()
        : counting && !await _save(_edited, quiet: true)) {
      if (!mounted || !await _askLeaveUnsaved()) return;
    }
    if (mounted) Navigator.of(context).pop(_changed);
  }

  /// Asks whether to close with what's typed not saved.
  Future<bool> _askLeaveUnsaved() async {
    final c = Clarity.of(Theme.of(context));
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AlertDialog(
          key: const ValueKey('unsaved-task-dialog'),
          title: const Text('Close without saving?'),
          content: SizedBox(
            width: 360,
            child: Text(
              '${_error ?? 'Your changes couldn’t be saved.'} '
              'If you close now, what you typed is lost.',
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('keep-editing'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              key: const ValueKey('close-unsaved'),
              style: TextButton.styleFrom(foregroundColor: c.negativeFg),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Close anyway'),
            ),
          ],
        ),
      ),
    );
    return leave == true;
  }

  // ------------------------------------------------------------ Editing ---

  /// The students, as shown (saved as soon as they change).
  late TaskRefs _refs = TaskRefs.parse(_task.reference);

  String get _reference => _refs.text;

  Map<String, int> get _outputs => {
    for (final e in _counts.entries)
      if (e.value > 0) e.key: e.value,
  };

  /// What's typed here differs from what's saved.
  bool get _typedChanges =>
      _title.text.trim() != _task.description ||
      // A count changed and not saved yet.
      !mapEquals(_outputs, _task.outputs) ||
      _details.text != _task.details ||
      _reference != TaskRefs.parse(_task.reference).text;

  void _typed() {
    if (!mounted) return;
    setState(() {});
    if (!_rights.editContent || !_typedChanges) return;
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 900), _autosave);
  }

  /// The task with what's typed (and counted) here.
  ActivityReport _edited() => !(mounted ? _rights.editContent : _mayEdit)
      ? _task.copyWith(outputs: _outputs)
      : _task.copyWith(
          description: _title.text.trim(),
          details: _details.text,
          reference: _reference,
          outputs: _outputs,
        );

  /// Saves what's typed (after a pause in typing). False when it
  /// couldn't be saved (the reason is shown).
  Future<bool> _autosave() async {
    // One on its way may be saving just this.
    await _sending;
    if (!mounted || !_typedChanges || _busy) return true;
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return false;
    }
    return _save(_edited, quiet: true);
  }

  /// The save on its way.
  Future<bool>? _sending;

  /// Whether its fields may be changed, for a save that goes after closing.
  bool _mayEdit = false;

  /// Saves what [next] gives; the fields keep what's typed since. One at a
  /// time, each starting from what the one before it saved: a save sends the
  /// whole task, so two at once would undo each other's change.
  Future<bool> _save(
    ActivityReport Function() next, {
    bool quiet = false,
  }) async {
    final outbox = ref.read(reportOutboxProvider.notifier);
    _mayEdit = _rights.editContent;
    while (_sending != null) {
      await _sending;
    }
    final run = _sending = _saveNow(outbox, next, quiet: quiet);
    try {
      return await run;
    } finally {
      _sending = null;
    }
  }

  Future<bool> _saveNow(
    ReportOutboxNotifier outbox,
    ActivityReport Function() make, {
    required bool quiet,
  }) async {
    // Closed while it waited for the one before: still saved.
    if (!mounted) {
      try {
        await outbox.save(make());
        return true;
      } catch (e, s) {
        AppDiagnosticLog.noteHandled('Task not saved after closing', e, s);
        return false;
      }
    }
    final next = make();
    setState(() {
      _saving = _Saving.saving;
      _error = null;
    });
    try {
      final outcome = await outbox.save(next);
      if (!mounted) {
        _task = outcome.task;
        return true;
      }
      setState(() {
        // A count pressed again meanwhile stays (it's saved next).
        final counted = !mapEquals(_outputs, {
          for (final e in next.outputs.entries)
            if (e.value > 0) e.key: e.value,
        });
        _task = outcome.task;
        if (!counted) _counts = {...outcome.task.outputs};
        _changed = true;
        _edits = true;
        _saving = _Saving.saved;
      });
      _feedAfterSave();
      if (!quiet && outcome.task.pending) _snack(savedMessage(outcome.task));
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() {
        _saving = _Saving.failed;
        _error = describeReportError(e);
      });
      return false;
    }
  }

  /// A picker changed: saved at once, with anything typed.
  Future<void> _set(ActivityReport Function(ActivityReport t) change) async {
    _typing?.cancel();
    await _save(() => change(_edited()));
  }

  int _checklistSeq = 0;

  /// The save of the steps on its way (null: none), and the steps as last
  /// saved, to go back to if one fails.
  Future<void>? _checklistSending;
  List<CheckItem> _checklistKept = const [];

  /// Shows [items] at once and saves them; put back if that fails.
  Future<void> _saveChecklist(List<CheckItem> items) async {
    if (_checklistSending == null) _checklistKept = _task.checklist;
    final seq = ++_checklistSeq;
    setState(() {
      _task = _task.copyWith(checklist: items);
      _error = null;
    });
    // Only on this device so far: the steps go with the task when it's
    // sent.
    if (_task.pending) {
      await _save(() => _task);
      return;
    }
    // One at a time: a slow save must not land after a newer one. Of
    // several ticked meanwhile only the last is sent (it has them all), also
    // when this has closed.
    final task = _task;
    final queue = ref.read(editQueueProvider.notifier);
    final ahead = _checklistSending;
    final done = Completer<void>();
    _checklistSending = done.future;
    try {
      await ahead;
      if (seq != _checklistSeq) return;
      final saved = await queue.checklist(task, items);
      _checklistKept = saved?.checklist ?? items;
      if (!mounted || seq != _checklistSeq) return;
      setState(() {
        // Null: kept on this device until the connection is back.
        if (saved != null) _task = _task.copyWith(checklist: saved.checklist);
        _changed = true;
        _edits = true;
        _saving = _Saving.saved;
      });
      _feedAfterSave();
    } catch (e) {
      if (!mounted || seq != _checklistSeq) return;
      setState(() {
        _task = _task.copyWith(checklist: _checklistKept);
        _error = describeReportError(e);
      });
    } finally {
      if (identical(_checklistSending, done.future)) _checklistSending = null;
      done.complete();
    }
  }

  /// After an action (sent, approved, taken back): everything from [saved].
  void _took(ActivityReport saved) {
    setState(() {
      _task = saved;
      _changed = true;
      _busy = false;
      _error = null;
      _counts = {...saved.outputs};
      if (_title.text.trim() != saved.description) {
        _title.text = saved.description;
      }
      if (_details.text != saved.details) _details.text = saved.details;
      _refs = TaskRefs.parse(saved.reference);
      _blocker.text = saved.blocker;
    });
    _load();
  }

  Future<bool> _run(Future<ActivityReport> Function() work) async {
    if (_busy) return false;
    _typing?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _sending;
      _took(await work());
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeReportError(e);
        });
      }
      return false;
    }
  }

  Future<void> _setStatus(ReportStatus s) async {
    if (s.needsReason) {
      setState(() {
        _blocking = s;
        _blocker.text = _task.status == s ? _task.blocker : '';
      });
      return;
    }
    setState(() => _blocking = null);
    await _set((t) => t.withStatus(s));
  }

  Future<void> _saveBlocked() async {
    final s = _blocking ?? ReportStatus.blocked;
    final why = _blocker.text.trim();
    if (why.isEmpty) {
      setState(
        () => _error = s == ReportStatus.waiting
            ? 'Say who or what it’s waiting on.'
            : 'Say what is blocking it, so someone can help.',
      );
      return;
    }
    _typing?.cancel();
    if (await _save(() => _edited().copyWith(status: s, blocker: why)) &&
        mounted) {
      setState(() => _blocking = null);
    }
  }

  Future<DateTime?> _pickDate({DateTime? initial, String help = 'Due'}) {
    final start = initial ?? _today.add(const Duration(days: 1));
    final first = DateTime(_today.year - 1);
    final last = DateTime(_today.year + 2);
    return showDatePicker(
      context: context,
      initialDate: start,
      firstDate: start.isBefore(first) ? start : first,
      lastDate: start.isAfter(last) ? start : last,
      helpText: help,
    );
  }

  Future<void> _pickDueTime() async {
    final m = _task.dueMinute ?? ActivityReport.defaultDueMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: 'Due by',
    );
    if (picked != null) {
      await _set(
        (t) => t.copyWith(dueMinute: picked.hour * 60 + picked.minute),
      );
    }
  }

  // ------------------------------------------------------------ Actions ---

  /// Sends it for review (to its reviewer, else management).
  Future<void> _finish() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return;
    }
    final actions = TaskActions(context, ref);
    final outbox = ref.read(reportOutboxProvider.notifier);
    SaveOutcome? outcome;
    const send = true;
    final ok = await _run(() async {
      outcome = await outbox.save(
        _edited().copyWith(status: ReportStatus.done),
        submit: send,
      );
      return outcome!.task;
    });
    if (ok && mounted) {
      actions.submitted(outcome!);
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _takeBack() async {
    final service = ref.read(dailyReportsProvider);
    if (await _run(() => service.withdraw(_task.id!))) {
      _snack('Taken back. It’s in Doing again.');
    }
  }

  /// Too late to take it back: asks the reviewers to send it back.
  Future<void> _askTakeBack() async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => ReportTheme(
        child: _AskTakeBackDialog(
          to: _reviewer,
          opened: _task.reviewSeenAt != null,
        ),
      ),
    );
    if (note == null || !mounted) return;
    try {
      final all = await ref
          .read(dailyReportsProvider)
          .askTakeBack(_task.id!, note: note);
      if (!mounted) return;
      setState(() {
        _comments = all;
        _changed = true;
      });
      _snack(
        _reviewer == 'Management'
            ? 'Asked management to send it back'
            : 'Asked $_reviewer to send it back',
      );
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    }
  }

  Future<void> _again() async {
    final saved = await showReportEditor(context, meta: meta, template: _task);
    if (saved != null && mounted) {
      _changed = true;
      _snack(savedMessage(saved));
    }
  }

  Future<void> _approve() async {
    final service = ref.read(dailyReportsProvider);
    if (await _run(() => service.review(_task.id!, approve: true))) {
      _snack('Approved');
    }
  }

  Future<void> _return() async {
    final note = _returnNote.text.trim();
    if (note.isEmpty) {
      setState(
        () =>
            _returnError = 'Say what should change, so they know what to fix.',
      );
      return;
    }
    final service = ref.read(dailyReportsProvider);
    // Kept to clear the draft even if this closes before the send ends.
    final draft = _returnDraft;
    if (await _run(() async {
      final saved = await service.review(
        _task.id!,
        approve: false,
        comment: note,
      );
      unawaited(draft?.done());
      return saved;
    })) {
      setState(() {
        _returning = false;
        _returnNote.clear();
      });
      _snack('Returned with your note');
    }
  }

  Future<void> _nudge() async {
    try {
      final sent = await ref.read(dailyReportsProvider).nudge(_task.id!);
      if (!mounted) return;
      _snack(
        sent
            ? '$_doer was asked how it’s going'
            : '$_doer was asked today already',
      );
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    }
  }

  Future<void> _askForTime() async {
    final result = await showDialog<(DateTime, String)>(
      context: context,
      builder: (_) => ReportTheme(
        child: _AskTimeDialog(
          today: _today,
          due: _task.dueDate,
          assigner: _assigner,
        ),
      ),
    );
    if (result == null || !mounted) return;
    try {
      final all = await ref
          .read(dailyReportsProvider)
          .askForTime(_task.id!, result.$1, note: result.$2);
      if (!mounted) return;
      setState(() {
        _comments = all;
        _changed = true;
      });
      _snack('Asked $_assigner for more time');
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    }
  }

  void _remove() {
    final actions = TaskActions(context, ref);
    Navigator.of(context).pop(true);
    actions.delete(_task);
  }

  /// It can be deleted (or, given by you, cancelled) from here.
  bool get _removable =>
      _task.isSaved && (_rights.delete || _rights.cancel) && !_returning;

  String get _removeWord => _rights.cancel ? 'Cancel task' : 'Delete task';

  /// Asks first, then deletes (or cancels) it.
  Future<void> _askRemove() async {
    final c = Clarity.of(Theme.of(context));
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AlertDialog(
          key: const ValueKey('delete-task-dialog'),
          title: Text(
            _rights.cancel ? 'Cancel this task?' : 'Delete this task?',
          ),
          content: SizedBox(
            width: 360,
            child: Text(
              _rights.cancel
                  ? '$_doer is told, and its history is kept.'
                  : '“${_task.description}” goes from everyone’s board. '
                        'You can undo it straight after.',
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('keep-task'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep it'),
            ),
            TextButton(
              key: const ValueKey('confirm-delete-task'),
              style: TextButton.styleFrom(foregroundColor: c.negativeFg),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(_removeWord),
            ),
          ],
        ),
      ),
    );
    if (yes == true && mounted) _remove();
  }

  /// Saves what's still being typed, then closes; stays open (saying why)
  /// if it can't be saved.
  Future<void> _confirmChanges() async {
    _typing?.cancel();
    if (_rights.editContent && _typedChanges) {
      if (_title.text.trim().isEmpty) {
        setState(() => _error = 'Give the task a title.');
        return;
      }
      if (!await _save(_edited, quiet: true)) return;
    } else if (!mapEquals(_outputs, _task.outputs)) {
      // A count changed and its save hadn't started yet.
      if (!await _save(_edited, quiet: true)) return;
    } else if (_saving == _Saving.failed) {
      return;
    }
    if (!mounted) return;
    _snack(
      _task.pending || _waiting.isNotEmpty
          ? savedMessage(_task)
          : 'Changes saved',
    );
    Navigator.of(context).pop(_changed);
  }

  /// Keeps the comment box's text as a draft, and brings back what was
  /// left in it last time.
  Future<void> _keepCommentDraft() async {
    final id = _task.id;
    if (id == null || !_task.isSaved || _task.pending) return;
    final keeper = _commentDraft = DraftKeeper(
      store: ref.read(draftsProvider),
      key: 'comment-$id',
      read: () => {'body': _comment.text},
    );
    _comment.addListener(keeper.changed);
    final d = await keeper.load();
    if (d == null || !mounted || _comment.text.trim().isNotEmpty) return;
    final body = d['body'];
    if (body.trim().isEmpty) return;
    setState(() {
      _comment.text = body;
      _commentRestored = true;
    });
    keeper.filled();
  }

  /// The same for a reply: its box is open again under its comment.
  Future<void> _keepReplyDraft() async {
    final id = _task.id;
    if (id == null || !_task.isSaved || _task.pending) return;
    final keeper = _replyDraft = DraftKeeper(
      store: ref.read(draftsProvider),
      key: 'reply-$id',
      read: () => {
        'to': _replyTo == null || _reply.text.trim().isEmpty ? '' : '$_replyTo',
        'body': _replyTo == null ? '' : _reply.text,
      },
    );
    _reply.addListener(keeper.changed);
    final d = await keeper.load();
    if (d == null || !mounted || _replyTo != null) return;
    final to = int.tryParse(d['to']);
    if (to == null || d['body'].trim().isEmpty) return;
    setState(() {
      _replyTo = to;
      _replyRestored = true;
      _reply.text = d['body'];
    });
    keeper.filled();
  }

  /// And for the note that goes with returning it.
  Future<void> _keepReturnDraft() async {
    final id = _task.id;
    if (id == null || !_task.isSaved || _task.pending) return;
    final keeper = _returnDraft = DraftKeeper(
      store: ref.read(draftsProvider),
      key: 'return-$id',
      read: () => {'body': _returnNote.text},
    );
    _returnNote.addListener(keeper.changed);
    final d = await keeper.load();
    if (d == null || !mounted || _returnNote.text.trim().isNotEmpty) return;
    _returnNote.text = d['body'];
    keeper.filled();
  }

  void _discardCommentDraft() {
    setState(() {
      _comment.clear();
      _commentRestored = false;
    });
    unawaited(_commentDraft?.discard());
  }

  /// Adds or takes back [emoji] on [c], shown at once.
  Future<void> _react(ReportComment c, String emoji) async {
    final id = _task.id;
    final before = _comments;
    final which = '${c.id}:$emoji';
    if (id == null || before == null || !_reacting.add(which)) return;
    setState(() {
      _comments = [
        for (final x in before)
          x.id == c.id ? toggledReaction(x, emoji, meta.myId) : x,
      ];
    });
    try {
      final all = await ref
          .read(dailyReportsProvider)
          .reactComment(id, c.id, emoji);
      if (mounted) setState(() => _comments = all);
    } catch (e) {
      if (!mounted) return;
      // Only this one goes back.
      setState(() {
        _comments = [
          for (final x in _comments ?? before)
            x.id == c.id ? toggledReaction(x, emoji, meta.myId) : x,
        ];
      });
      _snack(describeReportError(e));
    } finally {
      _reacting.remove(which);
    }
  }

  /// Reactions on their way (comment id and emoji), so a second tap
  /// waits for the first.
  final _reacting = <String>{};

  void _startReply(ReportComment c) {
    setState(() {
      if (_replyTo != c.id) _reply.clear();
      _replyTo = c.id;
      _replyRestored = false;
    });
  }

  void _cancelReply() {
    setState(() => _replyTo = null);
    _replyDraft?.changed();
  }

  Future<void> _sendReply(ReportComment parent) async {
    final body = _reply.text.trim();
    if (_task.id == null || body.isEmpty || _busy) return;
    setState(() => _busy = true);
    // Kept to clear the draft even if this closes before the send ends.
    final draft = _replyDraft;
    try {
      final all = await ref
          .read(editQueueProvider.notifier)
          .reply(_task, parent.id, body);
      unawaited(draft?.done());
      if (!mounted) return;
      setState(() {
        // Null: it waits on this device and shows as "Waiting to send".
        if (all != null) _comments = all;
        _reply.clear();
        _replyTo = null;
        _changed = true;
      });
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendComment() async {
    final id = _task.id;
    final body = _comment.text.trim();
    if (id == null || body.isEmpty || _busy) return;
    setState(() => _busy = true);
    // Kept to clear the draft even if this closes before the send ends.
    final draft = _commentDraft;
    try {
      final all = await ref
          .read(editQueueProvider.notifier)
          .comment(_task, body);
      unawaited(draft?.done());
      if (!mounted) return;
      setState(() {
        // Null: it waits on this device and shows as "Waiting to send".
        if (all != null) _comments = all;
        _comment.clear();
        _commentRestored = false;
        _changed = true;
      });
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteComment(ReportComment c) async {
    try {
      await ref.read(dailyReportsProvider).deleteComment(c.id);
      if (!mounted) return;
      _changed = true;
      _load();
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    }
  }

  // ------------------------------------------------------------- Words ---

  String _when(DateTime at) {
    final day = DateTime(at.year, at.month, at.day);
    if (day == _today) return 'today ${_time.format(at)}';
    if (day == _today.subtract(const Duration(days: 1))) {
      return 'yesterday ${_time.format(at)}';
    }
    return _dayTime.format(at);
  }

  String _dueWords(ActivityReport t) {
    final d = t.dueDate;
    if (d == null) return 'No due date';
    final day = d == _today
        ? 'today'
        : d == _today.add(const Duration(days: 1))
        ? 'tomorrow'
        : (d.year == _today.year ? _day : _longDay).format(d);
    final time = t.dueMinute == null ? '' : ' by ${dueTimeText(t.dueMinute!)}';
    return 'Due $day$time';
  }

  /// The role, as the pill at the top says it.
  String get _rolePill => switch (_rights.role) {
    TaskRole.own => 'Your own task',
    TaskRole.assigner => 'You assigned this',
    TaskRole.doer =>
      _assigner == 'you' ? 'Assigned to you' : 'Assigned to you by $_assigner',
    TaskRole.reviewer =>
      _task.review == ReviewState.submitted
          ? 'Waiting for your review'
          : 'You review it',
    TaskRole.helper => 'You’re helping $_doer',
    TaskRole.viewer => 'Viewing',
  };

  Tone get _roleTone => switch (_rights.role) {
    TaskRole.own => Tone.amber,
    TaskRole.assigner => Tone.neutral,
    TaskRole.doer => Tone.blue,
    TaskRole.reviewer => Tone.purple,
    TaskRole.helper => Tone.green,
    TaskRole.viewer => Tone.neutral,
  };

  /// One sentence on where it stands and what happens next.
  String get _banner {
    final t = _task;
    final r = _rights;
    final urgent =
        t.urgency == TaskUrgency.urgent || t.urgency == TaskUrgency.high
        ? ', ${t.urgency.label.toLowerCase()}'
        : '';
    final due = '${_dueWords(t)}$urgent';
    if (t.pending) {
      return 'Not sent yet. It’s saved on this device and sent when you’re '
          'back online.';
    }
    switch (t.review) {
      case ReviewState.approved:
        // Not known (an older record): management approved it.
        final by = t.reviewedBy == meta.myId
            ? 'you'
            : t.reviewedByName.trim().isEmpty
            ? 'management'
            : _first(t.reviewedByName);
        return 'Approved by $by'
            '${t.reviewedAt == null ? '' : ' ${_when(t.reviewedAt!)}'}. '
            'It’s final; only $by can reopen it.';
      case ReviewState.submitted:
        final when = t.submittedAt == null ? '' : ' ${_when(t.submittedAt!)}';
        if (_mine) {
          return t.reviewSeenAt == null
              ? (r.takeBack
                    ? 'Sent to $_reviewer for review$when. You can take it '
                          'back for two hours, until they open it.'
                    : 'Sent to $_reviewer for review$when. It’s too late to '
                          'take it back; ask them to send it back if '
                          'something changed.')
              : '$_reviewer has opened it, so it’s locked. Add a comment '
                    'if something changed.';
        }
        if (r.review) {
          return '$_doer sent this for review$when. Approve it, or return '
              'it with a note.';
        }
        return '$_doer sent this to $_reviewer for review$when.';
      case ReviewState.returned:
      case ReviewState.none:
        break;
    }
    if (t.status == ReportStatus.done) return '$_doer finished it.';
    final reviewer = r.hasReviewer ? _reviewer : 'Management';
    switch (r.role) {
      case TaskRole.own:
        return '$due. $reviewer will review it when you send it.';
      case TaskRole.doer:
        return '${_assigner[0].toUpperCase()}${_assigner.substring(1)} '
            'gave you this. $due. $reviewer will review it when you send it.';
      case TaskRole.helper:
        return '$_doer asked you to help. $due. Tick the steps you do and '
            'keep everyone posted here; $_doer sends it for review.';
      case TaskRole.assigner:
      case TaskRole.reviewer:
      case TaskRole.viewer:
        final steps = t.checklist.isEmpty
            ? ''
            : ' ${t.checkedCount} of ${t.checklist.length} steps done.';
        return switch (t.status) {
          ReportStatus.toDo => '$_doer hasn’t started it yet. $due.',
          ReportStatus.inProgress => '$_doer is working on it.$steps',
          ReportStatus.waiting =>
            '$_doer is waiting: ${t.blocker.isEmpty ? 'no reason given' : t.blocker}.',
          ReportStatus.blocked =>
            '$_doer is blocked: ${t.blocker.isEmpty ? 'no reason given' : t.blocker}.',
          ReportStatus.done => '$_doer finished it.',
        };
    }
  }

  List<_Entry> get _timeline {
    final t = _task;
    final entries = <_Entry>[];
    final created = _history?.where((h) => h.action == 'created').firstOrNull;
    final createdAt = created?.changedAt ?? t.createdAt;
    String name(String n, int? id) =>
        id != null && id == meta.myId ? 'You' : _first(n);
    if (createdAt != null) {
      final owner = _mine ? 'you' : _first(t.userName);
      entries.add((
        at: createdAt,
        userId: null,
        who: t.isAssigned
            ? name(t.assignedByName, t.assignedBy)
            : name(t.userName, t.userId),
        text: t.isAssigned ? 'assigned this to $owner' : 'created this task',
        comment: null,
        kind: null,
        body: '',
      ));
    }
    final comments = _comments ?? const <ReportComment>[];
    final ids = {for (final c in comments) c.id};
    for (final c in comments) {
      // Replies show under the comment they answer.
      if (c.parentId != null && ids.contains(c.parentId)) continue;
      entries.add((
        at: c.createdAt,
        userId: c.userId,
        who: name(c.userName, c.userId),
        text: switch (c.kind) {
          CommentKind.submitted => 'sent it for review',
          CommentKind.approved => 'approved it',
          CommentKind.returned => 'returned it',
          CommentKind.dueChanged =>
            c.body == 'no due date'
                ? 'took the due date off'
                : 'moved the due date to',
          CommentKind.snoozed => 'snoozed it until',
          CommentKind.helpersAdded => 'asked for help from',
          CommentKind.helpersRemoved => 'no longer has help from',
          CommentKind.comment => '',
        },
        comment: c.kind == CommentKind.comment ? c : null,
        kind: c.kind,
        body: c.kind == CommentKind.dueChanged && c.body == 'no due date'
            ? ''
            : c.body.trim(),
      ));
    }
    entries.sort((a, b) => a.at.compareTo(b.at));
    return entries;
  }

  // ------------------------------------------------------------- Layout ---

  @override
  Widget build(BuildContext context) {
    // Comments written offline were sent: the conversation as it is now.
    ref.listen(editsSentProvider, (_, _) {
      if (ref
          .read(editsSentProvider.notifier)
          .last
          .contains(EditArea.reports)) {
        _load();
      }
    });
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final screen = MediaQuery.sizeOf(context).width;
    final width = widget.page
        ? screen
        : (screen - 48).clamp(0.0, 1040.0).toDouble();
    final wide = width >= _twoColumnsFrom;
    final header = _header(theme, c);
    final main = _main(theme, c, composer: !wide);
    final side = _side(theme, c, wide: wide);
    final Widget content;
    if (wide) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey('detail-main'),
                    padding: const EdgeInsets.fromLTRB(28, 8, 28, 20),
                    child: main,
                  ),
                ),
                if (_task.isSaved)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 20),
                    child: _composer(theme, c),
                  ),
              ],
            ),
          ),
          Container(
            width: 320,
            decoration: BoxDecoration(
              color: c.chrome,
              border: Border(left: BorderSide(color: c.borderSubtle)),
            ),
            child: side,
          ),
        ],
      );
    } else {
      content = SingleChildScrollView(
        key: const ValueKey('detail-main'),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [main, const SizedBox(height: 8), side],
        ),
      );
    }
    final body = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            _autosave,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _autosave,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Expanded(child: content),
        ],
      ),
    );
    if (widget.page) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(child: body),
        ),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Material(
        color: c.surface,
        elevation: 0,
        child: Container(
          width: width,
          height: double.infinity,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: c.border)),
          ),
          child: SafeArea(left: false, child: body),
        ),
      ),
    );
  }

  Widget _header(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 12.5,
    );
    final saving = switch (_saving) {
      _Saving.saving => ('Saving…', c.textMuted, Icons.sync),
      _Saving.failed => ('Not saved', c.negativeFg, Icons.error_outline),
      _ when _task.pending || _waiting.isNotEmpty => (
        'Not sent yet',
        c.warningFg,
        Icons.cloud_upload_outlined,
      ),
      _ when _typing?.isActive ?? false => (
        'Editing…',
        c.textMuted,
        Icons.edit_outlined,
      ),
      _ => ('Saved', StateColors.approved(theme), Icons.check_rounded),
    };
    final roleColors = toneColors(_roleTone, theme);
    final narrow = MediaQuery.sizeOf(context).width < 480;
    return Container(
      padding: EdgeInsets.fromLTRB(widget.page ? 4 : 24, 12, 14, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: Row(
        children: [
          if (widget.page)
            IconButton(
              key: const ValueKey('detail-close'),
              tooltip: 'Back',
              onPressed: _close,
              icon: const Icon(Icons.arrow_back),
            ),
          // The number, who you are to it and "Saved" take the room; the
          // link and close buttons stay at the right edge.
          Expanded(
            child: Row(
              children: [
                if (t.isSaved) ...[
                  Text(
                    'TASK-${t.id}',
                    key: const ValueKey('task-id'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.textSecondary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .6,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  flex: 3,
                  child: Container(
                    key: const ValueKey('detail-role'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: roleColors.bg,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      _rolePill,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: roleColors.fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (r.editsAnything && t.isSaved) ...[
                  const SizedBox(width: 12),
                  // On a phone just the mark (named when pressed), so the
                  // role pill before it isn't cut to "Your ow…".
                  if (narrow)
                    Tooltip(
                      key: const ValueKey('detail-saved'),
                      message: saving.$1,
                      child: Icon(saving.$3, size: 15, color: saving.$2),
                    )
                  else ...[
                    Icon(saving.$3, size: 14, color: saving.$2),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        saving.$1,
                        key: const ValueKey('detail-saved'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small?.copyWith(color: saving.$2),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (t.id case final id?)
            PopupMenuButton<String>(
              key: const ValueKey('detail-copy-ref'),
              tooltip: 'Copy a link or the task number',
              style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: Icon(Icons.link_rounded, size: 19, color: c.textMuted),
              onSelected: (what) {
                if (what == 'link') {
                  copyAppLink(AppLink.task(id));
                  _snack(
                    'Link copied. It opens this task in S&A Hub on a '
                    'computer or phone.',
                  );
                } else {
                  Clipboard.setData(ClipboardData(text: t.ref));
                  _snack('Copied ${t.ref}');
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  key: ValueKey('copy-task-link'),
                  value: 'link',
                  child: Text('Copy link'),
                ),
                PopupMenuItem(
                  key: const ValueKey('copy-task-ref'),
                  value: 'ref',
                  child: Text('Copy task number (${t.ref})'),
                ),
              ],
            ),
          if (_removable)
            IconButton(
              key: const ValueKey('delete-report'),
              tooltip: _removeWord,
              visualDensity: VisualDensity.compact,
              onPressed: _busy ? null : _askRemove,
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 19,
                color: c.negativeFg,
              ),
            ),
          if (!widget.page)
            IconButton(
              key: const ValueKey('detail-close'),
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              onPressed: _close,
              icon: Icon(Icons.close, size: 20, color: c.textMuted),
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(
    ThemeData theme,
    Clarity c,
    String text, {
    Widget? trailing,
    Key? key,
  }) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Row(
      children: [
        Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        const Spacer(),
        ?trailing,
      ],
    ),
  );

  Widget _main(ThemeData theme, Clarity c, {bool composer = true}) {
    final t = _task;
    final r = _rights;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 13,
    );
    final writtenBy = t.isAssigned
        ? (t.assignedBy == meta.myId ? 'you' : _first(t.assignedByName))
        : (_mine ? 'you' : _first(t.userName));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        _bannerBox(theme, c),
        if (t.status.needsReason && t.blocker.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _pinned(
              theme,
              c,
              key: const ValueKey('detail-reason'),
              icon: t.status.icon,
              color: reasonColor(t, theme),
              title: t.status == ReportStatus.blocked
                  ? 'Blocked'
                  : 'Waiting on someone',
              body: t.blocker,
            ),
          ),
        const SizedBox(height: 18),
        if (r.editContent && _editingTitle)
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: TextField(
              key: const ValueKey('detail-title'),
              controller: _title,
              focusNode: _titleFocus,
              autofocus: _task.description.trim().isNotEmpty,
              enabled: !_busy,
              maxLength: 300,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onSubmitted: (_) => _titleFocus.unfocus(),
              style: _titleStyle(theme),
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Task title',
                filled: true,
                fillColor: c.surface,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Dt.rMd),
                  borderSide: BorderSide(color: c.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Dt.rMd),
                  borderSide: BorderSide(color: c.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Dt.rMd),
                  borderSide: BorderSide(color: c.text, width: 1.4),
                ),
              ),
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectableText(
                  r.editContent ? _title.text.trim() : t.description,
                  key: const ValueKey('detail-title-text'),
                  style: _titleStyle(theme),
                  textScaler: _titleScale(context),
                ),
              ),
              if (r.editContent) ...[
                const SizedBox(width: 6),
                IconButton(
                  key: const ValueKey('detail-title-edit'),
                  tooltip: 'Edit the title',
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() => _editingTitle = true);
                          _titleFocus.requestFocus();
                        },
                  icon: Icon(Icons.edit_outlined, size: 19, color: c.textMuted),
                ),
              ],
            ],
          ),
        const SizedBox(height: 18),
        Container(
          key: const ValueKey('detail-details-box'),
          padding: const EdgeInsets.fromLTRB(18, 14, 14, 16),
          decoration: BoxDecoration(
            color: c.chrome,
            border: Border.all(color: c.borderSubtle),
            borderRadius: BorderRadius.circular(Dt.rLg),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    'DETAILS',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.textSecondary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .8,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Written by $writtenBy'
                      '${t.createdAt == null ? '' : ' · ${_day.format(t.createdAt!)}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                  ),
                  if (r.editContent)
                    OutlinedButton(
                      key: const ValueKey('detail-edit-details'),
                      style: quietOutline(theme).copyWith(
                        minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 12),
                        ),
                      ),
                      onPressed: () =>
                          setState(() => _editingDetails = !_editingDetails),
                      child: Text(_editingDetails ? 'Done' : 'Edit'),
                    ),
                ],
              ),
              if (!r.editContent && t.isAssigned && t.assignedBy != meta.myId)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outline, size: 13, color: c.textMuted),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text('Only $_assigner can edit', style: muted),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              if (r.editContent && (_editingDetails || t.details.isEmpty))
                MentionAutocomplete(
                  controller: _details,
                  people: meta.mentionable,
                  keyPrefix: 'detail-mention',
                  child: TextField(
                    key: const ValueKey('detail-details'),
                    controller: _details,
                    enabled: !_busy,
                    minLines: 3,
                    maxLines: 10,
                    maxLength: 4000,
                    textCapitalization: TextCapitalization.sentences,
                    spellCheckConfiguration: AppSpellCheck.configuration,
                    contextMenuBuilder: spellCheckMenu,
                    decoration: InputDecoration(
                      counterText: '',
                      fillColor: c.surface,
                      filled: true,
                      hintText: meta.mentionable.isEmpty
                          ? 'What needs doing, and anything to know'
                          : 'Add details. Type @ to tell someone.',
                    ),
                  ),
                )
              else if (t.details.trim().isEmpty)
                Text('No details.', style: muted)
              else
                selectableMentions(
                  context,
                  t.details,
                  key: const ValueKey('detail-details-text'),
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
                ),
            ],
          ),
        ),
        if (t.visa != null && t.isSaved && !t.pending) ...[
          const SizedBox(height: 20),
          VisaPanel(
            key: ValueKey('detail-visa-${t.id}'),
            task: t,
            canChange: r.editContent,
            onChecked: (saved) => setState(() {
              _task = _task.copyWith(
                checklist: saved.checklist,
                visa: saved.visa,
              );
              _changed = true;
            }),
            onFolder: (visa) => _set((x) => x.copyWith(visa: visa)),
          ),
        ],
        if (t.isSaved &&
            !t.pending &&
            (r.addSteps || r.tickSteps || t.checklist.isNotEmpty)) ...[
          const SizedBox(height: 20),
          ChecklistEditor(
            key: ValueKey('detail-checklist-${t.id}'),
            items: t.checklist,
            documents: t.visa != null,
            title: t.visa != null ? 'Documents to check' : 'Checklist',
            compactHeader: true,
            canTick: r.tickSteps,
            canAdd: r.addSteps,
            canChange: r.removeSteps,
            people: meta.mentionable,
            links: checklistLinks(ref, reference: t.reference),
            disabledNote: r.locked ? '$_lockedWhy.' : null,
            onChanged: _saveChecklist,
          ),
        ],
        if (t.isSaved && !t.pending)
          TaskFiles(
            task: t,
            meta: meta,
            admin: _admin,
            canAttach: r.attachFiles,
            onChanged: () => _changed = true,
          ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            key: const ValueKey('detail-error'),
            style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
          ),
        ],
        _sectionTitle(theme, c, 'Conversation'),
        if (_comments == null)
          const LinearProgressIndicator()
        else ...[
          for (final e in _timeline) _entry(theme, c, e),
          for (final q in _waiting)
            if (q.rpc == 'report_comment_add' ||
                q.rpc == 'report_comment_reply')
              _queuedComment(theme, c, q),
          if (t.isSaved && composer) ...[
            const SizedBox(height: 12),
            _composer(theme, c),
          ],
        ],
      ],
    );
  }

  /// The comment box: the field, and a dark send button inside it (with
  /// "Draft restored" over it when what was left in it came back).
  Widget _composer(ThemeData theme, Clarity c) => _commentRestored
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 6),
              child: DraftRestoredLine(
                keyPrefix: 'comment-draft',
                onDiscard: _discardCommentDraft,
              ),
            ),
            _commentBox(theme, c),
          ],
        )
      : _commentBox(theme, c);

  Widget _commentBox(ThemeData theme, Clarity c) => Container(
    key: const ValueKey('detail-composer'),
    padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
    decoration: BoxDecoration(
      color: c.surface,
      border: Border.all(color: c.border),
      borderRadius: BorderRadius.circular(Dt.rLg),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: MentionAutocomplete(
            controller: _comment,
            people: meta.mentionable,
            child: TextField(
              key: const ValueKey('comment-field'),
              controller: _comment,
              enabled: !_busy,
              minLines: 1,
              maxLines: 5,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onSubmitted: (_) => _sendComment(),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                counterText: '',
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                hintText: meta.mentionable.isEmpty
                    ? 'Write a comment'
                    : 'Write a comment. Type @ to tell someone.',
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          key: const ValueKey('comment-send'),
          tooltip: 'Send comment',
          style: IconButton.styleFrom(
            backgroundColor: c.text,
            foregroundColor: c.surface,
            disabledBackgroundColor: c.text.withValues(alpha: 0.2),
            disabledForegroundColor: c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            fixedSize: const Size(40, 40),
          ),
          onPressed: _busy || _comment.text.trim().isEmpty
              ? null
              : _sendComment,
          icon: const Icon(Icons.arrow_upward_rounded, size: 20),
        ),
      ],
    ),
  );

  Widget _bannerBox(ThemeData theme, Clarity c) {
    final t = _task;
    final tone = switch (t.review) {
      ReviewState.approved => Tone.green,
      ReviewState.submitted => Tone.purple,
      ReviewState.returned => Tone.red,
      ReviewState.none when _rights.role == TaskRole.doer => Tone.blue,
      ReviewState.none => Tone.neutral,
    };
    final colors = toneColors(tone, theme);
    final neutral = tone == Tone.neutral;
    return Container(
      key: const ValueKey('detail-banner'),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: neutral ? c.chrome : colors.bg,
        border: Border.all(
          color: neutral ? c.borderSubtle : colors.fg.withValues(alpha: 0.18),
        ),
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      child: t.review == ReviewState.returned
          ? _returnedBanner(theme, c, colors.fg)
          : Text(
              _banner,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: neutral ? c.textSecondary : colors.fg,
                height: 1.45,
                fontSize: 14.5,
              ),
            ),
    );
  }

  /// Returned: who sent it back and when, their note (what to fix), then
  /// the usual line about when it's due, all in the one banner.
  Widget _returnedBanner(ThemeData theme, Clarity c, Color fg) {
    final t = _task;
    final by = t.reviewedBy == meta.myId ? 'You' : _first(t.reviewedByName);
    final note = t.lastReviewNote.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.undo_rounded, size: 17, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$by returned it'
                '${t.reviewedAt == null ? '' : ' ${_when(t.reviewedAt!)}'}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w700,
                  fontSize: 14.5,
                ),
              ),
            ),
          ],
        ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 25),
            child: selectableMentions(
              context,
              note,
              key: const ValueKey('detail-return-note'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.text,
                height: 1.45,
                fontSize: 14.5,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 25),
          child: Text(
            _banner,
            style: theme.textTheme.bodySmall?.copyWith(
              color: fg.withValues(alpha: 0.85),
              height: 1.4,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }

  Widget _pinned(
    ThemeData theme,
    Clarity c, {
    required Key key,
    required IconData icon,
    required Color color,
    required String title,
    required String body,
  }) => Container(
    key: key,
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
    decoration: BoxDecoration(
      border: Border(left: BorderSide(color: color, width: 3)),
      color: c.surfaceRaised,
      borderRadius: BorderRadius.circular(Dt.rSm),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        SelectableText(body, style: theme.textTheme.bodyMedium),
      ],
    ),
  );

  /// A conversation line: your own comments on the right in a dark
  /// bubble, others' on the left with their name; what happened (created,
  /// sent, approved, returned) as a quiet line in the middle.
  /// Edits to this task kept on this device until the connection is back.
  List<QueuedEdit> get _waiting => _task.isSaved && !_task.pending
      ? [
          for (final q in ref.watch(editQueueProvider))
            if (q.area == EditArea.reports && q.target == '${_task.id}') q,
        ]
      : const [];

  /// A comment written offline: in its bubble, marked "Waiting to send"
  /// (or why it was refused, with Try again), with Discard.
  Widget _queuedComment(ThemeData theme, Clarity c, QueuedEdit q) {
    final queue = ref.read(editQueueProvider.notifier);
    final refused = q.error != null;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: refused ? c.negativeFg : c.textMuted,
      fontSize: 12,
    );
    Widget link(String key, String label, VoidCallback onTap) => InkWell(
      key: ValueKey('$key-${q.id}'),
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Text(
          label,
          style: small?.copyWith(color: c.text, fontWeight: FontWeight.w600),
        ),
      ),
    );
    return Padding(
      key: ValueKey('timeline-waiting-${q.id}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Opacity(
                  opacity: .72,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 440),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
                    decoration: BoxDecoration(
                      color: c.text,
                      borderRadius: BorderRadius.circular(14),
                      border: refused
                          ? Border.all(color: c.negativeFg, width: 1.5)
                          : null,
                    ),
                    child: selectableMentions(
                      context,
                      q.text ?? '',
                      inverse: true,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.45,
                        fontSize: 14.5,
                        color: c.surface,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      Icon(
                        refused
                            ? Icons.error_outline
                            : Icons.cloud_upload_outlined,
                        size: 13,
                        color: small?.color,
                      ),
                      Text(
                        refused ? 'Not sent: ${q.error}' : 'Waiting to send',
                        style: small,
                      ),
                      if (refused)
                        link('waiting-retry', 'Try again', () {
                          queue.retry(q.id);
                        }),
                      link('waiting-discard', 'Discard', () {
                        queue.discard(q.id);
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Initial(meta.nameOf(meta.myId), size: 30, dark: true),
        ],
      ),
    );
  }

  Widget _entry(ThemeData theme, Clarity c, _Entry e) {
    final small = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 12,
    );
    final kind = e.kind;
    if (kind == null || kind != CommentKind.comment) {
      final color = switch (kind) {
        CommentKind.approved => c.positiveFg,
        CommentKind.returned => c.negativeFg,
        CommentKind.submitted => c.noticeFg,
        CommentKind.dueChanged || CommentKind.snoozed => c.textSecondary,
        _ => c.textMuted,
      };
      // Dates and names follow the words; notes stay quoted under them.
      final inline =
          kind == CommentKind.dueChanged ||
          kind == CommentKind.snoozed ||
          kind == CommentKind.helpersAdded ||
          kind == CommentKind.helpersRemoved;
      // A reviewer's note (why it was returned) is something they said:
      // a bubble like any comment, under the line saying what happened.
      final said =
          (kind == CommentKind.returned || kind == CommentKind.approved) &&
          e.body.isNotEmpty;
      final line = Padding(
        key: ValueKey(
          'timeline-${kind?.name ?? 'event'}-${e.at.millisecondsSinceEpoch}',
        ),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: e.who,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: kind == null ? null : color,
                    ),
                  ),
                  TextSpan(text: ' ${e.text}'),
                  if (inline && e.body.isNotEmpty)
                    TextSpan(
                      text: ' ${e.body}',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: c.textSecondary,
                      ),
                    ),
                  TextSpan(text: ' · ${_when(e.at)}'),
                ],
              ),
              textAlign: TextAlign.center,
              style: small,
            ),
            if (e.body.isNotEmpty && !inline && !said)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '“${e.body}”',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      );
      if (!said) return line;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          line,
          _bubble(
            theme,
            c,
            e,
            key: ValueKey(
              'timeline-note-${kind!.name}-${e.at.millisecondsSinceEpoch}',
            ),
          ),
        ],
      );
    }
    return _bubble(
      theme,
      c,
      e,
      key: ValueKey('timeline-comment-${e.at.millisecondsSinceEpoch}'),
    );
  }

  /// Something someone wrote: yours on the right in a dark bubble, others'
  /// on the left with their name. A comment has its reactions and Reply
  /// under it, then its replies, indented.
  Widget _bubble(ThemeData theme, Clarity c, _Entry e, {required Key key}) {
    final comment = e.comment;
    final line = _said(
      theme,
      c,
      key: key,
      userId: e.userId,
      who: e.who,
      body: e.body,
      at: e.at,
      comment: comment,
    );
    if (comment == null || comment.isReply) return line;
    final replies = [
      for (final r in _comments ?? const <ReportComment>[])
        if (r.parentId == comment.id) r,
    ];
    final replying = _replyTo == comment.id;
    if (replies.isEmpty && !replying) return line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line,
        Container(
          key: ValueKey('replies-${comment.id}'),
          margin: const EdgeInsets.only(left: 40, bottom: 4),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: c.border, width: 2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final r in replies)
                _said(
                  theme,
                  c,
                  key: ValueKey('reply-comment-${r.id}'),
                  userId: r.userId,
                  who: r.userId == meta.myId ? 'You' : _first(r.userName),
                  body: r.body.trim(),
                  at: r.createdAt,
                  comment: r,
                  small: true,
                ),
              if (replying) _replyBox(theme, c, comment),
            ],
          ),
        ),
      ],
    );
  }

  /// The box for answering [parent], under its replies.
  Widget _replyBox(
    ThemeData theme,
    Clarity c,
    ReportComment parent,
  ) => Container(
    key: const ValueKey('reply-box'),
    margin: const EdgeInsets.only(top: 6, bottom: 4),
    padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
    decoration: BoxDecoration(
      color: c.surface,
      border: Border.all(color: c.border),
      borderRadius: BorderRadius.circular(Dt.rMd),
    ),
    child: Row(
      children: [
        Expanded(
          child: MentionAutocomplete(
            controller: _reply,
            people: meta.mentionable,
            keyPrefix: 'reply-mention',
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    _cancelReply(),
              },
              child: TextField(
                key: const ValueKey('reply-field'),
                controller: _reply,
                // Brought back with the task: the keyboard stays away.
                autofocus: !_replyRestored,
                enabled: !_busy,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                spellCheckConfiguration: AppSpellCheck.configuration,
                contextMenuBuilder: spellCheckMenu,
                onSubmitted: (_) => _sendReply(parent),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  counterText: '',
                  filled: false,
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  hintText:
                      'Reply to ${parent.userId == meta.myId ? 'yourself' : _first(parent.userName)}',
                ),
              ),
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('reply-cancel'),
          tooltip: 'Cancel reply',
          visualDensity: VisualDensity.compact,
          onPressed: _cancelReply,
          icon: Icon(Icons.close, size: 16, color: c.textMuted),
        ),
        IconButton.filled(
          key: const ValueKey('reply-send'),
          tooltip: 'Send reply',
          style: IconButton.styleFrom(
            backgroundColor: c.text,
            foregroundColor: c.surface,
            disabledBackgroundColor: c.text.withValues(alpha: 0.2),
            disabledForegroundColor: c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
            fixedSize: const Size(32, 32),
            minimumSize: const Size(32, 32),
          ),
          onPressed: _busy || _reply.text.trim().isEmpty
              ? null
              : () => _sendReply(parent),
          icon: const Icon(Icons.arrow_upward_rounded, size: 17),
        ),
      ],
    ),
  );

  /// One bubble, with its name and time, and (a comment) its reactions.
  Widget _said(
    ThemeData theme,
    Clarity c, {
    required Key key,
    required int? userId,
    required String who,
    required String body,
    required DateTime at,
    ReportComment? comment,
    bool small = false,
  }) {
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 12,
    );
    final mine = userId == meta.myId;
    // A comment others answered stays, so their replies don't go with it.
    final canDelete =
        comment != null &&
        (mine || _admin) &&
        !(_comments ?? const <ReportComment>[]).any(
          (r) => r.parentId == comment.id,
        );
    final live = _task.isSaved && !_task.pending;
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: small ? 400 : 440),
      padding: small
          ? const EdgeInsets.fromLTRB(12, 8, 12, 9)
          : const EdgeInsets.fromLTRB(14, 10, 14, 11),
      decoration: BoxDecoration(
        color: mine ? c.text : c.chrome,
        borderRadius: BorderRadius.circular(small ? 12 : 14),
      ),
      child: selectableMentions(
        context,
        body,
        inverse: mine,
        style: theme.textTheme.bodyMedium?.copyWith(
          height: 1.45,
          fontSize: small ? 14 : 14.5,
          color: mine ? c.surface : c.text,
        ),
      ),
    );
    final delete = canDelete
        ? IconButton(
            tooltip: comment.isReply ? 'Delete reply' : 'Delete comment',
            visualDensity: VisualDensity.compact,
            onPressed: () => _deleteComment(comment),
            icon: Icon(Icons.delete_outline, size: 15, color: c.textMuted),
          )
        : null;
    final avatar = Initial(
      mine ? meta.nameOf(meta.myId) : who,
      size: small ? 24 : 30,
      dark: mine,
    );
    return Padding(
      key: key,
      padding: EdgeInsets.symmetric(vertical: small ? 4 : 6),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!mine) ...[avatar, SizedBox(width: small ? 8 : 10)],
          ?(mine ? delete : null),
          Flexible(
            child: Column(
              crossAxisAlignment: mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                bubble,
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 2, right: 2),
                  child: Text(
                    '${mine ? 'You' : who} · ${_when(at)}',
                    style: muted,
                  ),
                ),
                if (comment != null && live)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: ReactionBar(
                      comment: comment,
                      meta: meta,
                      alignEnd: mine,
                      onToggle: (emoji) => _react(comment, emoji),
                      onReply: comment.isReply
                          ? null
                          : () => _startReply(comment),
                    ),
                  ),
              ],
            ),
          ),
          ?(mine ? null : delete),
          if (mine) ...[SizedBox(width: small ? 8 : 10), avatar],
        ],
      ),
    );
  }

  // --------------------------------------------------------- Right side ---

  Widget _fieldLabel(
    ThemeData theme,
    Clarity c,
    String text, {
    bool locked = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Row(
      children: [
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.labelLarge?.copyWith(
              color: c.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (locked) ...[
          const SizedBox(width: 6),
          Icon(
            Icons.lock_outline,
            size: 14,
            color: c.textMuted,
            semanticLabel: 'locked',
          ),
        ],
      ],
    ),
  );

  /// A field this person can't change: its value, a lock and who can.
  Widget _locked(
    ThemeData theme,
    Clarity c,
    String value,
    String note, {
    Key? key,
    Widget? action,
    Widget? lead,
  }) => Padding(
    key: key,
    padding: const EdgeInsets.only(left: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (lead != null) ...[lead, const SizedBox(width: 10)],
            Expanded(
              child: Text(
                value,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
        ?action,
      ],
    ),
  );

  Widget _side(ThemeData theme, Clarity c, {required bool wide}) {
    final t = _task;
    final r = _rights;
    final setBy = r.role == TaskRole.doer
        ? 'Set by $_assigner'
        : r.locked
        ? _lockedWhy
        : '';
    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fieldLabel(theme, c, 'Status', locked: !r.setStatus),
        _statusField(theme, c),
        _fieldLabel(theme, c, 'Due', locked: !r.changeDue),
        if (r.changeDue)
          _dueTiles(theme, c)
        else
          _locked(
            theme,
            c,
            _dueWords(t),
            setBy,
            key: const ValueKey('detail-due-locked'),
            action: r.askForTime
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('detail-ask-time'),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _askForTime,
                      icon: const Icon(Icons.more_time, size: 16),
                      label: Text('Ask $_assigner for more time'),
                    ),
                  )
                : null,
          ),
        _fieldLabel(theme, c, 'Students', locked: !r.editContent),
        StudentRefsField(
          key: const ValueKey('detail-students'),
          refs: _refs,
          enabled: r.editContent && !_busy,
          keyPrefix: 'detail-student',
          onChanged: (refs) {
            setState(() => _refs = refs);
            _set((x) => x.copyWith(reference: refs.text));
          },
        ),
        ..._paymentsField(theme, c),
        _fieldLabel(theme, c, 'Urgency', locked: !r.changeUrgency),
        if (r.changeUrgency)
          AppSelect<TaskUrgency>(
            key: const ValueKey('detail-urgency'),
            value: t.urgency,
            isExpanded: true,
            decoration: const InputDecoration(isDense: true),
            items: [
              for (final u in TaskUrgency.values)
                DropdownMenuItem(
                  value: u,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      UrgencyIcon(u, labelled: false),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(u.label, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
            ],
            onChanged: _busy
                ? null
                : (u) {
                    if (u != null && u != t.urgency) {
                      _set((x) => x.copyWith(urgency: u));
                    }
                  },
          )
        else
          _locked(
            theme,
            c,
            t.urgency.label,
            setBy,
            lead: UrgencyIcon(t.urgency, labelled: false),
          ),
        _fieldLabel(theme, c, 'Done by'),
        _locked(
          theme,
          c,
          _mine
              ? 'You'
              : [
                  t.userName.isEmpty ? 'Someone' : t.userName,
                  if (t.departmentName.isNotEmpty) t.departmentName,
                ].join(' · '),
          t.isAssigned
              ? 'Given by ${_assigner == 'you' ? 'you' : _assigner}'
              : '',
          key: const ValueKey('detail-owner'),
          lead: Initial(
            _mine ? meta.nameOf(meta.myId) : t.userName,
            size: 26,
            dark: _mine,
          ),
          action: r.reassign && t.isSaved
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('detail-give'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _busy ? null : _giveAway,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                    label: const Text('Give it to someone else…'),
                  ),
                )
              : null,
        ),
        ..._helpersField(theme, c),
        ..._countriesField(theme, c, setBy),
        _fieldLabel(theme, c, 'Reviewer', locked: !r.changeReviewer),
        if (r.changeReviewer)
          _reviewerField(theme, c)
        else
          _locked(
            theme,
            c,
            t.reviewerId == null
                ? 'Management'
                : [
                    for (final r in _reviewers(t))
                      r.id == meta.myId ? 'You' : r.fullName,
                  ].join(', '),
            t.reviewerId == null ? 'Any director or admin approves it' : setBy,
            lead: t.reviewerId == null
                ? null
                : Initial(
                    t.reviewerId == meta.myId
                        ? meta.nameOf(meta.myId)
                        : (t.reviewerName.isEmpty
                              ? meta.nameOf(t.reviewerId)
                              : t.reviewerName),
                    size: 26,
                    dark: t.reviewerId == meta.myId,
                  ),
          ),
        if (r.changeDue) ...[
          _fieldLabel(theme, c, 'Repeats'),
          AppSelect<TaskRepeat?>(
            key: const ValueKey('detail-repeat'),
            value: _task.repeat,
            isExpanded: true,
            decoration: const InputDecoration(isDense: true),
            items: [
              const DropdownMenuItem<TaskRepeat?>(
                value: null,
                child: Text('Doesn’t repeat'),
              ),
              for (final rep in TaskRepeat.values)
                DropdownMenuItem<TaskRepeat?>(
                  value: rep,
                  child: Text(rep.label),
                ),
            ],
            onChanged: _busy
                ? null
                : (rep) {
                    if (rep != _task.repeat) {
                      _set((x) => x.copyWith(repeat: rep));
                    }
                  },
          ),
        ],
        ..._countsField(theme, c),
      ],
    );
    final actions = _actions(theme, c);
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [fields, const SizedBox(height: 20), ?actions],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('detail-side'),
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
            child: fields,
          ),
        ),
        if (actions != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: actions,
          ),
      ],
    );
  }

  Widget _statusField(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    if (!r.setStatus) {
      final value = t.review == ReviewState.submitted
          ? 'In review'
          : t.review == ReviewState.approved
          ? 'Approved'
          : t.status.label;
      final note = r.locked
          ? ''
          : r.role == TaskRole.assigner ||
                r.role == TaskRole.reviewer ||
                r.role == TaskRole.viewer
          ? 'Set by ${_doer == 'You' ? 'you' : _doer}'
          : '';
      final tone = t.review == ReviewState.submitted
          ? Tone.purple
          : t.review == ReviewState.approved || t.status == ReportStatus.done
          ? Tone.green
          : t.status == ReportStatus.blocked
          ? Tone.red
          : t.status == ReportStatus.toDo
          ? Tone.neutral
          : Tone.blue;
      final colors = toneColors(tone, theme);
      final sent = t.submittedAt?.toLocal();
      final line = t.review == ReviewState.submitted && sent != null
          ? 'Sent ${_when(sent)}'
          : note;
      return Column(
        key: const ValueKey('detail-status-locked'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: colors.bg,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              value,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (line.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 2),
              child: Text(
                line,
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
        ],
      );
    }
    final current = _blocking ?? t.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Column(
          children: [
            for (final s in ReportStatus.working)
              Semantics(
                selected: s == current,
                inMutuallyExclusiveGroup: true,
                button: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: s == current ? c.surface : Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dt.rMd),
                      side: BorderSide(
                        color: s == current ? c.text : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: InkWell(
                      key: ValueKey('detail-status-${s.code}'),
                      borderRadius: BorderRadius.circular(Dt.rMd),
                      onTap: _busy ? null : () => _setStatus(s),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            StateIcon(switch (s) {
                              ReportStatus.inProgress => StateMark.doing,
                              ReportStatus.waiting => StateMark.waiting,
                              ReportStatus.blocked => StateMark.blocked,
                              _ => StateMark.toDo,
                            }, size: 15),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                s == ReportStatus.waiting
                                    ? 'Waiting on someone'
                                    : s.label,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: s == current
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (_blocking != null) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('detail-blocker'),
            controller: _blocker,
            autofocus: true,
            enabled: !_busy,
            maxLength: 1000,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            spellCheckConfiguration: AppSpellCheck.configuration,
            contextMenuBuilder: spellCheckMenu,
            onSubmitted: (_) => _saveBlocked(),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: _blocking == ReportStatus.waiting
                  ? 'Waiting on who or what?'
                  : 'What’s blocking it?',
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                onPressed: () => setState(() => _blocking = null),
                child: const Text('Cancel'),
              ),
              const Spacer(),
              FilledButton(
                key: const ValueKey('detail-blocker-save'),
                style: inkButton(theme),
                onPressed: _busy ? null : _saveBlocked,
                child: const Text('Save'),
              ),
            ],
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
              'Waiting and Blocked ask for a short reason.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textMuted,
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }

  /// Monday to Friday of the week it's due in (or this week), each a tile;
  /// then another date, no date, and the time it's due by.
  Widget _dueTiles(ThemeData theme, Clarity c) {
    final t = _task;
    final anchor = t.dueDate ?? _today;
    final monday = anchor.subtract(Duration(days: anchor.weekday - 1));
    final days = [for (var i = 0; i < 5; i++) monday.add(Duration(days: i))];
    final inWeek = t.dueDate != null && days.contains(t.dueDate);
    Widget tile(DateTime d) {
      final selected = d == t.dueDate;
      final past = d.isBefore(_today);
      final isToday = d == _today;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Material(
            color: selected ? c.text : c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rMd),
              side: BorderSide(
                color: selected
                    ? c.text
                    : isToday
                    ? Dt.brandGold
                    : c.surface,
                width: isToday && !selected ? 1.5 : 1,
              ),
            ),
            child: InkWell(
              key: ValueKey('detail-due-${dateKey(d)}'),
              borderRadius: BorderRadius.circular(Dt.rSm),
              onTap: _busy || selected
                  ? null
                  : () => _set((x) => x.copyWith(dueDate: d)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Column(
                  children: [
                    Text(
                      _weekday.format(d).substring(0, 1),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: selected
                            ? c.surface
                            : past
                            ? c.textMuted
                            : c.textSecondary,
                      ),
                    ),
                    Text(
                      '${d.day}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: selected
                            ? c.surface
                            : past
                            ? c.textMuted
                            : c.text,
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

    final small = theme.textTheme.bodySmall?.copyWith(fontSize: 12.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [for (final d in days) tile(d)]),
        const SizedBox(height: 6),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 2,
          children: [
            TextButton(
              key: const ValueKey('detail-due-other'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: _busy
                  ? null
                  : () async {
                      final d = await _pickDate(initial: t.dueDate);
                      if (d != null) await _set((x) => x.copyWith(dueDate: d));
                    },
              child: Text(
                t.dueDate != null && !inWeek
                    ? (t.dueDate!.year == _today.year ? _day : _longDay).format(
                        t.dueDate!,
                      )
                    : 'Other date',
                style: small,
              ),
            ),
            Text('·', style: small?.copyWith(color: c.textMuted)),
            TextButton(
              key: const ValueKey('detail-due-none'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: _busy || t.dueDate == null
                  ? null
                  : () =>
                        _set((x) => x.copyWith(dueDate: null, dueMinute: null)),
              child: Text(
                t.dueDate == null ? 'No date ✓' : 'No date',
                style: small,
              ),
            ),
            if (t.dueDate != null) ...[
              Text('·', style: small?.copyWith(color: c.textMuted)),
              TextButton(
                key: const ValueKey('detail-due-time'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: _busy ? null : _pickDueTime,
                child: Text(
                  t.dueMinute == null
                      ? 'By 5 pm'
                      : 'By ${dueTimeText(t.dueMinute!)}',
                  style: small,
                ),
              ),
              if (t.dueMinute != null)
                IconButton(
                  key: const ValueKey('detail-due-time-clear'),
                  tooltip: 'Back to 5 pm',
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy
                      ? null
                      : () => _set((x) => x.copyWith(dueMinute: null)),
                  icon: const Icon(Icons.close, size: 15),
                ),
            ],
          ],
        ),
        if (t.isOverdue(_today))
          Text(
            'Overdue since ${_day.format(t.dueDate!)}',
            style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
          ),
      ],
    );
  }

  /// Who reviews it: one or more people other than the person doing it
  /// (any of them approves or returns it), or nobody: management. The
  /// names open under the field, so the chosen ones stay in view.
  Widget _reviewerField(ThemeData theme, Clarity c) {
    final t = _task;
    // Never the person doing it, and not yourself (unless you're one
    // already: then you can take yourself off).
    final people = meta.everyone(except: {meta.myId, ?t.userId});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PeopleField(
          key: const ValueKey('detail-reviewer'),
          people: people,
          chosen: [
            for (final r in _reviewers(t))
              r.id == meta.myId ? MentionPerson(r.id, 'You', r.username) : r,
          ],
          enabled: !_busy,
          max: 6,
          keyPrefix: 'detail-reviewer',
          hint: t.reviewerIds.isEmpty ? 'Choose a reviewer' : 'Add a reviewer',
          onChanged: (chosen) {
            final ids = [for (final p in chosen) p.id];
            if (listEquals(ids, t.reviewerIds)) return;
            _set(
              (x) => x.copyWith(
                reviewerId: ids.isEmpty ? null : ids.first,
                reviewerName: ids.isEmpty ? '' : meta.nameOf(ids.first),
                moreReviewers: [
                  for (final p in chosen.skip(1))
                    MentionPerson(p.id, meta.nameOf(p.id), p.username),
                ],
              ),
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, left: 2),
          child: Text(
            t.reviewerIds.isEmpty
                ? 'Nobody chosen: any director or admin approves it.'
                : t.reviewerIds.length == 1
                ? 'They approve it or return it.'
                : 'Any of them can approve it or return it.',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ),
      ],
    );
  }

  /// Its reviewers with names, the first one first.
  List<MentionPerson> _reviewers(ActivityReport t) => [
    if (t.reviewerId != null)
      MentionPerson(
        t.reviewerId!,
        t.reviewerName.isEmpty ? meta.nameOf(t.reviewerId) : t.reviewerName,
        '',
      ),
    for (final r in t.moreReviewers)
      if (r.id != t.reviewerId)
        MentionPerson(
          r.id,
          r.fullName.isEmpty ? meta.nameOf(r.id) : r.fullName,
          r.username,
        ),
  ];

  /// People helping on it: chosen by whoever owns, gave or does it; a
  /// helper sees them and can stop helping.
  List<Widget> _helpersField(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    if (!t.isSaved) return const [];
    if (!r.manageHelpers && t.helpers.isEmpty) return const [];
    return [
      _fieldLabel(theme, c, 'Helpers', locked: !r.manageHelpers),
      PeopleField(
        key: const ValueKey('detail-helpers'),
        people: meta.everyone(except: {?t.userId}),
        chosen: [
          for (final h in t.helpers)
            h.id == meta.myId ? MentionPerson(h.id, 'You', h.username) : h,
        ],
        enabled: r.manageHelpers && !_busy,
        keyPrefix: 'detail-helper',
        hint: 'Ask someone to help',
        onChanged: (people) => _setHelpers([for (final p in people) p.id]),
      ),
      if (r.leaveHelping)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('detail-leave-helping'),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: _busy
                ? null
                : () => _setHelpers([
                    for (final h in t.helpers)
                      if (h.id != meta.myId) h.id,
                  ], leaving: true),
            icon: const Icon(Icons.logout_rounded, size: 16),
            label: const Text('Stop helping'),
          ),
        ),
    ];
  }

  /// The countries it's about (their flags show on its card): changed by
  /// whoever can change what it is.
  List<Widget> _countriesField(ThemeData theme, Clarity c, String setBy) {
    final t = _task;
    final edit = _rights.editContent;
    if (!edit && t.countries.isEmpty) return const [];
    return [
      _fieldLabel(theme, c, 'Countries', locked: !edit),
      if (edit)
        CountryPicker(
          key: const ValueKey('detail-countries'),
          chosen: t.countries,
          keyPrefix: 'detail-country',
          columns: true,
          onChanged: _busy
              ? null
              : (ids) => _set((x) => x.copyWith(countries: ids)),
        )
      else
        _locked(
          theme,
          c,
          countryNames(t.countries),
          setBy,
          key: const ValueKey('detail-countries-locked'),
          lead: TaskFlags(t.countries, height: 14),
        ),
    ];
  }

  /// Revenue transactions linked to it: linked and unlinked by people who
  /// see all transactions; others see how many there are.
  List<Widget> _paymentsField(ThemeData theme, Clarity c) {
    final t = _task;
    final sees = ref.watch(seesTransactionsProvider);
    if (t.paymentIds.isEmpty && (!sees || !t.isSaved || t.pending)) {
      return const [];
    }
    final edit = sees && t.isSaved && !t.pending;
    return [
      _fieldLabel(theme, c, 'Payments', locked: !edit),
      TaskPaymentsField(
        key: const ValueKey('detail-payments'),
        ids: t.paymentIds,
        reference: t.reference,
        enabled: edit && !_busy,
        onLink: (id, on) async {
          final service = ref.read(dailyReportsProvider);
          if (await _run(() => service.linkPayment(t.id!, id, on: on))) {
            if (mounted) setState(() => _edits = true);
          }
        },
      ),
    ];
  }

  Future<void> _setHelpers(List<int> ids, {bool leaving = false}) async {
    final service = ref.read(dailyReportsProvider);
    if (await _run(() => service.setHelpers(_task.id!, ids))) {
      if (mounted) setState(() => _edits = true);
      if (leaving && mounted) {
        _snack('You’re no longer helping on it');
        Navigator.of(context).pop(true);
      }
    }
  }

  /// Gives the task to someone else, once that's confirmed.
  Future<void> _giveAway() async {
    final to = await showDialog<MentionPerson>(
      context: context,
      builder: (_) => ReportTheme(
        child: _GiveDialog(
          people: _givable,
          doer: _mine ? 'you' : _first(_task.userName),
          title: _task.description,
        ),
      ),
    );
    if (to == null || !mounted) return;
    await _set((x) => x.copyWith(userId: to.id));
    if (mounted && _saving == _Saving.saved) {
      _snack('Given to ${to.fullName}. They get a notification.');
    }
  }

  List<Widget> _countsField(ThemeData theme, Clarity c) {
    final t = _task;
    final dept = _dept;
    final canCount =
        (_rights.role == TaskRole.own || _rights.role == TaskRole.doer) &&
        !_rights.locked &&
        !t.pending;
    if (dept == null || dept.outputs.isEmpty) {
      if (t.outputs.isEmpty) return const [];
      return [_fieldLabel(theme, c, 'Counts'), Text(countsText(t, dept))];
    }
    return [
      _fieldLabel(theme, c, 'Counts'),
      for (final o in dept.outputs)
        if (canCount)
          CountStepper(
            key: ValueKey('detail-count-${o.key}'),
            label: o.label,
            value: _counts[o.key] ?? 0,
            enabled: !_busy,
            onChanged: (v) {
              setState(() => _counts[o.key] = v);
              _typing?.cancel();
              _typing = Timer(
                const Duration(milliseconds: 900),
                () => _save(_edited, quiet: true),
              );
            },
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(child: Text(o.label)),
                Text(
                  '${t.outputs[o.key] ?? 0}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
    ];
  }

  /// The one main action this person has, then the quiet red one.
  Widget? _actions(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    final returned = t.review == ReviewState.returned;
    final full = const Size.fromHeight(44);
    Widget? main;
    final extra = <Widget>[];
    if (_returning) {
      main = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Note to ${_doer == 'You' ? 'yourself' : _doer}',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          MentionAutocomplete(
            controller: _returnNote,
            people: meta.mentionable,
            keyPrefix: 'review-mention',
            child: TextField(
              key: const ValueKey('review-comment'),
              controller: _returnNote,
              autofocus: true,
              enabled: !_busy,
              minLines: 3,
              maxLines: 5,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onChanged: (_) {
                if (_returnError != null) setState(() => _returnError = null);
              },
              decoration: InputDecoration(
                counterText: '',
                hintText: meta.mentionable.isEmpty
                    ? 'What should change?'
                    : 'What should change? Type @ to tell someone.',
              ),
            ),
          ),
          if (_returnError != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _returnError!,
                key: const ValueKey('review-error'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('review-confirm'),
            style: inkButton(
              theme,
              big: true,
            ).copyWith(minimumSize: WidgetStatePropertyAll(full)),
            onPressed: _busy ? null : _return,
            child: Text(
              t.review == ReviewState.approved ? 'Reopen with note' : 'Return',
            ),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _returning = false;
                    _returnError = null;
                  }),
            child: const Text('Cancel'),
          ),
        ],
      );
    } else if (r.review) {
      main = FilledButton.icon(
        key: const ValueKey('approve-report'),
        style: approveButton(theme)
            .copyWith(minimumSize: WidgetStatePropertyAll(full)),
        onPressed: _busy ? null : _approve,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('Approve'),
      );
      extra.add(
        OutlinedButton(
          key: const ValueKey('return-report'),
          style: quietOutline(theme)
              .copyWith(minimumSize: WidgetStatePropertyAll(full)),
          onPressed: _busy ? null : () => setState(() => _returning = true),
          child: const Text('Return with note'),
        ),
      );
    } else if (r.takeBack) {
      main = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (r.takeBackUntil != null)
            _TakeBackCountdown(
              key: const ValueKey('take-back-countdown'),
              until: r.takeBackUntil!,
              // Time's up: the button becomes "Ask to take it back".
              onEnd: () {
                if (mounted) setState(() {});
              },
            ),
          OutlinedButton.icon(
            key: const ValueKey('withdraw-report'),
            style: quietOutline(theme)
                .copyWith(minimumSize: WidgetStatePropertyAll(full)),
            onPressed: _busy ? null : _takeBack,
            icon: const Icon(Icons.undo_rounded, size: 18),
            label: const Text('Take back'),
          ),
        ],
      );
    } else if (r.askTakeBack) {
      main = OutlinedButton.icon(
        key: const ValueKey('ask-take-back'),
        style: quietOutline(theme)
            .copyWith(minimumSize: WidgetStatePropertyAll(full)),
        onPressed: _busy ? null : _askTakeBack,
        icon: const Icon(Icons.forum_outlined, size: 18),
        label: const Text('Ask to take it back'),
      );
    } else if (r.sendForReview) {
      main = FilledButton.icon(
        key: const ValueKey('detail-done'),
        style: inkButton(
          theme,
          big: true,
        ).copyWith(minimumSize: WidgetStatePropertyAll(full)),
        onPressed: _busy ? null : _finish,
        icon: const Icon(Icons.send_rounded, size: 18),
        label: Text(
          returned
              ? 'Send again to ${_reviewer == 'Management' ? 'management' : _reviewer}'
              : 'Send for review',
        ),
      );
    } else if (r.reopen) {
      main = OutlinedButton(
        key: const ValueKey('reopen-report'),
        style: quietOutline(theme)
            .copyWith(minimumSize: WidgetStatePropertyAll(full)),
        onPressed: _busy ? null : () => setState(() => _returning = true),
        child: const Text('Reopen with note'),
      );
    } else if (r.nudge) {
      main = OutlinedButton.icon(
        key: const ValueKey('detail-nudge'),
        style: quietOutline(theme)
            .copyWith(minimumSize: WidgetStatePropertyAll(full)),
        onPressed: _busy ? null : _nudge,
        icon: const Icon(Icons.notifications_active_outlined, size: 18),
        label: Text('Nudge $_doer'),
      );
    }
    // Finished work of your own: a copy to start the next one from; the
    // main button when there's nothing else to do, else a quieter one.
    if (_mine && t.status == ReportStatus.done && t.isSaved) {
      if (main == null) {
        main = OutlinedButton(
          key: const ValueKey('repeat-report'),
          style: quietOutline(theme)
              .copyWith(minimumSize: WidgetStatePropertyAll(full)),
          onPressed: _busy ? null : _again,
          child: const Text('Do it again'),
        );
      } else {
        extra.add(
          TextButton(
            key: const ValueKey('repeat-report'),
            onPressed: _busy ? null : _again,
            child: const Text('Do it again'),
          ),
        );
      }
    }
    // Changes save as they're made; this says so and closes.
    Widget? remove;
    if (r.editsAnything && t.isSaved && !_returning) {
      remove = OutlinedButton.icon(
        key: const ValueKey('confirm-changes'),
        style: quietOutline(theme)
            .copyWith(minimumSize: WidgetStatePropertyAll(full)),
        // Nothing changed yet: nothing to confirm.
        onPressed:
            _busy ||
                _saving == _Saving.saving ||
                !(_edits ||
                    (r.editContent
                        ? _typedChanges
                        : !mapEquals(_outputs, _task.outputs)))
            ? null
            : _confirmChanges,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('Confirm changes'),
      );
    }
    if (main == null && extra.isEmpty && remove == null) return null;
    return Column(
      key: const ValueKey('detail-actions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?main,
        for (final e in extra) ...[const SizedBox(height: 10), e],
        if (remove != null) ...[const SizedBox(height: 10), remove],
      ],
    );
  }
}

/// The person doing a task asks whoever gave it for more time: a day and
/// a short note.
class _AskTimeDialog extends StatefulWidget {
  const _AskTimeDialog({
    required this.today,
    required this.due,
    required this.assigner,
  });

  final DateTime today;
  final DateTime? due;
  final String assigner;

  @override
  State<_AskTimeDialog> createState() => _AskTimeDialogState();
}

class _AskTimeDialogState extends State<_AskTimeDialog> {
  late DateTime _until = () {
    final from = widget.due != null && !widget.due!.isBefore(widget.today)
        ? widget.due!
        : widget.today;
    var d = from.add(const Duration(days: 1));
    while (d.weekday > DateTime.friday) {
      d = d.add(const Duration(days: 1));
    }
    return d;
  }();
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const ValueKey('ask-time-dialog'),
      title: Text('Ask ${widget.assigner} for more time'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'They get a notification and decide; the due date stays as '
              'it is until they change it.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              key: const ValueKey('ask-time-date'),
              onPressed: () async {
                final last = DateTime(widget.today.year + 1, 12, 31);
                final d = await showDatePicker(
                  context: context,
                  initialDate: _until,
                  firstDate: widget.today,
                  // Due later than that already: up to the day it shows.
                  lastDate: _until.isAfter(last) ? _until : last,
                  helpText: 'Until',
                );
                if (d != null) setState(() => _until = d);
              },
              icon: const Icon(Icons.event, size: 18),
              label: Text('Until ${_longDay.format(_until)}'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('ask-time-note'),
              controller: _note,
              maxLength: 400,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              decoration: const InputDecoration(
                counterText: '',
                hintText: 'Why? (optional)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('ask-time-send'),
          onPressed: () =>
              Navigator.of(context).pop((_until, _note.text.trim())),
          child: const Text('Ask'),
        ),
      ],
    );
  }
}

/// Who to give a task to: a searchable list, then what happens, before
/// anything changes.
class _GiveDialog extends StatefulWidget {
  const _GiveDialog({
    required this.people,
    required this.doer,
    required this.title,
  });

  final List<MentionPerson> people;

  /// "you" or the first name of whoever has it now.
  final String doer;
  final String title;

  @override
  State<_GiveDialog> createState() => _GiveDialogState();
}

class _GiveDialogState extends State<_GiveDialog> {
  final _search = TextEditingController();
  MentionPerson? _to;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final p in widget.people)
        if (q.isEmpty || p.fullName.toLowerCase().contains(q)) p,
    ];
    final to = _to;
    return AlertDialog(
      key: const ValueKey('give-dialog'),
      title: const Text('Give it to someone else'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '“${widget.title}”',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('give-search'),
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Search people',
                prefixIcon: Icon(Icons.search, size: 18),
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Nobody by that name',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final p in shown)
                          ListTile(
                            key: ValueKey('give-${p.id}'),
                            dense: true,
                            selected: p.id == to?.id,
                            selectedTileColor: c.selectedBg,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Dt.rSm),
                            ),
                            leading: Initial(p.fullName, size: 26, dark: false),
                            title: Text(p.fullName),
                            trailing: p.id == to?.id
                                ? const Icon(Icons.check_rounded, size: 18)
                                : null,
                            onTap: () => setState(() => _to = p),
                          ),
                      ],
                    ),
            ),
            if (to != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('give-note'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.chrome,
                  borderRadius: BorderRadius.circular(Dt.rSm),
                ),
                child: Text(
                  '${to.fullName} gets it on their list and a notification. '
                  '${widget.doer == 'you' ? 'It comes off your list' : 'It comes off ${widget.doer}’s list'}, '
                  'and its conversation and history stay with it.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('give-confirm'),
          style: inkButton(theme),
          onPressed: to == null ? null : () => Navigator.of(context).pop(to),
          child: Text(
            to == null ? 'Give' : 'Give to ${to.fullName.split(' ').first}',
          ),
        ),
      ],
    );
  }
}

/// How long is left to take a sent task back, counting down each second;
/// [onEnd] once it runs out.
class _TakeBackCountdown extends StatefulWidget {
  const _TakeBackCountdown({super.key, required this.until, this.onEnd});

  final DateTime until;
  final VoidCallback? onEnd;

  @override
  State<_TakeBackCountdown> createState() => _TakeBackCountdownState();
}

class _TakeBackCountdownState extends State<_TakeBackCountdown> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!DateTime.now().isBefore(widget.until)) {
        _tick?.cancel();
        widget.onEnd?.call();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    var left = widget.until.difference(DateTime.now());
    if (left.isNegative) left = Duration.zero;
    final text =
        '${left.inHours}:${_two(left.inMinutes % 60)}:${_two(left.inSeconds % 60)}';
    final soon = left < const Duration(minutes: 10);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.timer_outlined,
            size: 15,
            color: soon ? c.warningFg : c.textMuted,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'You can take it back for '),
                  TextSpan(
                    text: text,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: soon ? c.warningFg : c.text,
                    ),
                  ),
                ],
              ),
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Too late to take a task back: a note to the reviewers asking them to
/// send it back.
class _AskTakeBackDialog extends StatefulWidget {
  const _AskTakeBackDialog({required this.to, required this.opened});

  /// Who reviews it ("Management", a name, or names).
  final String to;

  /// A reviewer has opened it (else the two hours are up).
  final bool opened;

  @override
  State<_AskTakeBackDialog> createState() => _AskTakeBackDialogState();
}

class _AskTakeBackDialogState extends State<_AskTakeBackDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final who = widget.to == 'Management' ? 'management' : widget.to;
    return AlertDialog(
      key: const ValueKey('ask-take-back-dialog'),
      title: const Text('Ask to take it back'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.opened ? 'A reviewer has opened it' : 'It was sent more than two hours ago'}. '
              '$who ${widget.to == 'Management' ? 'get' : 'gets'} a '
              'notification and can return it to you with a note.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('ask-take-back-note'),
              controller: _note,
              maxLength: 400,
              minLines: 2,
              maxLines: 4,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              decoration: const InputDecoration(
                counterText: '',
                hintText: 'What needs changing? (optional)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('ask-take-back-send'),
          onPressed: () => Navigator.of(context).pop(_note.text.trim()),
          child: const Text('Ask'),
        ),
      ],
    );
  }
}
