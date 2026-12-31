import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/settings/users_section.dart' show describeAccountError;
import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'error_reporter.dart';

/// A column of the Airtable STUDENT TRACKER.
class StudentColumn {
  const StudentColumn(this.name, this.type, {this.choices = const {}});
  final String name;

  /// Airtable's kind: checkbox, date, singleSelect, multilineText…
  final String type;

  /// A select column's options and their Airtable colour ("blueLight2").
  final Map<String, String> choices;

  bool get isCheck => type == 'checkbox';
  bool get isDate => type == 'date' || type == 'dateTime';
  bool get isNotes => type == 'multilineText' || type == 'richText';

  factory StudentColumn.fromJson(Map<String, Object?> j) => StudentColumn(
    '${j['name']}',
    '${j['type']}',
    choices: {
      for (final c in (j['choices'] as List? ?? const []))
        if (c is Map && c['name'] != null)
          '${c['name']}': '${c['color'] ?? ''}',
    },
  );
}

/// Where a student is, from their status: the four groups the page counts.
enum StudentStage {
  active('In progress', 'Ongoing, awaiting or resuming'),
  hold('On hold', 'On hold, undecided or unreachable'),
  granted('Visa granted', 'Visa granted or enrolled'),
  closed('Stopped', 'Refunded, withdrawn or visa denied');

  const StudentStage(this.label, this.caption);
  final String label;
  final String caption;

  static StudentStage of(String status) {
    final s = status.toLowerCase();
    if (s.contains('granted') || s.contains('enrolled')) return granted;
    if (s.contains('refund') ||
        s.contains('withdr') ||
        s.contains('drop') ||
        s.contains('denied')) {
      return closed;
    }
    if (s.contains('hold') ||
        s.contains('undecided') ||
        s.contains('not decided') ||
        s.contains('unreachable')) {
      return hold;
    }
    return active;
  }
}

/// One student, with what the signed-in person may see of them.
class Student {
  Student({
    required this.id,
    required this.name,
    required this.status,
    required this.department,
    required this.contactName,
    required this.contactId,
    required this.visa,
    required this.full,
    this.fields = const {},
    this.raw = const {},
    this.noteDay,
  });

  static const nameColumn = 'Student Name';
  static const contactColumn = 'POC';
  static const departmentColumn = 'Assigned department';
  static const statusColumn = 'Status';
  static const notesColumn = 'Notes';

  /// The four everyone sees.
  static const basic = {
    nameColumn,
    contactColumn,
    departmentColumn,
    statusColumn,
  };

  final String id;
  final String name;
  final String status;
  final String department;

  /// The contact person's name in Airtable ("Tori" for "Visa (Tori)").
  final String contactName;

  /// Their account, when matched.
  final int? contactId;

  /// Their contact looks after them at the visa stage ("Visa (Tori)").
  final bool visa;

  /// Everything about them can be seen (theirs, or the person sees all).
  final bool full;

  /// The other columns this person may see. Notes hold only their latest
  /// entry here; [StudentsService.notes] has the whole notes.
  final Map<String, Object?> fields;

  /// The newest date written at the start of any line of their notes, as
  /// the online database read the whole notes (the list has only the
  /// first line). Null when it hasn't said, or there's none.
  final DateTime? noteDay;

  /// Name, status, department and contact exactly as Airtable has them
  /// (spaces and all), keyed by [nameColumn] etc.: for the data check.
  final Map<String, String> raw;

  /// The contact as Airtable writes it ("Visa (Tori)"), for its colour.
  String get poc => visa ? 'Visa ($contactName)' : contactName;

  String text(String column) => switch (fields[column]) {
    null => '',
    final List l => l.join(', '),
    final Map m => '${m['name'] ?? ''}',
    final v => '$v'.trim(),
  };

  bool checked(String column) => fields[column] == true;

