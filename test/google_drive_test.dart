import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/daily_report.dart';
import 'package:client_tracker/screens/daily_reports/task_files.dart';
import 'package:client_tracker/screens/drive/drive_files.dart';
import 'package:client_tracker/screens/settings/drive_section.dart';
import 'package:client_tracker/screens/students/students_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/providers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';
import 'test_helpers.dart';

/// Picks [files] (name, bytes) when asked.
class _Picker extends FilePicker {
  _Picker(this.files);
  final List<(String, List<int>)> files;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    for (final (name, bytes) in files)
      PlatformFile(
        name: name,
        size: bytes.length,
        bytes: Uint8List.fromList(bytes),
      ),
  ]);
}

/// The office Drive, as the google-drive function shows it: Clients ›
/// Canada / Australia › client folders. Every call is kept.
class _Drive {
  final calls = <Map<String, Object?>>[];
  bool configured = true;
  bool connected = true;

  /// Files going up find no connection.
  bool offline = false;

  /// Uploads wait for this.
  Completer<void>? hold;
  String? root = 'rootClients001';

  /// id → (name, parent, mime, size, text)
  final items = <String, (String, String, String, int, String)>{
    'officeFolder01': ('Office', 'root', _folder, 0, ''),
    'rootClients001': ('Clients', 'officeFolder01', _folder, 0, ''),
    'destCanada0001': ('Canada', 'rootClients001', _folder, 0, ''),
    'destAustralia1': ('Australia', 'rootClients001', _folder, 0, ''),
    'folderDoreen01': (
      'DOREEN KIPTOO - Canada',
      'destCanada0001',
      _folder,
      0,
      '',
    ),
    'folderVisa0001': ('Visa docs', 'folderDoreen01', _folder, 0, ''),
    'filePassport01': (
      'passport.pdf',
      'folderDoreen01',
      'application/pdf',
      482000,
      '',
    ),
    'fileOffer00001': (
      'Offer letter',
      'folderDoreen01',
      'application/vnd.google-apps.document',
      0,
      '',
    ),
    'fileNotes00001': (
      'notes.txt',
      'folderDoreen01',
      'text/plain',
      24,
      'Biometrics on 14 Dec.',
    ),
    'fileBiomet0001': (
      'biometrics.jpg',
      'folderVisa0001',
      'image/jpeg',
      1200000,
      '',
    ),
    'folderIvyCa001': ('Ivy Bungei', 'destCanada0001', _folder, 0, ''),
    'folderIvyAu001': ('IVY BUNGEI', 'destAustralia1', _folder, 0, ''),
  };

  /// Student tracker record → linked folder.
  final links = <String, String>{'r1': 'folderDoreen01'};

  static const _folder = 'application/vnd.google-apps.folder';
  static const _names = {
    'r1': 'Doreen Kiptoo',
    'r2': 'Ivy Bungei',
    'r5': 'New Student',
  };

  Map<String, Object?> _item(String id) {
    final (name, _, mime, size, _) = items[id]!;
    return {
      'id': id,
      'name': name,
      'mime': mime,
      'folder': mime == _folder,
      'size': size,
      'modified': '2026-12-10T09:00:00Z',
    };
  }

  List<Map<String, Object?>> _children(String id) {
    final kids = [
      for (final e in items.entries)
        if (e.value.$2 == id) e.key,
    ];
    kids.sort((a, b) {
      final fa = items[a]!.$3 == _folder, fb = items[b]!.$3 == _folder;
      if (fa != fb) return fa ? -1 : 1;
      return items[a]!.$1.compareTo(items[b]!.$1);
    });
    return [for (final k in kids) _item(k)];
  }

  List<String> _path(String id) {
    final out = <String>[];
    var at = items[id]!.$2;
    while (at != root) {
      out.insert(0, items[at]!.$1);
      at = items[at]!.$2;
    }
    return out;
  }

  Map<String, Object?> _folderOf(String id) => {
    'id': id,
    'name': items[id]!.$1,
    'destination': items[items[id]!.$2]!.$1,
  };

  int _next = 0;

