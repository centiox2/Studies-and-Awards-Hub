import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/students_service.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/detail_pane.dart' show isTouchDevice;
import '../../widgets/motion.dart';
import '../../services/spell_check.dart';

/// Changing a student from the app: what's written goes straight to the
/// Airtable tracker (the online database does the writing).

/// A select column's option chosen from a searchable list: a status, a
/// contact person. Null when nothing was chosen.
Future<String?> pickStudentChoice(
  BuildContext context, {
  required String title,
  required StudentColumn column,
  required String current,
  String hint = 'Search',
}) => showAppDialog<String>(
  context: context,
  builder: (_) =>
      _ChoiceDialog(title: title, column: column, current: current, hint: hint),
);

class _ChoiceDialog extends StatefulWidget {
  const _ChoiceDialog({
    required this.title,
    required this.column,
    required this.current,
    required this.hint,
  });

  final String title;
  final StudentColumn column;
  final String current;
  final String hint;

  @override
  State<_ChoiceDialog> createState() => _ChoiceDialogState();
}

class _ChoiceDialogState extends State<_ChoiceDialog> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final o in widget.column.choices.keys)
        if (q.isEmpty || o.toLowerCase().contains(q)) o,
    ];
    return AppDialog(
      key: const ValueKey('choice-dialog'),
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      content: SizedBox(
        width: 400,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('choice-search'),
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (shown.length == 1) Navigator.pop(context, shown.single);
              },
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: widget.hint,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Nothing matches.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final o = shown[i];
                        final chosen = o == widget.current;
                        return ListTile(
                          key: ValueKey('choice-$o'),
                          dense: true,
                          selected: chosen,
                          selectedTileColor: c.accentSoft,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(Dt.rSm),
                          ),
                          title: Align(
                            alignment: Alignment.centerLeft,
                            child: TagChip(
                              o,
                              AirtableTags.named(widget.column.choices[o], o),
                              wrap: true,
                            ),
                          ),
                          trailing: chosen
                              ? Icon(Icons.check, size: 18, color: c.accent)
                              : null,
                          onTap: () => Navigator.pop(context, o),
                        );
                      },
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

/// A value that can be changed: the tag with a small pencil, as one
/// button. Plain tag when it can't be changed.
class EditableTag extends StatelessWidget {
  const EditableTag({
    super.key,
    required this.child,
    required this.onEdit,
    required this.tooltip,
    this.busy = false,
  });

  final Widget child;
  final VoidCallback? onEdit;
  final String tooltip;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (onEdit == null) return child;
    final c = context.clarity;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: busy ? null : onEdit,
        borderRadius: BorderRadius.circular(Dt.rPill),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: child),
              const SizedBox(width: 6),
              busy
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.edit_outlined, size: 14, color: c.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A step's date chosen, or cleared.
sealed class StepPick {
  const StepPick();
}

class StepDay extends StepPick {
  const StepDay(this.day);
  final DateTime day;
}

class StepCleared extends StepPick {
  const StepCleared();
}

/// A date for [step], or "Clear" when it has one.
Future<StepPick?> pickStepDay(
  BuildContext context, {
  required String step,
  DateTime? current,
}) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (current != null) {
    // Has a date: change it or clear it.
    final choice = await showAppDialog<String>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('step-dialog'),
        title: Text(step),
        content: Text('Set on ${DateFormat('EEEE d MMMM y').format(current)}.'),
        actions: [
          TextButton(
            key: const ValueKey('step-clear'),
            onPressed: () => Navigator.pop(context, 'clear'),
            child: const Text('Clear the date'),
          ),
          DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
          FilledButton(
            key: const ValueKey('step-change'),
            onPressed: () => Navigator.pop(context, 'change'),
            child: const Text('Change date'),
          ),
        ],
      ),
    );
    if (choice == 'clear') return const StepCleared();
    if (choice != 'change' || !context.mounted) return null;
  }
  final picked = await showDatePicker(
    context: context,
    helpText: step,
    initialDate: current ?? today,
    // An old (or mistyped) date still opens, so it can be put right.
    firstDate: DateTime(
      current != null && current.year < today.year - 5
          ? current.year
          : today.year - 5,
    ),
    lastDate: DateTime(
      current != null && current.year > today.year + 3
          ? current.year
          : today.year + 3,
      12,
      31,
    ),
  );
  return picked == null ? null : StepDay(picked);
}

/// The student's steps as a timeline: each date column in the tracker's
/// order, reached ones with their date and how long after the last, the
/// next one marked. [onEdit] (their contact person and those who see
/// every student) sets or clears a step's date.
class StudentTimeline extends StatelessWidget {
  const StudentTimeline({
    super.key,
    required this.student,
    required this.steps,
    this.onEdit,
    this.busyStep,
  });

  final Student student;
  final List<StudentColumn> steps;
  final void Function(StudentColumn step)? onEdit;

