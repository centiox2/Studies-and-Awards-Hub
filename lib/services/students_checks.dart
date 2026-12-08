import 'students_service.dart';

// ---- Workload ---------------------------------------------------------------

/// One contact person's students, by stage.
class StudentWorkload {
  StudentWorkload(this.contact);

  /// The contact's name as Airtable has it; empty for "No contact person".
  final String contact;
  final Map<StudentStage, int> byStage = {
    for (final s in StudentStage.values) s: 0,
  };

  /// Still being worked on, with no note in [studentFollowUpDays] days.
  int quiet = 0;

  int get total => byStage.values.fold(0, (t, n) => t + n);

  /// In progress and on hold: who they're still working on.
  int get open => byStage[StudentStage.active]! + byStage[StudentStage.hold]!;
}

/// Students per contact person, by stage, busiest first (most still open);
/// those with no contact person come last. Finished students are left out.
List<StudentWorkload> studentWorkload(
  Iterable<Student> students,
  DateTime today,
) {
  final by = <String, StudentWorkload>{};
  for (final s in students) {
    if (s.finished) continue;
    final key = s.unassigned ? '' : s.contactName.toLowerCase();
    final w = by.putIfAbsent(
      key,
      () => StudentWorkload(s.unassigned ? '' : s.contactName),
    );
    w.byStage[s.stage] = w.byStage[s.stage]! + 1;
    if (needsFollowUp(s, today)) w.quiet++;
  }
  return by.values.toList()..sort((a, b) {
    if (a.contact.isEmpty != b.contact.isEmpty) {
      return a.contact.isEmpty ? 1 : -1;
    }
    final o = b.open.compareTo(a.open);
    if (o != 0) return o;
    final t = b.total.compareTo(a.total);
    return t != 0
        ? t
        : a.contact.toLowerCase().compareTo(b.contact.toLowerCase());
  });
}

// ---- Data check -------------------------------------------------------------

enum StudentIssueKind {
  /// A value with spaces at the start or end, or two spaces in a row.
  spaces('Extra spaces'),

  /// Two values in one column that are probably meant to be the same.
  lookAlike('Probably the same'),

  /// The same student listed more than once.
  duplicate('Listed twice'),

  /// A contact person no account goes by.
  noAccount('Contact person with no account'),

  /// A later step dated before an earlier one (a typo in a date).
  stepOrder('Steps out of order'),

  /// Granted, but the step before it has no date.
  missingStep('A step with no date'),

  /// The newest note (the first line) has no date, so the app can't tell
  /// when they were last followed up.
  undatedNote('Newest note has no date');

  const StudentIssueKind(this.label);
  final String label;
}

/// Something in the Airtable student tracker that's probably a mistake.
class StudentIssue {
  const StudentIssue(this.kind, this.column, this.title, this.students);
  final StudentIssueKind kind;

  /// The Airtable column it's in.
  final String column;

  /// What's wrong, in a line.
  final String title;

  /// The students it concerns.
  final List<Student> students;
}

String _shown(String v) => '“$v”';

/// Lower case, single spaces, no punctuation: for comparing.
String _plain(String v) => v
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// How many single-letter changes turn [a] into [b], up to [limit] + 1.
int _distance(String a, String b, int limit) {
  if ((a.length - b.length).abs() > limit) return limit + 1;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    var best = cur[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = [
        prev[j] + 1,
        cur[j - 1] + 1,
        prev[j - 1] + cost,
      ].reduce((x, y) => x < y ? x : y);
      if (cur[j] < best) best = cur[j];
    }
    if (best > limit) return limit + 1;
    prev = cur;
  }
  return prev[b.length];
}

/// [a] and [b] differ only where one has a number: "Offer 1" / "Offer 2"
/// are different steps, not a typo.
bool _numbersDiffer(String a, String b) {
  final na = RegExp(r'\d+').allMatches(a).map((m) => m[0]).join(',');
  final nb = RegExp(r'\d+').allMatches(b).map((m) => m[0]).join(',');
  return na != nb;
}

/// Two different spellings of one value: the same apart from capitals and
/// punctuation, or one letter apart in a word of five letters or more.
bool looksAlike(String a, String b) {
  if (a == b) return false;
  final pa = _plain(a), pb = _plain(b);
  if (pa.isEmpty || pb.isEmpty) return false;
  if (pa == pb) return true;
  if (_numbersDiffer(pa, pb)) return false;
  if (pa.length < 5 || pb.length < 5) return false;
  return _distance(pa, pb, 1) <= 1;
}