  /// A date column's date, read once (charts ask for every student's
  /// dates many times).
  DateTime? date(String column) =>
      _dates.putIfAbsent(column, () => DateTime.tryParse(text(column)));
  final _dates = <String, DateTime?>{};

  /// A date column's day as a number, 20261125, read once and without
  /// making a DateTime (which looks up the time zone, slow over hundreds
  /// of students and many columns). Null when empty or not a date.
  int? day(String column) => _days.putIfAbsent(column, () {
    final m = _isoDay.firstMatch(text(column));
    if (m == null) return null;
    final mo = int.parse(m[2]!), d = int.parse(m[3]!);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    return int.parse(m[1]!) * 10000 + mo * 100 + d;
  });
  final _days = <String, int?>{};
  static final _isoDay = RegExp(r'^\s*(\d{4})-(\d{2})-(\d{2})');

  /// The newest notes entry ("25/11/2026 Yuri - …").
  String get latestNote => text(notesColumn);

  /// "NO FURTHER TRACKING NEEDED": done with.
  bool get finished =>
      contactName.toUpperCase().startsWith('NO FURTHER TRACKING');

  /// Nobody looks after them yet.
  bool get unassigned =>
      contactName.isEmpty || contactName.toLowerCase() == 'unassigned';

  late final StudentStage stage = StudentStage.of(status);

  /// Lower-case text searched by the search box.
  late final String searchText = [
    name,
    status,
    department,
    contactName,
    latestNote,
  ].join(' ').toLowerCase();

  /// The date of the newest note: updates are written in the notes with
  /// their date ("25/11/2026 Yuri - visa lodged"), day/month/year at or
  /// near a line's start (after a name, say), or 2026-11-25. Every line is
  /// checked online ([noteDay]), so an undated first line doesn't hide a
  /// dated one under it; the first line's own date counts too.
  late final DateTime? noteDate = () {
    final first = _noteDate?.$1, all = noteDay;
    if (first == null) return all;
    if (all == null) return first;
    return all.isAfter(first) ? all : first;
  }();

  /// The first line has no date, though there are notes.
  bool get latestNoteUndated =>
      latestNote.trim().isNotEmpty && _noteDate == null;

  /// What the newest entry says, without its date.
  late final String noteText = () {
    final m = _noteDate;
    if (m == null) return latestNote.trim();
    final rest = latestNote.replaceRange(m.$2, m.$3, '').trim();
    return rest.replaceFirst(RegExp(r'^[\s:,;–—-]+'), '').trim();
  }();

  /// The date and where it sits in [latestNote].
  late final (DateTime, int, int)? _noteDate = () {
    final head = latestNote.length > 60
        ? latestNote.substring(0, 60)
        : latestNote;
    final iso = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(head);
    final dmy = RegExp(
      r'(?<!\d)(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})(?!\d)',
    ).firstMatch(head);
    final m = dmy ?? iso;
    if (m == null) return null;
    final int d, mo;
    var y = 0;
    if (identical(m, dmy)) {
      d = int.parse(m.group(1)!);
      mo = int.parse(m.group(2)!);
      y = int.parse(m.group(3)!);
    } else {
      y = int.parse(m.group(1)!);
      mo = int.parse(m.group(2)!);
      d = int.parse(m.group(3)!);
    }
    if (y < 100) y += 2000;
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    return (DateTime(y, mo, d), m.start, m.end);
  }();

  factory Student.fromJson(Map<String, Object?> j) => Student(
    id: '${j['id']}',
    name: '${j['n'] ?? ''}'.trim().isEmpty ? '(no name)' : '${j['n']}'.trim(),
    status: '${j['s'] ?? ''}'.trim(),
    department: '${j['d'] ?? ''}'.trim(),
    contactName: '${j['c'] ?? ''}'.trim(),
    contactId: (j['u'] as num?)?.toInt(),
    visa: j['v'] == 1 || j['v'] == true,
    full: j['f'] == 1 || j['f'] == true,
    fields: (j['x'] as Map? ?? const {}).cast<String, Object?>(),
    noteDay: switch (j['nd']) {
      final String d => DateTime.tryParse(d),
      _ => null,
    },
    raw: {
      nameColumn: '${j['n'] ?? ''}',
      statusColumn: '${j['s'] ?? ''}',
      departmentColumn: '${j['d'] ?? ''}',
      contactColumn: '${j['c'] ?? ''}',
    },
  );
}

