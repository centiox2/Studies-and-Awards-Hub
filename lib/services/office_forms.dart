import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'message_templates.dart' show topicsOf, topicMost;
import 'stored_file.dart';
import 'students_service.dart';
import 'uploads.dart';

/// A form the office sends to clients: a file, or a page they fill in.
class OfficeForm {
  const OfficeForm({
    required this.id,
    required this.name,
    this.topic = '',
    this.note = '',
    this.link,
    this.fileName,
    this.size = 0,
    this.changed = '',
  });

  final int id;
  final String name;

  /// The group it's kept in; empty: in none.
  final String topic;

  /// What it's for, or how to fill it in.
  final String note;

  /// One of these two.
  final String? link;
  final String? fileName;
  final int size;

  /// When it was last changed, as the online database says it.
  final String changed;

  /// "PDF", "DOCX"; "Link" when it's a page.
  String get kind {
    final name = fileName;
    if (name == null) return 'Link';
    final dot = name.lastIndexOf('.');
    return dot < 0 || dot == name.length - 1
        ? 'File'
        : name.substring(dot + 1).toUpperCase();
  }

  static OfficeForm? fromJson(Object? j) => j is Map && j['id'] is num
      ? OfficeForm(
          id: (j['id'] as num).toInt(),
          name: '${j['name'] ?? ''}',
          topic: '${j['topic'] ?? ''}',
          note: '${j['note'] ?? ''}',
          link: j['link'] as String?,
          fileName: j['file_name'] as String?,
          size: (j['size'] as num?)?.toInt() ?? 0,
          changed: '${j['updated_at'] ?? ''}',
        )
      : null;
}

class OfficeForms {
  const OfficeForms(this.all, {this.mayEdit = false});

  final List<OfficeForm> all;

  /// May add, change and delete them.
  final bool mayEdit;

  static OfficeForms fromJson(Object? j) => OfficeForms([
    for (final f
        in j is Map && j['forms'] is List ? j['forms'] as List : const [])
      ?OfficeForm.fromJson(f),
  ], mayEdit: j is Map && j['may_edit'] == true);

  List<String> get topics => topicsOf(all.map((f) => f.topic));

  /// Those with every one of [words].
  List<OfficeForm> find(String words) {
    final parts = words
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    return [
      for (final f in all)
        if (parts.every(
          '${f.name} ${f.topic} ${f.note} ${f.fileName ?? ''}'
              .toLowerCase()
              .contains,
        ))
          f,
    ];
  }
}

const formNameMost = 80;
const formNoteMost = 300;
const formBytesMost = 10 * 1024 * 1024;

/// A page's address as it's kept: "example.com/form" gets its https. Null:
/// it can't be one.
String? formLink(String typed) {
  final words = typed.trim();
  if (words.isEmpty || words.contains(RegExp(r'\s'))) return null;
  final link = words.contains('://') ? words : 'https://$words';
  final uri = Uri.tryParse(link);
  return uri != null &&
          const ['http', 'https'].contains(uri.scheme) &&
          uri.host.contains('.')
      ? link
      : null;
}

class OfficeFormsService {
  OfficeFormsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  Future<OfficeForms> list() async =>
      OfficeForms.fromJson(await _call('office_forms'));

  /// Adds one ([id] null) or changes it. [file] or [link] takes the place
  /// of what it has; with neither it keeps that.
  Future<OfficeForms> save({
    int? id,
    required String name,
    required String topic,
    required String note,
    String? link,
    (String, Uint8List)? file,
  }) async => OfficeForms.fromJson(
    await Uploads.track(
      () => _call('office_form_save', {
        'p_id': id,
        'p_name': name,
        'p_topic': topic,
        'p_note': note,
        'p_link': link,
        'p_file_name': file?.$1,
        'p_data': file == null ? null : base64Encode(file.$2),
      }),
    ),
  );

  Future<OfficeForms> delete(int id) async =>
      OfficeForms.fromJson(await _call('office_form_delete', {'p_id': id}));

  Future<Uint8List> file(int id) async {
    final j = await _call('office_form_get', {'p_id': id, 'p_links': true});
    return openSentFile((j! as Map).cast<String, Object?>());
  }
}

final officeFormsServiceProvider = Provider<OfficeFormsService>(
  (ref) => OfficeFormsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// The office's forms, while they're being looked at.
final officeFormsProvider =
    AsyncNotifierProvider.autoDispose<OfficeFormsNotifier, OfficeForms>(
      OfficeFormsNotifier.new,
      retry: (_, _) => null,
    );

class OfficeFormsNotifier extends AsyncNotifier<OfficeForms> {
  @override
  Future<OfficeForms> build() async {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    if (me == null) return const OfficeForms([]);
    return ref.read(officeFormsServiceProvider).list();
  }

  Future<void> change(
    Future<OfficeForms> Function(OfficeFormsService s) what,
  ) async {
    final me = ref.read(currentUserProvider)?.id;
    final now = await what(ref.read(officeFormsServiceProvider));
    if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
    state = AsyncData(now);
  }
}

String describeFormError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'unknown_form' => 'That form isn’t there any more.',
    'not_allowed' =>
      'Only admins and heads of department can change the office’s.',
    'form_name_required' => 'Give it a name.',
    'form_name_too_long' => 'Keep the name under $formNameMost characters.',
    'form_note_too_long' => 'Keep the note under $formNoteMost characters.',
    'topic_too_long' => 'Keep the group under $topicMost characters.',
    'form_empty' => 'Choose a file, or write the link.',
    'bad_link' => 'That link can’t be opened. Check it and try again.',
    'bad_file' => 'That file couldn’t be read. Choose it again.',
    'file_too_big' => 'That file is over 10 MB. Make it smaller first.',
    'blocked_file_type' =>
      'Programs and scripts can’t be added. Choose a document, photo or PDF.',
    'too_many_forms' => 'There are 200 forms already. Delete one first.',
    'forms_full' =>
      'The forms take up all the room they have (100 MB). Delete one first.',
    'files_away' => filesAwayWords,
    'needs_update' => 'Forms need the online database update. Ask an admin.',
    _ => describeStudentsError(e),
  };
}