  Future<Object?> call(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    expect(name, 'google-drive');
    calls.add(body);
    final rec = body['rec'] as String?;
    switch (body['action']) {
      case 'status':
        return {
          'configured': configured,
          'connected': connected,
          'email': connected ? 'office@example.com' : null,
          'root': root == null ? null : {'id': root, 'name': items[root]!.$1},
          'admin': true,
        };
      case 'folders':
        final parent = (body['parent'] as String?) ?? 'root';
        return {
          'folder': {
            'id': parent,
            'name': parent == 'root' ? 'My Drive' : items[parent]!.$1,
            'parent': parent == 'root' ? null : items[parent]!.$2,
          },
          'folders': [
            for (final f in _children(parent))
              if (f['folder'] == true) f,
          ],
        };
      case 'set_root':
        root = body['folder'] as String;
        return {
          'root': {'id': root, 'name': items[root]!.$1},
        };
      case 'disconnect':
        connected = false;
        root = null;
        return {'ok': true};
      case 'student':
        final linked = links[rec];
        final matches = [
          for (final e in items.entries)
            if (linked == null &&
                e.value.$3 == _folder &&
                e.value.$1.toLowerCase().contains(_names[rec]!.toLowerCase()) &&
                e.value.$2.startsWith('dest'))
              _folderOf(e.key),
        ];
        return {
          'student': {'rec': rec, 'name': _names[rec]},
          'folder': linked == null ? null : _folderOf(linked),
          'matches': matches,
          'destinations': linked == null
              ? [
                  for (final f in _children(root!))
                    if (f['folder'] == true) f,
                ]
              : [],
          'guess': null,
          'files': linked == null ? [] : _children(linked),
        };
      case 'link':
        links[rec!] = body['folder'] as String;
        return {
          'folder': _folderOf(links[rec]!),
          'files': _children(links[rec]!),
        };
      case 'unlink':
        links.remove(rec);
        return {'ok': true};
      case 'create':
        final id = 'folderMade${_next++}000';
        items[id] = (
          _names[rec]!,
          body['destination'] as String,
          _folder,
          0,
          '',
        );
        links[rec!] = id;
        return {'folder': _folderOf(id), 'files': []};
      case 'list':
        return {
          'path': _path(body['folder'] as String),
          'files': _children(body['folder'] as String),
        };
      case 'upload':
        await hold?.future;
        if (offline) throw CloudException('offline');
        final id = 'fileUp${_next++}000000';
        final bytes = base64Decode(body['data'] as String);
        items[id] = (
          body['name'] as String,
          body['folder'] as String,
          'text/plain',
          bytes.length,
          utf8.decode(bytes),
        );
        return {'file': _item(id)};
      case 'download':
        return Uint8List.fromList(utf8.encode(items[body['file']]!.$5));
      case 'search':
        final q = (body['query'] as String).toLowerCase();
        return {
          'files': [
            for (final id in items.keys)
              if (items[id]!.$1.toLowerCase().contains(q) &&
                  id != root &&
                  _underRoot(id))
                {..._item(id), 'path': _path(id)},
          ],
        };
      case 'task_folder':
        return {
          'student': 'Doreen Kiptoo',
          'folder': _folderOf('folderDoreen01'),
        };
      case 'task_upload':
        await hold?.future;
        final bytes = base64Decode(body['data'] as String);
        items['fileTask000001'] = (
          body['name'] as String,
          'folderDoreen01',
          'text/plain',
          bytes.length,
          utf8.decode(bytes),
        );
        return {
          'file': {
            'id': 77,
            'report_id': body['report'],
            'user_id': 9,
            'user_name': 'Grace Otieno',
            'name': body['name'],
            'mime': 'text/plain',
            'size': bytes.length,
            'created_at': '2026-12-12T10:00:00Z',
            'drive': true,
          },
        };
      case 'task_download':
        return Uint8List.fromList(utf8.encode('From Drive.'));
    }
    throw CloudException('bad_request');
  }

  bool _underRoot(String id) {
    var at = items[id]!.$2;
    while (at != 'root') {
      if (at == root) return true;
      at = items[at]!.$2;
    }
    return false;
  }

  Iterable<Object?> actions() => calls.map((c) => c['action']);
}