/// Something that happened for a student: a dated note (updates are
/// written in the notes) or a step's date in the tracker.
typedef StudentUpdate = ({
  Student student,
  DateTime at,

  /// The step's column; null for a note.
  String? step,

  /// The note's words (a step's is its column).
  String text,
});

/// [d]'s day as a number: 20261125.
int dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

/// A [dayKey] back as a date.
DateTime dayOf(int key) => DateTime(key ~/ 10000, key ~/ 100 % 100, key % 100);

/// What happened for [students] from [since] to [today], newest first:
/// each one's newest dated note and every step dated in that time.
List<StudentUpdate> studentUpdates(
  List<Student> students,
  List<StudentColumn> columns, {
  required DateTime since,
  required DateTime today,
}) {
  final from = dayKey(since), to = dayKey(today);
  final dates = [
    for (final c in columns)
      if (c.isDate) c.name,
  ];
  final out = <StudentUpdate>[];
  for (final s in students) {
    final n = s.noteDate;
    if (n != null) {
      final k = dayKey(n);
      if (k >= from && k <= to) {
        out.add((student: s, at: n, step: null, text: s.noteText));
      }
    }
    for (final name in dates) {
      final k = s.day(name);
      if (k == null || k < from || k > to) continue;
      out.add((student: s, at: dayOf(k), step: name, text: name));
    }
  }
  out.sort((a, b) {
    final byDay = b.at.compareTo(a.at);
    if (byDay != 0) return byDay;
    // The same day: steps before notes, then by name.
    if ((a.step == null) != (b.step == null)) return a.step == null ? 1 : -1;
    return a.student.name.compareTo(b.student.name);
  });
  return out;
}

/// How long without a dated note before a student needs a follow-up.
const studentFollowUpDays = 30;

/// Students still being worked on whose newest note is older than
/// [studentFollowUpDays] (or has no date).
bool needsFollowUp(Student s, DateTime today) {
  if (s.finished || s.stage == StudentStage.granted) return false;
  if (s.stage == StudentStage.closed) return false;
  final d = s.noteDate;
  return d == null || today.difference(d).inDays > studentFollowUpDays;
}

/// The furthest milestone reached: the last date column with a date.
(String, DateTime)? latestStudentStep(Student s, List<StudentColumn> columns) {
  (String, DateTime)? last;
  for (final col in columns) {
    if (!col.isDate) continue;
    final d = s.date(col.name);
    if (d != null) last = (col.name, d);
  }
  return last;
}

/// Someone who may be allowed to see every student.
class StudentViewer {
  const StudentViewer({
    required this.id,
    required this.name,
    required this.role,
    required this.access,
    required this.seesAll,
  });
  final int id;
  final String name;
  final String role;
  final String access;
  final bool seesAll;

  /// Admins, directors and managers always see everything.
  bool get always =>
      role == 'admin' || role == 'director' || access == 'manager';

  factory StudentViewer.fromJson(Map<String, Object?> j) => StudentViewer(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    role: '${j['role'] ?? ''}',
    access: '${j['access'] ?? ''}',
    seesAll: j['sees_all'] == true,
  );
}

/// A contact name from Airtable and the account it's matched to.
class StudentContact {
  const StudentContact({
    required this.name,
    required this.students,
    required this.userId,
    required this.byHand,
  });
  final String name;
  final int students;
  final int? userId;

  /// Matched by an admin or manager rather than by the name.
  final bool byHand;

