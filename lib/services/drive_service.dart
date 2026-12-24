import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'uploads.dart';

/// Whether the office Google Drive is connected, and to which folder.
class DriveStatus {
  const DriveStatus({
    this.configured = false,
    this.connected = false,
    this.email,
    this.rootId,
    this.rootName,
    this.admin = false,
  });

  /// The Google keys are set on the server (else nothing can connect).
  final bool configured;
  final bool connected;
  final String? email;

  /// The folder that holds the destination folders.
  final String? rootId;
  final String? rootName;
  final bool admin;

  /// Connected and the clients folder chosen: files can be shown.
  bool get ready => connected && rootId != null;

  factory DriveStatus.fromJson(Map<String, Object?> j) {
    final root = j['root'] as Map?;
    return DriveStatus(
      configured: j['configured'] == true,
      connected: j['connected'] == true,
      email: j['email'] as String?,
      rootId: root?['id'] as String?,
      rootName: root?['name'] as String?,
      admin: j['admin'] == true,
    );
  }
}

/// A file or folder in Drive.
class DriveItem {
  const DriveItem({
    required this.id,
    required this.name,
    this.mime = '',
    this.folder = false,
    this.size = 0,
    this.modified,
    this.path = const [],
    this.where = '',
  });

  final String id;
  final String name;
  final String mime;
  final bool folder;
  final int size;
  final DateTime? modified;

  /// Search results: the folders it sits in, under the clients folder
  /// ("Canada", "Brian Sample").
  final List<String> path;

  /// Office Drive search results: the folder it's in ("Visa forms").
  final String where;

  /// It in Google Drive, in the browser.
  Uri get webUrl => folder
      ? Uri.https('drive.google.com', '/drive/folders/$id')
      : Uri.https('drive.google.com', '/file/d/$id/view');

  /// Docs, Sheets and Slides come as a PDF.
  bool get isGoogleDoc =>
      mime.startsWith('application/vnd.google-apps.') && !folder;

  /// The name it's saved or opened as.
  String get fileName => isGoogleDoc ? '$name.pdf' : name;

  /// "820 KB", "2.4 MB"; empty for folders and Google Docs.
  String get sizeText {
    if (folder || isGoogleDoc || size <= 0) return '';
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).round()} KB';
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  factory DriveItem.fromJson(Map<String, Object?> j) => DriveItem(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    mime: j['mime'] as String? ?? '',
    folder: j['folder'] == true,
    size: (j['size'] as num?)?.toInt() ?? 0,
    modified: DateTime.tryParse(j['modified'] as String? ?? '')?.toLocal(),
    path: [for (final p in (j['path'] as List?) ?? const []) '$p'],
    where: j['where'] as String? ?? '',
  );
}

/// A folder of the office Drive and what's in it.
class DriveBrowse {
  const DriveBrowse({
    required this.folder,
    this.trail = const [],
    this.files = const [],
    this.drives = const [],
  });

  final DriveItem folder;

  /// The folders from the top down to [folder] (including it).
  final List<DriveItem> trail;
  final List<DriveItem> files;

  /// Shared drives (shown beside My Drive at the top).
  final List<DriveItem> drives;

  factory DriveBrowse.fromJson(Map<String, Object?> j) {
    final f = (j['folder'] as Map).cast<String, Object?>();
    return DriveBrowse(
      folder: DriveItem(
        id: f['id'] as String,
        name: f['name'] as String? ?? '',
        folder: true,
      ),
      trail: [
        for (final t in (j['trail'] as List?) ?? const [])
          DriveItem(
            id: (t as Map)['id'] as String,
            name: t['name'] as String? ?? '',
            folder: true,
          ),
      ],
      files: _items(j['files']),
      drives: _items(j['drives']),
    );
  }
}

/// A client's folder: where it is ("Canada") and what it's called.
class DriveFolder {
  const DriveFolder({
    required this.id,
    required this.name,
    this.destination = '',
  });

  final String id;
  final String name;
  final String destination;