/// What students_read sends someone who sees every student.
Map<String, Object?> _students() {
  Map<String, Object?> s(String id, String name, String dept) => {
    'id': id,
    'n': name,
    's': 'Ongoing',
    'd': dept,
    'c': 'Tori',
    'u': 15,
    'f': 1,
  };
  return {
    'version': 'v1',
    'columns': [
      {'name': 'Student Name', 'type': 'singleLineText'},
      {'name': 'Notes', 'type': 'multilineText'},
      {'name': 'POC', 'type': 'singleSelect'},
      {'name': 'Assigned department', 'type': 'singleSelect'},
      {'name': 'Status', 'type': 'singleSelect'},
    ],
    'shared': <String>[],
    'me': 15,
    'sees_all': true,
    'manages': false,
    'with_finished': false,
    'finished': 0,
    'finished_mine': 0,
    'last_ok_at': '2026-12-11T10:00:00Z',
    'students': [
      s('r1', 'Doreen Kiptoo', 'Application- Canada'),
      s('r2', 'Ivy Bungei', 'Visa'),
      s('r5', 'New Student', 'IELTS'),
    ],
  };
}

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

  late AppDatabase db;
  late _Drive drive;
  setUp(() {
    db = openWorkspaceTestDatabase();
    drive = _Drive();
  });
  tearDown(() => db.close());

  List<Override> driveOverrides() => [
    driveProvider.overrideWithValue(DriveService(drive.call)),
    driveStatusProvider.overrideWith((ref) => ref.read(driveProvider).status()),
  ];

  Future<void> pumpStudents(
    WidgetTester tester, {
    Size size = const Size(1200, 1400),
    Brightness brightness = Brightness.light,
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          studentsProvider.overrideWithValue(
            StudentsService((name, [p]) async {
              switch (name) {
                case 'students_read':
                  return _students();
                case 'students_notes':
                  return {};
              }
              return null;
            }),
          ),
          ...driveOverrides(),
        ],
        child: MaterialApp(
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const Scaffold(body: StudentsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('All students'));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String rec) async {
    await tester.tap(find.byKey(ValueKey('student-$rec')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('student-drive')));
    await tester.pumpAndSettle();
  }

  testWidgets('a client’s Files: their Drive folder, its folders, opening '
      'a file and uploading', (tester) async {
    await pumpStudents(tester);
    await open(tester, 'r1');
    expect(
      find.text('Canada › DOREEN KIPTOO - Canada'),
      findsOneWidget,
      reason: 'where their folder is',
    );
    final files = find.byKey(const ValueKey('drive-files'));
    expect(
      find.descendant(of: files, matching: find.text('passport.pdf')),
      findsOneWidget,
    );
    expect(find.text('Google file · opens as PDF · 10 Dec 2026'), findsOne);
    if (capture) await shot('drive-student-files');

    // Into Visa docs, and back by the trail.
    await tester.tap(find.text('Visa docs'));
    await tester.pumpAndSettle();
    expect(find.text('biometrics.jpg'), findsOneWidget);
    expect(find.text('passport.pdf'), findsNothing);
    await tester.tap(find.text('DOREEN KIPTOO - Canada').last);
    await tester.pumpAndSettle();
    expect(find.text('passport.pdf'), findsOneWidget);

    // A text file opens in the preview, fetched through Drive.
    await tester.tap(find.text('notes.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Biometrics on 14 Dec.'), findsOneWidget);
    expect(drive.calls.last, {'action': 'download', 'file': 'fileNotes00001'});
    await tester.tap(find.byKey(const ValueKey('file-preview-close')));
    await tester.pumpAndSettle();

    // Upload goes to their folder, and the list shows it.
    FilePicker.platform = _Picker([('receipt.txt', utf8.encode('Paid.'))]);
    await tester.tap(find.byKey(const ValueKey('drive-upload')));
    await tester.pumpAndSettle();
    final up = drive.calls.firstWhere((c) => c['action'] == 'upload');
    expect(up['folder'], 'folderDoreen01');
    expect(up['name'], 'receipt.txt');
    expect(utf8.decode(base64Decode(up['data'] as String)), 'Paid.');
    expect(find.text('receipt.txt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('two folders named like the client: pick theirs, then unlink', (
    tester,
  ) async {
    await pumpStudents(tester);
    await open(tester, 'r2');
    expect(
      find.text('Folders named like Ivy Bungei: which one is theirs?'),
      findsOneWidget,
    );
    expect(find.text('Canada › Ivy Bungei'), findsOneWidget);
    expect(find.text('Australia › IVY BUNGEI'), findsOneWidget);
    if (capture) await shot('drive-student-matches');
    await tester.tap(find.byKey(const ValueKey('drive-link-folderIvyAu001')));
    await tester.pumpAndSettle();
    expect(drive.links['r2'], 'folderIvyAu001');
    expect(find.text('Australia › IVY BUNGEI'), findsOneWidget);
    expect(find.byKey(const ValueKey('drive-empty')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('drive-folder-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drive-unlink')));
    await tester.pumpAndSettle();
    expect(drive.links.containsKey('r2'), isFalse);
    expect(find.byKey(const ValueKey('drive-no-folder')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no folder yet: make one in a destination', (tester) async {
    await pumpStudents(tester);
    await open(tester, 'r5');
    expect(
      find.text('No folder named New Student in the destination folders.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('drive-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drive-dest-destCanada0001')));
    await tester.pumpAndSettle();
    final made = drive.calls.firstWhere((c) => c['action'] == 'create');
    expect(made, {
      'action': 'create',
      'rec': 'r5',
      'destination': 'destCanada0001',
    });
    expect(find.text('Canada › New Student'), findsOneWidget);
    expect(find.byKey(const ValueKey('drive-upload')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Search Google Drive from Student tracker', (tester) async {
    await pumpStudents(tester);
    await tester.tap(find.byKey(const ValueKey('students-drive-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('drive-search-field')),
      'doreen',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(drive.calls.last, {'action': 'search', 'query': 'doreen'});
    final results = find.byKey(const ValueKey('drive-search-results'));
    expect(
      find.descendant(of: results, matching: find.text('Canada')),
      findsOneWidget,
      reason: 'the folders it sits in',
    );
    if (capture) await shot('drive-search');
    await tester.tap(find.text('DOREEN KIPTOO - Canada'));
    await tester.pumpAndSettle();
    expect(find.text('Visa docs'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drive-search-back')));
    await tester.pumpAndSettle();
    expect(results, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Drive not connected: no Files section and no search', (
    tester,
  ) async {
    drive.connected = false;
    drive.root = null;
    await pumpStudents(tester);
    expect(find.byKey(const ValueKey('students-drive-search')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('student-r1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('student-drive')), findsNothing);
    expect(drive.actions(), isNot(contains('student')));
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: driveOverrides(),
        child: MaterialApp(
          theme: buildAppTheme(brightness),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(24),
              child: DriveSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Settings: keys missing, then not connected', (tester) async {
    drive.configured = false;
    drive.connected = false;
    drive.root = null;
    await pumpSettings(tester);
    expect(find.byKey(const ValueKey('drive-not-configured')), findsOneWidget);
    expect(find.byKey(const ValueKey('drive-connect')), findsNothing);
    drive.configured = true;
    await pumpSettings(tester);
    expect(find.byKey(const ValueKey('drive-connect')), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
    if (capture) await shot('drive-settings-connect');
  });

  testWidgets('Settings: choose the clients folder, then disconnect', (
    tester,
  ) async {
    drive.root = null;
    await pumpSettings(tester, brightness: Brightness.dark);
    expect(find.text('office@example.com'), findsOneWidget);
    expect(find.text('Not chosen yet'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drive-choose-root')));
    await tester.pumpAndSettle();
    // My Drive can't be chosen; go into Office › Clients.
    final choose = find.byKey(const ValueKey('drive-picker-choose'));
    expect(tester.widget<FilledButton>(choose).onPressed, isNull);
    await tester.tap(find.text('Office'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clients'));
    await tester.pumpAndSettle();
    expect(find.text('Canada'), findsOneWidget);
    if (capture) await shot('drive-settings-picker');
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(drive.calls.firstWhere((c) => c['action'] == 'set_root'), {
      'action': 'set_root',
      'folder': 'rootClients001',
    });
    expect(find.text('Clients'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    if (capture) await shot('drive-settings-connected');

    await tester.tap(find.byKey(const ValueKey('drive-disconnect')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nothing in Drive is deleted'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drive-disconnect-confirm')));
    await tester.pumpAndSettle();
    expect(drive.actions(), contains('disconnect'));
    expect(find.byKey(const ValueKey('drive-connect')), findsOneWidget);
  });

  testWidgets('closing a task while its files go up: the rest still go', (
    tester,
  ) async {
    drive.hold = Completer();
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...driveOverrides(),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService(
              (name, [p]) async =>
                  name == 'report_files' ? [] : sampleReportCalls(name, p),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: shown,
              builder: (_, on, _) => on
                  ? TaskFiles(
                      task: ActivityReport.fromJson({
                        'id': 21,
                        'user_id': 9,
                        'description': 'Send Doreen’s receipt',
                        'reference': 'Student tracker: Doreen Kiptoo',
                      }),
                      meta: sampleReportsStart().meta,
                      admin: false,
                    )
                  : const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    FilePicker.platform = _Picker([
      ('one.txt', utf8.encode('1')),
      ('two.txt', utf8.encode('2')),
      ('three.exe', utf8.encode('3')),
    ]);
    await tester.tap(find.byKey(const ValueKey('file-attach')));
    await tester.pump();
    shown.value = false;
    await tester.pump();
    drive.hold!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(
      [
        for (final c in drive.calls)
          if (c['action'] == 'task_upload') c['name'],
      ],
      ['one.txt', 'two.txt'],
    );
    // What couldn't go is still said.
    expect(find.textContaining('three.exe is a program'), findsOne);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a client’s record closed while files go up: they all go, and '
      'how it went is said', (tester) async {
    drive.hold = Completer();
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: driveOverrides(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: shown,
              builder: (_, on, _) => on
                  ? const SingleChildScrollView(
                      child: StudentDriveFiles(
                        rec: 'r1',
                        name: 'Doreen Kiptoo',
                      ),
                    )
                  : const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    FilePicker.platform = _Picker([
      ('one.txt', utf8.encode('1')),
      ('two.txt', utf8.encode('2')),
    ]);
    await tester.tap(find.byKey(const ValueKey('drive-upload')));
    await tester.pump();
    await tester.pump();
    shown.value = false;
    await tester.pump();
    drive.hold!.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(
      [
        for (final c in drive.calls)
          if (c['action'] == 'upload') c['name'],
      ],
      ['one.txt', 'two.txt'],
    );
    expect(find.text('Doreen Kiptoo: 2 files uploaded'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a file that found no connection is sent once more', (
    tester,
  ) async {
    await pumpStudents(tester);
    await open(tester, 'r1');
    drive.offline = true;
    FilePicker.platform = _Picker([
      ('receipt.txt', utf8.encode('Paid.')),
      ('setup.exe', utf8.encode('x')),
    ]);
    await tester.tap(find.byKey(const ValueKey('drive-upload')));
    await tester.pumpAndSettle();
    expect(find.text('2 files not uploaded'), findsOneWidget);
    drive.offline = false;
    final again = find.byKey(const ValueKey('drive-sending-again'));
    await tester.ensureVisible(again);
    await tester.tap(again);
    await tester.pumpAndSettle();
    expect(drive.items.values.map((f) => f.$1), contains('receipt.txt'));
    // The program still isn't sent, and there is nothing left to try.
    expect(find.text('1 file not uploaded'), findsOneWidget);
    expect(again, findsNothing);
  });

  testWidgets('a task’s files go to its client’s Drive folder and open '
      'from there', (tester) async {
    final calls = <String>[];
    final task = ActivityReport.fromJson({
      'id': 21,
      'user_id': 9,
      'description': 'Send Doreen’s receipt',
      'reference': 'Student tracker: Doreen Kiptoo',
    });
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...driveOverrides(),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              calls.add(name);
              if (name == 'report_files') {
                return [
                  {
                    'id': 5,
                    'report_id': 21,
                    'user_id': 9,
                    'user_name': 'Grace Otieno',
                    'name': 'old-scan.txt',
                    'mime': 'text/plain',
                    'size': 10,
                    'created_at': '2026-12-10T10:00:00Z',
                  },
                ];
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: TaskFiles(
                task: task,
                meta: sampleReportsStart().meta,
                admin: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'New files go to Doreen Kiptoo’s Drive folder (Canada › DOREEN '
        'KIPTOO - Canada).',
      ),
      findsOneWidget,
    );
    FilePicker.platform = _Picker([('receipt.txt', utf8.encode('Paid.'))]);
    await tester.tap(find.byKey(const ValueKey('file-attach')));
    await tester.pumpAndSettle();
    expect(drive.actions(), contains('task_upload'));
    expect(calls, isNot(contains('report_file_add')));
    expect(find.textContaining('Google Drive · Grace'), findsOneWidget);
    if (capture) await shot('drive-task-files');

    // Opening it comes from Drive; the old one from the task.
    await tester.tap(find.byKey(const ValueKey('file-preview-77')));
    await tester.pumpAndSettle();
    expect(find.text('From Drive.'), findsOneWidget);
    expect(drive.calls.last, {'action': 'task_download', 'file': 77});
    expect(tester.takeException(), isNull);
  });

  testWidgets('Files section at Samsung tablet portrait, dark, bigger text', (
    tester,
  ) async {
    await pumpStudents(
      tester,
      size: const Size(720, 1152),
      brightness: Brightness.dark,
      text: 1.15,
    );
    await open(tester, 'r1');
    expect(find.byKey(const ValueKey('drive-files')), findsOneWidget);
    if (capture) await shot('tablet-portrait-dark-drive-files');
    expect(tester.takeException(), isNull);
  });
}
