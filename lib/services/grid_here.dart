import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart'
    show accountsEnabledProvider, currentUserProvider;
import 'cloud/cloud_api.dart' show CloudException;
import 'grid_tables.dart';

/// Who else has a table open and which cell they are in
/// (supabase/migrations/20270125110000_grid_here.sql).

/// Someone else in a table. [lately]: they changed something in the last
/// minute.
typedef GridPerson = ({
  int id,
  String name,
  String? rec,
  int? field,
  bool editing,
  bool lately,
});

/// Their first name, for where there's little room.
String gridFirstName(GridPerson p) =>
    p.name.trim().split(RegExp(r'\s+')).firstOrNull ?? '';

/// The others in one table.
class GridHere {
  const GridHere([this.people = const [], this._byRec = const {}]);

  final List<GridPerson> people;
  final Map<String, List<GridPerson>> _byRec;

  /// Whoever is at [rec]. The same list as long as nothing changed there, so
  /// only the rows someone moved in are drawn again.
  List<GridPerson> at(String rec) => _byRec[rec] ?? const [];

  GridHere next(List<GridPerson> now) {
    if (listEquals(now, people)) return this;
    final byRec = <String, List<GridPerson>>{};
    for (final p in now) {
      if (p.rec case final rec?) (byRec[rec] ??= []).add(p);
    }
    return GridHere(now, {
      for (final MapEntry(:key, :value) in byRec.entries)
        key: listEquals(value, _byRec[key]) ? _byRec[key]! : value,
    });
  }
}

/// The others in a table, while its page is on the screen.
final gridHereProvider = NotifierProvider.autoDispose
    .family<GridHereNotifier, GridHere, int>(GridHereNotifier.new);

class GridHereNotifier extends Notifier<GridHere> {
  GridHereNotifier(this.table);
  final int table;

  /// How long until they're asked for again: with others there, and alone.
  static const together = Duration(seconds: 5), alone = Duration(seconds: 12);

  Timer? _timer;
  bool _on = false, _asking = false, _again = false, _missing = false;

  /// Known to the server as here.
  bool _told = false;

  (String?, int?) _at = (null, null);
  bool _editing = false;

  /// Something was saved: that counts as changing, though nothing is open.
  bool _saved = false;

  @override
  GridHere build() {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    final service = ref.watch(gridServiceProvider);
    if (me == null || !ref.watch(accountsEnabledProvider)) _missing = true;
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
      _missing = false;
      if (_told) _leave(service);
    });
    if (_on) _soon(Duration.zero);
    return const GridHere();
  }

  void _leave(GridService service) {
    _told = false;
    service.call('grid_here', {'p_table': table, 'p_leave': true}).ignore();
  }

  /// The table is in front of the person ([on]), or not any more.
  void look(bool on) {
    if (_on == on) return;
    _on = on;
    if (on) return _soon(Duration.zero);
    _timer?.cancel();
    if (_told) _leave(ref.read(gridServiceProvider));
    // What was true a while ago isn't shown when they come back.
    if (state.people.isNotEmpty) state = const GridHere();
  }

  /// The table's page is closed.
  void gone() {
    _on = false;
    _timer?.cancel();
    if (_told && ref.mounted) _leave(ref.read(gridServiceProvider));
  }

  /// Where the person is, as the others are told.
  (String?, int?) get place => _at;

  /// The person is at this cell (or record, or nowhere), [editing] it.
  void at(String? rec, int? field, {bool editing = false}) {
    if (_at == (rec, field) && _editing == editing) return;
    final more = editing && !_editing;
    _at = (rec, field);
    _editing = editing;
    // Moving about with the arrows: once, where they stop.
    _soon(Duration(milliseconds: more ? 150 : 700));
  }

  /// The person saved something.
  void saved() {
    if (_saved) return;
    _saved = true;
    _soon(const Duration(milliseconds: 700));
  }

  void _soon(Duration wait) {
    if (!_on || _missing) return;
    if (_asking) {
      _again = true;
      return;
    }
    _timer?.cancel();
    _timer = Timer(wait, _ask);
  }

  Future<void> _ask() async {
    if (_asking || !_on || _missing) return;
    _asking = true;
    final me = ref.read(currentUserProvider)?.id;
    final (rec, field) = _at;
    final saved = _saved;
    _saved = false;
    var wait = const Duration(seconds: 30);
    try {
      _told = true;
      final answer = (await ref.read(gridServiceProvider).call('grid_here', {
        'p_table': table,
        'p_rec': rec,
        'p_field': field,
        'p_editing': _editing || saved,
      }) as Map);
      if (!ref.mounted) return;
      if (ref.read(currentUserProvider)?.id != me || !_on) return;
      final people = [
        for (final p in answer['people'] as List? ?? const [])
          _person(p as Map),
      ];
      state = state.next(people);
      ref
          .read(gridBusyProvider.notifier)
          ._now(
            [
              for (final t in answer['tables'] as List? ?? const [])
                ((t as Map)['table'] as num).toInt(),
            ],
            [
              for (final t in answer['tables'] as List? ?? const [])
                _person(t as Map),
            ],
          );
      wait = people.isEmpty ? alone : together;
      // Something was changed by someone who is here: shown now, not at
      // the next look.
      final version = (answer['version'] as num?)?.toInt() ?? 0;
      final data = gridDataProvider(table);
      if (people.isNotEmpty && ref.exists(data)) {
        final shown = gridDataShown(ref.read(data))?.version;
        if (shown != null && version > shown) {
          ref.read(data.notifier).refresh().ignore();
        }
      }
    } catch (e) {
      // A server without it yet, or a table taken away: not asked again.
      if (e is CloudException &&
          (e.code == 'needs_update' || e.code == 'unknown_table')) {
        _missing = true;
      }
      if (ref.mounted && state.people.isNotEmpty) state = const GridHere();
    } finally {
      _asking = false;
      if (ref.mounted && _on && !_missing) {
        _timer?.cancel();
        _timer = Timer(_again ? const Duration(milliseconds: 700) : wait, _ask);
        _again = false;
      }
    }
  }

  static GridPerson _person(Map p) => (
    id: (p['id'] as num).toInt(),
    name: '${p['name'] ?? ''}',
    rec: p['rec'] as String?,
    field: (p['field'] as num?)?.toInt(),
    editing: p['editing'] == true,
    lately: p['lately'] == true,
  );
}

/// Who is changing something in the other tables, by table: shown on their
/// tabs.
final gridBusyProvider =
    NotifierProvider<GridBusyNotifier, Map<int, List<GridPerson>>>(
      GridBusyNotifier.new,
    );

class GridBusyNotifier extends Notifier<Map<int, List<GridPerson>>> {
  @override
  Map<int, List<GridPerson>> build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return const {};
  }

  void _now(List<int> tables, List<GridPerson> people) {
    final next = <int, List<GridPerson>>{};
    for (final (i, t) in tables.indexed) {
      (next[t] ??= []).add(people[i]);
    }
    final now = {
      for (final MapEntry(:key, :value) in next.entries)
        key: listEquals(value, state[key]) ? state[key]! : value,
    };
    if (!mapEquals(now, state)) state = now;
  }
}