/// Likely mistakes in the tracker, for an admin to fix in Airtable:
/// values with stray spaces, two spellings of one status, department or
/// contact ("Whitney" and "Witney"), students listed twice, and contact
/// people no account goes by (the online database matched no account to
/// them, by name or by hand in Who sees what).
List<StudentIssue> studentDataIssues(
  List<Student> students, {
  List<StudentColumn> trackerColumns = const [],
}) {
  final issues = <StudentIssue>[];
  const columns = [
    Student.nameColumn,
    Student.statusColumn,
    Student.departmentColumn,
    Student.contactColumn,
  ];

  // Stray spaces, one issue per value.
  for (final col in columns) {
    final by = <String, List<Student>>{};
    for (final s in students) {
      final v = s.raw[col] ?? '';
      if (v.isEmpty) continue;
      if (v != v.trim() || v.contains(RegExp(r'\s{2,}'))) {
        by.putIfAbsent(v, () => []).add(s);
      }
    }
    for (final MapEntry(key: v, value: list) in by.entries) {
      final where = v.startsWith(RegExp(r'\s'))
          ? 'a space at the start'
          : RegExp(r'\s$').hasMatch(v)
          ? 'a space at the end'
          : 'two spaces in a row';
      issues.add(
        StudentIssue(
          StudentIssueKind.spaces,
          col,
          col == Student.nameColumn
              ? '${_shown(v.trim())} has $where'
              : '${_shown(v)} has $where',
          list,
        ),
      );
    }
  }

  // Two spellings of one value (not names: two people may be one letter
  // apart).
  for (final col in columns.skip(1)) {
    final by = <String, List<Student>>{};
    for (final s in students) {
      final v = switch (col) {
        Student.statusColumn => s.status,
        Student.departmentColumn => s.department,
        _ => s.unassigned || s.finished ? '' : s.contactName,
      };
      if (v.isNotEmpty) by.putIfAbsent(v, () => []).add(s);
    }
    final values = by.keys.toList()..sort();
    for (var i = 0; i < values.length; i++) {
      for (var j = i + 1; j < values.length; j++) {
        final a = values[i], b = values[j];
        if (!looksAlike(a, b)) continue;
        // The more common one first: it's probably the right one.
        final (x, y) = by[a]!.length >= by[b]!.length ? (a, b) : (b, a);
        issues.add(
          StudentIssue(
            StudentIssueKind.lookAlike,
            col,
            '${_shown(y)} (${by[y]!.length}) and ${_shown(x)} '
            '(${by[x]!.length})',
            [...by[y]!, ...by[x]!],
          ),
        );
      }
    }
  }

  // The same student more than once: the same name, whatever the order of
  // the words, capitals or punctuation.
  final byName = <String, List<Student>>{};
  for (final s in students) {
    final words = _plain(s.name).split(' ')..sort();
    final key = words.join(' ');
    if (key.isEmpty || s.name == '(no name)') continue;
    byName.putIfAbsent(key, () => []).add(s);
  }
  for (final list in byName.values) {
    if (list.length < 2) continue;
    issues.add(
      StudentIssue(
        StudentIssueKind.duplicate,
        Student.nameColumn,
        '${_shown(list.first.name)} is listed ${list.length} times',
        list,
      ),
    );
  }

  // Contact people no account goes by.
  final noAccount = <String, List<Student>>{};
  for (final s in students) {
    if (s.unassigned || s.finished || s.contactId != null) continue;
    noAccount.putIfAbsent(s.contactName, () => []).add(s);
  }
  for (final MapEntry(key: name, value: list) in noAccount.entries) {
    issues.add(
      StudentIssue(
        StudentIssueKind.noAccount,
        Student.contactColumn,
        '${_shown(name)} isn’t matched to an account',
        list,
      ),
    );
  }

  // Dates: steps that should come one after the other, when the tracker
  // has them (and their dates can be seen).
  final names = {for (final c in trackerColumns) c.name};
  const order = [
    ('Application date', 'Offer letter received'),
    ('Offer letter received', 'COE date'),
    ('COE date', 'Visa lodge date'),
  ];
  for (final (first, then) in order) {
    if (!names.contains(first) || !names.contains(then)) continue;
    final list = [
      for (final s in students)
        if (s.full &&
            s.date(first) != null &&
            s.date(then) != null &&
            s.date(then)!.isBefore(s.date(first)!))
          s,
    ];
    if (list.isNotEmpty) {
      issues.add(
        StudentIssue(
          StudentIssueKind.stepOrder,
          then,
          '${_shown(then)} is before ${_shown(first)}',
          list,
        ),
      );
    }
  }
  if (names.contains('Visa lodge date')) {
    final list = [
      for (final s in students)
        if (s.full &&
            s.stage == StudentStage.granted &&
            !s.finished &&
            s.date('Visa lodge date') == null)
          s,
    ];
    if (list.isNotEmpty) {
      issues.add(
        StudentIssue(
          StudentIssueKind.missingStep,
          'Visa lodge date',
          'Visa granted with no ${_shown('Visa lodge date')}',
          list,
        ),
      );
    }
  }
  // Notes: follow-ups are counted from the dates written in them.
  final undated = [
    for (final s in students)
      if ((s.full || s.fields.containsKey(Student.notesColumn)) &&
          !s.finished &&
          s.latestNoteUndated)
        s,
  ];
  if (undated.isNotEmpty) {
    issues.add(
      StudentIssue(
        StudentIssueKind.undatedNote,
        Student.notesColumn,
        'The first line of their notes has no date',
        undated,
      ),
    );
  }

  issues.sort((a, b) {
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : b.students.length.compareTo(a.students.length);
  });
  return issues;
}
