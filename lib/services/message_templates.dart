import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'students_service.dart';

/// Words kept to send again, to a client or in a chat. What's in square
/// brackets is filled in: by the app ([templateFills]) or by whoever sends
/// it.
class MessageTemplate {
  const MessageTemplate({
    required this.id,
    required this.name,
    required this.body,
    this.office = false,
    this.mayEdit = false,
  });

  final int id;
  final String name;
  final String body;

  /// Everyone may use it; else it's one's own.
  final bool office;
  final bool mayEdit;

  static MessageTemplate? fromJson(Object? j) => j is Map && j['id'] is num
      ? MessageTemplate(
          id: (j['id'] as num).toInt(),
          name: '${j['name'] ?? ''}',
          body: '${j['body'] ?? ''}',
          office: j['office'] == true,
          mayEdit: j['may_edit'] == true,
        )
      : null;
}

class MessageTemplates {
  const MessageTemplates(this.all, {this.mayShare = false});

  final List<MessageTemplate> all;

  /// May keep ones for the whole office.
  final bool mayShare;

  static MessageTemplates fromJson(Object? j) => MessageTemplates([
    for (final t
        in j is Map && j['templates'] is List
            ? j['templates'] as List
            : const [])
      ?MessageTemplate.fromJson(t),
  ], mayShare: j is Map && j['may_share'] == true);

  /// Those with every one of [words], in the name first.
  List<MessageTemplate> find(String words) {
    final parts = words
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    if (parts.isEmpty) return all;
    bool has(String text) => parts.every(text.toLowerCase().contains);
    return [
      for (final t in all)
        if (has(t.name)) t,
      for (final t in all)
        if (!has(t.name) && has('${t.name} ${t.body}')) t,
    ];
  }
}

/// The longest name and message kept.
const templateNameMost = 60;
const templateBodyMost = 1000;

class MessageTemplatesService {
  MessageTemplatesService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  Future<MessageTemplates> list() async =>
      MessageTemplates.fromJson(await _call('message_templates'));

  /// Adds one ([id] null) or changes it; the whole list back.
  Future<MessageTemplates> save({
    int? id,
    required String name,
    required String body,
    required bool office,
  }) async => MessageTemplates.fromJson(
    await _call('message_template_save', {
      'p_id': id,
      'p_name': name,
      'p_body': body,
      'p_office': office,
    }),
  );

  Future<MessageTemplates> delete(int id) async => MessageTemplates.fromJson(
    await _call('message_template_delete', {'p_id': id}),
  );
}

final messageTemplatesServiceProvider = Provider<MessageTemplatesService>(
  (ref) =>
      MessageTemplatesService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// The templates this person may use, read when first asked for.
final messageTemplatesProvider =
    AsyncNotifierProvider<MessageTemplatesNotifier, MessageTemplates>(
      MessageTemplatesNotifier.new,
      retry: (_, _) => null,
    );

class MessageTemplatesNotifier extends AsyncNotifier<MessageTemplates> {
  /// Goes up with each change, so a list read before it isn't kept.
  int _turn = 0;

  @override
  Future<MessageTemplates> build() async {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    _turn++;
    if (me == null) return const MessageTemplates([]);
    return ref.read(messageTemplatesServiceProvider).list();
  }

  /// Reads them again; what's there stays when that fails.
  Future<void> refresh() async {
    if (!state.hasValue) {
      if (!state.isLoading) ref.invalidateSelf();
      return;
    }
    final turn = ++_turn;
    try {
      final now = await ref.read(messageTemplatesServiceProvider).list();
      if (ref.mounted && turn == _turn) state = AsyncData(now);
    } catch (_) {}
  }

  Future<void> save({
    int? id,
    required String name,
    required String body,
    required bool office,
  }) => _change((s) => s.save(id: id, name: name, body: body, office: office));

  Future<void> delete(int id) => _change((s) => s.delete(id));

  Future<void> _change(
    Future<MessageTemplates> Function(MessageTemplatesService s) change,
  ) async {
    final me = ref.read(currentUserProvider)?.id;
    final now = await change(ref.read(messageTemplatesServiceProvider));
    if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
    _turn++;
    state = AsyncData(now);
  }
}

String describeTemplateError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'unknown_template' => 'That template isn’t there any more.',
    'not_allowed' => 'Only an admin, or whoever made it, can change this.',
    'template_name_required' => 'Give it a name.',
    'template_name_too_long' =>
      'Keep the name under $templateNameMost characters.',
    'template_words_required' => 'Write the message.',
    'template_too_long' =>
      'Keep the message under $templateBodyMost characters.',
    'too_many_templates' =>
      'You have 100 templates already. Delete one you don’t use.',
    'needs_update' || 'PGRST202' =>
      'Message templates need the online database update. Ask an admin.',
    _ => describeStudentsError(e),
  };
}

