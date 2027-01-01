import '../../widgets/app_dialog.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/draft_line.dart';
import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart' show OutputField;
import '../../services/daily_reports_service.dart';
import '../../services/drafts.dart';
import '../../services/phone_alerts.dart';
import '../../services/todo_service.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/people.dart';
import '../leave/away_note.dart';
import '../daily_reports/report_editor.dart' show reportSnack, taskDay;
import '../../state/app_state.dart' show uiPrefProvider;
import '../settings/notifications_section.dart' show todoRemindersOn;
import 'todo_client.dart';
import 'todo_send.dart';
import '../../services/spell_check.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';
import '../../services/usage/usage.dart';

/// "Today", "Tomorrow", "Wed 18 Nov".
String todoDayLabel(DateTime d) {
  final today = todoToday();
  final day = dateOnly(d);
  final diff = day.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';
  return taskDay(day, today: today);
}

/// Opens an item to change anything about it. With [isNew], [item] isn't
/// on the list yet: Add puts it there. Returns whether it was saved.
Future<bool> showTodoEditor(
  BuildContext context,
  WidgetRef ref,
  TodoItem item, {
  bool isNew = false,
}) async =>
    await Usage.form(
      'todo',
      () => showDetails<bool>(
        context: context,
        builder: (_) => TodoEditor(item: item, isNew: isNew),
      ),
    ) ??
    false;

/// A to-do's details: in a dialog ([showTodoEditor]), or beside the list
/// on a wide screen when [onClose] is given (then Save keeps it open).
class TodoEditor extends ConsumerStatefulWidget {
  const TodoEditor({
    super.key,
    required this.item,
    this.isNew = false,
    this.onClose,
  });
  final TodoItem item;
  final bool isNew;

  /// Beside the list: called when it's closed or the item is deleted.
  final VoidCallback? onClose;

  @override
  ConsumerState<TodoEditor> createState() => TodoEditorState();
}

enum _DayChoice { today, tomorrow, pick, later }

class TodoEditorState extends ConsumerState<TodoEditor> {
  late final _title = TextEditingController(text: widget.item.title);
  late final _notes = TextEditingController(text: widget.item.notes);
  final _step = TextEditingController();
  late DateTime? _day = widget.item.planned;
  late bool _later = widget.item.later;
  late DateTime? _due = widget.item.due;
  late bool _dueTime = widget.item.dueTime;
  late bool _starred = widget.item.starred;
  late TodoRepeat _repeat = widget.item.repeat;
  late List<TodoStep> _steps = [...widget.item.steps];
  late final Map<String, int> _outputs = {...widget.item.outputs};
  late String? _clientKey = widget.item.clientKey;
  late final _countControllers = <String, TextEditingController>{};
  String? _error;

  TodoItem get t => widget.item;
  bool get _inPane => widget.onClose != null;

  /// Something here differs from the saved item.
  bool get changed => _differsFrom(t);

  bool _differsFrom(TodoItem t) {
    String steps(List<TodoStep> l) =>
        [for (final s in l) s.toJson()].toString();
    final outputs = {..._outputs};
    for (final e in _countControllers.entries) {
      final n = int.tryParse(e.value.text.trim());
      if (n == null || n <= 0) {
        outputs.remove(e.key);
      } else {
        outputs[e.key] = n;
      }
    }
    return _title.text.trim() != t.title ||
        _notes.text.trim() != t.notes ||
        _later != t.later ||
        (_later ? false : _day != t.planned) ||
        _due != t.due ||
        (_due != null && _dueTime != t.dueTime) ||
        _starred != t.starred ||
        _repeat != t.repeat ||
        steps(_steps) != steps(t.steps) ||
        outputs.toString() != t.outputs.toString() ||
        _clientKey != t.clientKey ||
        // Written but not added yet: saving adds it.
        _step.text.trim().isNotEmpty;
  }

  /// Saves if anything changed (before another item is opened beside the
  /// list). False when it can't be saved (no title).
  bool saveIfChanged() {
    if (!changed) return true;
    return _save();
  }

