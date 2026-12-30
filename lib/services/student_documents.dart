import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'error_reporter.dart';
import 'students_service.dart' show describeStudentsError;

/// What kind of document a client's expiry date is for.
enum DocKind {
  passport('passport', 'Passport', Icons.badge_outlined),
  visa('visa', 'Visa', Icons.flight_takeoff),
  offerLetter('offer_letter', 'Offer letter', Icons.mark_email_read_outlined),
  coe('coe', 'COE', Icons.school_outlined),
  other('other', 'Other', Icons.description_outlined);

  const DocKind(this.code, this.label, this.icon);
  final String code;
  final String label;
  final IconData icon;

  static DocKind of(String? code) =>
      values.where((k) => k.code == code).firstOrNull ?? other;
}

/// How soon a document expires, for its colour and words.
enum ExpiryLevel { expired, today, week, soon, later }

/// A client's document and the day it expires (kept in the app: Airtable
/// has no such columns).
class StudentDocument {
  const StudentDocument({
    required this.id,
    required this.rec,
    required this.kind,
    required this.expiresOn,
    this.label = '',
    this.note = '',
    this.updatedBy = '',
    this.updatedAt,
  });

  final int id;

  /// The client's Student tracker record.
  final String rec;
  final DocKind kind;

  /// Other's name ("Police clearance").
  final String label;
  final DateTime expiresOn;
  final String note;
  final String updatedBy;
  final DateTime? updatedAt;

  /// "Passport", or Other's name.
  String get name => kind == DocKind.other && label.trim().isNotEmpty
      ? label.trim()
      : kind.label;

  /// Days from [today] until it expires (negative once it has).
  int daysLeft(DateTime today) => DateTime.utc(
    expiresOn.year,
    expiresOn.month,
    expiresOn.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;

  ExpiryLevel level(DateTime today) {
    final d = daysLeft(today);
    if (d < 0) return ExpiryLevel.expired;
    if (d == 0) return ExpiryLevel.today;
    if (d <= 7) return ExpiryLevel.week;
    if (d <= 30) return ExpiryLevel.soon;
    return ExpiryLevel.later;
  }

  /// "Expires in 12 days", "Expired 3 days ago", "Expires today".
  String when(DateTime today) {
    final d = daysLeft(today);
    if (d == 0) return 'Expires today';
    if (d == 1) return 'Expires tomorrow';
    if (d == -1) return 'Expired yesterday';
    if (d < 0) return 'Expired ${-d} days ago';
    if (d < 60) return 'Expires in $d days';
    final months = (d / 30.4).round();
    return 'Expires in $months months';
  }

  factory StudentDocument.fromJson(Map<String, Object?> j) => StudentDocument(
    id: (j['id'] as num).toInt(),
    rec: '${j['rec'] ?? ''}',
    kind: DocKind.of(j['kind'] as String?),
    label: '${j['label'] ?? ''}',
    expiresOn: DateTime.parse('${j['expires_on']}'),
    note: '${j['note'] ?? ''}',
    updatedBy: '${j['updated_by_name'] ?? ''}',
    updatedAt: DateTime.tryParse('${j['updated_at'] ?? ''}')?.toLocal(),
  );
}

/// A task that names the client (its reference, or a visa task for them).
class ClientTask {
  const ClientTask({
    required this.id,
    required this.description,
    required this.status,
    required this.createdAt,
    this.dueDate,
    this.userName = '',
    this.visa = false,
  });

  final int id;
  final String description;

  /// completed, in_progress, pending, blocked, escalated.
  final String status;
  final DateTime createdAt;
  final DateTime? dueDate;
  final String userName;
  final bool visa;

  bool get done => status == 'done';

  factory ClientTask.fromJson(Map<String, Object?> j) => ClientTask(
    id: (j['id'] as num).toInt(),
    description: '${j['description'] ?? ''}',
    status: '${j['status'] ?? ''}',
    createdAt:
        DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal() ??
        DateTime.tryParse('${j['report_date'] ?? ''}') ??
        DateTime.now(),
    dueDate: DateTime.tryParse('${j['due_date'] ?? ''}'),
    userName: '${j['user_name'] ?? ''}',
    visa: j['visa'] == true,
  );
}

/// A client's documents and tasks, read online as the signed-in person.
/// The online database checks they may see the client.
class StudentDocumentsService {
  StudentDocumentsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  static List<StudentDocument> _docs(Object? j) => [
    for (final d in (j as List? ?? const []))
      if (d is Map) StudentDocument.fromJson(d.cast<String, Object?>()),
  ];