  factory StudentContact.fromJson(Map<String, Object?> j) => StudentContact(
    name: '${j['name'] ?? ''}',
    students: (j['students'] as num?)?.toInt() ?? 0,
    userId: (j['user_id'] as num?)?.toInt(),
    byHand: j['by_hand'] == true,
  );
}

/// Who sees what: for the admin and managers.
class StudentsAccess {
  const StudentsAccess({
    required this.people,
    required this.contacts,
    this.callsThisMonth,
  });
  final List<StudentViewer> people;
  final List<StudentContact> contacts;
  final int? callsThisMonth;
}

List<Map<String, Object?>> _rows(Object? v) => [
  for (final r in (v as List? ?? const [])) (r as Map).cast<String, Object?>(),
];

/// Everything Student tracker opens with.
class StudentsData {
  StudentsData({
    required this.columns,
    required this.shared,
    required this.me,
    required this.seesAll,
    required this.manages,
    required this.students,
    this.version,
    this.withFinished = false,
    this.finished = 0,
    this.finishedMine = 0,
    this.lastOkAt,
    this.lastError,
    this.callsThisMonth,
    this.airtablePath,
    this.tableId,
    this.ownTable = false,
  });

  final List<StudentColumn> columns;

  /// Columns everyone sees, besides the basic four.
  final Set<String> shared;
  final int? me;
  final bool seesAll;

  /// May choose who sees what (the admin and managers).
  final bool manages;
  final List<Student> students;

  /// What the online database sent; sent back to ask "anything new?".
  final String? version;

  /// [students] includes the finished ones.
  final bool withFinished;

  /// How many are finished (all, and the signed-in person's).
  final int finished;
  final int finishedMine;
  final DateTime? lastOkAt;
  final String? lastError;
  final int? callsThisMonth;

  /// Where the tracker is in Airtable ("appX/tblY/viwZ"), to open a
  /// student's record there.
  final String? airtablePath;

  /// The app's own table the tracker is filled from (Tables); null with an
  /// online database from before that.
  final int? tableId;

  /// That table is the app's own: Airtable has nothing to do with it.
  final bool ownTable;

  /// Whether a student's record can be opened, and what to call that.
  bool recordOpens(Student s) => tableId != null || airtableUrl(s) != null;
  String get recordLabel =>
      tableId != null ? 'Open the record' : 'Open in Airtable';

  static final _airtablePath = RegExp(
    r'^app[A-Za-z0-9]+/tbl[A-Za-z0-9]+(/viw[A-Za-z0-9]+)?$',
  );

  /// The student's record in Airtable, where it can be changed; null when
  /// the online database hasn't said where the tracker is.
  Uri? airtableUrl(Student s) {
    final path = airtablePath;
    if (path == null || !_airtablePath.hasMatch(path)) return null;
    if (!RegExp(r'^rec[A-Za-z0-9]+$').hasMatch(s.id)) return null;
    return Uri.https('airtable.com', '/$path/${s.id}');
  }

  /// No note in [studentFollowUpDays] days, as far as the signed-in person
  /// can tell (their notes are seen: else there's nothing to go by).
  bool quiet(Student s, DateTime today) =>
      (s.full || shared.contains(Student.notesColumn)) &&
      needsFollowUp(s, today);

  late final Map<String, StudentColumn> columnByName = {
    for (final c in columns) c.name: c,
  };

  /// The signed-in person's students.
  late final List<Student> mine = [
    for (final s in students)
      if (me != null && s.contactId == me) s,
  ];

  /// The same students, newer details about the last read.
  StudentsData withMeta(Map<String, Object?> j) => StudentsData(
    columns: columns,
    shared: shared,
    me: me,
    seesAll: seesAll,
    manages: manages,
    students: students,
    version: version,
    withFinished: withFinished,
    finished: finished,
    finishedMine: finishedMine,
    lastOkAt: DateTime.tryParse('${j['last_ok_at'] ?? ''}')?.toLocal(),
    lastError: j['last_error'] as String?,
    callsThisMonth: (j['calls_this_month'] as num?)?.toInt(),
    airtablePath: j['airtable'] as String? ?? airtablePath,
    tableId: _tableId(j) ?? tableId,
    ownTable: j.containsKey('table') ? _ownTable(j) : ownTable,
  );