  /// In the dialog, what's typed is kept on this device until it's saved
  /// (beside the list it's saved as you go). A new to-do has one draft; an
  /// item its own.
  late final DraftKeeper? _draft = _inPane
      ? null
      : DraftKeeper(
          store: ref.read(draftsProvider),
          key: widget.isNew ? 'todo-new' : 'todo-${t.key}',
          read: () =>
              _title.text.trim() == t.title && _notes.text.trim() == t.notes
              ? const {}
              : {'title': _title.text, 'notes': _notes.text},
        );

  /// The fields were filled from a draft (offering Discard).
  bool _draftRestored = false;

  /// The item as the fields were filled from it: saving writes only what
  /// was changed here, so someone else's change to the rest stays.
  late TodoItem _base;

  /// Just saved: the fields take the saved item (with others' changes).
  bool _justSaved = false;

  @override
  void initState() {
    super.initState();
    _base = widget.item;
    if (_inPane) {
      _title.addListener(_rebuild);
      _notes.addListener(_rebuild);
      _step.addListener(_rebuild);
    }
    final draft = _draft;
    if (draft != null) {
      _title.addListener(draft.changed);
      _notes.addListener(draft.changed);
      _restoreDraft(draft);
    }
  }

  Future<void> _restoreDraft(DraftKeeper keeper) async {
    // A new one opened with something in it already starts from that.
    if (widget.isNew && (t.title.isNotEmpty || t.notes.isNotEmpty)) return;
    final d = await keeper.load();
    if (d == null || !mounted) return;
    // Changed here since it opened: what's typed now wins.
    if (_title.text != t.title || _notes.text != t.notes) return;
    if (d['title'] == t.title && d['notes'] == t.notes) return;
    setState(() {
      _title.text = d['title'];
      _notes.text = d['notes'];
      _draftRestored = true;
    });
    keeper.filled();
  }

  void _discardDraft() {
    setState(() {
      _title.text = t.title;
      _notes.text = t.notes;
      _draftRestored = false;
    });
    _draft?.discard();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// Back to the saved item.
  void _reset() {
    _base = t;
    // (Setting the same text again would lose the cursor.)
    if (_title.text.trim() != t.title) _title.text = t.title;
    if (_notes.text.trim() != t.notes) _notes.text = t.notes;
    _step.clear();
    _day = t.planned;
    _later = t.later;
    _due = t.due;
    _dueTime = t.dueTime;
    _starred = t.starred;
    _repeat = t.repeat;
    _steps = [...t.steps];
    _outputs
      ..clear()
      ..addAll(t.outputs);
    for (final e in _countControllers.entries) {
      final text = t.outputs[e.key]?.toString() ?? '';
      if (e.value.text != text) e.value.text = text;
    }
    _clientKey = t.clientKey;
  }

  @override
  void didUpdateWidget(TodoEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    // Beside the list: changed elsewhere (another device, a tick) while
    // nothing was being edited here, so show the new version.
    if (_inPane &&
        old.item.changedAt != t.changedAt &&
        (_justSaved || !_differsFrom(old.item))) {
      _reset();
      _justSaved = false;
    }
  }

  @override
  void dispose() {
    _draft?.dispose();
    _title.dispose();
    _notes.dispose();
    _step.dispose();
    for (final c in _countControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  _DayChoice get _dayChoice {
    if (_later || _day == null) return _DayChoice.later;
    final diff = dateOnly(_day!).difference(todoToday()).inDays;
    return diff == 0
        ? _DayChoice.today
        : diff == 1
        ? _DayChoice.tomorrow
        : _DayChoice.pick;
  }

  Future<void> _pickDay() async {
    final today = todoToday();
    final d = await showDatePicker(
      context: context,
      initialDate: _day != null && !_day!.isBefore(today) ? _day! : today,
      firstDate: today,
      lastDate: DateTime(today.year + 2),
    );
    if (d != null && mounted) {
      setState(() {
        _day = d;
        _later = false;
      });
    }
  }

  Future<void> _pickDue() async {
    final today = todoToday();
    final d = await showDatePicker(
      context: context,
      initialDate: _due ?? _day ?? today,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 2),
    );
    if (d == null || !mounted) return;
    setState(() {
      _due = _dueTime && _due != null
          ? DateTime(d.year, d.month, d.day, _due!.hour, _due!.minute)
          : d;
    });
  }

  Future<void> _pickTime() async {
    final base = _due ?? _day ?? todoToday();
    final time = await showTimePicker(
      context: context,
      initialTime: _dueTime && _due != null
          ? TimeOfDay.fromDateTime(_due!)
          : const TimeOfDay(hour: 17, minute: 0),
    );
    if (time == null || !mounted) return;
    setState(() {
      _due = DateTime(base.year, base.month, base.day, time.hour, time.minute);
      _dueTime = true;
    });
  }

  void _addStep() {
    final text = _step.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _steps = [..._steps, TodoStep(text)];
      _step.clear();
    });
  }