  Future<List<StudentDocument>> list(String rec) async =>
      _docs(await _call('student_documents', {'p_rec': rec}));

  /// Adds a document ([id] null) or changes one; the client's list back.
  Future<List<StudentDocument>> save(
    String rec, {
    int? id,
    required DocKind kind,
    String label = '',
    required DateTime expiresOn,
    String note = '',
  }) async => _docs(
    await _call('student_document_save', {
      'p_rec': rec,
      'p_id': id,
      'p_kind': kind.code,
      'p_label': kind == DocKind.other ? label.trim() : '',
      'p_expires': isoDay(expiresOn),
      'p_note': note.trim(),
    }),
  );

  Future<List<StudentDocument>> delete(int id) async =>
      _docs(await _call('student_document_delete', {'p_id': id}));

  /// The documents of the clients this person may see that expire within
  /// [days] (or expired in the last 30), soonest first.
  Future<List<StudentDocument>> expiring({int days = 30}) async =>
      _docs(await _call('students_expiring', {'p_days': days}));

  /// The tasks about the client (by a linked record or their name) that this person may see, newest first.
  Future<List<ClientTask>> tasks(String rec) async => [
    for (final t
        in (await _call('student_tasks', {'p_rec': rec}) as List? ?? const []))
      if (t is Map) ClientTask.fromJson(t.cast<String, Object?>()),
  ];

  static String isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

final studentDocumentsProvider = Provider<StudentDocumentsService>(
  (ref) =>
      StudentDocumentsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// Documents expiring within 30 days (or lately expired) for the clients
/// this person may see: Student tracker's "Expiring soon". Read when the
/// page opens and again after a change; null until read (or when the
/// online database doesn't have them yet).
final expiringDocumentsProvider =
    NotifierProvider<ExpiringDocuments, List<StudentDocument>?>(
      ExpiringDocuments.new,
    );

class ExpiringDocuments extends Notifier<List<StudentDocument>?> {
  /// The read under way, and whether another was asked for meanwhile
  /// (after a change saved while it ran): that one follows it.
  Future<void>? _running;
  bool _again = false;

  @override
  List<StudentDocument>? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  /// Reads them again; quietly keeps what it had when that fails. Asked
  /// while a read runs: read once more after it (not skipped).
  Future<void> refresh() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      final user = ref.read(currentUserProvider)?.id;
      try {
        final docs = await ref.read(studentDocumentsProvider).expiring();
        // Someone else signed in meanwhile: not theirs.
        // (Whoever that is may have asked too, so it goes round again.)
        if (!ref.mounted) return;
        if (ref.read(currentUserProvider)?.id == user) state = docs;
      } catch (e) {
        // Not there yet (the online database needs the update), or offline:
        // the page works without them.
        ErrorReporter.shown('student_documents', e);
      }
    } while (_again && ref.mounted);
  }
}

/// The documents grouped by client, soonest first within each.
Map<String, List<StudentDocument>> documentsByClient(
  Iterable<StudentDocument> docs,
) {
  final out = <String, List<StudentDocument>>{};
  for (final d in docs) {
    out.putIfAbsent(d.rec, () => []).add(d);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.expiresOn.compareTo(b.expiresOn));
  }
  return out;
}

/// A short, plain message for something that didn't work.
String describeDocumentError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'label_needed' => 'Give the document a name.',
    'label_too_long' => 'Keep the name under 60 characters.',
    'note_too_long' => 'Keep the note under 300 characters.',
    'bad_date' => 'Choose the day it expires.',
    'too_many' => 'A client can have up to 30 documents here.',
    'not_found' => 'That document was removed meanwhile. Reopen to see.',
    // Client documents were taken away from this account.
    'not_allowed' => 'An admin has turned off client documents for you.',
    'no_access' =>
      'Only their contact person and those who see every client can see '
          'their documents.',
    'needs_update' || 'PGRST202' =>
      'Document dates need the online database update. Ask an admin.',
    _ => describeStudentsError(e),
  };
}