  factory StudentsData.fromJson(Map<String, Object?> j) => StudentsData(
    columns: [for (final c in _rows(j['columns'])) StudentColumn.fromJson(c)],
    shared: {for (final s in (j['shared'] as List? ?? const [])) '$s'},
    me: (j['me'] as num?)?.toInt(),
    seesAll: j['sees_all'] == true,
    manages: j['manages'] == true,
    students: [for (final s in _rows(j['students'])) Student.fromJson(s)],
    version: j['version'] as String?,
    withFinished: j['with_finished'] == true,
    finished: (j['finished'] as num?)?.toInt() ?? 0,
    finishedMine: (j['finished_mine'] as num?)?.toInt() ?? 0,
    lastOkAt: DateTime.tryParse('${j['last_ok_at'] ?? ''}')?.toLocal(),
    lastError: j['last_error'] as String?,
    callsThisMonth: (j['calls_this_month'] as num?)?.toInt(),
    airtablePath: j['airtable'] as String?,
    tableId: _tableId(j),
    ownTable: _ownTable(j),
  );

  static int? _tableId(Map<String, Object?> j) =>
      ((j['table'] as Map?)?['id'] as num?)?.toInt();
  static bool _ownTable(Map<String, Object?> j) =>
      (j['table'] as Map?)?['source'] == 'app';
}

/// The Airtable student tracker, read online as the signed-in person. The
/// online database decides what each person may see.
class StudentsService {
  StudentsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// Calls [name] online as it is (for edits sent later from the queue).
  Future<Object?> call(String name, Map<String, Object?> params) =>
      _call(name, params);

  /// The students. With [since] (what was read before), an unchanged
  /// tracker comes back as [since] with only its details refreshed.
  Future<StudentsData> read({
    StudentsData? since,
    bool withFinished = false,
  }) async {
    final j = ((await _call('students_read', {
      'p_version': since?.withFinished == withFinished ? since?.version : null,
      'p_finished': withFinished,
    })) as Map).cast<String, Object?>();
    if (j['unchanged'] == true && since != null) return since.withMeta(j);
    return StudentsData.fromJson(j);
  }

  /// One student's whole notes (column -> text), when they may be seen.
  Future<Map<String, String>> notes(String id) async {
    final j = await _call('students_notes', {'p_id': id});
    return {
      for (final e in (j as Map? ?? const {}).entries)
        '${e.key}': '${e.value ?? ''}',
    };
  }

  /// Who sees every student, and the contact names (the admin, managers).
  Future<StudentsAccess> access() async {
    final j = ((await _call('students_access')) as Map).cast<String, Object?>();
    return StudentsAccess(
      people: [for (final p in _rows(j['people'])) StudentViewer.fromJson(p)],
      contacts: [
        for (final c in _rows(j['contacts'])) StudentContact.fromJson(c),
      ],
      callsThisMonth: (j['calls_this_month'] as num?)?.toInt(),
    );
  }

  /// Columns everyone sees, who sees every student, and contact names
  /// matched by hand (user id; null for nobody; "auto" to match by name).
  Future<void> saveSettings({
    required Set<String> shared,
    required Map<int, bool> seesAll,
    required Map<String, Object?> contacts,
  }) => _call('students_settings_save', {
    'p_shared': shared.toList(),
    'p_people': [
      for (final e in seesAll.entries) {'id': e.key, 'sees_all': e.value},
    ],
    'p_contacts': [
      for (final e in contacts.entries) {'name': e.key, 'user_id': e.value},
    ],
  });