  /// Unsaved changes as a save to run later (the pane is going away while
  /// the screen is being laid out, when the list can't change yet). Null
  /// when nothing changed or it can't be saved (no title).
  VoidCallback? unsavedWrite() {
    if (!changed) return null;
    return _write();
  }

  /// The save of what's on screen, with everything read now; null without
  /// a title.
  VoidCallback? _write() {
    final title = _title.text.trim();
    if (title.isEmpty) return null;
    final outputs = {..._outputs};
    for (final e in _countControllers.entries) {
      final n = int.tryParse(e.value.text.trim());
      if (n == null || n <= 0) {
        outputs.remove(e.key);
      } else {
        outputs[e.key] = n;
      }
    }
    final keepClient = _clientKey != null;
    final notes = _notes.text.trim();
    final day = _later || _day == null ? null : dateOnly(_day!);
    final later = _later;
    final due = _due;
    final dueTime = _due != null && _dueTime;
    final starred = _starred;
    final repeat = _repeat;
    final typedStep = _step.text.trim();
    final steps = [..._steps, if (typedStep.isNotEmpty) TodoStep(typedStep)];
    final item = t;
    final base = _base;
    String text(List<TodoStep> l) => [for (final s in l) s.toJson()].toString();
    final sameDay = later == base.later && (later || _day == base.planned);
    final sameDue = due == base.due && dueTime == base.dueTime;
    final sameSteps = text(steps) == text(base.steps);
    final sameOutputs = outputs.toString() == base.outputs.toString();
    final isNew = widget.isNew;
    final list = ref.read(todoListProvider.notifier);
    TodoItem apply(TodoItem x) {
      return x.copyWith(
        title: title == base.title ? x.title : cutText(title, 300),
        notes: notes == base.notes ? x.notes : notes,
        day: sameDay ? x.day : day,
        later: sameDay ? x.later : later,
        due: sameDue ? x.due : due,
        dueTime: sameDue ? x.dueTime : dueTime,
        starred: starred == base.starred ? x.starred : starred,
        repeat: repeat == base.repeat ? x.repeat : repeat,
        steps: sameSteps ? x.steps : steps,
        outputs: sameOutputs ? x.outputs : outputs,
        clientKey: keepClient ? x.clientKey : null,
        clientName: keepClient ? x.clientName : null,
        isNew: false,
      );
    }

    return () {
      if (isNew) {
        list.add(apply(item));
      } else {
        list.edit([item.key], apply);
      }
    };
  }

  bool _save() {
    final write = _write();
    if (write == null) {
      setState(() => _error = 'Write what it is.');
      return false;
    }
    for (final e in _countControllers.entries) {
      final n = int.tryParse(e.value.text.trim());
      if (n == null || n <= 0) {
        _outputs.remove(e.key);
      } else {
        _outputs[e.key] = n;
      }
    }
    _addStep();
    _justSaved = _inPane;
    write();
    _draft?.done();
    if (_inPane) {
      setState(() => _error = null);
    } else {
      Navigator.pop(context, true);
    }
    return true;
  }

