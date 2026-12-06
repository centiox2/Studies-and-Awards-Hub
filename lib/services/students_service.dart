import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/settings/users_section.dart' show describeAccountError;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';

/// A column of the Airtable STUDENT TRACKER.
class StudentColumn {
  const StudentColumn(this.name, this.type);
  final String name;

  /// Airtable's kind: checkbox, date, singleSelect, multilineText…
  final String type;

  bool get isCheck => type == 'checkbox';
  bool get isDate => type == 'date' || type == 'dateTime';
  bool get isNotes => type == 'multilineText' || type == 'richText';
}

/// One student, with what the signed-in person may see of them.
class Student {
  const Student({
    required this.id,
    required this.fields,
    required this.contactName,
    required this.contactId,
    required this.visa,
    required this.full,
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
  final Map<String, Object?> fields;

  /// The contact person's name in Airtable ("Tina" for "Visa (Tina)").
  final String contactName;

  /// Their account, when matched.
  final int? contactId;

  /// Their contact looks after them at the visa stage ("Visa (Tina)").
  final bool visa;

  /// Everything about them can be seen (theirs, or the person sees all).
  final bool full;

  String text(String column) => switch (fields[column]) {
    null => '',
    final List l => l.join(', '),
    final Map m => '${m['name'] ?? ''}',
    final v => '$v'.trim(),
  };

  bool checked(String column) => fields[column] == true;

  DateTime? date(String column) => DateTime.tryParse(text(column));

  String get name =>
      text(nameColumn).isEmpty ? '(no name)' : text(nameColumn).trim();
  String get status => text(statusColumn);
  String get department => text(departmentColumn);
  String get notes => text(notesColumn);

  /// "NO FURTHER TRACKING NEEDED": done with.
  bool get finished =>
      contactName.toUpperCase().startsWith('NO FURTHER TRACKING');

  /// Nobody looks after them yet.
  bool get unassigned =>
      contactName.isEmpty || contactName.toLowerCase() == 'unassigned';

  factory Student.fromJson(Map<String, Object?> j) => Student(
    id: '${j['id']}',
    fields: (j['fields'] as Map? ?? const {}).cast<String, Object?>(),
    contactName: '${j['contact_name'] ?? ''}'.trim(),
    contactId: (j['contact_id'] as num?)?.toInt(),
    visa: j['visa'] == true,
    full: j['full'] == true,
  );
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

/// Everything Student tracker opens with.
class StudentsData {
  const StudentsData({
    required this.columns,
    required this.shared,
    required this.me,
    required this.seesAll,
    required this.manages,
    required this.students,
    this.lastOkAt,
    this.lastError,
    this.callsThisMonth,
    this.people = const [],
    this.contacts = const [],
  });

  final List<StudentColumn> columns;

  /// Columns everyone sees, besides the basic four.
  final Set<String> shared;
  final int? me;
  final bool seesAll;

  /// May choose who sees what (the admin and managers).
  final bool manages;
  final List<Student> students;
  final DateTime? lastOkAt;
  final String? lastError;
  final int? callsThisMonth;
  final List<StudentViewer> people;
  final List<StudentContact> contacts;

  factory StudentsData.fromJson(Map<String, Object?> j) {
    List<Map<String, Object?>> rows(Object? v) => [
      for (final r in (v as List? ?? const []))
        (r as Map).cast<String, Object?>(),
    ];
    return StudentsData(
      columns: [
        for (final c in rows(j['columns']))
          StudentColumn('${c['name']}', '${c['type']}'),
      ],
      shared: {for (final s in (j['shared'] as List? ?? const [])) '$s'},
      me: (j['me'] as num?)?.toInt(),
      seesAll: j['sees_all'] == true,
      manages: j['manages'] == true,
      students: [for (final s in rows(j['students'])) Student.fromJson(s)],
      lastOkAt: DateTime.tryParse('${j['last_ok_at'] ?? ''}')?.toLocal(),
      lastError: j['last_error'] as String?,
      callsThisMonth: (j['calls_this_month'] as num?)?.toInt(),
      people: [for (final p in rows(j['people'])) StudentViewer.fromJson(p)],
      contacts: [
        for (final c in rows(j['contacts'])) StudentContact.fromJson(c),
      ],
    );
  }
}

/// The Airtable student tracker, read online as the signed-in person. The
/// online database decides what each person may see.
class StudentsService {
  StudentsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  Future<StudentsData> list() async => StudentsData.fromJson(
    ((await _call('students_list')) as Map).cast<String, Object?>(),
  );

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

  /// Reads from Airtable now. Returns how it went, in words.
  Future<String> syncNow({bool full = false}) async {
    final r = ((await _call('students_sync_now', {'p_full': full})) as Map)
        .cast<String, Object?>();
    if (r['skipped'] == 'budget') {
      return 'Not read: this month’s Airtable calls are nearly used up '
          '(${r['calls_this_month']} of 1000).';
    }
    if (r['error'] case final String e) return describeStudentsError(e);
    final read = r['read'] ?? 0;
    return full
        ? 'Read all $read students from Airtable.'
        : read == 0
        ? 'Up to date: nothing changed in Airtable.'
        : '$read student${read == 1 ? '' : 's'} updated from Airtable.';
  }
}

/// A short, plain message for something that didn't work.
String describeStudentsError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'no_access' =>
      'You don’t have access to Student tracker. Ask an admin to add it to '
          'your pages.',
    'airtable_token_rejected' =>
      'Airtable refused the connection (the token may have expired).',
    'airtable_not_found' =>
      'The STUDENT TRACKER table wasn’t found in Airtable.',
    'airtable_limit' => 'Airtable is busy. Try again in a minute.',
    _ when e is CloudException => describeAccountError(e),
    _ => 'Couldn’t reach Airtable ($code).',
  };
}

final studentsProvider = Provider<StudentsService>(
  (ref) => StudentsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);
