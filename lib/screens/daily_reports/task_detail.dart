import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'report_editor.dart';
import 'report_ui.dart';
import 'task_files.dart';
import '../../widgets/app_select.dart';

/// From this width the task opens as a panel on the right; narrower, it
/// fills the screen with a back arrow.
const double _panelFrom = 600;

/// A task in full, to read and change: its status, urgency, due date,
/// details and counts, who it's for, the timeline, and what can be done
/// with it (Mark done, Approve or Return, Delete). True when it changed.
Future<bool> showReportDetails(
  BuildContext context, {
  required ReportsMeta meta,
  required ActivityReport report,
}) async {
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

/// One line of the timeline.
/// One line of a task's timeline. [kind] null: a small event (created,
/// assigned); else a comment or a review step, shown with [body] in full.
typedef _Entry = ({
  DateTime at,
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
  late final _details = TextEditingController(text: _task.details);
  late final _refApplication = TextEditingController(
    text: TaskRefs.parse(_task.reference).application,
  );
  late final _refTracker = TextEditingController(
    text: TaskRefs.parse(_task.reference).tracker,
  );

  /// Both references, as saved.
  String get _reference => TaskRefs(
    application: _refApplication.text,
    tracker: _refTracker.text,
  ).text;
  late final _blocker = TextEditingController(text: _task.blocker);
  late TaskUrgency _urgency = _task.urgency;
  late DateTime? _due = _task.dueDate;
  late int? _dueMinute = _task.dueMinute;
  late TaskRepeat? _repeat = _task.repeat;
  late int? _owner = _task.userId;
  late Map<String, int> _counts = {..._task.outputs};
  final _comment = TextEditingController();
  final _returnNote = TextEditingController();

  List<ReportComment>? _comments;
  List<ReportChange>? _history;
  bool _busy = false;
  bool _changed = false;
  bool _blocking = false;
  bool _confirmDelete = false;
  bool _returning = false;
  String? _error;
  String? _returnError;

  ReportsMeta get meta => widget.meta;

  /// The text up to the cursor (all of it when there's no cursor).
  static String _upToCursor(TextEditingController c) {
    final s = c.selection;
    if (!s.isValid || !s.isCollapsed || s.baseOffset > c.text.length) {
      return c.text;
    }
    return c.text.substring(0, s.baseOffset);
  }

  /// "@jo" being typed just before the cursor: who it could be.
  List<MentionPerson> _matchesIn(TextEditingController c) {
    final m = RegExp(r'(?:^|\s)@([A-Za-z0-9._-]*)$').firstMatch(_upToCursor(c));
    if (m == null) return const [];
    final q = m.group(1)!.toLowerCase();
    return [
      for (final p in meta.mentionable)
        if (p.username.startsWith(q) ||
            p.fullName.toLowerCase().split(' ').any((w) => w.startsWith(q)))
          p,
    ].take(5).toList();
  }

  /// Puts "@username " in place of what's typed after the @.
  static void _mentionIn(TextEditingController c, MentionPerson p) {
    final head = _upToCursor(c);
    final tail = c.text.substring(head.length);
    final done = head.replaceFirst(
      RegExp(r'@[A-Za-z0-9._-]*$'),
      '@${p.username} ',
    );
    c.value = TextEditingValue(
      text: done + tail,
      selection: TextSelection.collapsed(offset: done.length),
    );
  }

  List<MentionPerson> get _mentionMatches => _matchesIn(_comment);
  void _mention(MentionPerson p) => _mentionIn(_comment, p);

  /// "@someone" in the details tells them too, once saved.
  List<MentionPerson> get _detailMatches => _matchesIn(_details);

  /// "@someone" choices under a field.
  Widget _mentionChips(
    String keyPrefix,
    List<MentionPerson> people,
    void Function(MentionPerson) pick,
  ) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final p in people)
          ActionChip(
            key: ValueKey('$keyPrefix-${p.username}'),
            avatar: const Icon(Icons.alternate_email, size: 14),
            label: Text(p.fullName),
            onPressed: () => setState(() => pick(p)),
          ),
      ],
    ),
  );

  DateTime get _today => meta.today;
  Department? get _dept => meta.department(_task.departmentId);

  bool get _mine => _task.userId == meta.myId;
  bool get _admin => ref.read(isAdminProvider);
  bool get _sent =>
      _task.review == ReviewState.submitted ||
      _task.review == ReviewState.approved;

  /// A head (their department) or a manager, on someone else's work.
  bool get _oversees => canReviewTask(meta, _task);

  /// Details, references and counts can be changed (and, unless
  /// [_setByOther], the title, urgency, due date and repeat). Sent for
  /// review (or approved), it's locked for everyone, whoever gave it, a
  /// head and an admin too: they comment; its owner takes it back to
  /// change it. Online checks the same.
  bool get _canEdit =>
      !_task.pending &&
      !_sent &&
      (_mine || _task.assignedBy == meta.myId || _admin || _oversees);

  /// Given to you by someone else: its title, urgency, due date and repeat
  /// are theirs to change (ask in a comment), an admin's too.
  bool get _setByOther =>
      _mine && _task.isAssigned && _task.assignedBy != meta.myId;

  bool get _canRename => _canEdit && !_setByOther;

  /// Who set it, for "Set by Ellis".
  String get _setBy =>
      _task.assignedByName.isEmpty ? 'your manager' : _task.assignedByName;

  /// Can give it to someone else: who assigned it, an admin, or a head or
  /// manager over it; open work only.
  bool get _canGive =>
      _canEdit &&
      !_mine &&
      _task.status.isOpen &&
      (_task.assignedBy == meta.myId || _admin || _oversees);

  /// Who it can go to: active people this person oversees.
  List<ReportPerson> get _givable => [
    for (final p in meta.people)
      if (p.active &&
          p.departmentId != null &&
          (_admin ||
              _task.assignedBy == meta.myId ||
              meta.scope == ReportScope.all ||
              (meta.scope == ReportScope.department &&
                  p.departmentId == meta.myDepartmentId)))
        p,
  ];

  bool get _canFinish => _mine && !_sent;

  /// Changed and still yours to finish: the bottom bar leads with saving
  /// it as it is (still a to-do), and marking it done comes second.
  bool get _keepOffered => _dirty && _canFinish && !_task.pending;

  /// Online checks the same: not while it's waiting for review, by anyone
  /// (its owner takes it back first).
  bool get _canDelete => canDeleteTask(meta, _task, admin: _admin);

  bool get _canReview =>
      _task.review == ReviewState.submitted && canReviewTask(meta, _task);

  bool get _canTakeBack =>
      _mine && _task.review == ReviewState.submitted && _task.isSaved;

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _details, _refApplication, _refTracker]) {
      c.addListener(() => setState(() {}));
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _details,
      _refApplication,
      _refTracker,
      _blocker,
      _comment,
      _returnNote,
    ]) {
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
    // Given to you and opened for the first time: no longer new.
    if (_task.isNewFor(meta.myId)) {
      service.open(id).catchError((_) {});
    }
    service
        .comments(id)
        .then((c) {
          if (mounted) setState(() => _comments = c);
        })
        .catchError((_) {
          if (mounted) setState(() => _comments = const []);
        });
    service
        .history(id)
        .then((h) {
          if (mounted) setState(() => _history = h);
        })
        .catchError((_) {
          if (mounted) setState(() => _history = const []);
        });
  }

  void _snack(String text) => reportSnack(ScaffoldMessenger.of(context), text);

  void _close() => Navigator.of(context).pop(_changed);

  // ------------------------------------------------------------ Editing ---

  Map<String, int> get _outputs => {
    for (final e in _counts.entries)
      if (e.value > 0) e.key: e.value,
  };

  bool _sameCounts(Map<String, int> a, Map<String, int> b) {
    final x = {
      for (final e in a.entries)
        if (e.value > 0) e.key: e.value,
    };
    final y = {
      for (final e in b.entries)
        if (e.value > 0) e.key: e.value,
    };
    return x.length == y.length && x.entries.every((e) => y[e.key] == e.value);
  }

  bool get _dirty =>
      _canEdit &&
      (_title.text.trim() != _task.description ||
          _details.text != _task.details ||
          _reference != TaskRefs.parse(_task.reference).text ||
          _urgency != _task.urgency ||
          _due != _task.dueDate ||
          (_due != null && _dueMinute != _task.dueMinute) ||
          _repeat != _task.repeat ||
          _owner != _task.userId ||
          !_sameCounts(_counts, _task.outputs));

  /// The task with what's typed here.
  ActivityReport _edited() => _task.copyWith(
    description: _title.text.trim(),
    details: _details.text,
    reference: _reference,
    urgency: _urgency,
    dueDate: _due,
    dueMinute: _due == null ? null : _dueMinute,
    repeat: _repeat,
    outputs: _outputs,
    userId: _owner,
  );

  void _took(ActivityReport saved) {
    setState(() {
      _task = saved;
      _changed = true;
      _busy = false;
      _error = null;
      _urgency = saved.urgency;
      _due = saved.dueDate;
      _dueMinute = saved.dueMinute;
      _repeat = saved.repeat;
      _owner = saved.userId;
      _counts = {...saved.outputs};
      if (_title.text.trim() != saved.description) {
        _title.text = saved.description;
      }
      if (_details.text != saved.details) _details.text = saved.details;
      final refs = TaskRefs.parse(saved.reference);
      if (_refApplication.text != refs.application) {
        _refApplication.text = refs.application;
      }
      if (_refTracker.text != refs.tracker) _refTracker.text = refs.tracker;
      _blocker.text = saved.blocker;
    });
    _load();
  }

  Future<bool> _run(Future<ActivityReport> Function() work) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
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

  Future<void> _saveEdits() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return;
    }
    final outbox = ref.read(reportOutboxProvider.notifier);
    if (await _run(() async => (await outbox.save(_edited())).task)) {
      _snack(_task.pending ? savedMessage(_task) : 'Changes saved');
    }
  }

  void _discard() => _took(_task);

  Future<void> _setStatus(ReportStatus s) async {
    if (s == ReportStatus.blocked) {
      setState(() {
        _blocking = true;
        _blocker.text = _task.blocker;
      });
      return;
    }
    setState(() => _blocking = false);
    final outbox = ref.read(reportOutboxProvider.notifier);
    if (await _run(() async => (await outbox.save(_task.withStatus(s))).task)) {
      _snack('Set to ${s.label}');
    }
  }

  Future<void> _saveBlocked() async {
    final why = _blocker.text.trim();
    if (why.isEmpty) {
      setState(() => _error = 'Say what is blocking it, so someone can help.');
      return;
    }
    final outbox = ref.read(reportOutboxProvider.notifier);
    if (await _run(
      () async => (await outbox.save(
        _task.copyWith(status: ReportStatus.blocked, blocker: why),
      )).task,
    )) {
      setState(() => _blocking = false);
      _snack('Set to Blocked');
    }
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

  // ------------------------------------------------------------ Actions ---

  /// Sends it for review, with anything changed here.
  Future<void> _markDone() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'Give the task a title.');
      return;
    }
    final actions = TaskActions(context, ref);
    final outbox = ref.read(reportOutboxProvider.notifier);
    SaveOutcome? outcome;
    final ok = await _run(() async {
      outcome = await outbox.save(
        _edited().copyWith(status: ReportStatus.done),
        submit: true,
      );
      return outcome!.task;
    });
    if (ok && mounted) {
      actions.submitted(outcome!);
      _close();
    }
  }

  Future<void> _takeBack() async {
    final service = ref.read(dailyReportsProvider);
    if (await _run(() => service.withdraw(_task.id!))) {
      _snack('Back on your list');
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
      setState(() => _returnError = 'Add a comment so they know what to fix.');
      return;
    }
    final service = ref.read(dailyReportsProvider);
    if (await _run(
      () => service.review(_task.id!, approve: false, comment: note),
    )) {
      setState(() {
        _returning = false;
        _returnNote.clear();
      });
      _snack('Returned with your comment');
    }
  }

  void _delete() {
    final actions = TaskActions(context, ref);
    Navigator.of(context).pop(true);
    actions.delete(_task);
  }

  Future<void> _sendComment() async {
    final id = _task.id;
    final body = _comment.text.trim();
    if (id == null || body.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final all = await ref.read(dailyReportsProvider).addComment(id, body);
      if (!mounted) return;
      setState(() {
        _comments = all;
        _comment.clear();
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
      _changed = true;
      _load();
    } catch (e) {
      if (mounted) _snack(describeReportError(e));
    }
  }

  // ------------------------------------------------------------- Layout ---

  String _name(String n, {int? id}) =>
      id != null && id == meta.myId ? 'You' : (n.isEmpty ? 'Someone' : n);

  String _when(DateTime at) {
    final day = DateTime(at.year, at.month, at.day);
    if (day == _today) return 'Today ${_time.format(at)}';
    if (day == _today.subtract(const Duration(days: 1))) {
      return 'Yesterday ${_time.format(at)}';
    }
    return _dayTime.format(at);
  }

  List<_Entry> get _timeline {
    final t = _task;
    final entries = <_Entry>[];
    final created = _history?.where((h) => h.action == 'created').firstOrNull;
    final createdAt = created?.changedAt ?? t.createdAt;
    if (createdAt != null) {
      final owner = _mine ? 'you' : _name(t.userName);
      entries.add((
        at: createdAt,
        who: t.isAssigned
            ? _name(t.assignedByName, id: t.assignedBy)
            : _name(t.userName, id: t.userId),
        text: t.isAssigned ? 'assigned this to $owner' : 'created this task',
        comment: null,
        kind: null,
        body: '',
      ));
    }
    for (final c in _comments ?? const <ReportComment>[]) {
      final who = _name(c.userName, id: c.userId);
      final body = c.body.trim();
      entries.add((
        at: c.createdAt,
        who: who,
        text: switch (c.kind) {
          CommentKind.submitted => 'sent it for review',
          CommentKind.approved => 'approved it',
          CommentKind.returned => 'returned it',
          CommentKind.comment => 'commented',
        },
        comment: c.kind == CommentKind.comment ? c : null,
        kind: c.kind,
        body: body,
      ));
    }
    entries.sort((a, b) => a.at.compareTo(b.at));
    return entries;
  }

  String get _who {
    final t = _task;
    final parts = <String>[
      _mine
          ? 'For you'
          : 'For ${[t.userName, t.departmentName].where((s) => s.isNotEmpty).join(', ')}',
      if (t.isAssigned)
        t.assignedBy == meta.myId
            ? 'Assigned by you'
            : 'Assigned by ${t.assignedByName.isEmpty ? 'a manager' : t.assignedByName}',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final body = _body(theme, c);
    final actions = _actions(theme, c);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
            child: body,
          ),
        ),
        if (actions != null)
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(top: BorderSide(color: c.border)),
            ),
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
            child: SafeArea(top: false, child: actions),
          ),
      ],
    );
    final shortcuts = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        if (_dirty) ...{
          const SingleActivator(LogicalKeyboardKey.keyS, control: true):
              _saveEdits,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true):
              _saveEdits,
        },
      },
      child: content,
    );
    if (widget.page) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: Scaffold(
          backgroundColor: c.surface,
          appBar: AppBar(
            leading: IconButton(
              key: const ValueKey('detail-close'),
              tooltip: 'Back',
              onPressed: _close,
              icon: const Icon(Icons.arrow_back),
            ),
            title: const Text('Task'),
          ),
          body: shortcuts,
        ),
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Material(
        color: c.surface,
        elevation: 0,
        child: Container(
          width: width < 560 ? width : 480,
          height: double.infinity,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: c.border)),
          ),
          child: SafeArea(left: false, child: shortcuts),
        ),
      ),
    );
  }

  Widget _label(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 6),
    child: Text(
      text,
      style: theme.textTheme.titleSmall?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _body(ThemeData theme, Clarity c) {
    final t = _task;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 13,
    );
    final dept = _dept;
    final open = t.status.isOpen && !_sent;
    final statusButtons = open && (_mine || _canEdit) && !t.pending;
    // The due date field (or "Set by") says it when it's there.
    final dueShown = _canEdit;
    final facts = [
      if (!dueShown) dueText(t, _today),
      if (t.review != ReviewState.none) sentText(t, _today),
      if (t.reviewedAt != null && t.review != ReviewState.submitted)
        '${t.review == ReviewState.approved ? 'Approved' : 'Returned'} '
            '${_when(t.reviewedAt!)}'
            '${t.reviewedByName.isEmpty ? '' : ' by ${t.reviewedByName}'}',
    ].where((s) => s.isNotEmpty).join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (!statusButtons) ...[
              StatusTag.of(t, theme),
              const SizedBox(width: 10),
            ],
            if (t.isSaved)
              Text(
                'Task ${t.ref}',
                key: const ValueKey('task-id'),
                style: muted,
              ),
            const Spacer(),
            if (!widget.page)
              OutlinedButton(
                key: const ValueKey('detail-close'),
                onPressed: _close,
                child: const Text('Close'),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_canRename)
          TextField(
            key: const ValueKey('detail-title'),
            controller: _title,
            enabled: !_busy,
            maxLength: 300,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 17,
            ),
            decoration: const InputDecoration(
              counterText: '',
              hintText: 'Task title',
            ),
          )
        else
          SelectableText(
            t.description,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 17,
              height: 1.3,
            ),
          ),
        const SizedBox(height: 6),
        Text(_who, style: muted),
        if (t.pending) ...[
          const SizedBox(height: 10),
          Text(
            'Not sent yet. It’s saved on this device and sent when you’re '
            'back online.',
            style: muted,
          ),
        ],
        if (t.review == ReviewState.returned) ...[
          const SizedBox(height: 12),
          _note(
            theme,
            'Returned for changes',
            '${t.reviewedByName.isEmpty ? 'Reviewer' : t.reviewedByName}: '
                '“${t.lastReviewNote.isEmpty ? '—' : t.lastReviewNote}”',
            negativeTag(theme),
          ),
        ],
        if (t.review == ReviewState.approved &&
            t.lastReviewNote.isNotEmpty) ...[
          const SizedBox(height: 12),
          _note(
            theme,
            'Approved',
            '${t.reviewedByName.isEmpty ? 'Reviewer' : t.reviewedByName}: '
                '“${t.lastReviewNote}”',
            (bg: c.positiveBg, fg: c.positiveFg),
          ),
        ],
        if (statusButtons) ...[
          _label(theme, 'Status'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in ReportStatus.working)
                FilterPill(
                  key: ValueKey('detail-status-${s.code}'),
                  label: s.label,
                  selected: _blocking
                      ? s == ReportStatus.blocked
                      : t.status == s,
                  onTap: _busy ? () {} : () => _setStatus(s),
                ),
            ],
          ),
          if (_blocking) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('detail-blocker'),
                    controller: _blocker,
                    autofocus: true,
                    enabled: !_busy,
                    maxLength: 1000,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _saveBlocked(),
                    decoration: const InputDecoration(
                      isDense: true,
                      counterText: '',
                      hintText: 'Why is it blocked? (required)',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('detail-blocker-save'),
                  onPressed: _busy ? null : _saveBlocked,
                  child: const Text('Save'),
                ),
              ],
            ),
          ] else if (t.status == ReportStatus.blocked &&
              t.blocker.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Blocked: ${t.blocker}',
              style: muted?.copyWith(color: negativeTag(theme).fg),
            ),
          ],
        ] else if (t.status == ReportStatus.blocked &&
            t.blocker.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Blocked: ${t.blocker}',
            style: muted?.copyWith(color: negativeTag(theme).fg),
          ),
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            facts,
            style: muted?.copyWith(
              color: t.isOverdue(_today) ? negativeTag(theme).fg : null,
            ),
          ),
        ],
        if (_canEdit && _setByOther) ...[
          const SizedBox(height: 16),
          _setByLine(theme, c),
        ],
        // Waiting for review: why nothing can be changed.
        if (_task.review == ReviewState.submitted && _task.isSaved) ...[
          const SizedBox(height: 16),
          _lockedLine(theme, c),
        ],
        if (_canGive && _givable.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppSelect<int>(
            key: const ValueKey('detail-owner'),
            value: _givable.any((p) => p.id == _owner) ? _owner : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Whose task',
              isDense: true,
              helperText:
                  'Give it to someone else, e.g. while they’re away. '
                  'Both are told.',
            ),
            items: [
              for (final p in _givable)
                DropdownMenuItem(
                  value: p.id,
                  child: Text(p.fullName, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _busy ? null : (id) => setState(() => _owner = id),
          ),
        ],
        if (_canEdit) ...[
          if (!_setByOther) ...[
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AppSelect<TaskUrgency>(
                    key: const ValueKey('detail-urgency'),
                    value: _urgency,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Urgency',
                      isDense: true,
                    ),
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
                                child: Text(
                                  u.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (u) => setState(() => _urgency = u ?? _urgency),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    key: const ValueKey('detail-due'),
                    onTap: _busy ? null : _pickDue,
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Due date',
                        isDense: true,
                        suffixIcon: _due == null
                            ? const Icon(Icons.event, size: 18)
                            : IconButton(
                                key: const ValueKey('detail-due-clear'),
                                tooltip: 'No due date',
                                onPressed: () => setState(() => _due = null),
                                icon: const Icon(Icons.close, size: 16),
                              ),
                      ),
                      child: Text(
                        _due == null
                            ? 'None'
                            // The year only when it isn't this one: room on
                            // a phone.
                            : (_due!.year == _today.year ? _day : _longDay)
                                  .format(_due!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_due != null) ...[
              const SizedBox(height: 14),
              InkWell(
                key: const ValueKey('detail-due-time'),
                onTap: _busy ? null : _pickDueTime,
                borderRadius: BorderRadius.circular(Dt.rSm),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Due by',
                    isDense: true,
                    helperText:
                        'Not sent for review by then: a notification goes '
                        'out.',
                    suffixIcon: _dueMinute == null
                        ? const Icon(Icons.schedule, size: 18)
                        : IconButton(
                            key: const ValueKey('detail-due-time-clear'),
                            tooltip: 'Back to 5 pm',
                            onPressed: () => setState(() => _dueMinute = null),
                            icon: const Icon(Icons.close, size: 16),
                          ),
                  ),
                  child: Text(
                    _dueMinute == null ? '5 pm' : dueTimeText(_dueMinute!),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            AppSelect<TaskRepeat?>(
              key: const ValueKey('detail-repeat'),
              value: _repeat,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Repeats',
                isDense: true,
                helperText:
                    'When it’s done, the next one is added to the list.',
              ),
              items: [
                const DropdownMenuItem<TaskRepeat?>(
                  value: null,
                  child: Text('Never'),
                ),
                for (final r in TaskRepeat.values)
                  DropdownMenuItem<TaskRepeat?>(value: r, child: Text(r.label)),
              ],
              onChanged: _busy ? null : (r) => setState(() => _repeat = r),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('detail-details'),
            controller: _details,
            enabled: !_busy,
            minLines: 3,
            maxLines: 8,
            maxLength: 4000,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Details',
              alignLabelWithHint: true,
              counterText: '',
              hintText: meta.mentionable.isEmpty
                  ? 'What was done, what’s left, anything to know'
                  : 'What was done, what’s left (type @ to tell someone)',
            ),
          ),
          if (_detailMatches.isNotEmpty)
            _mentionChips(
              'detail-mention',
              _detailMatches,
              (p) => _mentionIn(_details, p),
            ),
          // Room for the next field's floating label.
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('detail-reference'),
            controller: _refApplication,
            enabled: !_busy,
            maxLength: 90,
            decoration: InputDecoration(
              labelText: 'Application (optional)',
              isDense: true,
              prefixIcon: Icon(AppTab.applications.icon, size: 18),
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('detail-reference-tracker'),
            controller: _refTracker,
            enabled: !_busy,
            maxLength: 90,
            decoration: InputDecoration(
              labelText: 'Student tracker (optional)',
              isDense: true,
              prefixIcon: Icon(AppTab.students.icon, size: 18),
              counterText: '',
            ),
          ),
        ] else ...[
          if (t.details.trim().isNotEmpty) ...[
            _label(theme, 'Details'),
            SelectableText(
              t.details,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ],
          if (TaskRefs.parse(t.reference) case final refs
              when !refs.isEmpty) ...[
            if (refs.application.isNotEmpty) ...[
              _label(theme, 'Application'),
              SelectableText(refs.application),
            ],
            if (refs.tracker.isNotEmpty) ...[
              _label(theme, 'Student tracker'),
              SelectableText(refs.tracker),
            ],
          ],
        ],
        if (dept != null && dept.outputs.isNotEmpty) ...[
          _label(theme, 'Department counts'),
          for (final o in dept.outputs)
            if (_canEdit)
              CountStepper(
                key: ValueKey('detail-count-${o.key}'),
                label: o.label,
                value: _counts[o.key] ?? 0,
                enabled: !_busy,
                onChanged: (v) => setState(() => _counts[o.key] = v),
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
        ] else if (t.outputs.isNotEmpty) ...[
          _label(theme, 'Counts'),
          Text(countsText(t, dept)),
        ],
        if (_dirty) ...[
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                key: const ValueKey('detail-discard'),
                onPressed: _busy ? null : _discard,
                child: const Text('Discard changes'),
              ),
              if (!_keepOffered)
                OutlinedButton(
                  key: const ValueKey('detail-save'),
                  onPressed: _busy ? null : _saveEdits,
                  child: const Text('Save changes'),
                ),
            ],
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            key: const ValueKey('detail-error'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: negativeTag(theme).fg,
            ),
          ),
        ],
        if (_task.isSaved && !_task.pending)
          TaskFiles(
            task: _task,
            meta: meta,
            admin: _admin,
            onChanged: () => _changed = true,
          ),
        _label(theme, 'Timeline'),
        if (_comments == null)
          const LinearProgressIndicator()
        else ...[
          for (final e in _timeline) _entry(theme, c, e),
          if (_timeline.isEmpty) Text('Nothing yet.', style: muted),
          if (t.isSaved) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('comment-field'),
                    controller: _comment,
                    enabled: !_busy,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 1000,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _sendComment(),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      hintText: meta.mentionable.isEmpty
                          ? 'Add a comment'
                          : 'Add a comment (type @ to tell someone)',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  key: const ValueKey('comment-send'),
                  tooltip: 'Add comment',
                  onPressed: _busy || _comment.text.trim().isEmpty
                      ? null
                      : _sendComment,
                  icon: const Icon(Icons.add, size: 20),
                ),
              ],
            ),
            if (_mentionMatches.isNotEmpty)
              _mentionChips('mention', _mentionMatches, _mention),
          ],
        ],
      ],
    );
  }

  /// Sent for review: locked until it's taken back.
  Widget _lockedLine(ThemeData theme, Clarity c) => Container(
    key: const ValueKey('detail-locked'),
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(
      color: c.chrome,
      border: Border.all(color: c.borderSubtle),
      borderRadius: BorderRadius.circular(Dt.rSm),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.lock_outline, size: 16, color: c.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _mine
                ? 'Waiting for review, so it can’t be changed. To change '
                      'something, take it back first (it comes off the '
                      'reviewer’s list until you send it again).'
                : 'Sent for review, so it can’t be changed. Approve it, '
                      'return it, or add a comment below.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: c.textSecondary,
              fontSize: 13,
            ),
          ),
        ),
      ],
    ),
  );

  /// On a task given to you: its urgency, due date and repeat as set by
  /// the person who gave it.
  Widget _setByLine(ThemeData theme, Clarity c) {
    final t = _task;
    final parts = [
      if (t.urgency == TaskUrgency.high || t.urgency == TaskUrgency.urgent)
        t.urgency.label,
      t.dueDate == null ? 'No due date' : dueText(t, _today),
      if (t.repeat != null) 'Repeats ${t.repeat!.label.toLowerCase()}',
    ];
    return Container(
      key: const ValueKey('detail-set-by'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: c.chrome,
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline, size: 16, color: c.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  parts.join(' · '),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: t.isOverdue(_today) ? negativeTag(theme).fg : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Set by $_setBy. To change them, ask in a comment.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(ThemeData theme, String label, String text, TagColors colors) =>
      Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: colors.bg,
          borderRadius: BorderRadius.circular(Dt.rSm),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.fg,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 2),
            Text(text, style: theme.textTheme.bodyMedium),
          ],
        ),
      );

  /// A timeline line. Small events (created, assigned) stay a quiet line;
  /// comments and review steps (sent, approved, returned) stand out: an
  /// icon in their colour, who and what in full text, and what they wrote
  /// in a box beneath.
  Widget _entry(ThemeData theme, Clarity c, _Entry e) {
    final mineToDelete =
        e.comment != null && (e.comment!.userId == meta.myId || _admin);
    final small = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      height: 1.4,
    );
    final kind = e.kind;
    if (kind == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10, left: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 10, left: 5),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: c.textMuted.withValues(alpha: .6),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: e.who,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' ${e.text} '),
                    TextSpan(text: '· ${_when(e.at)}'),
                  ],
                ),
                style: small?.copyWith(color: c.textMuted),
              ),
            ),
          ],
        ),
      );
    }
    final (icon, color) = switch (kind) {
      CommentKind.submitted => (Icons.send_rounded, c.warningFg),
      CommentKind.approved => (Icons.check_circle_rounded, c.positiveFg),
      CommentKind.returned => (Icons.undo_rounded, c.negativeFg),
      CommentKind.comment => (Icons.chat_bubble_rounded, c.accent),
    };
    return Padding(
      key: ValueKey('timeline-${kind.name}-${e.at.millisecondsSinceEpoch}'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .14),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 14, color: color),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: e.who,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        TextSpan(
                          text: ' ${e.text}',
                          style: kind == CommentKind.comment
                              ? TextStyle(color: c.textSecondary)
                              : TextStyle(
                                  color: color,
                                  fontWeight: FontWeight.w600,
                                ),
                        ),
                        TextSpan(
                          text: '  ${_when(e.at)}',
                          style: TextStyle(color: c.textMuted, fontSize: 12),
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
                  ),
                ),
                if (e.body.isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                    decoration: BoxDecoration(
                      color: c.chrome,
                      border: Border.all(color: c.borderSubtle),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                    ),
                    child: SelectableText(
                      e.body,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        height: 1.45,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (mineToDelete)
            IconButton(
              tooltip: 'Delete comment',
              visualDensity: VisualDensity.compact,
              onPressed: () => _deleteComment(e.comment!),
              icon: Icon(Icons.delete_outline, size: 16, color: c.textMuted),
            ),
        ],
      ),
    );
  }

  Widget? _actions(ThemeData theme, Clarity c) {
    final t = _task;
    if (_confirmDelete) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Delete this task?'),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => setState(() => _confirmDelete = false),
                child: const Text('Keep it'),
              ),
              OutlinedButton(
                key: const ValueKey('confirm-delete-task'),
                style: dangerOutline(theme),
                onPressed: _delete,
                child: const Text('Delete task'),
              ),
            ],
          ),
        ],
      );
    }
    if (_returning) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('review-comment'),
            controller: _returnNote,
            autofocus: true,
            enabled: !_busy,
            minLines: 2,
            maxLines: 4,
            maxLength: 1000,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) {
              if (_returnError != null) setState(() => _returnError = null);
            },
            decoration: const InputDecoration(
              counterText: '',
              hintText: 'What should change? (required)',
            ),
          ),
          if (_returnError != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _returnError!,
                key: const ValueKey('review-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: negativeTag(theme).fg,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _returning = false;
                        _returnError = null;
                      }),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('review-confirm'),
                onPressed: _busy ? null : _return,
                child: const Text('Return with comment'),
              ),
            ],
          ),
        ],
      );
    }
    final returned = t.review == ReviewState.returned;
    final main = <Widget>[
      if (_keepOffered) ...[
        FilledButton(
          key: const ValueKey('detail-keep'),
          onPressed: _busy ? null : _saveEdits,
          child: Text(
            returned ? 'Save changes' : 'Save, keep as ${t.status.label}',
          ),
        ),
        OutlinedButton(
          key: const ValueKey('detail-done'),
          onPressed: _busy ? null : _markDone,
          child: Text(returned ? 'Save and send again' : 'Save and mark done'),
        ),
      ] else if (_canFinish && !t.pending)
        FilledButton(
          key: const ValueKey('detail-done'),
          onPressed: _busy ? null : _markDone,
          child: Text(returned ? 'Send again' : 'Mark done'),
        ),
      if (_canReview) ...[
        FilledButton(
          key: const ValueKey('approve-report'),
          onPressed: _busy ? null : _approve,
          child: const Text('Approve'),
        ),
        OutlinedButton(
          key: const ValueKey('return-report'),
          style: dangerOutline(theme),
          onPressed: _busy ? null : () => setState(() => _returning = true),
          child: const Text('Return with comment'),
        ),
      ],
      if (_canTakeBack)
        OutlinedButton(
          key: const ValueKey('withdraw-report'),
          onPressed: _busy ? null : _takeBack,
          child: const Text('Take back'),
        ),
      if (_mine && t.status == ReportStatus.done && t.isSaved)
        OutlinedButton(
          key: const ValueKey('repeat-report'),
          onPressed: _busy ? null : _again,
          child: const Text('Do again'),
        ),
    ];
    final delete = _canDelete && t.isSaved
        ? OutlinedButton(
            key: const ValueKey('delete-report'),
            onPressed: _busy
                ? null
                : () => setState(() => _confirmDelete = true),
            child: const Text('Delete'),
          )
        : null;
    if (main.isEmpty && delete == null) return null;
    return Row(
      children: [
        Expanded(child: Wrap(spacing: 8, runSpacing: 8, children: main)),
        ?delete,
      ],
    );
  }
}