  void _delete() {
    final messenger = ScaffoldMessenger.of(context);
    final list = ref.read(todoListProvider.notifier);
    final gone = list.remove([t.key]);
    _draft?.done();
    if (_inPane) {
      widget.onClose!();
    } else {
      Navigator.pop(context);
    }
    reportSnack(
      messenger,
      'Deleted “${t.title}”',
      onUndo: () => list.restore(gone),
    );
  }

  Future<void> _give() => giveTodo(
    context,
    ref,
    t.copyWith(
      title: _title.text.trim().isEmpty ? t.title : _title.text.trim(),
      notes: _notes.text.trim(),
      steps: _steps,
      starred: _starred,
      due: _due,
      dueTime: _dueTime,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final label = theme.textTheme.labelMedium?.copyWith(
      color: c.textSecondary,
      fontWeight: FontWeight.w600,
    );
    final online = ref.read(todoListProvider.notifier).sync != TodoSync.device;
    final department = ref.watch(reportStartProvider)?.meta.myDepartment;
    final outputs = !t.team && canSendTodos(ref)
        ? department?.outputs ?? const []
        : const <OutputField>[];
    for (final o in outputs) {
      _countControllers.putIfAbsent(
        o.key,
        () => TextEditingController(text: _outputs[o.key]?.toString() ?? ''),
      );
    }

    Widget section(String text, Widget child) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: label),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );

    ChoiceChip choice(
      String key,
      String text,
      bool selected,
      VoidCallback onTap,
    ) => ChoiceChip(
      key: ValueKey(key),
      label: Text(text),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onTap(),
    );

