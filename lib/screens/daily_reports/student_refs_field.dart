import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';

/// A student to pick: their name, and whether they're in Student tracker
/// (else Applications).
typedef StudentChoice = ({String name, bool tracker});

/// Whether a Student tracker read was started for suggestions (once per
/// run of the app; the page itself keeps it fresh after that).
bool _trackerAsked = false;

/// Everyone a task can be about, by name: students in Student tracker and
/// in Applications, for whoever may open each page. Reads Student tracker
/// when it hasn't been read on this device yet.
final studentChoicesProvider = Provider.autoDispose<List<StudentChoice>>((ref) {
  final tabs = ref.watch(availableAppTabsProvider);
  final out = <StudentChoice>[];
  final seen = <String>{};
  if (tabs.contains(AppTab.students)) {
    final data = ref.watch(studentsCacheProvider);
    if (data == null && !_trackerAsked) {
      _trackerAsked = true;
      final service = ref.read(studentsProvider);
      final cache = ref.read(studentsCacheProvider.notifier);
      Future(() async {
        try {
          cache.put(await service.read());
        } catch (_) {
          _trackerAsked = false;
        }
      });
    }
    for (final s in data?.students ?? const <Student>[]) {
      final n = s.name.trim();
      if (n.isNotEmpty && seen.add('t:${n.toLowerCase()}')) {
        out.add((name: n, tracker: true));
      }
    }
  }
  final user = ref.watch(currentUserProvider);
  if (user?.mayOpen(AppTab.applications.name) ?? true) {
    try {
      for (final a in ref.read(applicationRepositoryProvider).all()) {
        final n = a.student.trim();
        if (n.isNotEmpty && seen.add('a:${n.toLowerCase()}')) {
          out.add((name: n, tracker: false));
        }
      }
    } catch (_) {
      // No applications on this device.
    }
  }
  out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
});

