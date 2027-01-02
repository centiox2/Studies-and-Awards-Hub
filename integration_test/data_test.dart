// How fast the data is read and written in the real app (profile build), on
// a big office's worth of pretend data, in an encrypted file as on a real
// device: opening it, the questions the screens ask, and keeping in step
// with the online database. Run on GitHub (.github/workflows/perf.yml,
// 'data'); nothing online.
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/report_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/cloud/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/perf/perf_data.dart';
import '../test/rows_fake.dart';

/// The online database, answering both ways of asking: whole groups of
/// tables (before), and only the rows that changed.
class _Online implements CloudApi {
  _Online(this.tables);
  final Map<String, List<Map<String, Object?>>> tables;
  int mark = 1;
  int bytes = 0;
  int sent = 0;

  /// Making the answer isn't the device's work: left out of the time.
  final making = Stopwatch();

  @override
  Future<SnapshotAnswer> snapshotChanged(
    String token,
    String? was,
    Map<String, String> have,
  ) async {
    making.start();
    final groups = {
      for (final MapEntry(:key, :value) in AppDatabase.syncGroups.entries)
        key: '${jsonEncode([for (final t in value) tables[t]]).hashCode}',
    };
    final data = {
      for (final MapEntry(:key, :value) in AppDatabase.syncGroups.entries)
        if (have[key] != groups[key])
          for (final t in value) t: tables[t]!,
    };
    final text = jsonEncode(data);
    bytes += text.length + jsonEncode(have).length;
    sent += data.values.fold(0, (n, rows) => n + rows.length);
    making.stop();
    final read = jsonDecode(text) as Map<String, dynamic>;
    return (
      data: {
        for (final MapEntry(:key, :value) in read.entries)
          key: [
            for (final r in value as List) Map<String, Object?>.from(r as Map),
          ],
      },
      mark: '$mark',
      groups: groups,
      empty: false,
    );
  }