  factory DriveFolder.fromJson(Map<String, Object?> j) => DriveFolder(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    destination: j['destination'] as String? ?? '',
  );
}

/// What a client's Files section shows: their folder and its files, or
/// folders that could be theirs and the destinations to make one in.
class StudentDrive {
  const StudentDrive({
    required this.name,
    this.folder,
    this.files = const [],
    this.matches = const [],
    this.destinations = const [],
    this.guess,
  });

  final String name;
  final DriveFolder? folder;
  final List<DriveItem> files;

  /// Folders named like them, in more than one place: which one is theirs.
  final List<DriveFolder> matches;
  final List<DriveItem> destinations;

  /// The destination their department names (e.g. Australia), if one.
  final String? guess;

  factory StudentDrive.fromJson(Map<String, Object?> j) {
    final folder = j['folder'] as Map?;
    return StudentDrive(
      name: ((j['student'] as Map?)?['name'] as String?) ?? '',
      folder: folder == null
          ? null
          : DriveFolder.fromJson(folder.cast<String, Object?>()),
      files: _items(j['files']),
      matches: [
        for (final m in (j['matches'] as List?) ?? const [])
          DriveFolder.fromJson((m as Map).cast<String, Object?>()),
      ],
      destinations: _items(j['destinations']),
      guess: j['guess'] as String?,
    );
  }
}

List<DriveItem> _items(Object? rows) => [
  for (final r in (rows as List?) ?? const [])
    DriveItem.fromJson((r as Map).cast<String, Object?>()),
];

/// The office Google Drive, through the google-drive server function. The
/// server holds Google's keys and checks each person's sign-in.
class DriveService {
  DriveService(this._call);

  final Future<Object?> Function(
    String name,
    Map<String, Object?> body, {
    Duration timeout,
  })
  _call;

  static const _fn = 'google-drive';

  Future<Map<String, Object?>> _json(
    String action, [
    Map<String, Object?> body = const {},
    Duration timeout = const Duration(seconds: 60),
  ]) async {
    final reply = await _call(_fn, {
      'action': action,
      ...body,
    }, timeout: timeout);
    if (reply is Map) return reply.cast<String, Object?>();
    if (reply is String && reply.startsWith('{')) {
      return (jsonDecode(reply) as Map).cast<String, Object?>();
    }
    throw CloudException('other', 'Unexpected answer from Drive');
  }

  Future<Uint8List> _bytes(String action, Map<String, Object?> body) async {
    final reply = await _call(_fn, {
      'action': action,
      ...body,
    }, timeout: const Duration(seconds: 120));
    if (reply is Uint8List) return reply;
    if (reply is List<int>) return Uint8List.fromList(reply);
    throw CloudException('other', 'Unexpected answer from Drive');
  }

  Future<DriveStatus> status() async =>
      DriveStatus.fromJson(await _json('status'));

  /// Admins: Google's page to agree on (opened in the browser).
  Future<Uri> connectUrl() async =>
      Uri.parse((await _json('connect'))['url'] as String);

  Future<void> disconnect() => _json('disconnect');

  /// Admins choosing the clients folder: [parent]'s folders (My Drive when
  /// null), with [parent] itself and the one above it.
  Future<({DriveItem folder, String? up, List<DriveItem> folders})> folders(
    String? parent,
  ) async {
    final j = await _json('folders', {'parent': ?parent});
    final f = (j['folder'] as Map).cast<String, Object?>();
    return (
      folder: DriveItem(
        id: f['id'] as String,
        name: f['name'] as String? ?? '',
      ),
      up: f['parent'] as String?,
      folders: _items(j['folders']),
    );
  }

  Future<void> setRoot(String folderId) =>
      _json('set_root', {'folder': folderId});

  /// A client's folder, found (and linked) by their name when it's the only
  /// one.
  Future<StudentDrive> student(String rec) async =>
      StudentDrive.fromJson(await _json('student', {'rec': rec}));

  Future<StudentDrive> link(String rec, String folderId) async {
    final j = await _json('link', {'rec': rec, 'folder': folderId});
    return StudentDrive.fromJson(j);
  }

