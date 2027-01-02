import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../models/holidays.dart';
import '../../services/app_diagnostic_log.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/drafts.dart';
import '../../services/edit_queue.dart';
import '../../services/inbox_service.dart' show OpenChat, openTaskTalkProvider;
import '../../state/app_visibility.dart';
import '../../services/grid_tables.dart' show gridTablesProvider;
import '../../services/task_records.dart';
import '../../repositories/revenue_repository.dart' show formatMoney;
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/keyboard_lift.dart';
import 'chat/chat_controller.dart';
import 'chat/chat_source.dart';
import 'chat/chat_style.dart' show ChatColors, ChatWords;
import 'chat/forward_dialog.dart' show pickTask;
import 'chat/task_conversation.dart';
import 'checklist.dart';
import 'checklist_links.dart';
import 'people_field.dart';
import 'report_editor.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'student_refs_field.dart';
import 'task_copy.dart';
import 'task_countries.dart';
import 'choice_bar.dart';
import 'visa_panel.dart';
import 'task_files.dart';
import 'task_records.dart';
import '../leave/away_note.dart';
import '../revenue/payment_links.dart' show TaskPaymentsField;
import '../../widgets/mentions.dart';
import '../../services/spell_check.dart';
import '../inbox/share_things.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../models/dates.dart';

/// From this width the task opens as a window over the page; narrower, it
/// fills the screen with a back arrow.
const double _windowFrom = 600;

/// The window is no larger than this, so lines stay easy to read and its
/// parts near each other on a large screen.
const Size _windowMost = Size(1320, 920);

/// From this window width the conversation is beside the details; narrower,
/// each has its tab.
const double _besideFrom = 820;

/// A task in full: where it is, when it's due, who it's for, its steps and
/// files, and beside them what it is and its conversation ([talk]: a phone
/// opens on that). Each person sees what they may change (the rest is plain text with
/// a lock) and one main action. True when it changed.
Future<bool> showReportDetails(
  BuildContext context, {
  required ReportsMeta meta,
  required ActivityReport report,
  bool talk = false,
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
  final phone = MediaQuery.sizeOf(context).width < _windowFrom;
  if (phone) {
    return await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => _TaskDetail(
              key: const ValueKey('task-detail'),
              meta: meta,
              task: report,
              page: true,
              talk: talk,
            ),
          ),
        ) ??
        false;
  }
  return await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Close',
        barrierColor: context.clarity.scrim,
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Motion.medium,
        pageBuilder: (_, _, _) => Center(
          child: _TaskDetail(
            key: const ValueKey('task-detail'),
            meta: meta,
            task: report,
            page: false,
            talk: talk,
          ),
        ),
        transitionBuilder: (_, animation, _, child) => LightFadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(
              begin: .97,
              end: 1.0,
            ).animate(CurvedAnimation(parent: animation, curve: Motion.curve)),
            child: child,
          ),
        ),
      ) ??
      false;
}

final _dayTime = DateFormat('EEE d MMM, HH:mm');
final _time = Dates.time;
final _longDay = Dates.weekdayDayMonthYear;
final _day = Dates.weekdayDayMonth;
final _weekday = Dates.weekday;

/// Room around the window: less above and below it while there's a keyboard,
/// which it stays over. On its own, so that a keyboard sliding in only moves
/// the window and doesn't build all that's in it at every step.
class _OverKeyboard extends StatelessWidget {
  const _OverKeyboard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final over = keyboard > 0
        ? 8.0
        : MediaQuery.sizeOf(context).height < 700
        ? 16.0
        : 28.0;
    return Padding(
      padding: EdgeInsets.only(top: over, bottom: over + keyboard),
      child: child,
    );
  }
}

enum _Saving { idle, saving, saved, failed }

class _TaskDetail extends ConsumerStatefulWidget {
  const _TaskDetail({
    super.key,
    required this.meta,
    required this.task,
    required this.page,
    required this.talk,
  });

  final ReportsMeta meta;
  final ActivityReport task;

  /// Full screen (phones) rather than a window over the page.
  final bool page;

  /// Opened for something said on it: a phone starts on the conversation.
  final bool talk;

  @override
  ConsumerState<_TaskDetail> createState() => _TaskDetailState();
}

class _TaskDetailState extends ConsumerState<_TaskDetail> {
  late ActivityReport _task = widget.task;
  late final _title = TextEditingController(text: _task.description);

