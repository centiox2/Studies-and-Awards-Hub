import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/cloud_sync.dart';

/// A client whose contact person is the one leaving.
typedef HandOverClient = ({String rec, String name, bool visa});

/// What someone leaves behind, and how a colleague is named as a client's
/// contact person (null: they aren't one of the contact names).
class HandOver {
  const HandOver({
    this.tasks = 0,
    this.checks = 0,
    this.groups = 0,
    this.followUps = 0,
    this.clients = const [],
    this.contact,
    this.visaContact,
  });

  /// Open tasks they do.
  final int tasks;

  /// Others' open tasks they gave out or look over.
  final int checks;

  /// Chat groups they manage.
  final int groups;

  /// Clients they meant to call again.
  final int followUps;
  final List<HandOverClient> clients;
  final String? contact;
  final String? visaContact;

  bool get isEmpty =>
      tasks + checks + groups + followUps == 0 && clients.isEmpty;

  /// The contact name [c] would get, as one at the visa stage has another.
  String? contactFor(HandOverClient c) => c.visa ? visaContact : contact;

  factory HandOver.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return HandOver(
      tasks: n('tasks'),
      checks: n('checks'),
      groups: n('groups'),
      followUps: n('follow_ups'),
      clients: [
        for (final c in j['clients'] is List ? j['clients'] as List : const [])
          if (c is Map)
            (
              rec: '${c['rec']}',
              name: '${c['name'] ?? ''}',
              visa: c['visa'] == true,
            ),
      ],
      contact: j['contact'] as String?,
      visaContact: j['visa_contact'] as String?,
    );
  }
}

/// What can be given to a colleague at once.
enum HandOverPart {
  tasks('tasks'),
  checks('checks'),
  groups('groups'),
  followUps('follow_ups');

  const HandOverPart(this.code);
  final String code;
}

class HandOverService {
  HandOverService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// What [from] leaves behind, for [to] to take (admins).
  Future<HandOver> look(int from, {int? to}) async =>
      HandOver.fromJson(await _call('hand_over', {'p_from': from, 'p_to': to}));

  Future<void> give(int from, int to, Set<HandOverPart> what) =>
      _call('hand_over_do', {
        'p_from': from,
        'p_to': to,
        'p_what': [for (final w in what) w.code],
      });
}

final handOverProvider = Provider<HandOverService>(
  (ref) => HandOverService(ref.read(cloudSyncProvider.notifier).callAsUser),
);