  Future<void> unlink(String rec) => _json('unlink', {'rec': rec});

  /// Makes (or finds) the client's folder in [destinationId] and links it.
  Future<StudentDrive> create(String rec, String destinationId) async =>
      StudentDrive.fromJson(
        await _json('create', {'rec': rec, 'destination': destinationId}),
      );

  /// What's in [folderId] (inside the clients folder only).
  Future<List<DriveItem>> list(String folderId) async =>
      _items((await _json('list', {'folder': folderId}))['files']);

  Future<DriveItem> upload(
    String folderId, {
    required String name,
    required Uint8List bytes,
    String mime = '',
  }) async => DriveItem.fromJson(
    ((await Uploads.track(
              () => _json('upload', {
                'folder': folderId,
                'name': name,
                'mime': mime,
                'data': base64Encode(bytes),
              }, const Duration(seconds: 120)),
            ))['file']
            as Map)
        .cast<String, Object?>(),
  );

  Future<Uint8List> download(String fileId) =>
      _bytes('download', {'file': fileId});

  /// Files and folders named like [query] inside the clients folder.
  Future<List<DriveItem>> search(String query) async =>
      _items((await _json('search', {'query': query}))['files']);

  /// The Drive folder a task's files go to (its client's), or null.
  Future<({String? student, DriveFolder? folder})> taskFolder(
    int reportId,
  ) async {
    final j = await _json('task_folder', {'report': reportId});
    final f = j['folder'] as Map?;
    return (
      student: j['student'] as String?,
      folder: f == null ? null : DriveFolder.fromJson(f.cast()),
    );
  }

  /// Puts a task's file in its client's Drive folder.
  Future<ReportFile> taskUpload(
    int reportId, {
    required String name,
    required Uint8List bytes,
    String mime = '',
  }) async => ReportFile.fromJson(
    ((await Uploads.track(
              () => _json('task_upload', {
                'report': reportId,
                'name': name,
                'mime': mime,
                'data': base64Encode(bytes),
              }, const Duration(seconds: 120)),
            ))['file']
            as Map)
        .cast<String, Object?>(),
  );

  /// One folder of the whole office Drive (null: My Drive, with the shared
  /// drives beside it). Inside the clients folder only your own clients'
  /// folders show, unless you see every client.
  Future<DriveBrowse> browse([String? folderId]) async =>
      DriveBrowse.fromJson(await _json('browse', {'folder': ?folderId}));

  /// Files and folders anywhere in the office Drive named like [query], or
  /// the one a pasted Drive link points at.
  Future<List<DriveItem>> findAll(String query) async =>
      _items((await _json('drive_find', {'query': query.trim()}))['files']);

  /// Links a file that's already in the office Drive to a task: nothing
  /// is uploaded, and whoever can see the task opens it from Drive.
  Future<ReportFile> taskLink(int reportId, String fileId) async =>
      ReportFile.fromJson(
        ((await _json('task_link', {
                  'report': reportId,
                  'file': fileId,
                }))['file']
                as Map)
            .cast<String, Object?>(),
      );

  Future<Uint8List> taskDownload(int fileId) =>
      _bytes('task_download', {'file': fileId});

  // ---- Files on the records of tables (docs/tables.md) ----

  Map<String, Object?> _cell(int table, String rec, int column) => {
    'table': table,
    'rec': rec,
    'column': column,
  };

  /// A file on a record, for whoever sees that column of the table.
  Future<Uint8List> gridOpen(int table, String rec, int column, String file) =>
      _bytes('grid_open', {..._cell(table, rec, column), 'file': file});

  /// Puts a file in the table's Drive folder and on the record, which
  /// comes back.
  Future<Map<String, Object?>> gridAdd(
    int table,
    String rec,
    int column, {
    required String name,
    required Uint8List bytes,
    String mime = '',
  }) async =>
      ((await Uploads.track(
                () => _json('grid_add', {
                  ..._cell(table, rec, column),
                  'name': name,
                  'mime': mime,
                  'data': base64Encode(bytes),
                }, const Duration(seconds: 120)),
              ))['row']
              as Map)
          .cast();

