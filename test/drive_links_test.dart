import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/daily_report.dart';
import 'package:client_tracker/screens/daily_reports/task_files.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/drive_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_fixtures.dart';

const _folder = 'application/vnd.google-apps.folder';

Map<String, Object?> _item(
  String id,
  String name, {
  String mime = 'application/pdf',
  int size = 0,
  String where = '',
}) => {
  'id': id,
  'name': name,
  'mime': mime,
  'folder': mime == _folder,
  'size': size,
  'modified': '2026-12-10T09:00:00Z',
  'where': where,
};

/// The google-drive function for linking: the whole office Drive (My
/// Drive with an Office folder, a shared drive), search, and task links.
class _Drive {
  final calls = <Map<String, Object?>>[];
  var _next = 300;

  /// Refuse linking with this code.
  String? refuse;

  /// Folders can't be read.
  bool down = false;

  final names = <String, (String, String)>{
    'fileProfile01': ('Company profile.pdf', 'application/pdf'),
    'fileChecklist': ('Visa checklist', 'application/vnd.google-apps.document'),
    'fileFees00001': (
      'Fee structure 2027.xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    ),
  };

  Future<Object?> call(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    expect(name, 'google-drive');
    calls.add(body);
    switch (body['action']) {
      case 'status':
        return {
          'configured': true,
          'connected': true,
          'email': 'office@example.com',
          'root': {'id': 'rootClients001', 'name': 'Clients'},
          'admin': false,
        };
      case 'task_folder':
        return {'student': null, 'folder': null};
      case 'browse':
        if (down) throw CloudException('server_error');
        final at = body['folder'] as String?;
        if (at == null) {
          return {
            'folder': {'id': 'myDriveRoot01', 'name': 'My Drive'},
            'trail': [
              {'id': 'myDriveRoot01', 'name': 'My Drive'},
            ],
            'files': [
              _item('folderOffice1', 'Office', mime: _folder),
              _item('rootClients001', 'Clients', mime: _folder),
              _item('fileProfile01', 'Company profile.pdf', size: 482000),
              _item(
                'fileSetup0001',
                'setup.exe',
                mime: 'application/octet-stream',
                size: 90000,
              ),
            ],
            'drives': [_item('sharedTeam001', 'Team', mime: _folder)],
          };
        }
        return {
          'folder': {'id': at, 'name': 'Office'},
          'trail': [
            {'id': 'myDriveRoot01', 'name': 'My Drive'},
            {'id': at, 'name': 'Office'},
          ],
          'files': [
            _item(
              'fileChecklist',
              'Visa checklist',
              mime: 'application/vnd.google-apps.document',
            ),
          ],
          'drives': [],
        };
      case 'drive_find':
        final q = (body['query'] as String).toLowerCase();
        return {
          'files': [
            if ('fee structure 2027.xlsx'.contains(q))
              _item(
                'fileFees00001',
                'Fee structure 2027.xlsx',
                mime: names['fileFees00001']!.$2,
                size: 52000,
                where: 'Finance',
              ),
          ],
        };
      case 'task_link':
        if (refuse != null) throw CloudException(refuse!);
        final id = body['file'] as String;
        final (n, mime) = names[id]!;
        return {
          'file': {
            'id': _next++,
            'report_id': body['report'],
            'user_id': 9,
            'user_name': 'Grace Otieno',
            'name': n,
            'mime': mime,
            'size': mime.contains('google-apps') ? 0 : 482000,
            'created_at': '2026-12-20T10:00:00Z',
            'drive': true,
            'drive_id': id,
            'linked': true,
          },
        };
      case 'task_download':
        return Uint8List.fromList(utf8.encode('From Drive.'));
    }
    throw CloudException('bad_request');
  }

  Iterable<Object?> actions() => calls.map((c) => c['action']);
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

  late _Drive drive;
  setUp(() => drive = _Drive());

  final task = ActivityReport.fromJson({
    'id': 21,
    'user_id': 9,
    'description': 'Send the visa checklist to the new intake',
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(900, 760),
    double ratio = 1,
    Brightness brightness = Brightness.light,
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          driveProvider.overrideWithValue(DriveService(drive.call)),
          driveStatusProvider.overrideWith(
            (ref) => ref.read(driveProvider).status(),
          ),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (name == 'report_files') return [];
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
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
  }

  Finder item(String id) => find.byKey(ValueKey('drive-link-item-$id'));

  testWidgets('Drive that couldn’t be read is read again with Try again', (
    tester,
  ) async {
    await pump(tester);
    drive.down = true;
    await tester.tap(find.byKey(const ValueKey('file-link-drive')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drive-link-error')), findsOneWidget);
    drive.down = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drive-link-error')), findsNothing);
    expect(item('folderOffice1'), findsOneWidget);
  });

  testWidgets('files already in the office Drive are linked, not uploaded', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('None yet'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('file-link-drive')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drive-link-picker')), findsOneWidget);
    expect(drive.calls.last, {'action': 'browse'});
    expect(find.text('Shared drive'), findsOneWidget);

    // Programs can't be ticked; the button counts what's ticked.
    expect(find.textContaining('Programs can’t be linked'), findsOneWidget);
    await tester.tap(item('fileSetup0001'));
    await tester.pump();
    expect(find.text('Link files'), findsOneWidget);
    await tester.tap(item('fileProfile01'));
    await tester.pump();
    expect(find.text('Link 1 file'), findsOneWidget);

    // Into a folder (what's ticked stays ticked), and back by the trail.
    await tester.tap(item('folderOffice1'));
    await tester.pumpAndSettle();
    expect(drive.calls.last, {'action': 'browse', 'folder': 'folderOffice1'});
    expect(find.textContaining('Google file · opens as PDF'), findsOneWidget);
    await tester.tap(item('fileChecklist'));
    await tester.pumpAndSettle();
    expect(find.text('Link 2 files'), findsOneWidget);
    if (capture) await shot('drive-link-picker');

    await tester.tap(find.byKey(const ValueKey('drive-link-done')));
    await tester.pumpAndSettle();
    expect(drive.calls.where((c) => c['action'] == 'task_link').toList(), [
      {'action': 'task_link', 'report': 21, 'file': 'fileProfile01'},
      {'action': 'task_link', 'report': 21, 'file': 'fileChecklist'},
    ]);
    expect(drive.actions(), isNot(contains('task_upload')));
    expect(find.text('Files   2'), findsOneWidget);
    expect(find.textContaining('Linked from Drive'), findsNWidgets(2));
    // A Google Doc shows no size, and every linked file opens in Drive.
    expect(find.textContaining('0 B'), findsNothing);
    expect(find.byKey(const ValueKey('file-drive-300')), findsOneWidget);
    expect(find.byKey(const ValueKey('file-drive-301')), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('file-drive-301')))
          .tooltip,
      'Open in Google Drive',
    );
    if (capture) await shot('drive-linked-files');

    // The Doc opens (as a PDF) through the app, from Drive.
    // (Not settled: the test bytes aren't a real PDF, so it keeps trying.)
    await tester.tap(find.byKey(const ValueKey('file-preview-301')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(drive.calls.last, {'action': 'task_download', 'file': 301});
  });

  testWidgets('search the whole Drive; a refusal is said in words', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('file-link-drive')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('drive-link-search')),
      'fee',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(drive.calls.last, {'action': 'drive_find', 'query': 'fee'});
    expect(find.text('1 found'), findsOneWidget);
    expect(find.textContaining('in Finance'), findsOneWidget);
    await tester.tap(item('fileFees00001'));
    await tester.pump();

    drive.refuse = 'no_access';
    await tester.tap(find.byKey(const ValueKey('drive-link-done')));
    await tester.pumpAndSettle();
    expect(find.text('You can’t open that.'), findsOneWidget);
    expect(find.byKey(const ValueKey('files-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('drive-link-picker')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without Drive connected there is no From Drive button', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          driveProvider.overrideWithValue(
            DriveService((name, body, {timeout = Duration.zero}) async {
              if (body['action'] == 'status') {
                return {'configured': true, 'connected': false};
              }
              throw CloudException('drive_not_connected');
            }),
          ),
          driveStatusProvider.overrideWith(
            (ref) => ref.read(driveProvider).status(),
          ),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (name == 'report_files') return [];
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: TaskFiles(
              task: task,
              meta: sampleReportsStart().meta,
              admin: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('file-attach')), findsOneWidget);
    expect(find.byKey(const ValueKey('file-link-drive')), findsNothing);
  });

  testWidgets('picker at Samsung tablet portrait, dark, bigger text', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(720, 1152),
      brightness: Brightness.dark,
      text: 1.15,
    );
    await tester.tap(find.byKey(const ValueKey('file-link-drive')));
    await tester.pumpAndSettle();
    await tester.tap(item('fileProfile01'));
    await tester.pumpAndSettle();
    if (capture) await shot('tablet-portrait-dark-drive-link-picker');
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker on a high-resolution screen', (tester) async {
    await pump(tester, size: const Size(3000, 2000), ratio: 2);
    await tester.tap(find.byKey(const ValueKey('file-link-drive')));
    await tester.pumpAndSettle();
    await tester.tap(item('folderOffice1'));
    await tester.pumpAndSettle();
    await tester.tap(item('fileChecklist'));
    await tester.pumpAndSettle();
    if (capture) await shot('hi-res-drive-link-picker');
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker on a phone', (tester) async {
    await pump(tester, size: const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('file-link-drive')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drive-link-picker')), findsOneWidget);
    if (capture) await shot('phone-drive-link-picker');
    expect(tester.takeException(), isNull);
  });
}