/// The [choices] matching [query] (any part of the name; names starting
/// with it first), leaving out what's [chosen].
List<StudentChoice> matchStudents(
  List<StudentChoice> choices,
  String query, {
  TaskRefs chosen = const TaskRefs(),
  int limit = 8,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  bool taken(StudentChoice c) =>
      (c.tracker ? chosen.trackers : chosen.applications).contains(c.name);
  final starts = <StudentChoice>[];
  final inside = <StudentChoice>[];
  for (final c in choices) {
    if (taken(c)) continue;
    final n = c.name.toLowerCase();
    if (n.startsWith(q) ||
        n.split(RegExp(r'\s+')).any((w) => w.startsWith(q))) {
      starts.add(c);
    } else if (n.contains(q)) {
      inside.add(c);
    }
  }
  return [...starts, ...inside].take(limit).toList();
}

/// The students a task is about: a chip for each (Student tracker or
/// Applications), and a field to add more, suggesting names from both
/// pages as you type. A name that isn't on either is added as typed.
class StudentRefsField extends ConsumerStatefulWidget {
  const StudentRefsField({
    super.key,
    required this.refs,
    required this.onChanged,
    this.enabled = true,
    this.keyPrefix = 'student-refs',
    this.autofocus = false,
  });

  final TaskRefs refs;
  final ValueChanged<TaskRefs> onChanged;
  final bool enabled;

  /// The field is `<keyPrefix>-field`, each suggestion
  /// `<keyPrefix>-option-<name>`, each chip `<keyPrefix>-chip-<name>`.
  final String keyPrefix;
  final bool autofocus;

  @override
  ConsumerState<StudentRefsField> createState() => _StudentRefsFieldState();
}

class _StudentRefsFieldState extends ConsumerState<StudentRefsField> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add(StudentChoice c) {
    widget.onChanged(widget.refs.adding(c.name, tracker: c.tracker));
    _text.clear();
    _focus.requestFocus();
  }

  /// Enter: the first suggestion, else the name as typed (a Student
  /// tracker one when it's there, else as a student).
  void _submit(List<StudentChoice> choices) {
    final typed = _text.text.trim();
    if (typed.isEmpty) return;
    final exact = choices
        .where((c) => c.name.toLowerCase() == typed.toLowerCase())
        .firstOrNull;
    final first = matchStudents(choices, typed, chosen: widget.refs);
    _add(
      exact ?? (first.isNotEmpty ? first.first : (name: typed, tracker: true)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final choices = ref.watch(studentChoicesProvider);
    final refs = widget.refs;
    final chips = [
      for (final n in refs.trackers) (name: n, tracker: true),
      for (final n in refs.applications) (name: n, tracker: false),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (chips.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in chips)
                Tooltip(
                  message: s.tracker ? 'In Student tracker' : 'In Applications',
                  child: InputChip(
                    key: ValueKey('${widget.keyPrefix}-chip-${s.name}'),
                    avatar: Icon(
                      s.tracker
                          ? AppTab.students.icon
                          : AppTab.applications.icon,
                      size: 16,
                      color: c.textSecondary,
                    ),
                    label: Text(s.name),
                    labelStyle: theme.textTheme.bodyMedium?.copyWith(
                      color: c.text,
                      fontWeight: FontWeight.w500,
                    ),
                    backgroundColor: c.surface,
                    side: BorderSide(color: c.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dt.rPill),
                    ),
                    visualDensity: VisualDensity.compact,
                    onDeleted: widget.enabled
                        ? () => widget.onChanged(
                            refs.removing(s.name, tracker: s.tracker),
                          )
                        : null,
                    deleteButtonTooltipMessage: 'Remove ${s.name}',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (widget.enabled)
          RawAutocomplete<StudentChoice>(
            textEditingController: _text,
            focusNode: _focus,
            optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
            displayStringForOption: (o) => o.name,
            optionsBuilder: (value) =>
                matchStudents(choices, value.text, chosen: refs),
            onSelected: _add,
            fieldViewBuilder: (context, controller, focus, _) => TextField(
              key: ValueKey('${widget.keyPrefix}-field'),
              controller: controller,
              focusNode: focus,
              autofocus: widget.autofocus,
              maxLength: 90,
              textCapitalization: TextCapitalization.words,
              onSubmitted: (_) => _submit(choices),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: chips.isEmpty
                    ? 'Type a student’s name'
                    : 'Add another student',
                prefixIcon: Icon(Icons.person_search_outlined, size: 18),
              ),
            ),
            optionsViewBuilder: (context, onSelected, options) {
              final list = options.toList();
              return Align(
                alignment: AlignmentDirectional.topStart,
                child: Material(
                  key: ValueKey('${widget.keyPrefix}-options'),
                  color: c.surfaceRaised,
                  elevation: 6,
                  shadowColor: Colors.black.withValues(alpha: .25),
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: c.border),
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxHeight: 280,
                      maxWidth: 420,
                    ),
                    child: ListView.builder(
                      padding: const EdgeInsets.all(4),
                      shrinkWrap: true,
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final o = list[i];
                        final lit =
                            AutocompleteHighlightedOption.of(context) == i;
                        return InkWell(
                          key: ValueKey('${widget.keyPrefix}-option-${o.name}'),
                          borderRadius: BorderRadius.circular(Dt.rSm),
                          onTap: () => onSelected(o),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: lit ? c.selectedBg : null,
                              borderRadius: BorderRadius.circular(Dt.rSm),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  o.tracker
                                      ? AppTab.students.icon
                                      : AppTab.applications.icon,
                                  size: 17,
                                  color: c.textSecondary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    o.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  o.tracker
                                      ? 'Student tracker'
                                      : 'Applications',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: c.textMuted,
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
          )
        else if (chips.isEmpty)
          Text(
            'None',
            style: theme.textTheme.bodyLarge?.copyWith(color: c.textMuted),
          ),
      ],
    );
  }
}
