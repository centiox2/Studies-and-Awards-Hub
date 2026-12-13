import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Sync now reads Airtable page by page and needs more than the database's
/// 3-second limit for app requests; 20270102090000 gave it 80 seconds with
/// ALTER FUNCTION. A later CREATE OR REPLACE without its own
/// statement_timeout would silently drop that limit again.
void main() {
  test('every later definition of airtable_sync_now keeps its timeout', () {
    final files =
        Directory('supabase/migrations')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.sql'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final head = RegExp(
      r'create\s+or\s+replace\s+function\s+public\.airtable_sync_now\b',
      caseSensitive: false,
    );
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      if (name.compareTo('20270102090000') <= 0) continue;
      final sql = f.readAsStringSync();
      for (final m in head.allMatches(sql)) {
        final body = sql.substring(m.start);
        final start = body.indexOf(r'$$');
        final header = start < 0 ? body : body.substring(0, start);
        expect(
          header.toLowerCase(),
          contains('statement_timeout'),
          reason:
              '$name redefines airtable_sync_now without '
              "set statement_timeout = '80s'",
        );
      }
    }
  });
}
