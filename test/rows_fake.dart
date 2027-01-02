// The online database's answer to "which rows changed?" (sync_read_rows),
// worked out from [tables] the way the real one does: each table's rows in
// blocks by their id, a print of each block, and only the rows of the blocks
// whose print isn't the one the device holds.
//
// (Plain types only: integration_test/data_test.dart also times older
// versions of the app with it.)
import 'dart:convert';

const rowBlocks = {
  'applications': 256,
  'application_changes': 256,
  'client_counts': 256,
  'revenue_entries': 64,
  'revenue_changes': 64,
  'count_changes': 64,
  'staff_day_off': 64,
  'application_imports': 16,
  'work_days': 16,
  'day_notes': 16,
};

String _block(String table, String pk, Map<String, Object?> row) {
  final id = row[pk];
  return id is int ? '${id % (rowBlocks[table] ?? 1)}' : '0';
}

/// A short print of [text] (FNV-1a).
String _print(String text) {
  var h = 0x811c9dc5;
  for (final c in text.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return '${h.toRadixString(16)}-${text.length}';
}

/// What `sync_read_rows` answers with (its `tables`).
Map<String, Object?> changedRows(
  Map<String, List<Map<String, Object?>>> tables,
  Map<String, String> primaryKeys,
  Map<String, Object?> have,
) {
  final out = <String, Object?>{};
  for (final MapEntry(key: table, value: rows) in tables.entries) {
    final pk = primaryKeys[table]!;
    final n = rowBlocks[table] ?? 1;
    final blocks = <String, List<Map<String, Object?>>>{};
    for (final r in rows) {
      (blocks[_block(table, pk, r)] ??= []).add(r);
    }
    final now = {
      for (final MapEntry(:key, :value) in blocks.entries)
        key: _print(jsonEncode(value)),
    };
    final held = have[table] as Map?;
    final prints = held != null && held['n'] == n
        ? (held['h'] as Map).cast<String, Object?>()
        : null;
    if (prints != null &&
        prints.length == now.length &&
        now.entries.every((e) => prints[e.key] == e.value)) {
      continue;
    }
    out[table] = {
      'n': n,
      'h': now,
      'rows': [
        for (final MapEntry(:key, :value) in blocks.entries)
          if (prints?[key] != now[key]) ...value,
      ],
    };
  }
  return out;
}