  TextStyle? _titleStyle(ThemeData theme) =>
      theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.2,
      );

  /// Already large: past ×1.4 it splits words on a phone.
  TextScaler _titleScale(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4);

  /// The title and details are shown as text; Edit makes both fields.
  late bool _editingAbout = _task.description.trim().isEmpty;
  late final _details = MentionController(text: _task.details);
  late final _blocker = TextEditingController(text: _task.blocker);
  late Map<String, int> _counts = {..._task.outputs};
  final _returnNote = TextEditingController();

  /// The note for returning it is kept on this device until it's sent.
  DraftKeeper? _returnDraft;

  /// Its conversation, read while this is open.
  late final ChatController _chat;
  late final TaskChatSource _talkSource;
  bool _busy = false;
  bool _changed = false;

  /// The task itself was changed here (fields, pickers, steps): there's
  /// something for Confirm changes to confirm.
  bool _edits = false;
  ReportStatus? _blocking;
  bool _returning = false;
  String? _error;
  String? _returnError;
  _Saving _saving = _Saving.idle;
  Timer? _typing;

  /// The conversation is read again shortly after each save.
  Timer? _feedSoon;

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
    unawaited(_readLess());
    for (final c in [_title, _details]) {
      c.addListener(_typed);
    }
    // Found once, without listening to it (it's asked for here).
    final messenger = context
        .findAncestorStateOfType<ScaffoldMessengerState>()!;
    _chat = ChatController(
      source: _talkSource = TaskChatSource(
        ProviderScope.containerOf(context, listen: false),
        _task,
      ),
      me: meta.myId,
      say: (text) {
        if (mounted) {
          _snack(text);
        } else if (messenger.mounted) {
          reportSnack(messenger, text);
        }
      },
    );
    _chat.addListener(_lookAgain);
    ref.listenManual(
      editQueueProvider,
      (_, now) => _queued = now,
      fireImmediately: true,
    );
    // Tasks changed (on another page, or someone else's news came).
    ref.listenManual(reportsChangedProvider, (_, _) {
      final id = _task.id;
      if (id != null && _still) unawaited(_readAgain(id));
    });
    _load();
    _keepReturnDraft();
    _open = ref.read(openTaskTalkProvider.notifier);
    // Opened: nothing about it is new any more. (After this frame: others
    // are told.)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _readNews(opened: true);
    });
    // Something came while it's open: read with its conversation.
    ref.listenManual(
      reportBadgeProvider.select((b) => b?.tasks[widget.task.id] ?? 0),
      (_, n) {
        if (n > 0) _readNews();
      },
    );
    ref.listenManual(appInFrontProvider, (_, front) {
      if (front) _readNews();
    });
  }

  late final OpenChat _open;

  /// The newest notification when they were last marked read here: not asked
  /// again for the same ones, should that fail.
  int? _newsAt;

  /// Marks what's new about this task read: as it's opened, and after that
  /// while its conversation is on screen with the app in front.
  void _readNews({bool opened = false}) {
    final id = _task.id;
    if (id == null || !_task.isSaved) return;
    final badge = ref.read(reportBadgeProvider);
    if (!opened) {
      if (!_talkShown || !ref.read(appInFrontProvider)) return;
      if ((badge?.tasks[id] ?? 0) == 0 || badge!.latest == _newsAt) return;
    }
    _newsAt = badge?.latest;
    unawaited(ref.read(reportBadgeProvider.notifier).taskOpened(id));
  }

  /// The edits waiting on this device, as they are now: an answer that comes
  /// late has them without asking for them.
  List<QueuedEdit> _queued = const [];

  /// The newest line of the conversation the task was read again for.
  int _lookedAt = 0;

  /// It's online, and nothing of it is being saved here: its answer brings
  /// the latest itself.
  bool get _still =>
      mounted &&
      _task.isSaved &&
      !_task.pending &&
      !_busy &&
      _sending == null &&
      _checklistSending == null;

  /// Its conversation says it changed after the copy shown here (someone
  /// else's change): the task is read again.
  void _lookAgain() {
    final id = _task.id, had = _task.updatedAt;
    // (While something is being saved, it's looked at again after.)
    if (!_still || id == null) return;
    final last = _chat.messages.where((m) => !m.isMessage).lastOrNull;
    if (last == null || last.id <= _lookedAt) return;
    // (The change and its line are written at the same moment.)
    if (had != null && !last.createdAt.isAfter(had)) return;
    _lookedAt = last.id;
    unawaited(_readAgain(id));
  }

  Future<void> _readAgain(int id) async {
    final ActivityReport? now;
    try {
      now = await ref.read(dailyReportsProvider).byId(id);
    } catch (_) {
      // Offline for a moment: with the next look.
      _lookedAt = 0;
      return;
    }
    if (now != null && _still) _adopt(now);
  }

  /// The fields are being filled from a newer copy: nobody is typing.
  bool _adopting = false;

  /// Shows [now] in place of an older copy. What's being typed stays.
  void _adopt(ActivityReport now) {
    final old = _task;
    final had = old.updatedAt, at = now.updatedAt;
    if (now.id != old.id || had != null && at != null && at.isBefore(had)) {
      return;
    }
    // Quick edits still waiting on this device stay on it.
    now = withQueuedEdits(now, [
      for (final q in _queued)
        if (q.area == EditArea.reports && q.target == '${now.id}') q,
    ], meta.myId);
    final title = _title.text.trim() == old.description;
    final details = _details.text == old.details;
    final counts = mapEquals(_outputs, old.outputs);
    final refs = _reference == TaskRefs.parse(old.reference).text;
    _adopting = true;
    setState(() {
      _task = now;
      if (title && _title.text != now.description) {
        _title.text = now.description;
      }
      if (details && _details.text != now.details) _details.text = now.details;
      if (counts) _counts = {...now.outputs};
      if (refs) _refs = TaskRefs.parse(now.reference);
      if (_blocking == null) _blocker.text = now.blocker;
    });
    _adopting = false;
    _talkSource.task = now;
    _chat.sourceChanged();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _feedSoon?.cancel();
    if (_task.id case final id?) {
      final open = _open;
      scheduleMicrotask(() => open.closed(id));
    }
    _chat.removeListener(_lookAgain);
    _chat.dispose();
    _returnDraft?.dispose();
    for (final c in [_title, _details, _blocker, _returnNote]) {
      c.dispose();
    }
    super.dispose();
  }

  void _load() {
    final id = _task.id;
    if (id == null || !_task.isSaved) return;
    // Given to you and opened for the first time: no longer new. The
    // reviewer opening it sent: it can't be taken back from then.
    if (_task.isNewFor(meta.myId) ||
        (_task.isSubmitted && _rights.review && _task.reviewSeenAt == null)) {
      ref.read(dailyReportsProvider).open(id).catchError((_) {});
    }
  }

  /// Reads the conversation again once a burst of saves is over: it says
  /// what changed.
  void _feedAfterSave() {
    _feedSoon?.cancel();
    _feedSoon = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _chat.refresh();
    });
  }

  /// The window's own messages: the app's are behind it. Null on a phone,
  /// where the task is a page.
  final _messages = GlobalKey<ScaffoldMessengerState>();

  /// Being closed: what's said now is read on the page behind it.
  bool _leaving = false;

  void _snack(String text) => reportSnack(
    (_leaving ? null : _messages.currentState) ?? ScaffoldMessenger.of(context),
    text,
  );

  Future<void> _close() async {
    // Counts can be changed by whoever does it, who may not edit the rest:
    // one just pressed is still to be saved.
    final counting = _typing?.isActive ?? false;
    _typing?.cancel();
    // What's typed isn't saved (or saving it just failed): asked first,
    // so it isn't lost without a word.
    _leaving = true;
    if (_rights.editContent
        ? !await _autosave()
        : counting && !await _save(_edited, quiet: true)) {
      if (!mounted || !await _askLeaveUnsaved()) {
        _leaving = false;
        return;
      }
    }
    if (mounted) Navigator.of(context).pop(_changed);
  }

  /// Asks whether to close with what's typed not saved.
  Future<bool> _askLeaveUnsaved() async {
    final c = Clarity.of(Theme.of(context));
    final leave = await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
          key: const ValueKey('unsaved-task-dialog'),
          title: const TrText('Close without saving?'),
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
              child: const TrText('Keep editing'),
            ),
            TextButton(
              key: const ValueKey('close-unsaved'),
              style: TextButton.styleFrom(foregroundColor: c.negativeFg),
              onPressed: () => Navigator.of(context).pop(true),
              child: const TrText('Close anyway'),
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
    if (!mounted || _adopting) return;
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
        _talkSource.task = _task;
        _chat.sourceChanged();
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
      _blocking = null;
    });
    _talkSource.task = saved;
    _chat.sourceChanged();
    _chat.refresh();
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
    if (picked != null && mounted) {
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
    final note = await showAppDialog<String>(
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
      await ref.read(dailyReportsProvider).askTakeBack(_task.id!, note: note);
      if (!mounted) return;
      _changed = true;
      _chat.refresh();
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

  Future<void> _duplicate() async {
    final saved = await duplicateTask(context, meta: meta, task: _task);
    if (saved != null && mounted) {
      _changed = true;
      _snack(savedMessage(saved));
    }
  }

  /// Asks which task this one starts after.
  Future<void> _pickAfter() async {
    final picked = await pickTask(
      context,
      title: 'Start after',
      existing: true,
      except: _task.id,
    );
    final id = picked?.task?.id;
    if (id != null && mounted) await _startAfter(id);
  }

  Future<void> _startAfter(int? id) async {
    final service = ref.read(dailyReportsProvider);
    if (await _run(() => service.startAfter(_task.id!, id)) && mounted) {
      setState(() => _edits = true);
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
    final result = await showAppDialog<(DateTime, String)>(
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
      await ref
          .read(dailyReportsProvider)
          .askForTime(_task.id!, result.$1, note: result.$2);
      if (!mounted) return;
      _changed = true;
      _chat.refresh();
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
    final yes = await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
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
              child: const TrText('Keep it'),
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
    _leaving = true;
    _snack(
      _task.pending || _waiting.isNotEmpty
          ? savedMessage(_task)
          : 'Changes saved',
    );
    Navigator.of(context).pop(_changed);
  }

  /// Keeps the note that goes with returning it as a draft, and brings
  /// back what was left in it last time.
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

  // ------------------------------------------------------------- Words ---

  String _when(DateTime at) {
    final day = midnightOf(at);
    if (day == _today) return 'today ${_time.format(at)}';
    if (day == _today.subtract(const Duration(days: 1))) {
      return 'yesterday ${_time.format(at)}';
    }
    return _dayTime.format(at);
  }

  String _dueWords(ActivityReport t) =>
      t.dueDate == null ? 'No due date' : 'Due ${_dueDay(t)}';

  /// "today by 4 pm"; none: "none".
  String _dueDay(ActivityReport t) {
    final d = t.dueDate;
    if (d == null) return 'none';
    final day = d == _today
        ? 'today'
        : d == _today.add(const Duration(days: 1))
        ? 'tomorrow'
        : (d.year == _today.year ? _day : _longDay).format(d);
    final time = t.dueMinute == null ? '' : ' by ${dueTimeText(t.dueMinute!)}';
    return '$day$time';
  }

  /// The role, as the pill at the top says it.
  String _rolePill({required bool short}) => switch (_rights.role) {
    // On a phone, who it's from is what mustn't be cut off.
    TaskRole.doer when short && _assigner != 'you' => 'From $_assigner',
    TaskRole.helper when short => 'Helping $_doer',
    TaskRole.reviewer when short && _task.review == ReviewState.submitted =>
      'For your review',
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

  // ------------------------------------------------------------- Layout ---

  /// The conversation keeps its place (and what's being written) when the
  /// window's width moves it from beside the details to its own tab.
  final _talkKey = GlobalKey();

  /// On a phone: the conversation's tab is chosen.
  late bool _onTalk = widget.talk;

  /// It has been looked at: built from then on.
  late bool _talkBuilt = widget.talk;

  /// The row being changed under People or Linked to (null: none).
  String? _row;

  @override
  Widget build(BuildContext context) {
    // Messages written offline were sent: the conversation as it is now.
    ref.listen(editsSentProvider, (_, _) {
      if (ref
          .read(editsSentProvider.notifier)
          .last
          .contains(EditArea.reports)) {
        _chat.refresh();
      }
    });
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final screen = MediaQuery.sizeOf(context);
    // The page shows around the window; less of it on a small screen.
    final side = screen.width < 1000 ? 24.0 : 32.0;
    final width = widget.page
        ? screen.width
        : min(screen.width - side * 2, _windowMost.width);
    final wide = _beside = width >= _besideFrom;
    // Not while it's being built: it may tell its listeners.
    final shown = wide || _onTalk;
    if (shown != _talkShown) {
      _talkShown = shown;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _chat.shown = _talkShown;
        final id = _task.id;
        if (id != null) _talkShown ? _open.set(id) : _open.closed(id);
        _readNews();
      });
    }
    final talkWidth = (width * .38).clamp(340.0, 480.0);
    final Widget content;
    if (wide) {
      _talkBuilt = true;
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _left(theme, c, width - talkWidth, about: false)),
          Container(
            width: talkWidth,
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.border)),
            ),
            child: LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ..._overTalk(theme, c, box),
                  Divider(height: 1, color: c.border),
                  Expanded(child: _talk()),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tabs(theme, c),
          Expanded(
            child: IndexedStack(
              index: _onTalk ? 1 : 0,
              sizing: StackFit.expand,
              children: [
                // Behind the conversation it keeps one height: a keyboard
                // sliding in would lay all of it out again at every step.
                OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: _onTalk ? screen.height : null,
                  maxHeight: _onTalk ? screen.height : null,
                  child: _left(theme, c, width, about: true),
                ),
                _talkBuilt ? _talk() : const SizedBox.shrink(),
              ],
            ),
          ),
        ],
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
          _header(theme, c),
          Expanded(child: content),
        ],
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: widget.page
          ? Scaffold(
              backgroundColor: c.surface,
              // The conversation goes over the keyboard by itself.
              resizeToAvoidBottomInset: !_talkShown,
              body: SafeArea(
                maintainBottomViewPadding: _talkShown,
                child: body,
              ),
            )
          : SafeArea(
              child: _OverKeyboard(
                child: Container(
                  key: const ValueKey('task-window'),
                  width: width,
                  // On an upright tablet the parts are under each other, so all
                  // the height helps.
                  constraints: BoxConstraints(
                    maxHeight: wide ? _windowMost.height : double.infinity,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(Dt.rLg),
                    boxShadow: context.clarity.shadowWindow,
                  ),
                  child: Material(
                    color: c.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dt.rLg),
                      side: BorderSide(color: c.border),
                    ),
                    child: ScaffoldMessenger(
                      key: _messages,
                      child: Scaffold(
                        backgroundColor: c.surface,
                        // The window is over the keyboard already.
                        resizeToAvoidBottomInset: false,
                        body: body,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  bool _talkShown = false;

  /// The task's files: a step of the checklist can be about one.
  final _filesKey = GlobalKey<TaskFilesState>();

  /// The details have room to spare.
  bool _airy = false;

  /// The conversation is beside the details (not under its tab).
  bool _beside = false;

  Widget _talk() => widget.page
      ? KeyboardLift(key: _talkKey, child: _conversation())
      : _conversation(key: _talkKey);

  /// What can go with a message, as in the Inbox.
  late final _share = chatShare(
    ProviderScope.containerOf(context, listen: false),
  );

  Widget _conversation({Key? key}) => Column(
    key: key,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ChatHeader(controller: _chat, named: _beside),
      Expanded(
        child: ChatConversation(
          controller: _chat,
          task: _task,
          meta: meta,
          admin: _admin,
          share: _share,
        ),
      ),
    ],
  );

  /// Phones and narrow windows: Details, and Conversation with how many
  /// messages are new.
  Widget _tabs(ThemeData theme, Clarity c) {
    Widget tab(
      String key,
      String label,
      bool on,
      VoidCallback go, [
      int n = 0,
    ]) => Expanded(
      child: Semantics(
        selected: on,
        button: true,
        child: InkWell(
          key: ValueKey(key),
          onTap: on ? null : go,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: on ? c.text : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      color: on ? c.text : c.textMuted,
                    ),
                  ),
                ),
                if (n > 0) ...[
                  const SizedBox(width: 7),
                  Container(
                    key: const ValueKey('tab-conversation-new'),
                    constraints: const BoxConstraints(minWidth: 20),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Dt.brandGold,
                      borderRadius: BorderRadius.circular(Dt.rPill),
                    ),
                    child: Text(
                      n > 99 ? '99+' : '$n',
                      textAlign: TextAlign.center,
                      semanticsLabel: n == 1
                          ? '1 new message'
                          : '$n new messages',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Clarity.onGold,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          tab('tab-details', 'Details', !_onTalk, () {
            FocusScope.of(context).unfocus();
            setState(() => _onTalk = false);
          }),
          ListenableBuilder(
            listenable: _chat,
            builder: (context, _) =>
                tab('tab-conversation', 'Conversation', _onTalk, () {
                  FocusScope.of(context).unfocus();
                  setState(() => _onTalk = _talkBuilt = true);
                }, _onTalk ? 0 : _chat.unread),
          ),
        ],
      ),
    );
  }

  Widget _header(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    final small = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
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
      padding: EdgeInsets.fromLTRB(
        widget.page
            ? 4
            : _beside
            ? 28
            : 24,
        9,
        12,
        9,
      ),
      decoration: BoxDecoration(
        // The tabs under it have their own line.
        border: Border(
          bottom: BorderSide(color: narrow ? Colors.transparent : c.border),
        ),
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
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 11),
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
                      borderRadius: BorderRadius.circular(Dt.rPill),
                    ),
                    child: Text(
                      _rolePill(short: narrow),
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
                  const SizedBox(width: 11),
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
              tooltip: mayShareToChat(ref)
                  ? 'Copy, share or duplicate this task'
                  : 'Copy or duplicate this task',
              style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: Icon(Icons.link_rounded, size: 19, color: c.textMuted),
              onSelected: (what) {
                if (what == 'duplicate') {
                  _duplicate();
                } else if (what == 'share') {
                  shareToChat(context, taskCard(t));
                } else if (what == 'link') {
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
                if (mayShareToChat(ref))
                  const PopupMenuItem(
                    key: ValueKey('share-task'),
                    value: 'share',
                    child: TrText('Share to a chat'),
                  ),
                const PopupMenuItem(
                  key: ValueKey('copy-task-link'),
                  value: 'link',
                  child: TrText('Copy link'),
                ),
                PopupMenuItem(
                  key: const ValueKey('copy-task-ref'),
                  value: 'ref',
                  child: Text('Copy task number (${t.ref})'),
                ),
                const PopupMenuItem(
                  key: ValueKey('duplicate-task'),
                  value: 'duplicate',
                  child: TrText('Duplicate this task…'),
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

  /// Long titles and details are shown in short over the conversation, as
  /// last chosen on this device.
  static const _lessKey = 'task_details_less';
  static bool _less = false;

  Future<void> _readLess() async {
    try {
      final less =
          (await SharedPreferences.getInstance()).getBool(_lessKey) ?? false;
      if (mounted && less != _less) setState(() => _less = less);
    } catch (_) {
      // Shown whole.
    }
  }

  Future<void> _setLess(bool less) async {
    setState(() => _less = less);
    try {
      await (await SharedPreferences.getInstance()).setBool(_lessKey, less);
    } catch (_) {
      // It's asked again next time.
    }
  }

  /// How many lines [text] takes in [width].
  int _lines(String text, TextStyle? style, TextScaler scaler, double width) {
    final p = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout(maxWidth: width);
    final n = p.computeLineMetrics().length;
    p.dispose();
    return n;
  }

  TextStyle _detailsStyle(ThemeData theme) =>
      theme.textTheme.bodyMedium!.copyWith(height: 1.45);

  /// The title and details, over the conversation. Long ones can be made
  /// short, to leave it more room.
  List<Widget> _overTalk(ThemeData theme, Clarity c, BoxConstraints box) {
    final edit = _rights.editContent;
    final title = edit ? _title.text.trim() : _task.description;
    final details = (edit ? _details.text : _task.details).trim();
    final room = box.maxWidth - 30;
    final long =
        !(edit && _editingAbout) &&
        (_lines(
                  details,
                  _detailsStyle(theme),
                  MediaQuery.textScalerOf(context),
                  room - 6,
                ) >
                4 ||
            _lines(
                  title,
                  _titleStyle(theme),
                  _titleScale(context),
                  room - (edit ? 52 : 0),
                ) >
                3);
    final less = long && _less;
    // Long details scroll by themselves: the conversation keeps most of the
    // height, and in a low window the row under them comes out of theirs.
    final tall = box.maxHeight;
    final most = max(tall * .37, min(tall * .44, tall - 425));
    return [
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: most),
        child: SingleChildScrollView(
          key: const ValueKey('detail-about'),
          padding: EdgeInsets.fromLTRB(18, 12, 12, long ? 2 : 12),
          child: _about(theme, c, less: less, lock: !long),
        ),
      ),
      // Always in sight, however long the details are.
      if (long)
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 8, 4),
          child: Row(
            children: [
              Expanded(child: _onlyThey(theme, c) ?? const SizedBox.shrink()),
              TextButton.icon(
                key: const ValueKey('detail-about-less'),
                style: _linkStyle(theme),
                onPressed: () => _setLess(!less),
                iconAlignment: IconAlignment.end,
                icon: Icon(
                  less
                      ? Icons.keyboard_arrow_down_rounded
                      : Icons.keyboard_arrow_up_rounded,
                  size: 18,
                ),
                label: Text(less ? 'Show more' : 'Show less'),
              ),
            ],
          ),
        ),
    ];
  }

  /// "Only Ellis can edit", for whoever can't change the title and details
  /// of what they were given.
  Widget? _onlyThey(ThemeData theme, Clarity c) =>
      _rights.editContent || !_task.isAssigned || _task.assignedBy == meta.myId
      ? null
      : Row(
          children: [
            Icon(Icons.lock_outline, size: 13, color: c.textMuted),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                'Only $_assigner can edit',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ),
          ],
        );

  /// The title and what it's about, with one Edit for both. [less]: only
  /// how they start; [lock]: with who can edit them.
  Widget _about(
    ThemeData theme,
    Clarity c, {
    bool less = false,
    bool lock = true,
  }) {
    final t = _task;
    final r = _rights;
    final editing = r.editContent && _editingAbout;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    OutlineInputBorder line(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(Dt.rMd),
          borderSide: BorderSide(color: color, width: width),
        );
    final edit = TextButton(
      key: const ValueKey('detail-edit'),
      style: _linkStyle(theme),
      onPressed: _busy
          ? null
          : () =>
                editing ? _doneEditing() : setState(() => _editingAbout = true),
      child: Text(editing ? 'Done' : 'Edit'),
    );
    if (editing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: TrText('Title and details', style: muted)),
              edit,
            ],
          ),
          const SizedBox(height: 6),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: TextField(
              key: const ValueKey('detail-title'),
              controller: _title,
              autofocus: true,
              enabled: !_busy,
              maxLength: 300,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onSubmitted: (_) => _doneEditing(),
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
                border: line(c.border),
                enabledBorder: line(c.border),
                focusedBorder: line(c.text, 1.4),
              ),
            ),
          ),
          const SizedBox(height: 8),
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
          ),
        ],
      );
    }
    // What was typed shows while it's still being saved.
    final details = r.editContent ? _details.text : t.details;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: less
                    ? Text(
                        r.editContent ? _title.text.trim() : t.description,
                        key: const ValueKey('detail-title-text'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _titleStyle(theme),
                        textScaler: _titleScale(context),
                      )
                    : SelectableText(
                        r.editContent ? _title.text.trim() : t.description,
                        key: const ValueKey('detail-title-text'),
                        style: _titleStyle(theme),
                        textScaler: _titleScale(context),
                      ),
              ),
            ),
            if (r.editContent) ...[const SizedBox(width: 6), edit],
          ],
        ),
        SizedBox(height: r.editContent ? 2 : 7),
        if (details.trim().isEmpty)
          Text(r.editContent ? 'No details yet.' : 'No details.', style: muted)
        else
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _words(
              details.trim(),
              const ValueKey('detail-details-text'),
              _detailsStyle(theme),
              lines: less ? 2 : null,
            ),
          ),
        if (lock)
          if (_onlyThey(theme, c) case final only?)
            Padding(padding: const EdgeInsets.only(top: 6), child: only),
      ],
    );
  }

  /// What someone wrote: it can be marked and copied, @names stand out and
  /// web addresses open. [lines]: no more than its first ones.
  Widget _words(String text, Key key, TextStyle style, {int? lines}) {
    final link = ChatColors.of(context).link;
    return ChatWords(
      text,
      key: key,
      style: style,
      mention: link,
      link: link,
      mentionLook: mentionStyle(Theme.of(context), style),
      selectable: lines == null,
      maxLines: lines,
    );
  }

  /// Back to the title and details as text; an empty title stays open.
  void _doneEditing() {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return;
    }
    setState(() => _editingAbout = false);
    _typing?.cancel();
    unawaited(_autosave());
  }

  /// A blue link ("Edit", "Other date").
  ButtonStyle _linkStyle(ThemeData theme) => TextButton.styleFrom(
    foregroundColor: Clarity.of(theme).textSecondary,
    visualDensity: VisualDensity.compact,
    minimumSize: const Size(0, 34),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    textStyle: theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );

  /// Everything about the task but its conversation, over its buttons.
  /// [about]: with its title and details first (they're over the
  /// conversation when that's beside it).
  Widget _left(
    ThemeData theme,
    Clarity c,
    double width, {
    required bool about,
  }) {
    final t = _task;
    final r = _rights;
    // Large text needs the room of a narrower panel.
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final airy = _airy = width / scale >= 700;
    final pad = width < 480
        ? 16.0
        : airy
        ? 28.0
        : 20.0;
    final roomy = (width - pad * 2) / scale >= 500;
    final actions = _actions(theme, c, width / scale);
    final rule = Divider(height: airy ? 41 : 33, thickness: 1, color: c.border);
    // Between the parts under each other in a column.
    final gap = airy ? 26.0 : 18.0;
    final steps =
        t.isSaved &&
        !t.pending &&
        (r.addSteps || r.tickSteps || t.checklist.isNotEmpty);
    final files = t.isSaved && !t.pending;
    final records = files ? ref.watch(taskRecordsProvider(t.id!)).value : null;
    final work = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (steps)
          ChecklistEditor(
            key: ValueKey('detail-checklist-${t.id}'),
            items: t.checklist,
            documents: t.visa != null,
            title: t.visa != null ? 'Documents to check' : 'Checklist',
            inPanel: true,
            canTick: r.tickSteps,
            canAdd: r.addSteps,
            canChange: r.removeSteps,
            people: meta.mentionable,
            links: checklistLinks(
              ref,
              reference: t.reference,
              task: files ? t.id : null,
              files: files && r.attachFiles ? _filesKey : null,
            ),
            disabledNote: r.locked ? '$_lockedWhy.' : null,
            onChanged: _saveChecklist,
          ),
        // The line to write a new step on is enough between them.
        if (steps && files)
          if (r.addSteps) SizedBox(height: gap + 2) else rule,
        if (files)
          TaskFiles(
            key: _filesKey,
            onLoaded: () {
              if (_task.checklist.any((i) => i.files.isNotEmpty)) {
                setState(() {});
              }
            },
            task: t,
            meta: meta,
            admin: _admin,
            canAttach: r.attachFiles,
            onChanged: () => _changed = true,
          ),
      ],
    );
    final facts = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._people(theme, c),
        ..._linkedTo(theme, c, gap),
        ..._countsField(theme, c, gap),
      ],
    );
    final banner = _bannerMatters;
    final sections = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (about) ...[_about(theme, c), const SizedBox(height: 14)],
        if (banner) ...[_bannerBox(theme, c), const SizedBox(height: 14)],
        if (about) ...[
          Divider(height: 1, color: c.border),
          const SizedBox(height: 16),
        ],
        _section(
          theme,
          c,
          'Status',
          'Where is it now?',
          _statusField(theme, c),
          roomy: roomy,
        ),
        rule,
        _section(
          theme,
          c,
          'When',
          'The deadline, and how urgent it is.',
          _whenField(theme, c, roomy: roomy),
          roomy: roomy,
          alert: t.isOverdue(_today) ? 'Overdue' : null,
        ),
        rule,
        if (t.visa != null && files) ...[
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
          rule,
        ],
        if (records != null && !records.isEmpty) ...[
          _section(
            theme,
            c,
            'Airtable',
            'From your tables. A change here changes the table.',
            TaskRecordsBox(
              key: ValueKey('detail-records-${t.id}'),
              task: t.id!,
              records: records,
              onLeave: _close,
            ),
            roomy: roomy,
          ),
          rule,
        ],
        if (!roomy) ...[
          facts,
          if (steps || files) ...[rule, work],
        ] else if (!steps && !files)
          facts
        else
          Stack(
            children: [
              // The line between the two, as tall as the taller one.
              Positioned.fill(
                child: Row(
                  children: [
                    const Spacer(),
                    VerticalDivider(width: 1, thickness: 1, color: c.border),
                    const Spacer(),
                  ],
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: pad),
                      child: facts,
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: pad + 1),
                      child: work,
                    ),
                  ),
                ],
              ),
            ],
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey('detail-main'),
              padding: EdgeInsets.fromLTRB(
                pad,
                about
                    ? 12
                    : airy
                    ? 22
                    : 16,
                pad,
                20,
              ),
              child: sections,
            ),
          ),
          if (_error != null)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 8),
              child: Text(
                _error!,
                key: const ValueKey('detail-error'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
              ),
            ),
          if (actions != null)
            Container(
              constraints: BoxConstraints(maxHeight: box.maxHeight * .7),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  pad,
                  airy ? 14 : 10,
                  pad,
                  airy ? 14 : 10,
                ),
                child: actions,
              ),
            ),
        ],
      ),
    );
  }

  TextStyle? _sectionStyle(ThemeData theme) =>
      theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600);

  /// A part of the details: its name and what it's for beside it (over it
  /// when there's no room).
  Widget _section(
    ThemeData theme,
    Clarity c,
    String title,
    String hint,
    Widget child, {
    required bool roomy,
    String? alert,
  }) {
    final small = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      height: 1.4,
    );
    final red = Text(
      alert ?? '',
      key: const ValueKey('detail-overdue'),
      style: small?.copyWith(color: c.negativeFg, fontWeight: FontWeight.w600),
    );
    if (!roomy) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(title, style: _sectionStyle(theme)),
              if (alert != null) ...[const SizedBox(width: 10), red],
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _airy ? 164 : 128,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: _sectionStyle(theme)),
              if (alert != null) red,
              Text(hint, style: small),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Expanded(child: child),
      ],
    );
  }

  /// Labels take [width], and more with larger text.
  double _labelWidth(double width) =>
      width * MediaQuery.textScalerOf(context).scale(14).clamp(14, 21) / 14;

  /// "Due", "Urgency", "Repeats": the label, then what's chosen.
  /// [top]: how far down its label starts (null: in the middle).
  Widget _line(
    ThemeData theme,
    Clarity c,
    String label,
    Widget child, {
    required bool roomy,
    bool locked = false,
    bool last = false,
    double? top,
  }) {
    final name = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary),
    );
    // What can't be changed is short: beside its label on a phone too, as
    // under People.
    final beside = roomy || locked;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: beside
          ? Row(
              crossAxisAlignment: top == null
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Container(
                  width: _labelWidth(roomy ? 74 : 72) + (roomy ? 0 : 6),
                  padding: EdgeInsets.only(top: top ?? 0),
                  child: name,
                ),
                Expanded(child: child),
                if (locked)
                  Padding(
                    padding: const EdgeInsets.only(left: 6, top: 3),
                    child: Icon(
                      Icons.lock_outline,
                      size: 13,
                      color: c.textMuted,
                      semanticLabel: 'locked',
                    ),
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [name, const SizedBox(height: 5), child],
            ),
    );
  }

  /// Returned with a note, in review, approved or not sent yet; the rest
  /// is said by the fields themselves.
  bool get _bannerMatters => _task.pending || _task.review != ReviewState.none;

  Widget _bannerBox(ThemeData theme, Clarity c) {
    final t = _task;
    final tone = switch (t.review) {
      ReviewState.approved => Tone.green,
      ReviewState.submitted => Tone.purple,
      ReviewState.returned => Tone.red,
      ReviewState.none => Tone.amber,
    };
    final colors = toneColors(tone, theme);
    return Container(
      key: const ValueKey('detail-banner'),
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: colors.bg,
        border: Border.all(color: colors.fg.withValues(alpha: 0.18)),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: t.review == ReviewState.returned && !t.pending
          ? _returnedBanner(theme, c, colors.fg)
          : Text(
              _banner,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.fg,
                height: 1.45,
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
            Icon(Icons.undo_rounded, size: 16, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$by returned it'
                '${t.reviewedAt == null ? '' : ' ${_when(t.reviewedAt!)}'}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5, left: 24),
            child: _words(
              note,
              const ValueKey('detail-return-note'),
              theme.textTheme.bodyMedium!.copyWith(color: c.text, height: 1.45),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 6, left: 24),
          child: Text(
            _banner,
            style: theme.textTheme.bodySmall?.copyWith(
              color: fg.withValues(alpha: 0.85),
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }

  /// Edits to this task kept on this device until the connection is back.
  List<QueuedEdit> get _waiting => _task.isSaved && !_task.pending
      ? [
          for (final q in ref.watch(editQueueProvider))
            if (q.area == EditArea.reports && q.target == '${_task.id}') q,
        ]
      : const [];

  // ------------------------------------------------------------- Status ---

  Widget _statusField(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    // Why it's waiting or blocked, under where it is.
    final reason =
        _blocking == null && t.status.needsReason && t.blocker.isNotEmpty
        ? Padding(
            key: const ValueKey('detail-reason'),
            padding: const EdgeInsets.only(top: 8, left: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    t.status.icon,
                    size: 15,
                    color: reasonColor(t, theme),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: SelectableText(
                    t.blocker,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          )
        : null;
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
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colors.bg,
                  borderRadius: BorderRadius.circular(Dt.rPill),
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
                Text(
                  line,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
            ],
          ),
          ?reason,
        ],
      );
    }
    final current = _blocking ?? t.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChoiceBar<ReportStatus>(
          selected: current,
          onChanged: _busy ? null : _setStatus,
          short: const {ReportStatus.waiting: 'Waiting'},
          // Pressed again, the reason can be changed.
          again: (s) => s.needsReason,
          options: [
            for (final s in ReportStatus.working)
              (
                value: s,
                label: s == ReportStatus.waiting
                    ? 'Waiting on someone'
                    : s.label,
                key: ValueKey('detail-status-${s.code}'),
                lead: StateIcon(switch (s) {
                  ReportStatus.inProgress => StateMark.doing,
                  ReportStatus.waiting => StateMark.waiting,
                  ReportStatus.blocked => StateMark.blocked,
                  _ => StateMark.toDo,
                }, size: 13),
              ),
          ],
        ),
        ?reason,
        if (_blocking != null) ...[
          const SizedBox(height: 10),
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
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _blocking = null),
                child: const TrText('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('detail-blocker-save'),
                style: inkButton(theme),
                onPressed: _busy ? null : _saveBlocked,
                child: WorkingWords(_busy, const TrText('Save')),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // --------------------------------------------------------------- When ---

  /// The due day, how urgent it is and whether it repeats.
  Widget _whenField(ThemeData theme, Clarity c, {required bool roomy}) {
    final t = _task;
    final r = _rights;
    final setBy = _setBy;
    final value = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _line(
          theme,
          c,
          'Due',
          r.changeDue
              ? _dueTiles(theme, c)
              : Column(
                  key: const ValueKey('detail-due-locked'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_dueDay(t)[0].toUpperCase()}'
                      '${_dueDay(t).substring(1)}',
                      style: value,
                    ),
                    if (setBy.isNotEmpty) Text(setBy, style: muted),
                    if (r.askForTime)
                      TextButton.icon(
                        key: const ValueKey('detail-ask-time'),
                        style: _linkStyle(theme).copyWith(
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.zero,
                          ),
                        ),
                        onPressed: _askForTime,
                        icon: const Icon(Icons.more_time, size: 16),
                        label: Text('Ask $_assigner for more time'),
                      ),
                  ],
                ),
          roomy: roomy,
          locked: !r.changeDue,
          // Beside the days, whatever goes under them.
          top: r.changeDue ? 12 : 1,
        ),
        _line(
          theme,
          c,
          'Urgency',
          r.changeUrgency
              ? ChoiceBar<TaskUrgency>(
                  key: const ValueKey('detail-urgency'),
                  selected: t.urgency,
                  onChanged: _busy
                      ? null
                      : (u) => _set((x) => x.copyWith(urgency: u)),
                  options: [
                    for (final u in TaskUrgency.values)
                      (
                        value: u,
                        label: u.label,
                        key: ValueKey('detail-urgency-${u.name}'),
                        lead: UrgencyIcon(u, size: 13, labelled: false),
                      ),
                  ],
                )
              : Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    UrgencyIcon(t.urgency, labelled: false),
                    Text(t.urgency.label, style: value),
                    if (setBy.isNotEmpty) Text(setBy, style: muted),
                  ],
                ),
          roomy: roomy,
          locked: !r.changeUrgency,
          last: !r.changeDue,
        ),
        if (r.changeDue)
          _line(
            theme,
            c,
            'Repeats',
            ChoiceBar<TaskRepeat?>(
              key: const ValueKey('detail-repeat'),
              selected: t.repeat,
              onChanged: _busy
                  ? null
                  : (rep) => _set((x) => x.copyWith(repeat: rep)),
              options: [
                (
                  value: null,
                  label: 'Doesn’t repeat',
                  key: const ValueKey('detail-repeat-none'),
                  lead: null,
                ),
                for (final rep in TaskRepeat.values)
                  (
                    value: rep,
                    label: rep.label,
                    key: ValueKey('detail-repeat-${rep.code}'),
                    lead: null,
                  ),
              ],
            ),
            roomy: roomy,
            last: true,
          ),
      ],
    );
  }

  /// Who sets what this person can't change. (That it's with the reviewer
  /// or approved, the banner says.)
  String get _setBy => _rights.role == TaskRole.doer ? 'Set by $_assigner' : '';

  /// Monday to Friday of the week it's due in (or this week), each a tile;
  /// then another date, no date, and the time it's due by.
  Widget _dueTiles(ThemeData theme, Clarity c) {
    final t = _task;
    final anchor = t.dueDate ?? _today;
    final days = [
      for (var i = 1; i <= 5; i++)
        DateTime(anchor.year, anchor.month, anchor.day - anchor.weekday + i),
    ];
    final inWeek = t.dueDate != null && days.contains(t.dueDate);
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      1.5,
    );
    Widget tile(DateTime d) {
      final selected = d == t.dueDate;
      final past = d.isBefore(_today);
      final isToday = d == _today;
      final ink = selected
          ? c.surface
          : past
          ? c.textMuted
          : c.text;
      return Semantics(
        selected: selected,
        button: true,
        label: _longDay.format(d),
        excludeSemantics: true,
        child: SizedBox(
          width: 43 * scale,
          height: 43 * scale,
          child: Material(
            color: selected ? c.text : c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rMd),
              side: BorderSide(color: selected ? c.text : c.border),
            ),
            child: InkWell(
              key: ValueKey('detail-due-${dateKey(d)}'),
              borderRadius: BorderRadius.circular(Dt.rMd),
              onTap: _busy || selected
                  ? null
                  : () => _set((x) => x.copyWith(dueDate: d)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isToday ? 'Today' : _weekday.format(d),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: AppText.smallest.fontSize,
                        height: 1.2,
                        fontWeight: isToday ? FontWeight.w600 : null,
                        color: selected
                            ? c.surface.withValues(alpha: .85)
                            : isToday
                            ? c.text
                            : c.textMuted,
                      ),
                    ),
                    Text(
                      '${d.day}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: ink,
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

    // Close to the days' own edge when they go under them.
    final link = _linkStyle(theme).copyWith(
      padding: const WidgetStatePropertyAll(EdgeInsets.fromLTRB(2, 0, 8, 0)),
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 5,
      runSpacing: 4,
      children: [
        for (final d in days) tile(d),
        TextButton(
          key: const ValueKey('detail-due-other'),
          style: link,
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
          ),
        ),
        TextButton.icon(
          key: const ValueKey('detail-due-none'),
          // Chosen, it's as dark as a chosen day.
          style: t.dueDate == null
              ? link.copyWith(foregroundColor: WidgetStatePropertyAll(c.text))
              : link,
          onPressed: _busy || t.dueDate == null
              ? null
              : () => _set((x) => x.copyWith(dueDate: null, dueMinute: null)),
          icon: t.dueDate == null
              ? const Icon(Icons.check_rounded, size: 15)
              : null,
          label: const TrText('No date'),
        ),
        if (t.dueDate != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                key: const ValueKey('detail-due-time'),
                style: link,
                onPressed: _busy ? null : _pickDueTime,
                icon: const Icon(Icons.schedule_rounded, size: 16),
                label: Text(
                  t.dueMinute == null
                      ? 'By 5 pm'
                      : 'By ${dueTimeText(t.dueMinute!)}',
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
          ),
      ],
    );
  }

  // ----------------------------------------------- People and Linked to ---

  /// "Helpers  Mike ⌄": pressed, [editor] opens under it. No [editor]: it
  /// can't be changed, and [note] says why or by whom; or pressing it does
  /// [action], with its icon.
  Widget _fact(
    ThemeData theme,
    Clarity c,
    String id,
    String label,
    String value, {
    Key? key,
    String after = '',
    bool empty = false,
    String note = '',
    Widget? lead,
    Widget Function()? editor,
    (IconData, VoidCallback)? action,
  }) {
    final open = editor != null && _row == id;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: editor != null || action != null,
          expanded: editor == null ? null : open,
          child: InkWell(
            key: ValueKey('detail-row-$id'),
            borderRadius: BorderRadius.circular(Dt.rSm),
            onTap: editor == null
                ? action?.$2
                : () => setState(() => _row = open ? null : id),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 34),
              child: Row(
                children: [
                  SizedBox(
                    width: _labelWidth(80),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (lead != null) ...[lead, const SizedBox(width: 7)],
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: value,
                            style: empty
                                ? TextStyle(color: c.textMuted)
                                : const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (after.isNotEmpty)
                            TextSpan(
                              text: '  $after',
                              style: TextStyle(
                                color: c.textMuted,
                                fontSize: AppText.cell.fontSize,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (action case (final icon, _)?)
                    Icon(icon, size: 19, color: c.textSecondary)
                  else if (editor != null)
                    AnimatedRotation(
                      duration: Motion.of(context, Motion.fast),
                      turns: open ? .5 : 0,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 19,
                        color: c.textSecondary,
                      ),
                    )
                  else
                    Icon(
                      Icons.lock_outline,
                      size: 13,
                      color: c.textMuted,
                      semanticLabel: 'locked',
                    ),
                ],
              ),
            ),
          ),
        ),
        if (note.isNotEmpty && !open)
          Padding(
            padding: EdgeInsets.only(left: _labelWidth(80) + 6, bottom: 4),
            child: Text(note, style: muted),
          ),
        if (open)
          Padding(
            key: ValueKey('detail-open-$id'),
            padding: const EdgeInsets.only(top: 4, bottom: 10),
            child: editor(),
          ),
      ],
    );
  }

  static String _list(Iterable<String> names) => names.length < 3
      ? names.join(' and ')
      : '${names.take(names.length - 1).join(', ')} and ${names.last}';

  List<Widget> _people(ThemeData theme, Clarity c) {
    final t = _task;
    final r = _rights;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final given = t.isAssigned
        ? 'Given by ${_assigner == 'you' ? 'you' : _assigner}'
        : '';
    final reviewers = _reviewers(t);
    return [
      TrText('People', style: _sectionStyle(theme)),
      const SizedBox(height: 4),
      _fact(
        theme,
        c,
        'owner',
        'Done by',
        _mine
            ? 'You'
            : t.userName.isEmpty
            ? 'Someone'
            : t.userName,
        after: _mine ? '' : t.departmentName,
        key: const ValueKey('detail-owner'),
        note: given,
        editor: r.reassign && t.isSaved
            ? () => Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('detail-give'),
                  style: quietOutline(theme),
                  onPressed: _busy ? null : _giveAway,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                  label: const TrText('Give it to someone else…'),
                ),
              )
            : null,
      ),
      if (t.isSaved && (r.manageHelpers || t.helpers.isNotEmpty)) ...[
        _fact(
          theme,
          c,
          'helpers',
          'Helpers',
          t.helpers.isEmpty
              ? 'Nobody yet'
              : _list([
                  for (final h in t.helpers)
                    h.id == meta.myId ? 'You' : _first(h.fullName),
                ]),
          empty: t.helpers.isEmpty,
          editor: r.manageHelpers
              ? () => PeopleField(
                  key: const ValueKey('detail-helpers'),
                  people: meta.everyone(except: {?t.userId}),
                  chosen: [
                    for (final h in t.helpers)
                      h.id == meta.myId
                          ? MentionPerson(h.id, 'You', h.username)
                          : h,
                  ],
                  enabled: !_busy,
                  keyPrefix: 'detail-helper',
                  hint: 'Ask someone to help',
                  onChanged: (people) =>
                      _setHelpers([for (final p in people) p.id]),
                )
              : null,
        ),
        if (r.leaveHelping)
          Padding(
            padding: EdgeInsets.only(left: _labelWidth(80) - 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('detail-leave-helping'),
                style: _linkStyle(theme),
                onPressed: _busy
                    ? null
                    : () => _setHelpers([
                        for (final h in t.helpers)
                          if (h.id != meta.myId) h.id,
                      ], leaving: true),
                icon: const Icon(Icons.logout_rounded, size: 16),
                label: const TrText('Stop helping'),
              ),
            ),
          ),
      ],
      _fact(
        theme,
        c,
        'reviewer',
        'Reviewer',
        reviewers.isEmpty
            ? 'Any director or admin'
            : [
                for (final p in reviewers)
                  p.id == meta.myId
                      ? 'You'
                      : reviewers.length == 1
                      ? p.fullName
                      : _first(p.fullName),
              ].join(', '),
        note: r.changeReviewer || reviewers.isEmpty ? '' : _setBy,
        editor: r.changeReviewer
            ? () => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _reviewerField(theme, c),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 2),
                    child: Text(
                      t.reviewerIds.isEmpty
                          ? 'Nobody chosen: any director or admin approves it.'
                          : t.reviewerIds.length == 1
                          ? 'They approve it or return it.'
                          : 'Any of them can approve it or return it.',
                      style: muted,
                    ),
                  ),
                ],
              )
            : null,
      ),
    ];
  }

  /// Who reviews it: one or more people other than the person doing it
  /// (any of them approves or returns it), or nobody: management.
  Widget _reviewerField(ThemeData theme, Clarity c) {
    final t = _task;
    return PeopleField(
      key: const ValueKey('detail-reviewer'),
      // Never the person doing it, and not yourself (unless you're one
      // already: then you can take yourself off).
      people: meta.everyone(except: {meta.myId, ?t.userId}),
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

  /// The students, countries and payments it's about.
  List<Widget> _linkedTo(ThemeData theme, Clarity c, double gap) {
    final t = _task;
    final edit = _rights.editContent;
    final names = _refs.names;
    final sees = ref.watch(seesTransactionsProvider);
    final live = t.isSaved && !t.pending;
    final many = t.paymentIds.length;
    final counted = many == 1 ? '1 payment' : '$many payments';
    // The sum of those on this device; the count is of all of them.
    String? sum;
    if (sees && many > 0) {
      ref.watch(dataVersionProvider);
      final repo = ref.read(revenueRepositoryProvider);
      final found = [for (final id in t.paymentIds) ?repo.entry(id)];
      if (found.length == many) {
        sum = formatMoney(
          found.fold(0, (all, e) => all + e.amountCents),
          ref.watch(currencyProvider),
        );
      }
    }
    final rows = <Widget>[
      // A visa task's client; else from before tasks had records, shown
      // until taken off.
      if (names.isNotEmpty)
        _fact(
          theme,
          c,
          'students',
          names.length > 1 ? 'Students' : 'Student',
          names.join(', '),
          editor: edit && t.visa == null
              ? () => StudentRefsChips(
                  key: const ValueKey('detail-students'),
                  refs: _refs,
                  enabled: !_busy,
                  keyPrefix: 'detail-student',
                  onChanged: (refs) {
                    setState(() => _refs = refs);
                    _set((x) => x.copyWith(reference: refs.text));
                  },
                )
              : null,
        ),
      if (edit || t.countries.isNotEmpty)
        _fact(
          theme,
          c,
          'countries',
          t.countries.length > 1 ? 'Countries' : 'Country',
          t.countries.isEmpty ? 'None' : countryNames(t.countries),
          empty: t.countries.isEmpty,
          key: edit ? null : const ValueKey('detail-countries-locked'),
          lead: t.countries.isEmpty
              ? null
              : TaskFlags(t.countries, height: 13, named: false),
          editor: edit
              ? () => CountryPicker(
                  key: const ValueKey('detail-countries'),
                  chosen: t.countries,
                  keyPrefix: 'detail-country',
                  columns: true,
                  onChanged: _busy
                      ? null
                      : (ids) => _set((x) => x.copyWith(countries: ids)),
                )
              : null,
        ),
      if (many > 0 || (sees && live))
        _fact(
          theme,
          c,
          'payments',
          'Payments',
          many == 0 ? 'None' : sum ?? counted,
          after: sum == null ? '' : counted,
          empty: many == 0,
          editor: sees && live
              ? () => TaskPaymentsField(
                  key: const ValueKey('detail-payments'),
                  ids: t.paymentIds,
                  reference: t.reference,
                  enabled: !_busy,
                  onLink: (id, on) async {
                    final service = ref.read(dailyReportsProvider);
                    if (await _run(
                      () => service.linkPayment(t.id!, id, on: on),
                    )) {
                      if (mounted) setState(() => _edits = true);
                    }
                  },
                )
              : null,
        ),
      ?_recordsRow(theme, c),
      ?_afterRow(theme, c),
    ];
    return rows.isEmpty
        ? const []
        : [
            SizedBox(height: gap),
            TrText('Linked to', style: _sectionStyle(theme)),
            const SizedBox(height: 4),
            ...rows,
          ];
  }

  /// "Starts after  #12 Book the flights": the task it waits for.
  Widget? _afterRow(ThemeData theme, Clarity c) {
    final t = _task;
    final after = t.after;
    final mayChange =
        t.isSaved && !t.pending && t.status.isOpen && _rights.editContent;
    if (after == null) {
      if (!mayChange) return null;
      return _fact(
        theme,
        c,
        'after',
        'Starts after',
        'None',
        empty: true,
        action: (Icons.add_rounded, _busy ? () {} : _pickAfter),
      );
    }
    return _fact(
      theme,
      c,
      'after',
      'Starts after',
      after.title,
      after: after.ref,
      lead: after.waits
          ? null
          : Icon(
              Icons.check_circle,
              size: 16,
              color: c.positiveFg,
              semanticLabel: 'Finished',
            ),
      note: !t.status.isOpen
          ? ''
          : after.waits
          ? '${_mine ? 'You’re' : '${_first(t.userName)} is'} told when it’s '
                'finished. This one isn’t late until then.'
          : 'Finished: this one can start.',
      editor: mayChange
          ? () => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AppButton(
                  'Pick another',
                  key: const ValueKey('detail-after-change'),
                  kind: ButtonKind.second,
                  size: ButtonSize.small,
                  onPressed: _busy ? null : _pickAfter,
                ),
                AppButton(
                  'Don’t wait',
                  key: const ValueKey('detail-after-clear'),
                  kind: ButtonKind.quiet,
                  size: ButtonSize.small,
                  onPressed: _busy ? null : () => _startAfter(null),
                ),
              ],
            )
          : null,
    );
  }

  /// "Records  None +": those it has are a part of their own.
  Widget? _recordsRow(ThemeData theme, Clarity c) {
    final t = _task;
    if (!t.isSaved || t.pending) {
      final names = t.newRecords.map((r) => r.name).join(', ');
      return names.isEmpty
          ? null
          : _fact(theme, c, 'records', 'Airtable', names);
    }
    final provider = taskRecordsProvider(t.id!);
    final read = ref.watch(provider);
    if (ref.watch(gridTablesProvider).value?.isEmpty ?? true) return null;
    final records = read.value;
    if (records == null) {
      return _fact(
        theme,
        c,
        'records',
        'Airtable',
        read.hasError ? 'Couldn’t be read' : 'Looking…',
        empty: true,
        action: read.hasError && !read.isLoading
            ? (Icons.refresh, () => ref.invalidate(provider))
            : (Icons.more_horiz, () {}),
      );
    }
    if (!records.isEmpty) return null;
    return _fact(
      theme,
      c,
      'records',
      'Airtable',
      'None',
      empty: true,
      action: (
        Icons.add_rounded,
        () => linkTaskRecord(
          context,
          ref,
          t.id!,
          const {},
          messages: _messages.currentState,
        ),
      ),
    );
  }

  Future<void> _setHelpers(List<int> ids, {bool leaving = false}) async {
    final service = ref.read(dailyReportsProvider);
    if (await _run(() => service.setHelpers(_task.id!, ids))) {
      if (mounted) setState(() => _edits = true);
      if (leaving && mounted) {
        _leaving = true;
        _snack('You’re no longer helping on it');
        Navigator.of(context).pop(true);
      }
    }
  }

  /// Gives the task to someone else, once that's confirmed.
  Future<void> _giveAway() async {
    final to = await showAppDialog<MentionPerson>(
      context: context,
      builder: (_) => ReportTheme(
        child: _GiveDialog(
          people: _givable,
          doer: _mine ? 'you' : _first(_task.userName),
          title: _task.description,
          until: _task.dueDate,
        ),
      ),
    );
    if (to == null || !mounted) return;
    await _set((x) => x.copyWith(userId: to.id));
    if (mounted && _saving == _Saving.saved) {
      _snack('Given to ${to.fullName}. They get a notification.');
    }
  }

  List<Widget> _countsField(ThemeData theme, Clarity c, double gap) {
    final t = _task;
    final dept = _dept;
    final canCount =
        (_rights.role == TaskRole.own || _rights.role == TaskRole.doer) &&
        !_rights.locked &&
        !t.pending;
    final title = [
      SizedBox(height: gap),
      TrText('Counts', style: _sectionStyle(theme)),
      const SizedBox(height: 6),
    ];
    if (dept == null || dept.outputs.isEmpty) {
      if (t.outputs.isEmpty) return const [];
      return [...title, Text(countsText(t, dept))];
    }
    return [
      ...title,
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

  // ------------------------------------------------------------ Buttons ---

  /// The one main action this person has (twice as wide), beside the quiet
  /// ones; under each other when there's no room. [room]: how wide it is,
  /// for text of the normal size.
  Widget? _actions(ThemeData theme, Clarity c, double room) {
    final t = _task;
    final r = _rights;
    const full = WidgetStatePropertyAll(Size(0, 44));
    const slim = WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10));
    final quiet = quietOutline(theme)
        .copyWith(minimumSize: full, padding: slim);
    final ink = inkButton(
      theme,
      big: true,
    ).copyWith(minimumSize: full, padding: slim);
    Widget words(String text) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (_returning) return _returnBox(theme, c, ink);
    Widget? main;
    Widget? over;
    final extra = <Widget>[];
    // A long name in the button needs the whole width on a phone.
    var long = false;
    if (r.review) {
      main = FilledButton.icon(
        key: const ValueKey('approve-report'),
        style: approveButton(theme).copyWith(minimumSize: full, padding: slim),
        onPressed: _busy ? null : _approve,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: WorkingWords(_busy, words('Approve')),
      );
      extra.add(
        OutlinedButton.icon(
          key: const ValueKey('return-report'),
          style: quiet,
          onPressed: _busy ? null : () => setState(() => _returning = true),
          icon: const Icon(Icons.reply_rounded, size: 18),
          label: words('Return with note'),
        ),
      );
    } else if (r.takeBack) {
      if (r.takeBackUntil != null) {
        over = _TakeBackCountdown(
          key: const ValueKey('take-back-countdown'),
          until: r.takeBackUntil!,
          // Time's up: the button becomes "Ask to take it back".
          onEnd: () {
            if (mounted) setState(() {});
          },
        );
      }
      main = OutlinedButton.icon(
        key: const ValueKey('withdraw-report'),
        style: quiet,
        onPressed: _busy ? null : _takeBack,
        icon: const Icon(Icons.undo_rounded, size: 18),
        label: words('Take back'),
      );
    } else if (r.askTakeBack) {
      main = OutlinedButton.icon(
        key: const ValueKey('ask-take-back'),
        style: quiet,
        onPressed: _busy ? null : _askTakeBack,
        icon: const Icon(Icons.forum_outlined, size: 18),
        label: words('Ask to take it back'),
      );
    } else if (r.sendForReview) {
      long = t.review == ReviewState.returned;
      main = FilledButton.icon(
        key: const ValueKey('detail-done'),
        style: ink,
        onPressed: _busy ? null : _finish,
        icon: const Icon(Icons.send_rounded, size: 17),
        label: WorkingWords(
          _busy,
          words(
            long
                ? 'Send again to ${_reviewer == 'Management' ? 'management' : _reviewer}'
                : 'Send for review',
          ),
        ),
      );
    } else if (r.reopen) {
      main = OutlinedButton.icon(
        key: const ValueKey('reopen-report'),
        style: quiet,
        onPressed: _busy ? null : () => setState(() => _returning = true),
        icon: const Icon(Icons.lock_open_rounded, size: 18),
        label: words('Reopen with note'),
      );
    } else if (r.nudge) {
      main = OutlinedButton.icon(
        key: const ValueKey('detail-nudge'),
        style: quiet,
        onPressed: _busy ? null : _nudge,
        icon: const Icon(Icons.notifications_active_outlined, size: 18),
        label: words('Nudge $_doer'),
      );
    }
    // Finished work of your own: a copy to start the next one from.
    if (_mine && t.status == ReportStatus.done && t.isSaved) {
      final again = OutlinedButton.icon(
        key: const ValueKey('repeat-report'),
        style: quiet,
        onPressed: _busy ? null : _again,
        icon: const Icon(Icons.replay_rounded, size: 18),
        label: words('Do it again'),
      );
      main == null ? main = again : extra.add(again);
    }
    // Changes save as they're made; this says so and closes.
    if (r.editsAnything && t.isSaved) {
      extra.insert(
        0,
        OutlinedButton.icon(
          key: const ValueKey('confirm-changes'),
          style: quiet,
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
          icon: const Icon(Icons.done_all_rounded, size: 18),
          label: words('Confirm changes'),
        ),
      );
    }
    if (main == null && extra.isEmpty) return null;
    final all = [...extra, ?main];
    final stacked = room < (long ? 460 : 150.0 * all.length + 20);
    return Column(
      key: const ValueKey('detail-actions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?over,
        if (stacked)
          // The main one first.
          for (final (i, b) in all.reversed.indexed) ...[
            if (i > 0) const SizedBox(height: 8),
            b,
          ]
        else
          Row(
            children: [
              for (final (i, b) in all.indexed) ...[
                if (i > 0) const SizedBox(width: 9),
                Expanded(
                  flex: identical(b, main) && room >= 460 ? 2 : 1,
                  child: b,
                ),
              ],
            ],
          ),
      ],
    );
  }

  /// The note that goes with returning (or reopening) it.
  Widget _returnBox(ThemeData theme, Clarity c, ButtonStyle ink) => Column(
    key: const ValueKey('detail-actions'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        'Note to ${_doer == 'You' ? 'yourself' : _doer}',
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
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
      Row(
        children: [
          Expanded(
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _returning = false;
                      _returnError = null;
                    }),
              child: const TrText('Cancel'),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            flex: 2,
            child: FilledButton(
              key: const ValueKey('review-confirm'),
              style: ink,
              onPressed: _busy ? null : _return,
              child: WorkingWords(
                _busy,
                Text(
                  _task.review == ReviewState.approved
                      ? 'Reopen with note'
                      : 'Return',
                ),
              ),
            ),
          ),
        ],
      ),
    ],
  );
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
    return HolidayBook.nextWorkday(from);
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
    return AppDialog(
      key: const ValueKey('ask-time-dialog'),
      title: Text('Ask ${widget.assigner} for more time'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TrText(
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
                if (d != null && mounted) setState(() => _until = d);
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
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        FilledButton(
          key: const ValueKey('ask-time-send'),
          onPressed: () =>
              Navigator.of(context).pop((_until, _note.text.trim())),
          child: const TrText('Ask'),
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
    this.until,
  });

  /// When it's due: who's on leave before then is said by their name.
  final DateTime? until;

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
    return AppDialog(
      key: const ValueKey('give-dialog'),
      title: const TrText('Give it to someone else'),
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
            SearchField(
              key: const ValueKey('give-search'),
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              hint: 'Search people',
              // Enter chooses the only one left.
              onSubmitted: (_) {
                if (shown.length == 1) setState(() => _to = shown.single);
              },
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: TrText(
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
                            title: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p.fullName),
                                AwayLine(p.id, until: widget.until),
                              ],
                            ),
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
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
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
                      fontWeight: FontWeight.w600,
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
    return AppDialog(
      key: const ValueKey('ask-take-back-dialog'),
      title: const TrText('Ask to take it back'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.opened ? 'A reviewer has opened it' : 'It was sent more than two hours ago'}. '
              '${widget.to} gets a notification and can '
              'return it to you with a note.',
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
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        FilledButton(
          key: const ValueKey('ask-take-back-send'),
          onPressed: () => Navigator.of(context).pop(_note.text.trim()),
          child: const TrText('Ask'),
        ),
      ],
    );
  }
}
