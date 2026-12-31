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
    this.topic = '',
    this.office = false,
    this.mayEdit = false,
  });

  final int id;
  final String name;
  final String body;

  /// The group it's kept in ("Visa"); empty: in none.
  final String topic;

  /// Everyone may use it; else it's one's own.
  final bool office;
  final bool mayEdit;

  static MessageTemplate? fromJson(Object? j) => j is Map && j['id'] is num
      ? MessageTemplate(
          id: (j['id'] as num).toInt(),
          name: '${j['name'] ?? ''}',
          body: '${j['body'] ?? ''}',
          topic: '${j['topic'] ?? ''}',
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
        if (!has(t.name) && has('${t.name} ${t.topic} ${t.body}')) t,
    ];
  }

  /// The groups there are, by name.
  List<String> get topics => topicsOf(all.map((t) => t.topic));
}

/// Each group of [topics] once, by name; those in none have none.
List<String> topicsOf(Iterable<String> topics) => {
  for (final t in topics)
    if (t.isNotEmpty) t,
}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

/// The longest name, message and group kept.
const templateNameMost = 60;
const templateBodyMost = 4000;
const topicMost = 40;

/// One read from words pasted in, not kept yet.
typedef NewTemplate = ({String name, String body});

/// Several messages pasted at once, as they're kept in a document: apart by
/// a line of dashes (or stars, or equals signs), or, where there is none, by
/// two empty lines. The first line is the name when it's short and more
/// follows; else the message's own first words are.
List<NewTemplate> splitTemplates(String text) {
  final all = text.replaceAll(RegExp(r'\r\n?'), '\n');
  final line = RegExp(r'^[ \t]*[-–—_=*]{3,}[ \t]*$', multiLine: true);
  final parts = all.split(
    line.hasMatch(all) ? line : RegExp(r'\n[ \t]*\n[ \t]*\n\s*'),
  );
  String short(String words) {
    final one = words.replaceAll(RegExp(r'\s+'), ' ').trim();
    return one.length <= templateNameMost
        ? one
        : '${one.substring(0, templateNameMost - 1).trimRight()}…';
  }

  return [
    for (final part in parts)
      if (part.trim() case final words when words.isNotEmpty)
        if (words.indexOf('\n') case final end
            when end > 0 &&
                end <= templateNameMost &&
                // A greeting begins the message; it isn't its name.
                !RegExp(
                  r'^(hello|hi|hey|dear|good (morning|afternoon|evening)|habari|jambo)\b',
                  caseSensitive: false,
                ).hasMatch(words))
          (
            name: short(
              words.substring(0, end).replaceAll(RegExp(r'[*:]'), ''),
            ),
            body: words.substring(end).trim(),
          )
        else
          (name: short(words), body: words),
  ];
}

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
    required String topic,
    required bool office,
  }) async => MessageTemplates.fromJson(
    await _call('message_template_save', {
      'p_id': id,
      'p_name': name,
      'p_body': body,
      'p_office': office,
      'p_topic': topic,
    }),
  );

  /// Adds all of [templates], or none when one can't be kept.
  Future<MessageTemplates> add(
    List<NewTemplate> templates, {
    required String topic,
    required bool office,
  }) async => MessageTemplates.fromJson(
    await _call('message_templates_add', {
      'p_templates': [
        for (final t in templates)
          {'name': t.name, 'body': t.body, 'topic': topic},
      ],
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
    required String topic,
    required bool office,
  }) => _change(
    (s) => s.save(id: id, name: name, body: body, topic: topic, office: office),
  );

  Future<void> add(
    List<NewTemplate> templates, {
    required String topic,
    required bool office,
  }) => _change((s) => s.add(templates, topic: topic, office: office));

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
    'not_allowed' =>
      'Only admins and heads of department can change the office’s.',
    'template_name_required' => 'Give it a name.',
    'template_name_too_long' =>
      'Keep the name under $templateNameMost characters.',
    'template_words_required' => 'Write the message.',
    'template_too_long' =>
      'Keep the message under $templateBodyMost characters.',
    'topic_too_long' => 'Keep the group under $topicMost characters.',
    'too_many_templates' =>
      'That’s too many: 100 at once, and 300 for each person.',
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