  // (Not in the versions before it, which this also times.)
  // ignore: annotate_overrides
  Future<
    ({
      bool unchanged,
      String? mark,
      bool empty,
      Map<String, Map<String, Object?>> tables,
    })
  >
  snapshotRows(String token, String? was, Map<String, Object?> have) async {
    making.start();
    final text = jsonEncode(
      changedRows(tables, AppDatabase.syncedTables, have),
    );
    bytes += text.length + jsonEncode(have).length;
    making.stop();
    final read = (jsonDecode(text) as Map).cast<String, Map<String, Object?>>();
    sent += read.values.fold(0, (n, t) => n + (t['rows']! as List).length);
    return (unchanged: false, mark: '$mark', empty: false, tables: read);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the data, read and written', (tester) async {
    await tester.runAsync(() async {
      final report = <String, Object?>{};
      final dir = Directory.systemTemp.createTempSync('sa_hub_data');
      final key = 'ab' * 32;
      AppDatabase open() =>
          openPlatformDatabase(dir.path, key: key, rollingBackup: false);

      /// The middle of [times] goes, in ms.
      double middle(int times, void Function() work) {
        work();
        final took = <int>[];
        for (var i = 0; i < times; i++) {
          final clock = Stopwatch()..start();
          work();
          took.add(clock.elapsedMicroseconds);
        }
        took.sort();
        return took[took.length ~/ 2] / 1000;
      }

      var db = open();
      AppDatabase.seedTestStaff(db.raw);
      db.transaction(() => seedBigOffice(db));
      // A long history, as a year or two of work leaves.
      db.transaction(() {
        final now = DateTime.now();
        final put = db.raw.prepare(
          'INSERT INTO application_changes (id, import_id, app_key, student, '
          'field, old_value, new_value, changed_at) '
          "VALUES (new_id(), 1, ?, ?, 'todo', ?, ?, ?);",
        );
        for (var i = 0; i < 18000; i++) {
          put.execute([
            'student ${i % 1500}',
            'Student ${i % 1500}',
            'Call back about the documents ${i - 1}',
            'Call back about the documents $i',
            now.subtract(Duration(minutes: 30 * i)).toIso8601String(),
          ]);
        }
        put.close();
        db.raw.execute('DELETE FROM sync_outbox;');
      });
      db.close();
      report['file MB'] = File(databaseFileIn(dir.path)).lengthSync() / 1048576;

      report['opening it, ms'] = middle(15, () => open().close());
      db = open();

      final apps = ApplicationRepository(db);
      final revenue = RevenueRepository(db);
      final today = DateTime.now();
      report['last change of every application, ms'] = middle(
        15,
        apps.lastChanges,
      );
      report['history of 50 applications, ms'] = middle(9, () {
        for (var i = 0; i < 50; i++) {
          apps.historyOf('student ${i * 7}');
        }
      });
      report['a day of changes, ms'] = middle(15, () => apps.changesOn(today));
      report['60 payment codes looked up, ms'] = middle(
        9,
        () => revenue.existingCodes([
          for (var i = 0; i < 60; i++) 'UKZ$i${i * 31}',
        ]),
      );
      report['payments found by a word, ms'] = middle(
        15,
        () => revenue.search('client 19', limit: 5),
      );
      report['half a year’s report, ms'] = middle(
        9,
        () =>
            ReportRepository(db)
                .report(today.subtract(const Duration(days: 182)), today),
      );
      report['every week’s totals, ms'] = middle(
        15,
        ClientCountRepository(db).allWeekTotals,
      );
      report['everything for a backup, ms'] = middle(5, db.exportToJson);

      // ---- Keeping in step ------------------------------------------------
      final online = _Online({
        for (final t in AppDatabase.syncedTables.keys)
          t: [
            for (final r in db.raw.select('SELECT * FROM $t;'))
              {for (final k in r.keys) k: r[k]},
          ],
      });
      final engine = SyncEngine(db, online);
      final wal = File('${databaseFileIn(dir.path)}-wal');

      Future<void> watch(
        String name,
        int times,
        void Function(int) edit,
      ) async {
        final took = <int>[];
        online
          ..bytes = 0
          ..sent = 0;
        var written = 0, changes = 0;
        for (var i = 0; i < times; i++) {
          edit(i);
          online.mark++;
          db.raw.execute('PRAGMA wal_checkpoint(TRUNCATE);');
          final was = db.raw.select('SELECT total_changes() AS n;').first['n']!;
          online.making.reset();
          final clock = Stopwatch()..start();
          await engine.pull(readToken: 'pretend');
          took.add(
            clock.elapsedMicroseconds - online.making.elapsedMicroseconds,
          );
          written += wal.lengthSync();
          final now = db.raw.select('SELECT total_changes() AS n;').first['n']!;
          changes += (now as int) - (was as int);
        }
        took.sort();
        report['$name, ms'] = took[times ~/ 2] / 1000;
        report['$name, KB sent'] = online.bytes / times / 1024;
        report['$name, rows sent'] = online.sent / times;
        report['$name, rows written'] = changes / times;
        report['$name, KB written to disk'] = written / times / 1024;
      }

      await watch('first download', 1, (_) {});
      await watch('one application changed', 9, (i) {
        final a = online.tables['applications']![i * 11];
        a['todo'] = 'Call back $i';
        online.tables['application_changes']!.add({
          ...online.tables['application_changes']!.last,
          'id': AppDatabase.nextId(),
          'app_key': a['app_key'],
          'new_value': 'Call back $i',
          'changed_at': DateTime.now().toIso8601String(),
        });
      });
      await watch('one number typed in', 9, (i) {
        online.tables['client_counts']![i * 13]['new_clients'] = 20 + i;
      });
      await watch('one payment added', 9, (i) {
        online.tables['revenue_entries']!.add({
          ...online.tables['revenue_entries']!.last,
          'id': AppDatabase.nextId(),
        });
      });
      await watch('the whole check every 6 hours', 5, (_) {
        db.raw.execute("DELETE FROM sync_state WHERE k = 'read_full_at';");
      });

      // What's here is what's there.
      for (final MapEntry(key: t, value: pk)
          in AppDatabase.syncedTables.entries) {
        final rows = {
          for (final r in db.raw.select('SELECT * FROM $t;'))
            r[pk]: {for (final k in r.keys) k: r[k]},
        };
        expect(rows.length, online.tables[t]!.length, reason: t);
        for (final r in online.tables[t]!) {
          expect(rows[r[pk]], r, reason: t);
        }
      }
      db.close();
      dir.deleteSync(recursive: true);
      IntegrationTestWidgetsFlutterBinding.instance.reportData = report;
    });
  }, timeout: const Timeout(Duration(minutes: 10)));
}