  /// Changes [id]: [note] is added at the top of their notes
  /// with today's date and the signed-in person's first name; [status] and
  /// [contact] are options of those columns; [steps] are date columns'
  /// days (null clears one). Returns their notes as they are now.
  Future<String?> update(
    String id, {
    String? note,
    String? status,
    String? contact,
    Map<String, DateTime?>? steps,
  }) async {
    final j = await _call(
      'students_update',
      updateParams(
        id,
        note: note,
        status: status,
        contact: contact,
        steps: steps,
      ),
    );
    return (j as Map?)?['notes'] as String?;
  }

  /// What [update] sends.
  static Map<String, Object?> updateParams(
    String id, {
    String? note,
    String? status,
    String? contact,
    Map<String, DateTime?>? steps,
  }) => {
    'p_id': id,
    'p_note': ?note,
    'p_status': ?status,
    'p_contact': ?contact,
    if (steps != null && steps.isNotEmpty)
      'p_steps': {
        for (final e in steps.entries)
          e.key: e.value == null ? null : _isoDay(e.value!),
      },
  };

  /// A new contact person for several students at once (the admin and
  /// managers; up to 100). Returns how many changed.
  Future<int> reassign(Iterable<String> ids, String contact) async {
    final j = await _call('students_reassign', {
      'p_ids': ids.toList(),
      'p_contact': contact,
    });
    return ((j as Map?)?['changed'] as num?)?.toInt() ?? 0;
  }

  /// Applications linked to a student by hand: application key -> the
  /// student's id, or null for "not the student with the same name".
  Future<Map<String, String?>> links() async =>
      _linksOf(await _call('student_links'));

  /// Links [appKey] to [studentId]; with null, marks the same-name student
  /// as not theirs; with [clear], goes back to matching by name.
  Future<Map<String, String?>> setLink(
    String appKey,
    String? studentId, {
    bool clear = false,
  }) async => _linksOf(
    await _call('student_link_set', {
      'p_app': appKey,
      'p_rec': studentId,
      'p_clear': clear,
    }),
  );

  static Map<String, String?> _linksOf(Object? j) => {
    for (final e in (j as Map? ?? const {}).entries)
      '${e.key}': e.value as String?,
  };

  static String _isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Reads what's new now. Returns how it went, in words.
  Future<String> syncNow({bool full = false}) async {
    final r = ((await _call('students_sync_now', {'p_full': full})) as Map)
        .cast<String, Object?>();
    if (r['skipped'] == 'budget') {
      return 'Not read: this month’s Airtable calls are nearly used up '
          '(${r['calls_this_month']} of 100,000).';
    }
    if (r['error'] case final String e) return describeStudentsError(e);
    final read = r['read'] ?? 0;
    if (r['tables'] == true) {
      return full || read == 0
          ? 'Up to date.'
          : '$read student${read == 1 ? '' : 's'} updated.';
    }
    return full
        ? 'Read all $read students from Airtable.'
        : read == 0
        ? 'Up to date: nothing changed in Airtable.'
        : '$read student${read == 1 ? '' : 's'} updated from Airtable.';
  }
}

/// A short, plain message for something that didn't work.
String describeStudentsError(Object e) {
  ErrorReporter.shown('students', e);
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'no_access' =>
      'You don’t have access to Students. Ask an admin to add it to '
          'your pages.',
    'airtable_token_rejected' =>
      'Airtable refused the connection (the token may have expired).',
    'airtable_not_found' =>
      'The STUDENT TRACKER table wasn’t found in Airtable.',
    'airtable_limit' => 'Airtable is busy. Try again in a minute.',
    'airtable_sync_failed' ||
    'airtable_unreachable' => 'Airtable didn’t answer. Try again in a minute.',
    'airtable_unsure' =>
      'Airtable took too long to answer, so this may or may not be saved. '
          'Look again in two minutes before you try again.',
    'airtable_empty' =>
      'The students’ table came up empty, so the last good list is kept.',
    'tracker_table_missing' =>
      'The students’ table was put away on Tables. An admin can bring it '
          'back there.',
    'unknown_student' =>
      'That student isn’t in the table any more. Refresh to see the list '
          'as it is now.',
    'airtable_write_denied' =>
      'Airtable didn’t allow the change: the app’s Airtable token can read '
          'but not write. An admin can add the data.records:write scope to '
          'it in Airtable (Developer hub → Personal access tokens).',
    'airtable_bad_value' =>
      'Airtable didn’t accept that value. Refresh and try again.',
    'airtable_budget' =>
      'This month’s Airtable calls are nearly used up. Try again next month '
          'or change it in Airtable.',
    'not_allowed' =>
      'Only their contact person, managers and anyone who sees every '
          'student can change this student.',
    'bad_status' ||
    'bad_contact' => 'That option isn’t there any more. Refresh and try again.',
    'note_too_long' => 'Keep a note under 1,000 characters.',
    'too_many' => 'Choose up to 100 students at a time.',
    _ when e is CloudException => describeAccountError(e),
    // (Its code is in the log.)
    _ => 'The students couldn’t be reached. Check the internet and try again.',
  };
}