  /// The step being saved.
  final String? busyStep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final days = [for (final col in steps) student.date(col.name)];
    final lastReached = days.lastIndexWhere((d) => d != null);
    // The next step: the first undated one after the last reached.
    final next = lastReached + 1 < steps.length && !student.finished
        ? lastReached + 1
        : -1;
    final fmt = DateFormat('d MMM y');
    return Column(
      key: const ValueKey('student-timeline'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, col) in steps.indexed)
          _TimelineRow(
            key: ValueKey('student-step-${col.name}'),
            first: i == 0,
            last: i == steps.length - 1,
            reached: days[i] != null,
            lineReached: i < lastReached,
            next: i == next,
            title: col.name,
            date: days[i] == null ? null : fmt.format(days[i]!),
            gap: () {
              final d = days[i];
              if (d == null) return null;
              // Days since the step before it with a date.
              for (var j = i - 1; j >= 0; j--) {
                final p = days[j];
                if (p == null) continue;
                final n = d.difference(p).inDays;
                if (n <= 0) return null;
                return '+$n ${n == 1 ? 'day' : 'days'}';
              }
              return null;
            }(),
            muted: muted,
            busy: busyStep == col.name,
            onEdit: onEdit == null ? null : () => onEdit!(col),
          ),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    super.key,
    required this.first,
    required this.last,
    required this.reached,
    required this.lineReached,
    required this.next,
    required this.title,
    required this.date,
    required this.gap,
    required this.muted,
    required this.busy,
    required this.onEdit,
  });

  final bool first, last, reached, lineReached, next, busy;
  final String title;
  final String? date, gap;
  final TextStyle? muted;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final touch = isTouchDevice;
    final dotColor = reached
        ? c.positiveFg
        : next
        ? c.accent
        : c.border;
    final row = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Container(
                  width: 2,
                  height: 9,
                  color: first
                      ? Colors.transparent
                      : (reached ? c.positiveFg : c.border).withValues(
                          alpha: reached ? .5 : 1,
                        ),
                ),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: reached ? dotColor : Colors.transparent,
                    border: Border.all(color: dotColor, width: 2),
                  ),
                  child: reached
                      ? Icon(Icons.check, size: 8, color: c.surface)
                      : null,
                ),
                Expanded(
                  child: Container(
                    width: 2,
                    color: last
                        ? Colors.transparent
                        : (lineReached ? c.positiveFg : c.border).withValues(
                            alpha: lineReached ? .5 : 1,
                          ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: reached || next ? null : c.textMuted,
                            fontWeight: next ? FontWeight.w600 : null,
                          ),
                        ),
                        if (next)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(Dt.rPill),
                            ),
                            child: Text(
                              'Next',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: c.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        date ?? 'Not yet',
                        style: date == null
                            ? muted
                            : Dt.tab(theme.textTheme.bodyMedium!),
                      ),
                      if (gap != null) Text(gap!, style: muted),
                    ],
                  ),
                  if (onEdit != null && (busy || !touch)) ...[
                    const SizedBox(width: 4),
                    SizedBox.square(
                      dimension: 28,
                      child: busy
                          ? const Padding(
                              padding: EdgeInsets.all(7),
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : IconButton(
                              key: ValueKey('student-step-edit-$title'),
                              tooltip: date == null
                                  ? 'Set the date'
                                  : 'Change or clear the date',
                              padding: EdgeInsets.zero,
                              iconSize: 15,
                              onPressed: onEdit,
                              icon: Icon(
                                date == null
                                    ? Icons.add_circle_outline
                                    : Icons.edit_calendar_outlined,
                                color: c.textMuted,
                              ),
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (onEdit == null || busy) return row;
    // Anywhere on the row; the small button is for the mouse.
    return InkWell(
      onTap: onEdit,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: touch
          ? ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: row,
            )
          : row,
    );
  }
}

/// A line to add at the top of the student's notes, saved to Airtable with
/// today's date and the writer's first name ("08/12/2026 Mary - …").
class StudentNoteComposer extends StatefulWidget {
  const StudentNoteComposer({
    super.key,
    required this.writer,
    required this.onAdd,
    this.autofocus = false,
  });

  final bool autofocus;

  /// The first name written after the date.
  final String writer;

  /// Saves it; returns whether it worked (the field is kept if not).
  final Future<bool> Function(String note) onAdd;

  @override
  State<StudentNoteComposer> createState() => _StudentNoteComposerState();
}

class _StudentNoteComposerState extends State<StudentNoteComposer> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final note = _text.text.trim();
    if (note.isEmpty || _busy) return;
    setState(() => _busy = true);
    final ok = await widget.onAdd(note);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final prefix =
        '${DateFormat('dd/MM/yyyy').format(DateTime.now())}'
        '${widget.writer.isEmpty ? '' : ' ${widget.writer}'}';
    return Container(
      key: const ValueKey('student-note-composer'),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // What it will start with: today's date and the writer.
          Row(
            children: [
              Container(
                key: const ValueKey('student-note-stamp'),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(Dt.rPill),
                ),
                child: Text(
                  prefix,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: c.accent,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _add,
            },
            child: TextField(
              key: const ValueKey('student-note-field'),
              controller: _text,
              focusNode: _focus,
              autofocus: widget.autofocus,
              enabled: !_busy,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                counterText: '',
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                hintText: 'What happened? Called, documents in, visa lodged…',
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.cloud_upload_outlined, size: 14, color: c.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Added at the top of their notes in Airtable',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('student-note-add'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _busy || _text.text.trim().isEmpty ? null : _add,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add, size: 16),
                label: const Text('Add note'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
