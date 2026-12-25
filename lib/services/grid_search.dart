import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/mobile_navigation.dart' show AppTab;
import 'cloud/cloud_api.dart';
import 'cloud/connection_error.dart';
import 'grid_tables.dart';

/// Finding records in every table at once, and which records are the
/// signed-in person's (docs/tables.md). The online database looks: it knows
/// what each person may see, and who a name is.

/// Searching every table starts at this many letters.
const gridSearchLetters = 2;

/// Where a record had the words looked for.
class GridHit {
  const GridHit({required this.field, required this.name, required this.text});
  final int field;

  /// The field's name.
  final String name;

  /// What the cell says, or the part of it round the words.
  final String text;

  factory GridHit.fromJson(Map<String, Object?> j) => GridHit(
    field: (j['field'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    text: '${j['text'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
  );
}

/// A record found.
class GridFoundRecord {
  const GridFoundRecord({
    required this.rec,
    required this.name,
    required this.hits,
  });
  final String rec;
  final String name;
  final List<GridHit> hits;

  factory GridFoundRecord.fromJson(Map<String, Object?> j) {
    final name = '${j['name'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    return GridFoundRecord(
      rec: '${j['rec']}',
      name: name.isEmpty ? 'No name' : name,
      hits: [
        for (final h in j['hits'] as List? ?? const [])
          GridHit.fromJson((h as Map).cast()),
      ],
    );
  }
}

/// The records found in one table: the first few of [total].
class GridFoundTable {
  const GridFoundTable({
    required this.id,
    required this.name,
    required this.total,
    required this.records,
  });
  final int id;
  final String name;
  final int total;
  final List<GridFoundRecord> records;

  factory GridFoundTable.fromJson(Map<String, Object?> j) => GridFoundTable(
    id: (j['id'] as num).toInt(),
    name: '${j['name'] ?? ''}',
    total: (j['total'] as num?)?.toInt() ?? 0,
    records: [
      for (final r in j['rows'] as List? ?? const [])
        GridFoundRecord.fromJson((r as Map).cast()),
    ],
  );
}

/// What the online database says about a table besides its records.
class GridAbout {
  const GridAbout({this.airtable, this.mine = const []});

  /// Where it is in Airtable (base/table); null when it isn't there.
  final String? airtable;

  /// The fields that say whose a record is, with what their cells hold when
  /// they mean the signed-in person (a choice's id, or a name in small
  /// letters).
  final List<({int field, String name, Set<String> values})> mine;

  factory GridAbout.fromJson(Map<String, Object?> j) => GridAbout(
    airtable: j['airtable'] as String?,
    mine: [
      for (final m in j['mine'] as List? ?? const [])
        if (m is Map)
          (
            field: (m['id'] as num).toInt(),
            name: '${m['name'] ?? ''}',
            values: {for (final v in m['values'] as List? ?? const []) '$v'},
          ),
    ],
  );

  /// "POC", "POC or Assigned to".
  String get whose => [for (final m in mine) m.name].join(' or ');

  /// Whether [r] is the signed-in person's.
  bool isMine(GridRow r) => mine.any(
    (m) => switch (r.cells['${m.field}']) {
      null => false,
      final List<Object?> l => l.any((v) => m.values.contains('$v')),
      final v =>
        m.values.contains('$v') || m.values.contains('$v'.trim().toLowerCase()),
    },
  );

  static final _path = RegExp(r'^app[A-Za-z0-9]+/tbl[A-Za-z0-9]+$');
  static final _rec = RegExp(r'^rec[A-Za-z0-9]+$');

  /// [rec] in Airtable, for the browser.
  Uri? recordUrl(String rec) {
    final at = airtable;
    return at == null || !_path.hasMatch(at) || !_rec.hasMatch(rec)
        ? null
        : Uri.https('airtable.com', '/$at/$rec');
  }
}

extension GridFinding on GridService {
  /// The records with all the words of [query], in every table the person
  /// may see, [limit] for each; or more of one [table].
  Future<List<GridFoundTable>> search(
    String query, {
    int? table,
    int limit = 5,
  }) async {
    final answer = await call('grid_search', {
      'p_query': query,
      'p_table': ?table,
      'p_limit': limit,
    });
    return [
      for (final t in (answer as Map)['tables'] as List? ?? const [])
        GridFoundTable.fromJson((t as Map).cast()),
    ];
  }

  Future<GridAbout> about(int table) async => GridAbout.fromJson(
    (await call('grid_about', {'p_table': table}) as Map).cast(),
  );
}

/// Why searching didn't work, in words.
String describeGridSearchError(Object e) => isConnectionError(e)
    ? 'You’re offline. Searching every table needs the internet; Search '
          'inside a table you’ve opened still works.'
    : describeGridError(e);

/// Asked once it's needed (My records, or opening one in Airtable), and
/// kept while signed in.
final gridAboutProvider = FutureProvider.family<GridAbout, int>((
  ref,
  table,
) async {
  final me = ref.watch(currentUserProvider.select((u) => u?.id));
  if (me == null) throw CloudException('not_signed_in');
  return ref.read(gridServiceProvider).about(table);
}, retry: (_, _) => null);

/// Whether only the person's own records of a table show: until the app is
/// closed or someone else signs in. Not part of any view.
final gridMineOnProvider = NotifierProvider.family<GridMineOn, bool, int>(
  GridMineOn.new,
);

class GridMineOn extends Notifier<bool> {
  GridMineOn(this.table);
  final int table;

  @override
  bool build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return false;
  }

  void set(bool on) => state = on;
}

/// What tells the person's own records of a table, while only those show.
final gridMineProvider = Provider.family<GridAbout?, int>(
  (ref, table) => ref.watch(gridMineOnProvider(table))
      ? ref.watch(gridAboutProvider(table)).value
      : null,
);

/// A record the Tables page should open on; it clears this once it has.
final gridRecordRequestProvider =
    NotifierProvider<GridRecordRequest, ({int table, String rec})?>(
      GridRecordRequest.new,
    );

class GridRecordRequest extends Notifier<({int table, String rec})?> {
  @override
  ({int table, String rec})? build() => null;

  void set(({int table, String rec})? asked) => state = asked;
}

/// Opens [table] at record [rec], from anywhere in the app.
void openGridRecordAt(WidgetRef ref, int table, String rec) {
  ref.read(gridRecordRequestProvider.notifier).set((table: table, rec: rec));
  ref.read(tableRequestProvider.notifier).set(table);
  if (ref.read(navTabProvider) != AppTab.tables) {
    ref.read(appActionsProvider).selectTab(AppTab.tables);
  }
}