  /// Puts a file that's already in the office Drive on a record.
  Future<Map<String, Object?>> gridLink(
    int table,
    String rec,
    int column,
    String fileId,
  ) async =>
      ((await _json('grid_link', {
                ..._cell(table, rec, column),
                'file': fileId,
              }))['row']
              as Map)
          .cast();

  /// A folder for a visa task: [linkOrId] is a pasted Drive link or a
  /// folder's id. It must be inside the clients folder.
  Future<VisaFolder> visaFolder(String linkOrId) async => VisaFolder.fromJson(
    ((await _json('visa_folder', {'folder': linkOrId.trim()}))['folder'] as Map)
        .cast<String, Object?>(),
  );

  /// Looks in visa task [reportId]'s folder now; the task as it is after.
  Future<ActivityReport> visaCheck(int reportId) async =>
      ActivityReport.fromJson(
        ((await _json('visa_check', {'report': reportId}))['task'] as Map)
            .cast<String, Object?>(),
      );
}

/// A Drive folder picked for a visa task, and where it is.
class VisaFolder {
  const VisaFolder({
    required this.id,
    required this.name,
    this.path = const [],
  });

  final String id;
  final String name;

  /// From the clients folder down to it ("Clients", "UK", "Brian Sample").
  final List<String> path;

  String get pathText => path.isEmpty ? name : path.join(' › ');

  factory VisaFolder.fromJson(Map<String, Object?> j) => VisaFolder(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    path: [for (final p in (j['path'] as List?) ?? const []) '$p'],
  );
}

final driveProvider = Provider<DriveService>(
  (ref) => DriveService(ref.read(cloudSyncProvider.notifier).callEdgeAsUser),
);

/// The Drive connection, asked once per sign-in (refreshed after changes).
final driveStatusProvider = FutureProvider<DriveStatus>((ref) async {
  ref.watch(sessionProvider);
  return ref.read(driveProvider).status();
});

/// Words for a Drive refusal.
String describeDriveError(Object e) {
  final code = e is CloudException ? e.code : '';
  return switch (code) {
    'drive_not_connected' =>
      'Google Drive isn’t connected yet. An admin connects it in Settings › '
          'Connections.',
    'drive_no_root' =>
      'An admin needs to choose the clients folder in Settings › Connections.',
    'drive_reconnect' =>
      'Google Drive needs connecting again: an admin can do it in Settings › '
          'Connections.',
    'drive_not_configured' =>
      'The Google keys aren’t set on the server yet (GOOGLE_CLIENT_ID and '
          'GOOGLE_CLIENT_SECRET).',
    'drive_missing' => 'That isn’t in Drive any more.',
    'drive_unreachable' => 'Google Drive didn’t answer. Try again in a moment.',
    'no_visa_folder' =>
      'This visa task has no Drive folder. Whoever gave it can add one.',
    'drive_no_client_folder' =>
      'This task’s client has no Drive folder yet. Open them in Student '
          'tracker to make one.',
    'file_too_big' => 'That file is too big for Drive here (20 MB at most).',
    'blocked_file_type' =>
      'Programs and scripts (like .exe or .bat) can’t be put in Drive from '
          'here. Send a document, photo or PDF instead.',
    'drive_not_a_file' => 'That’s a folder. Open it and choose a file.',
    'too_many_files' =>
      'A task holds 20 files at most. Remove one to add another.',
    'file_name_required' => 'That file has no name in Drive.',
    'not_allowed' || 'no_access' => 'You can’t open that.',
    'needs_update' =>
      'Google Drive isn’t set up on the server yet (it needs the update).',
    'not_signed_in' => 'Sign in again to use Google Drive.',
    _ =>
      e is CloudException
          ? 'Google Drive didn’t work just now. Try again.'
          : 'Google Drive can’t be reached. Check the internet connection.',
  };
}
