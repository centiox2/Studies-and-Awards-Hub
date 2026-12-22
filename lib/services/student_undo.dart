import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'change_history.dart';
import 'students_service.dart';

/// Gets ready to note a client's status or step-day change in Recent
/// changes, with what it was before (from the list on screen, read now).
/// Call what it returns once the change is saved online: one refused, or
/// waiting offline, isn't noted. Null when there's nothing to note. Notes
/// are added, never replaced, so they aren't undone; nor is the contact
/// person (Airtable writes visa contacts its own way, so going back can't
/// be done safely).
void Function()? studentChangeNote(
  Ref ref,
  String id, {
  required String name,
  String? status,
  Map<String, DateTime?>? steps,
}) {
  final student = ref
      .read(studentsCacheProvider)
      ?.students
      .where((s) => s.id == id)
      .firstOrNull;
  if (student == null) return null;
  final changes = <Map<String, Object?>>[];
  if (status != null) {
    final before = student.status;
    // An empty status can't be set again online: nothing to go back to.
    if (before.isNotEmpty && before != status) {
      changes.add({
        'column': Student.statusColumn,
        'before': before,
        'after': status,
      });
    }
  }
  for (final e in (steps ?? const <String, DateTime?>{}).entries) {
    final before = student.text(e.key);
    final after = e.value == null ? '' : _isoDay(e.value!);
    if (!_same(before, after)) {
      changes.add({'column': e.key, 'before': before, 'after': after});
    }
  }
  if (changes.isEmpty) return null;
  final first = changes.first;
  final title = changes.length > 1
      ? 'Changed $name’s steps'
      : first['column'] == Student.statusColumn
      ? 'Changed $name’s status'
      : 'Changed $name’s ${first['column']}';
  return () {
    try {
      ref
          .read(changeHistoryProvider.notifier)
          .record(
            area: ChangeArea.clients,
            kind: 'client.update',
            title: title,
            detail: [
              for (final c in changes)
                '${_shown(c['before'] as String)} → '
                    '${_shown(c['after'] as String)}',
            ].join(' · '),
            data: {'id': id, 'name': name, 'changes': changes},
          );
    } catch (_) {
      // The history is a convenience: the change itself is saved.
    }
  };
}

/// Puts a client's status or step days back, after checking Airtable
/// still has what this change set (fresh, not the list on screen).
Future<UndoOutcome> undoStudentChange(
  Ref ref,
  Map<String, Object?> data,
) async {
  final id = data['id'];
  final raw = data['changes'];
  if (id is! String || raw is! List || raw.isEmpty) return UndoOutcome.failed;
  final service = ref.read(studentsProvider);
  var now = (await service.read()).students
      .where((s) => s.id == id)
      .firstOrNull;
  // Finished students are only read when asked for.
  now ??= (await service.read(withFinished: true)).students
      .where((s) => s.id == id)
      .firstOrNull;
  if (now == null) return UndoOutcome.gone;
  String? status;
  final steps = <String, DateTime?>{};
  var alreadyBack = true;
  for (final c in raw) {
    if (c is! Map) return UndoOutcome.failed;
    final column = c['column'];
    final before = c['before'];
    final after = c['after'];
    if (column is! String || before is! String || after is! String) {
      return UndoOutcome.failed;
    }
    final current = column == Student.statusColumn
        ? now.status
        : now.text(column);
    if (!_same(current, before)) alreadyBack = false;
    if (_same(current, before)) continue;
    if (!_same(current, after)) return UndoOutcome.changedSince;
    if (column == Student.statusColumn) {
      status = before;
    } else {
      steps[column] = before.isEmpty ? null : DateTime.tryParse(before);
    }
  }
  if (alreadyBack) return UndoOutcome.gone;
  await service.update(id, status: status, steps: steps.isEmpty ? null : steps);
  // The list on screen shows it at once (finished ones too, if shown).
  final cached = ref.read(studentsCacheProvider);
  ref
      .read(studentsCacheProvider.notifier)
      .put(
        await service.read(
          since: cached,
          withFinished: cached?.withFinished ?? false,
        ),
      );
  return UndoOutcome.done;
}

/// The same value: the same day for dates ("2026-12-21" and
/// "2026-12-21T00:00:00.000Z"), else the same text.
bool _same(String a, String b) {
  if (a.trim() == b.trim()) return true;
  final da = DateTime.tryParse(a.trim());
  final db = DateTime.tryParse(b.trim());
  return da != null &&
      db != null &&
      da.year == db.year &&
      da.month == db.month &&
      da.day == db.day;
}

String _shown(String v) {
  if (v.isEmpty) return 'empty';
  final d = DateTime.tryParse(v);
  if (d == null) return v;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

String _isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