// ---------------------------------------------------------- Filling in ---

/// What the app fills in by itself, as it's written in a template.
abstract final class TemplateFill {
  static const firstName = 'first name';
  static const name = 'full name';
  static const country = 'country';
  static const contact = 'contact person';
  static const me = 'my name';

  static const all = [firstName, name, country, contact, me];
}

/// Something in square brackets, still to be filled in.
final templateBlank = RegExp(r'\[[^\[\]\n]{1,40}\]');

/// "WREN HALE" as it's said to them: "Wren".
String firstNameOf(String full) {
  final first = full.trim().split(RegExp(r'\s+')).first;
  if (first.length < 2 || first != first.toUpperCase()) return first;
  return first[0] + first.substring(1).toLowerCase();
}

/// What's known of [s] and of the person writing ([me]); what isn't known
/// stays to be filled in by hand.
Map<String, String> templateFills({
  Student? s,
  StudentsData? data,
  String? me,
}) {
  final country = s == null || data == null
      ? null
      : _columnsLike(data, s, RegExp(r'\b(country|destination)\b')).firstOrNull;
  final contact = s == null || s.unassigned || s.finished ? '' : s.contactName;
  return {
    for (final (key, value) in [
      (TemplateFill.firstName, s == null ? '' : firstNameOf(s.name)),
      (TemplateFill.name, s?.name.trim() ?? ''),
      (TemplateFill.country, country ?? ''),
      (TemplateFill.contact, contact.trim()),
      (TemplateFill.me, firstNameOf(me ?? '')),
    ])
      if (value.isNotEmpty) key: value,
  };
}

/// [body] with [fills] put in, and where they are.
({String text, List<(int, int)> filled}) fillTemplate(
  String body,
  Map<String, String> fills,
) {
  final out = StringBuffer();
  final filled = <(int, int)>[];
  var at = 0;
  for (final m in templateBlank.allMatches(body)) {
    final key = m[0]!.substring(1, m[0]!.length - 1).trim().toLowerCase();
    final value = fills[key];
    if (value == null) continue;
    out.write(body.substring(at, m.start));
    filled.add((out.length, out.length + value.length));
    out.write(value);
    at = m.end;
  }
  out.write(body.substring(at));
  return (text: '$out', filled: filled);
}

/// What [s] has in the columns whose name is like [like]; never a parent's
/// or another person's.
Iterable<String> _columnsLike(StudentsData data, Student s, RegExp like) sync* {
  final others = RegExp(r'parent|guardian|mother|father|emergency|sponsor');
  for (final col in data.columns) {
    final name = col.name.toLowerCase();
    if (col.isCheck || col.isDate || col.isNotes || others.hasMatch(name)) {
      continue;
    }
    if (!like.hasMatch(name)) continue;
    final text = s.text(col.name);
    if (text.isNotEmpty) yield text;
  }
}

/// The phone numbers and emails [s]'s record has, as they're written there.
Iterable<String> clientPhones(StudentsData data, Student s) =>
    _columnsLike(data, s, RegExp(r'phone|whats ?app|mobile|\bcell'));
Iterable<String> clientEmails(StudentsData data, Student s) =>
    _columnsLike(data, s, RegExp(r'e-?mail'));