    final dayChoice = _dayChoice;
    final dayRow = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        choice(
          'todo-day-today',
          'Today',
          dayChoice == _DayChoice.today,
          () => setState(() {
            _day = todoToday();
            _later = false;
          }),
        ),
        choice(
          'todo-day-tomorrow',
          'Tomorrow',
          dayChoice == _DayChoice.tomorrow,
          () => setState(() {
            final d = todoToday();
            _day = DateTime(d.year, d.month, d.day + 1);
            _later = false;
          }),
        ),
        choice(
          'todo-day-pick',
          dayChoice == _DayChoice.pick ? todoDayLabel(_day!) : 'Pick a day…',
          dayChoice == _DayChoice.pick,
          _pickDay,
        ),
        choice(
          'todo-day-later',
          'Later',
          dayChoice == _DayChoice.later,
          () => setState(() {
            _later = true;
            _day = null;
          }),
        ),
      ],
    );

    final dueRow = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('todo-due-date'),
          onPressed: _pickDue,
          icon: const Icon(Icons.event_outlined, size: 16),
          label: Text(_due == null ? 'No deadline' : todoDayLabel(_due!)),
        ),
        OutlinedButton.icon(
          key: const ValueKey('todo-due-time'),
          onPressed: _pickTime,
          icon: const Icon(Icons.schedule, size: 16),
          label: Text(
            _due != null && _dueTime
                ? DateFormat('HH:mm').format(_due!)
                : 'Add a time',
          ),
        ),
        if (_due != null)
          IconButton(
            key: const ValueKey('todo-due-clear'),
            tooltip: 'No deadline',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() {
              _due = null;
              _dueTime = false;
            }),
            icon: const Icon(Icons.close, size: 16),
          ),
      ],
    );

    final repeatRow = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final r in TodoRepeat.values)
          choice(
            'todo-repeat-${r.name}',
            r.label,
            _repeat == r,
            () => setState(() => _repeat = r),
          ),
      ],
    );

    final steps = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, s) in _steps.indexed)
          Row(
            children: [
              Checkbox(
                value: s.done,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => setState(() {
                  _steps = [..._steps]..[i] = s.copyWith(done: v ?? false);
                }),
              ),
              Expanded(
                child: Text(
                  s.title,
                  style: TextStyle(
                    decoration: s.done ? TextDecoration.lineThrough : null,
                    color: s.done ? c.textMuted : null,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Remove step',
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    setState(() => _steps = [..._steps]..removeAt(i)),
                icon: Icon(Icons.close, size: 16, color: c.textMuted),
              ),
            ],
          ),
        TextField(
          key: const ValueKey('todo-step-input'),
          controller: _step,
          textCapitalization: TextCapitalization.sentences,
          spellCheckConfiguration: AppSpellCheck.configuration,
          contextMenuBuilder: spellCheckMenu,
          onSubmitted: (_) => _addStep(),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Add a step and press Enter',
            prefixIcon: const Icon(Icons.add, size: 18),
            suffixIcon: IconButton(
              tooltip: 'Add step',
              onPressed: _addStep,
              icon: const Icon(Icons.keyboard_return, size: 16),
            ),
          ),
        ),
      ],
    );

    final header = Row(
      children: [
        Expanded(
          child: Text(
            widget.isNew
                ? (t.team ? 'New team to-do' : 'New to-do')
                : (t.team ? 'Team to-do' : 'To-do'),
            style: theme.textTheme.titleMedium,
          ),
        ),
        IconButton(
          key: const ValueKey('todo-edit-star'),
          tooltip: _starred ? 'Unstar' : 'Star (keeps it at the top)',
          onPressed: () => setState(() => _starred = !_starred),
          icon: Icon(
            _starred ? Icons.star : Icons.star_border,
            color: _starred ? c.warningFg : c.textMuted,
          ),
        ),
        if (_inPane)
          IconButton(
            key: const ValueKey('todo-pane-close'),
            tooltip: 'Close',
            onPressed: widget.onClose,
            icon: const Icon(Icons.close),
          ),
      ],
    );

    final fields = <Widget>[
      if (_draftRestored)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: DraftRestoredLine(
              keyPrefix: 'todo-draft',
              onDiscard: _discardDraft,
            ),
          ),
        ),
      if (t.fromName != null || t.team && t.changedBy != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            [
              if (t.fromName != null) 'From ${t.fromName}',
              if (t.team && t.doneBy != null) 'Done by ${t.doneBy}',
              if (t.team && t.changedBy != null)
                'Last changed by ${t.changedBy}',
            ].join(' · '),
            style: muted,
          ),
        ),
      AppField(
        'To-do',
        child: TextField(
          key: const ValueKey('todo-edit-field'),
          controller: _title,
          autofocus: !_inPane,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          spellCheckConfiguration: AppSpellCheck.configuration,
          contextMenuBuilder: spellCheckMenu,
          decoration: InputDecoration(counterText: '', errorText: _error),
          onSubmitted: (_) => _save(),
        ),
      ),
      const SizedBox(height: 10),
      AppField(
        'Notes',
        child: TextField(
          key: const ValueKey('todo-edit-notes'),
          controller: _notes,
          minLines: 2,
          maxLines: 6,
          maxLength: 2000,
          textCapitalization: TextCapitalization.sentences,
          spellCheckConfiguration: AppSpellCheck.configuration,
          contextMenuBuilder: spellCheckMenu,
          decoration: const InputDecoration(
            counterText: '',
            alignLabelWithHint: true,
          ),
        ),
      ),
      if (_clientKey != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: InputChip(
              key: const ValueKey('todo-edit-client'),
              avatar: const Icon(Icons.school_outlined, size: 16),
              label: Text(t.clientName ?? _clientKey!),
              tooltip: widget.isNew ? null : 'Open',
              onPressed: widget.isNew || _clientKey != t.clientKey
                  ? null
                  : () => openTodoClient(context, ref, t),
              onDeleted: () => setState(() => _clientKey = null),
              deleteButtonTooltipMessage: 'Unlink',
            ),
          ),
        ),
      section('When', dayRow),
      section('Deadline', dueRow),
      if (_due != null && _dueTime)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Icon(
                Icons.notifications_active_outlined,
                size: 14,
                color: c.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  todoRemindersOn(ref.watch(uiPrefProvider))
                      // Android shows it even with the app closed.
                      ? PhoneAlerts.enabled
                            ? 'You’ll get a reminder at '
                                  '${DateFormat('HH:mm').format(_due!)}.'
                            : 'You’ll get a reminder at '
                                  '${DateFormat('HH:mm').format(_due!)} while '
                                  'S&A Hub is open.'
                      : 'To-do reminders are off on this device '
                            '(Settings › Your account).',
                  key: const ValueKey('todo-reminder-note'),
                  style: muted,
                ),
              ),
            ],
          ),
        ),
      section('Repeat', repeatRow),
      section('Steps', steps),
      if (outputs.isNotEmpty)
        section(
          'Counts (sent with it to My week)',
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final o in outputs)
                SizedBox(
                  width: 150,
                  child: AppField(
                    o.label,
                    child: TextField(
                      key: ValueKey('todo-count-${o.key}'),
                      controller: _countControllers[o.key],
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: _inPane ? (_) => _rebuild() : null,
                      decoration: InputDecoration(isDense: true),
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];

    final leftActions = Wrap(
      children: [
        if (!widget.isNew)
          IconButton(
            key: const ValueKey('todo-edit-delete'),
            tooltip: 'Delete',
            onPressed: _delete,
            icon: Icon(Icons.delete_outline, color: theme.colorScheme.error),
          ),
        if (online && !t.team && !widget.isNew)
          IconButton(
            key: const ValueKey('todo-edit-give'),
            tooltip: 'Give to a colleague',
            onPressed: _give,
            icon: const Icon(Icons.person_add_alt),
          ),
      ],
    );

    if (_inPane) {
      final dirty = changed;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
              _save(),
          const SingleActivator(LogicalKeyboardKey.escape): widget.onClose!,
        },
        child: Container(
          key: const ValueKey('todo-pane'),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(Dt.rMd),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: header,
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: fields,
                  ),
                ),
              ),
              Divider(height: 1, color: c.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
                child: Row(
                  children: [
                    leftActions,
                    const Spacer(),
                    if (!dirty)
                      TrText(
                        'Saved',
                        key: const ValueKey('todo-pane-saved'),
                        style: muted,
                      ),
                    if (dirty) ...[
                      TextButton(
                        key: const ValueKey('todo-pane-undo'),
                        onPressed: () => setState(() {
                          _reset();
                          _error = null;
                        }),
                        child: const TrText('Undo changes'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        key: const ValueKey('todo-edit-save'),
                        onPressed: _save,
                        child: const TrText('Save'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            _save(),
      },
      child: AppDialog(
        scrollable: true,
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
        title: header,
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: fields,
          ),
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          leftActions,
          Wrap(
            spacing: 8,
            children: [
              DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
              FilledButton(
                key: const ValueKey('todo-edit-save'),
                onPressed: _save,
                child: Text(widget.isNew ? 'Add' : 'Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Gives a copy of [t] to a colleague the person picks.
Future<void> giveTodo(BuildContext context, WidgetRef ref, TodoItem t) async {
  final messenger = ScaffoldMessenger.of(context);
  final person = await showAppDialog<TodoPerson>(
    page: true,
    context: context,
    builder: (_) => const _PeoplePicker(),
  );
  if (person == null) return;
  try {
    await ref.read(todoListProvider.notifier).give(t, person);
    messenger.showSnackBar(
      SnackBar(content: Text('Sent to ${person.name}’s to-do list')),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(describeReportError(e))));
  }
}

/// Picks a colleague to give a to-do to.
class _PeoplePicker extends ConsumerStatefulWidget {
  const _PeoplePicker();

  @override
  ConsumerState<_PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends ConsumerState<_PeoplePicker> {
  List<TodoPerson>? _people;
  Object? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    ref
        .read(todoListProvider.notifier)
        .people()
        .then(
          (p) {
            if (mounted) setState(() => _people = p);
          },
          onError: (Object e) {
            if (mounted) setState(() => _error = e);
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Clarity.of(theme).textMuted,
    );
    final q = _query.toLowerCase();
    final people = [
      for (final p in _people ?? const <TodoPerson>[])
        if (q.isEmpty ||
            p.name.toLowerCase().contains(q) ||
            (p.department ?? '').toLowerCase().contains(q))
          p,
    ];
    return AppDialog(
      title: const TrText('Give to a colleague'),
      content: SizedBox(
        width: 420,
        height: 380,
        child: Column(
          children: [
            TrText(
              'A copy goes on their to-do list, marked as from you.',
              style: muted,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('todo-people-search'),
              autofocus: true,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Name or department',
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _error != null
                  ? EmptyMessage(
                      compact: true,
                      icon: Icons.cloud_off_outlined,
                      title: 'Your colleagues couldn’t be read',
                      text: describeReportError(_error!),
                      actions: [
                        AppButton(
                          'Try again',
                          onPressed: () {
                            setState(() => _error = null);
                            _load();
                          },
                        ),
                      ],
                    )
                  : _people == null
                  ? const AppLoading()
                  : people.isEmpty
                  ? const EmptyMessage(
                      compact: true,
                      icon: Icons.person_search_outlined,
                      title: 'No one by that name',
                    )
                  : ListView(
                      children: [
                        for (final p in people)
                          ListTile(
                            key: ValueKey('todo-person-${p.id}'),
                            dense: true,
                            leading: PersonFace(p.name),
                            title: Text(p.name),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (p.department case final d?) Text(d),
                                AwayLine(p.id),
                              ],
                            ),
                            onTap: () => Navigator.pop(context, p),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

/// The person's to-do choices: the end-of-day reminder and when done
/// items leave the list.
Future<void> showTodoSettings(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => const _TodoSettings(),
);

class _TodoSettings extends ConsumerWidget {
  const _TodoSettings();

  static String _time(int m) =>
      DateFormat('HH:mm').format(DateTime(2000, 1, 1, m ~/ 60, m % 60));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final p = ref.watch(todoPrefsProvider);
    final set = ref.read(todoPrefsProvider.notifier).set;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Clarity.of(theme).textMuted,
    );
    ChoiceChip chip(String key, String text, bool on, VoidCallback onTap) =>
        ChoiceChip(
          key: ValueKey(key),
          label: Text(text),
          selected: on,
          showCheckmark: false,
          onSelected: (_) => onTap(),
        );
    return AppDialog(
      title: const TrText('To-do settings'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrText('End-of-day reminder', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            TrText(
              'Offers to send what you finished to My week.',
              style: muted,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                chip(
                  'todo-reminder-off',
                  'Off',
                  p.reminderMinutes == null,
                  () => set(
                    TodoPrefs(
                      reminderMinutes: null,
                      clearAfterDays: p.clearAfterDays,
                    ),
                  ),
                ),
                for (final m in const [960, 990, 1020, 1050, 1080])
                  chip(
                    'todo-reminder-$m',
                    _time(m),
                    p.reminderMinutes == m,
                    () => set(
                      TodoPrefs(
                        reminderMinutes: m,
                        clearAfterDays: p.clearAfterDays,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            TrText('Clear done items', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            TrText('They stay in History either way.', style: muted),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (key, text, days) in const [
                  ('todo-clear-1', 'The next day', 1),
                  ('todo-clear-7', 'After a week', 7),
                  ('todo-clear-never', 'Never', null),
                ])
                  chip(
                    key,
                    text,
                    p.clearAfterDays == days,
                    () => set(
                      TodoPrefs(
                        reminderMinutes: p.reminderMinutes,
                        clearAfterDays: days,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const TrText('Done'),
        ),
      ],
    );
  }
}