final studentsProvider = Provider<StudentsService>(
  (ref) => StudentsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// Applications linked to a student by hand (application key -> student
/// id, or null for "not the same-name student"), read once while the app
/// is open; null until read.
final studentLinksProvider =
    NotifierProvider<StudentLinksNotifier, Map<String, String?>?>(
      StudentLinksNotifier.new,
    );

class StudentLinksNotifier extends Notifier<Map<String, String?>?> {
  bool _loading = false;
  int? _loadingFor;

  @override
  Map<String, String?>? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  /// Reads them when not read yet (quietly: matching by name still works
  /// without them).
  Future<void> ensure() async {
    final who = ref.read(currentUserProvider)?.id;
    if (state != null || (_loading && _loadingFor == who)) return;
    _loading = true;
    _loadingFor = who;
    bool same() => ref.mounted && ref.read(currentUserProvider)?.id == who;
    try {
      final links = await ref.read(studentsProvider).links();
      // Someone else signed in meanwhile: they read their own.
      if (same()) state = links;
    } catch (_) {
      // Left unread; names still match.
    } finally {
      if (_loadingFor == who) _loading = false;
    }
  }

  Future<void> set(
    String appKey,
    String? studentId, {
    bool clear = false,
  }) async {
    final who = ref.read(currentUserProvider)?.id;
    final links = await ref
        .read(studentsProvider)
        .setLink(appKey, studentId, clear: clear);
    if (ref.mounted && ref.read(currentUserProvider)?.id == who) state = links;
  }
}

/// What Student tracker is asked to show when it opens: My students with
/// no note in 30 days, and perhaps one of them.
class StudentsFocus {
  const StudentsFocus({this.followUps = false, this.studentId});
  final bool followUps;
  final String? studentId;
}

final studentsFocusProvider =
    NotifierProvider<StudentsFocusNotifier, StudentsFocus?>(
      StudentsFocusNotifier.new,
    );

class StudentsFocusNotifier extends Notifier<StudentsFocus?> {
  @override
  StudentsFocus? build() => null;

  void request(StudentsFocus f) => state = f;
  void done() => state = null;
}

/// The last students read, kept while the app is open so the page opens
/// straight away (then asks whether anything changed). Only in memory, and
/// forgotten when someone else signs in.
final studentsCacheProvider = NotifierProvider<StudentsCache, StudentsData?>(
  StudentsCache.new,
);

class StudentsCache extends Notifier<StudentsData?> {
  @override
  StudentsData? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  void put(StudentsData? data) => state = data;

  /// Keeps what [service] reads, unless someone else has signed in
  /// meanwhile (they read their own). [withFinished]: those done with too.
  Future<void> load(
    StudentsService service, {
    bool withFinished = false,
  }) async {
    int? user() => ref.read(currentUserProvider)?.id;
    final who = user();
    final data = await service.read(withFinished: withFinished);
    if (ref.mounted && user() == who) state = data;
  }
}
