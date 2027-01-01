import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'message_templates.dart' show topicMost, topicsOf;
import 'news_service.dart' show NewsCountry;
import 'search_text.dart';
import 'students_service.dart';

/// A page online the office needs again and again: a visa portal, where
/// biometrics are booked.
class OfficeLink {
  const OfficeLink({
    required this.id,
    required this.name,
    required this.link,
    this.topic = '',
    this.note = '',
    this.by,
    this.mayEdit = false,
  });

  final int id;
  final String name;
  final String link;

  /// The group it's kept in; empty: in none.
  final String topic;

  /// What it's for, or what to have at hand.
  final String note;

  /// Who added it; null when they have left.
  final String? by;

  /// Whether the person looking may change and delete it.
  final bool mayEdit;

  /// Whose page it is: "visa.example.com".
  String get site {
    final host = Uri.tryParse(link)?.host ?? '';
    if (host.isEmpty) return link;
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  /// The country it's for, when its group is one.
  NewsCountry? get country => NewsCountry.values
      .where((c) => c.label.toLowerCase() == topic.toLowerCase())
      .firstOrNull;

  static OfficeLink? fromJson(Object? j) =>
      j is Map && j['id'] is num && j['link'] is String
      ? OfficeLink(
          id: (j['id'] as num).toInt(),
          name: '${j['name'] ?? ''}',
          link: j['link'] as String,
          topic: '${j['topic'] ?? ''}',
          note: '${j['note'] ?? ''}',
          by: j['by'] as String?,
          mayEdit: j['may_edit'] == true,
        )
      : null;
}

class OfficeLinks {
  const OfficeLinks(this.all);

  final List<OfficeLink> all;

  static OfficeLinks fromJson(Object? j) => OfficeLinks([
    for (final l
        in j is Map && j['links'] is List ? j['links'] as List : const [])
      ?OfficeLink.fromJson(l),
  ]);

  List<String> get topics => topicsOf(all.map((l) => l.topic));

  /// The groups to choose from: those there are, and the countries the
  /// office works with.
  List<String> get choices => topicsOf([
    ...topics,
    for (final c in NewsCountry.values)
      if (c != NewsCountry.international) c.label,
  ]);

  /// Those with every one of [words].
  List<OfficeLink> find(String words) {
    final search = TextSearch(words);
    return [
      for (final l in all)
        if (search.matchesAny([l.name, l.topic, l.note, l.site])) l,
    ];
  }
}

const linkNameMost = 80;
const linkNoteMost = 300;

/// A page's address as it's kept: "example.com/visa" gets its https. Null:
/// it can't be one. (A name before the host, "bank.example@elsewhere",
/// hides where it goes: that isn't taken.)
String? officeLink(String typed) {
  final words = typed.trim();
  if (words.isEmpty || words.contains(RegExp(r'\s'))) return null;
  final link = words.contains('://') ? words : 'https://$words';
  final uri = Uri.tryParse(link);
  return uri != null &&
          const ['http', 'https'].contains(uri.scheme) &&
          uri.host.contains('.') &&
          uri.userInfo.isEmpty &&
          link.length <= 1000
      ? link
      : null;
}

class OfficeLinksService {
  OfficeLinksService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  Future<OfficeLinks> list() async =>
      OfficeLinks.fromJson(await _call('office_links'));

  /// Adds one ([id] null) or changes it.
  Future<OfficeLinks> save({
    int? id,
    required String name,
    required String topic,
    required String note,
    required String link,
  }) async => OfficeLinks.fromJson(
    await _call('office_link_save', {
      'p_id': id,
      'p_name': name,
      'p_topic': topic,
      'p_note': note,
      'p_link': link,
    }),
  );

  Future<OfficeLinks> delete(int id) async =>
      OfficeLinks.fromJson(await _call('office_link_delete', {'p_id': id}));
}

final officeLinksServiceProvider = Provider<OfficeLinksService>(
  (ref) => OfficeLinksService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// The office's links, while they're being looked at or searched.
final officeLinksProvider =
    AsyncNotifierProvider.autoDispose<OfficeLinksNotifier, OfficeLinks>(
      OfficeLinksNotifier.new,
      retry: (_, _) => null,
    );

class OfficeLinksNotifier extends AsyncNotifier<OfficeLinks> {
  @override
  Future<OfficeLinks> build() async {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    if (me == null) return const OfficeLinks([]);
    return ref.read(officeLinksServiceProvider).list();
  }

  Future<void> change(
    Future<OfficeLinks> Function(OfficeLinksService s) what,
  ) async {
    final me = ref.read(currentUserProvider)?.id;
    final now = await what(ref.read(officeLinksServiceProvider));
    if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
    state = AsyncData(now);
  }
}

String describeLinkError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'unknown_link' => 'That link isn’t there any more.',
    'not_allowed' =>
      'Only whoever added it, an admin or a head of department can change it.',
    'link_name_required' => 'Give it a name.',
    'link_name_too_long' => 'Keep the name under $linkNameMost characters.',
    'link_note_too_long' => 'Keep the note under $linkNoteMost characters.',
    'topic_too_long' => 'Keep the group under $topicMost characters.',
    'bad_link' => 'That link can’t be opened. Check it and try again.',
    'link_there' => 'That link is here already.',
    'too_many_links' => 'There are 500 links already. Delete one first.',
    'needs_update' => 'Links need the online database update. Ask an admin.',
    _ => describeStudentsError(e),
  };
}
