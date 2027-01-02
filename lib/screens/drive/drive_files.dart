import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/drive_service.dart';
import '../../services/file_delivery.dart';
import '../../services/photo_text.dart' show photoDropSupported;
import '../../services/risky_files.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../daily_reports/file_preview.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';

/// An icon for a file by its name (or a folder).
IconData driveIcon(DriveItem f) {
  if (f.folder) return Icons.folder_outlined;
  if (f.mime == 'application/vnd.google-apps.spreadsheet') {
    return Icons.table_chart_outlined;
  }
  if (f.isGoogleDoc) return Icons.description_outlined;
  final n = f.name.toLowerCase();
  final ext = n.contains('.') ? n.substring(n.lastIndexOf('.') + 1) : '';
  return switch (ext) {
    'pdf' => Icons.picture_as_pdf_outlined,
    'png' ||
    'jpg' ||
    'jpeg' ||
    'gif' ||
    'webp' ||
    'heic' => Icons.image_outlined,
    'xls' || 'xlsx' || 'csv' => Icons.table_chart_outlined,
    'doc' || 'docx' || 'txt' || 'rtf' => Icons.description_outlined,
    'zip' || 'rar' || '7z' => Icons.folder_zip_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

/// Opens a Drive file: photos, PDFs and text in a window here, anything
/// else in the computer's app for it (or saved where that can't be done).
/// [load] fetches it another way; [describe] says why it couldn't be.
Future<void> openDriveFile(
  BuildContext context,
  DriveService drive,
  DriveItem f, {
  Future<Uint8List> Function()? load,
  String Function(Object error)? describe,
}) async {
  load ??= () => drive.download(f.id);
  final name = f.fileName;
  Future<void> save(Uint8List bytes) async {
    final dot = name.lastIndexOf('.');
    await saveFileBytes(
      dialogTitle: 'Save $name',
      defaultName: name,
      extensions: [if (dot > 0) name.substring(dot + 1)],
      bytes: bytes,
      fromOthers: true,
    );
  }

  Future<void> hand(Uint8List bytes) async {
    if (!await launchFileBytes(name: name, bytes: bytes)) await save(bytes);
  }

  if (previewKindOf(name) != PreviewKind.none) {
    await showFilePreview(
      context,
      file: ReportFile(id: 0, reportId: 0, name: name, size: f.size),
      load: load,
      describe: describe,
      onOpen: hand,
      onSave: save,
    );
    return;
  }
  await hand(await load());
}

final _when = DateFormat('d MMM y');

/// One row: icon, name, size and date; tap to open (or go into a folder).
class DriveRow extends StatelessWidget {
  const DriveRow({
    super.key,
    required this.item,
    required this.onTap,
    this.busy = false,
    this.subtitle,
  });

  final DriveItem item;
  final VoidCallback? onTap;
  final bool busy;

  /// Instead of size and date (search results show where it is).
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final meta =
        subtitle ??
        [
          if (item.folder) 'Folder',
          if (item.isGoogleDoc) 'Google file · opens as PDF',
          if (item.sizeText.isNotEmpty) item.sizeText,
          if (item.modified != null) _when.format(item.modified!),
        ].join(' · ');
    return InkWell(
      key: ValueKey('drive-item-${item.id}'),
      onTap: busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
        child: Row(
          children: [
            Icon(
              driveIcon(item),
              size: 20,
              color: item.folder ? c.accent : c.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (busy)
              const Padding(padding: EdgeInsets.all(8), child: LogoLoading())
            else
              Icon(
                item.folder ? Icons.chevron_right : Icons.open_in_new,
                size: 18,
                color: c.textMuted,
              ),
          ],
        ),
      ),
    );
  }
}

/// A bordered list of rows.
class DriveList extends StatelessWidget {
  const DriveList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, w) in children.indexed) ...[
            if (i > 0) Divider(height: 1, color: c.borderSubtle),
            w,
          ],
        ],
      ),
    );
  }
}

/// A client's Files, from their folder in the office Google Drive: open,
/// go into folders, and upload. With no folder linked yet: the folders
/// named like them to pick from, or one made in a destination.
class StudentDriveFiles extends ConsumerStatefulWidget {
  const StudentDriveFiles({super.key, required this.rec, required this.name});

  /// Their Student tracker record.
  final String rec;
  final String name;

  /// Tests: whether files can be dropped (Windows only otherwise).
  @visibleForTesting
  static bool? debugDrop;

  @override
  ConsumerState<StudentDriveFiles> createState() => _StudentDriveFilesState();
}

enum SendState { waiting, sending, done, failed }

/// A dropped file over the 20 MB limit, found by its length.
class _TooBig implements Exception {
  const _TooBig();
}

/// One file being uploaded to a Drive folder, and how it went.
class DriveSending {
  DriveSending(
    this.name,
    this.folder,
    this.read, {
    this.state = SendState.waiting,
    this.problem,
  });

  final String name;
  final String folder;
  final Future<Uint8List?> Function() read;
  SendState state;
  String? problem;

  /// It could work another time (no connection, say): "Try again" sends it.
  bool again = false;

  void fail(String why, {bool again = false}) {
    state = SendState.failed;
    problem = why;
    this.again = again;
  }
}

class _StudentDriveFilesState extends ConsumerState<StudentDriveFiles> {
  StudentDrive? _drive;

  /// Folders gone into, inside theirs: (id, name).
  final _trail = <(String, String)>[];
  List<DriveItem>? _inside;
  bool _loading = true;
  String? _error;
  final _busy = <String>{};

  /// Files going up (or that couldn't), in order.
  final _sending = <DriveSending>[];

  /// Files are being dragged over the panel.
  bool _dragging = false;

  DriveService get _service => ref.read(driveProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _service.student(widget.rec);
      if (!mounted) return;
      setState(() {
        _drive = d;
        _trail.clear();
        _inside = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeDriveError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(String key, Future<void> Function() job) async {
    setState(() {
      _busy.add(key);
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = describeDriveError(e));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  void _took(StudentDrive d) {
    if (!mounted) return;
    setState(() {
      _drive = StudentDrive(
        name: widget.name,
        folder: d.folder,
        files: d.files,
      );
      _trail.clear();
      _inside = null;
    });
  }

  Future<void> _link(DriveFolder f) => _run(
    'link:${f.id}',
    () async => _took(await _service.link(widget.rec, f.id)),
  );

  Future<void> _create(DriveItem destination) => _run(
    'create',
    () async => _took(await _service.create(widget.rec, destination.id)),
  );

  Future<void> _unlink() => _run('unlink', () async {
    await _service.unlink(widget.rec);
    await _load();
  });

  String? get _here => _trail.isNotEmpty ? _trail.last.$1 : _drive?.folder?.id;

  Future<void> _into(DriveItem f) => _run('open:${f.id}', () async {
    final from = _here;
    final files = await _service.list(f.id);
    // Another folder was opened while this one was read: it isn't in that.
    if (!mounted || _here != from) return;
    setState(() {
      _trail.add((f.id, f.name));
      _inside = files;
    });
  });

  Future<void> _back(int keep) => _run('back', () async {
    final from = _here;
    final trail = _trail.take(keep).toList();
    final files = trail.isEmpty
        ? await _service.list(_drive!.folder!.id)
        : await _service.list(trail.last.$1);
    if (!mounted || _here != from) return;
    setState(() {
      _trail
        ..clear()
        ..addAll(trail);
      if (trail.isEmpty) {
        _drive = StudentDrive(
          name: widget.name,
          folder: _drive!.folder,
          files: files,
        );
        _inside = null;
      } else {
        _inside = files;
      }
    });
  });

  /// A preview shows its own progress; anything else shows it on the row
  /// while it downloads.
  Future<void> _open(DriveItem f) async {
    if (previewKindOf(f.fileName) == PreviewKind.none) {
      return _run('open:${f.id}', () => openDriveFile(context, _service, f));
    }
    try {
      await openDriveFile(context, _service, f);
    } catch (e) {
      if (mounted) setState(() => _error = describeDriveError(e));
    }
  }

  Future<void> _upload() async {
    final here = _here;
    if (here == null) return;
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: pickWithData,
        dialogTitle: 'Upload to ${_hereName ?? widget.name}',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _dropOn
              ? 'The file chooser didn’t open. Try again, or drag the files '
                    'here.'
              : 'The file chooser didn’t open.',
        );
      }
      return;
    }
    if (picked == null || !mounted) return;
    _send(here, [
      for (final f in picked.files)
        (
          f.name,
          () {
            // Too big: refused without reading it into memory.
            if (f.size > ReportFile.maxDriveBytes) throw const _TooBig();
            return readPicked(f);
          },
        ),
    ]);
  }

  /// Dropped from the computer: each file goes to the folder open now.
  void _dropped(DropDoneDetails details) {
    setState(() => _dragging = false);
    final here = _here;
    if (here == null) return;
    final folders = details.files.whereType<DropItemDirectory>().length;
    final files = [
      for (final f in details.files)
        if (f is! DropItemDirectory)
          (
            f.name,
            () async {
              // Too big: refused without reading it into memory.
              if (await f.length() > ReportFile.maxDriveBytes) {
                throw const _TooBig();
              }
              return f.readAsBytes();
            },
          ),
    ];
    if (folders > 0) {
      setState(
        () => _error = files.isEmpty
            ? 'Folders can’t be uploaded: open the folder and drop the files '
                  'in it.'
            : 'Folders were left out: only files are uploaded.',
      );
    }
    _send(here, files);
  }

  /// Queues [files] for [folder]: a program or script, or one over 20 MB,
  /// is refused at once; the rest go up one at a time, each showing how
  /// it went.
  void _send(
    String folder,
    List<(String, Future<Uint8List?> Function())> files,
  ) {
    if (files.isEmpty) return;
    setState(() {
      for (final (name, read) in files) {
        _sending.add(
          riskyFileName(name)
              ? DriveSending(
                  name,
                  folder,
                  read,
                  state: SendState.failed,
                  problem: 'A program or script: not uploaded.',
                )
              : DriveSending(name, folder, read),
        );
      }
    });
    unawaited(_pump());
  }

  bool _pumping = false;

  /// Sends those that failed for want of a connection once more.
  void _sendAgain() {
    setState(() {
      for (final x in _sending) {
        if (x.state != SendState.failed || !x.again) continue;
        x
          ..state = SendState.waiting
          ..again = false
          ..problem = null;
      }
    });
    unawaited(_pump());
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    final touched = <String>{};
    // The record may be closed before the last one is up: the rest still
    // go, and how it went is said at the foot of the page.
    final service = _service;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final name = widget.name;
    final everywhere = ProviderScope.containerOf(context, listen: false);
    int? who() => everywhere.read(currentUserProvider)?.id;
    final me = who();
    try {
      while (true) {
        final next = _sending
            .where((x) => x.state == SendState.waiting)
            .firstOrNull;
        if (next == null) break;
        // Someone else signed in meanwhile: not theirs to send.
        if (!mounted && who() != me) return;
        next.state = SendState.sending;
        if (mounted) setState(() {});
        try {
          final bytes = await next.read();
          if (bytes == null) {
            next.fail('Couldn’t be read: not uploaded.');
          } else if (bytes.length > ReportFile.maxDriveBytes) {
            next.fail('Over 20 MB: too big to upload.');
          } else {
            await service.upload(next.folder, name: next.name, bytes: bytes);
            next.state = SendState.done;
            touched.add(next.folder);
          }
        } on _TooBig {
          next.fail('Over 20 MB: too big to upload.');
        } catch (e) {
          next.fail(describeDriveError(e), again: true);
        }
        if (mounted) setState(() {});
      }
      if (!mounted) {
        final failed = [
          for (final x in _sending)
            if (x.state == SendState.failed) x.name,
        ];
        final sent = _sending.where((x) => x.state == SendState.done).length;
        final what = [
          if (sent > 0) '$sent ${sent == 1 ? 'file' : 'files'} uploaded',
          if (failed.isNotEmpty) 'not uploaded: ${failed.join(', ')}',
        ].join(' · ');
        if (messenger != null && messenger.mounted) {
          messenger.showSnackBar(SnackBar(content: Text('$name: $what')));
        }
        return;
      }
      // Their list again, if the folder open now had files added.
      final here = _here;
      if (here != null && touched.contains(here)) {
        try {
          final files = await _service.list(here);
          // Moved to another folder meanwhile: these aren't its files (it
          // loads its own).
          if (mounted && _here == here) {
            setState(() {
              if (_trail.isEmpty) {
                _drive = StudentDrive(
                  name: widget.name,
                  folder: _drive!.folder,
                  files: files,
                );
              } else {
                _inside = files;
              }
            });
          }
        } catch (e) {
          if (mounted) setState(() => _error = describeDriveError(e));
        }
      }
      // What went up is in the list now; what didn't stays, said.
      if (mounted) {
        setState(() => _sending.removeWhere((x) => x.state == SendState.done));
      }
    } finally {
      _pumping = false;
    }
  }

  /// The folder open now, by name.
  String? get _hereName =>
      _trail.isNotEmpty ? _trail.last.$2 : _drive?.folder?.name;

  /// Files can be dropped here (Windows), or [debugDrop] in tests.
  bool get _dropOn => StudentDriveFiles.debugDrop ?? photoDropSupported;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final d = _drive;
    final folder = d?.folder;
    final uploading = _sending.any(
      (x) => x.state == SendState.waiting || x.state == SendState.sending,
    );

    final head = Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Row(
        children: [
          TrText('Files', style: theme.textTheme.titleSmall),
          const SizedBox(width: 8),
          Icon(Icons.add_to_drive_outlined, size: 14, color: c.textMuted),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              folder == null
                  ? 'Google Drive'
                  : [
                      if (folder.destination.isNotEmpty) folder.destination,
                      folder.name,
                    ].join(' › '),
              key: const ValueKey('drive-folder-path'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          ),
          if (folder != null) ...[
            TextButton.icon(
              key: const ValueKey('drive-upload'),
              onPressed: uploading ? null : _upload,
              icon: uploading
                  ? const LogoLoading(size: 14)
                  : const Icon(Icons.upload_outlined, size: 16),
              label: const TrText('Upload'),
            ),
            PopupMenuButton<String>(
              key: const ValueKey('drive-folder-menu'),
              tooltip: 'More',
              icon: Icon(Icons.more_horiz, size: 18, color: c.textMuted),
              onSelected: (v) {
                if (v == 'unlink') _unlink();
                if (v == 'refresh') _load();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'refresh', child: TrText('Refresh')),
                if (ref.read(mayDoProvider(ActionRight.driveFolders)))
                  const PopupMenuItem(
                    key: ValueKey('drive-unlink'),
                    value: 'unlink',
                    child: Text('Not their folder: unlink'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );

    final Widget body;
    if (_loading && d == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: Skeleton(),
      );
    } else if (d == null) {
      body = Row(
        children: [
          Expanded(child: Text(_error ?? '', style: muted)),
          TextButton(onPressed: _load, child: const TrText('Try again')),
        ],
      );
    } else if (folder == null) {
      body = _noFolder(theme, c, d);
    } else {
      final files = _trail.isEmpty ? d.files : (_inside ?? const []);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_trail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _crumb(theme, c, folder.name, () => _back(0)),
                  for (final (i, (_, name)) in _trail.indexed) ...[
                    Icon(Icons.chevron_right, size: 16, color: c.textMuted),
                    i == _trail.length - 1
                        ? Text(name, style: theme.textTheme.labelLarge)
                        : _crumb(theme, c, name, () => _back(i + 1)),
                  ],
                ],
              ),
            ),
          if (files.isEmpty)
            Text(
              'Nothing in this folder yet. Upload adds files to it in Drive.',
              key: const ValueKey('drive-empty'),
              style: muted,
            )
          else
            DriveList(
              key: const ValueKey('drive-files'),
              children: [
                for (final f in files)
                  DriveRow(
                    item: f,
                    busy: _busy.contains('open:${f.id}'),
                    onTap: () => f.folder ? _into(f) : _open(f),
                  ),
              ],
            ),
        ],
      );
    }

    final panel = Column(
      key: const ValueKey('student-drive'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        if (folder != null && _dropOn && !_dragging)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              'Drop files here to upload them to ${_hereName ?? folder.name}.',
              key: const ValueKey('drive-drop-hint'),
              style: muted,
            ),
          ),
        if (_dragging && folder != null)
          _dropZone(theme, c, _hereName ?? folder.name)
        else
          body,
        if (_sending.isNotEmpty) ...[
          const SizedBox(height: 8),
          _progress(theme, c),
        ],
        if (_error != null && d != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            key: const ValueKey('drive-error'),
            style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
          ),
        ],
      ],
    );
    // Files dropped on the panel go to the folder open now.
    if (folder == null || !_dropOn) return panel;
    return DropTarget(
      key: const ValueKey('drive-drop'),
      enable: PageActivity.takesDrops(context),
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _dropped,
      child: panel,
    );
  }

  /// Where files land while they're dragged over: the folder named.
  Widget _dropZone(ThemeData theme, Clarity c, String target) => Container(
    key: const ValueKey('drive-drop-zone'),
    height: 132,
    alignment: Alignment.center,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: c.accentSoft,
      border: Border.all(color: c.accent, width: 1.5),
      borderRadius: BorderRadius.circular(Dt.rMd),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.file_upload_outlined, size: 26, color: c.accent),
        const SizedBox(height: 8),
        Text(
          'Drop to upload to $target',
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(color: c.accent),
        ),
        const SizedBox(height: 2),
        Text(
          'Up to 20 MB each. Programs and scripts aren’t uploaded.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: c.textSecondary),
        ),
      ],
    ),
  );

  /// Each file going up: waiting, sending, or why it couldn't.
  Widget _progress(ThemeData theme, Clarity c) {
    final failed = _sending.where((x) => x.state == SendState.failed).length;
    final busy = _sending.any(
      (x) => x.state == SendState.waiting || x.state == SendState.sending,
    );
    final done = _sending.where((x) => x.state == SendState.done).length;
    return Column(
      key: const ValueKey('drive-sending'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                busy
                    ? 'Uploading ${done + 1} of ${_sending.length - failed}'
                    : failed == 1
                    ? '1 file not uploaded'
                    : '$failed files not uploaded',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: c.textSecondary,
                ),
              ),
            ),
            if (!busy && _sending.any((x) => x.again))
              TextButton(
                key: const ValueKey('drive-sending-again'),
                onPressed: _sendAgain,
                child: const TrText('Try again'),
              ),
            if (!busy)
              TextButton(
                key: const ValueKey('drive-sending-clear'),
                onPressed: () => setState(_sending.clear),
                child: const Text('Dismiss'),
              ),
          ],
        ),
        DriveList(
          children: [
            for (final (i, x) in _sending.indexed)
              Padding(
                key: ValueKey('drive-sending-$i'),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      height: 18,
                      child: switch (x.state) {
                        SendState.sending => const LogoLoading(),
                        SendState.waiting => Icon(
                          Icons.schedule,
                          size: 18,
                          color: c.textMuted,
                        ),
                        SendState.done => Icon(
                          Icons.check_circle,
                          size: 18,
                          color: c.positiveFg,
                        ),
                        SendState.failed => Icon(
                          Icons.error_outline,
                          size: 18,
                          color: c.negativeFg,
                        ),
                      },
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            x.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                          Text(
                            switch (x.state) {
                              SendState.waiting => 'Waiting',
                              SendState.sending => 'Uploading…',
                              SendState.done => 'Uploaded',
                              SendState.failed => x.problem ?? 'Not uploaded',
                            },
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: x.state == SendState.failed
                                  ? c.negativeFg
                                  : c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _crumb(ThemeData theme, Clarity c, String text, VoidCallback onTap) =>
      InkWell(
        borderRadius: BorderRadius.circular(Dt.rTag),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Text(
            text,
            style: theme.textTheme.labelLarge?.copyWith(color: c.accent),
          ),
        ),
      );

  Widget _noFolder(ThemeData theme, Clarity c, StudentDrive d) {
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final guess = d.destinations.where((x) => x.id == d.guess).firstOrNull;
    final creating = _busy.contains('create');
    // Choosing their folder was taken away: someone else links it.
    if (!ref.watch(mayDoProvider(ActionRight.driveFolders))) {
      return Container(
        key: const ValueKey('drive-no-folder'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: c.borderSubtle),
          borderRadius: BorderRadius.circular(Dt.rSm),
        ),
        child: Text(
          'No Drive folder is linked to ${widget.name} yet. Ask someone who '
          'links Drive folders to choose it.',
          key: const ValueKey('drive-no-folder-blocked'),
          style: muted,
        ),
      );
    }
    return Container(
      key: const ValueKey('drive-no-folder'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            d.matches.isEmpty
                ? 'No folder named ${widget.name} in the destination folders.'
                : 'Folders named like ${widget.name}: which one is theirs?',
            style: theme.textTheme.bodyMedium,
          ),
          if (d.matches.isNotEmpty) ...[
            const SizedBox(height: 8),
            DriveList(
              children: [
                for (final m in d.matches)
                  Padding(
                    key: ValueKey('drive-match-${m.id}'),
                    padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 20, color: c.accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            [m.destination, m.name].join(' › '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        TextButton(
                          key: ValueKey('drive-link-${m.id}'),
                          onPressed: _busy.contains('link:${m.id}')
                              ? null
                              : () => _link(m),
                          child: const Text('This one'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          if (d.destinations.isEmpty)
            Text(
              'The clients folder has no destination folders yet.',
              style: muted,
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (guess != null)
                  FilledButton.icon(
                    key: const ValueKey('drive-create-guess'),
                    onPressed: creating ? null : () => _create(guess),
                    icon: creating
                        ? const LogoLoading(size: 14)
                        : const Icon(
                            Icons.create_new_folder_outlined,
                            size: 18,
                          ),
                    label: Text('Make a folder in ${guess.name}'),
                  ),
                MenuAnchor(
                  menuChildren: [
                    for (final dest in d.destinations)
                      MenuItemButton(
                        key: ValueKey('drive-dest-${dest.id}'),
                        leadingIcon: const Icon(
                          Icons.folder_outlined,
                          size: 18,
                        ),
                        onPressed: () => _create(dest),
                        child: Text(dest.name),
                      ),
                  ],
                  builder: (context, menu, _) => OutlinedButton.icon(
                    key: const ValueKey('drive-create'),
                    onPressed: creating
                        ? null
                        : () => menu.isOpen ? menu.close() : menu.open(),
                    icon: Icon(
                      guess == null
                          ? Icons.create_new_folder_outlined
                          : Icons.expand_more,
                      size: 18,
                    ),
                    label: Text(
                      guess == null ? 'Make a folder in…' : 'Somewhere else',
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Searches file and folder names in the clients folder; opens files and
/// goes into folders.
Future<void> showDriveSearch(BuildContext context) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) => const _DriveSearch(),
);

class _DriveSearch extends ConsumerStatefulWidget {
  const _DriveSearch();

  @override
  ConsumerState<_DriveSearch> createState() => _DriveSearchState();
}

class _DriveSearchState extends ConsumerState<_DriveSearch> {
  final _text = TextEditingController();
  Timer? _wait;
  List<DriveItem>? _found;

  /// A folder gone into from the results: (name, files).
  (DriveItem, List<DriveItem>)? _folder;
  bool _searching = false;
  String? _error;
  final _busy = <String>{};
  int _asked = 0;

  DriveService get _service => ref.read(driveProvider);

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 350), _search);
  }

  Future<void> _search() async {
    final q = _text.text.trim();
    final ask = ++_asked;
    if (q.length < 2) {
      setState(() {
        _found = null;
        _folder = null;
        _error = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _folder = null;
    });
    try {
      final found = await _service.search(q);
      if (mounted && ask == _asked) setState(() => _found = found);
    } catch (e) {
      if (mounted && ask == _asked) {
        setState(() => _error = describeDriveError(e));
      }
    } finally {
      if (mounted && ask == _asked) setState(() => _searching = false);
    }
  }

  Future<void> _tap(DriveItem f) async {
    if (!f.folder && previewKindOf(f.fileName) != PreviewKind.none) {
      try {
        await openDriveFile(context, _service, f);
      } catch (e) {
        if (mounted) setState(() => _error = describeDriveError(e));
      }
      return;
    }
    final asked = _asked;
    setState(() {
      _busy.add(f.id);
      _error = null;
    });
    try {
      if (f.folder) {
        final files = await _service.list(f.id);
        // Something else was searched for meanwhile: its results stay.
        if (mounted && asked == _asked) setState(() => _folder = (f, files));
      } else {
        await openDriveFile(context, _service, f);
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeDriveError(e));
    } finally {
      if (mounted) setState(() => _busy.remove(f.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final found = _found;
    final folder = _folder;
    final phone = MediaQuery.sizeOf(context).width < 600;
    return AppDialog(
      key: const ValueKey('drive-search'),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      title: const TrText('Search Google Drive'),
      content: SizedBox(
        width: 560,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchField(
              key: const ValueKey('drive-search-field'),
              controller: _text,
              autofocus: true,
              onChanged: _changed,
              onSubmitted: (_) => _search(),
              hint: 'A client, passport, offer letter…',
              searching: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: LogoLoading(size: 14),
                    )
                  : null,
              dense: false,
            ),
            const SizedBox(height: 12),
            if (folder != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    IconButton(
                      key: const ValueKey('drive-search-back'),
                      tooltip: 'Back to the results',
                      onPressed: () => setState(() => _folder = null),
                      icon: const Icon(Icons.arrow_back, size: 18),
                    ),
                    Expanded(
                      child: Text(
                        folder.$1.name,
                        style: theme.textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            if (_error != null)
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
              ),
            Expanded(
              child: folder != null
                  ? (folder.$2.isEmpty
                        ? Text('This folder is empty.', style: muted)
                        : SingleChildScrollView(
                            child: DriveList(
                              children: [
                                for (final f in folder.$2)
                                  DriveRow(
                                    item: f,
                                    busy: _busy.contains(f.id),
                                    onTap: () => _tap(f),
                                  ),
                              ],
                            ),
                          ))
                  : found == null
                  ? Text(
                      'Searches names in the clients folder: every '
                      'destination and client folder in it.',
                      style: muted,
                    )
                  : found.isEmpty
                  ? Text(
                      'Nothing named like that.',
                      key: const ValueKey('drive-search-none'),
                      style: muted,
                    )
                  : SingleChildScrollView(
                      child: DriveList(
                        key: const ValueKey('drive-search-results'),
                        children: [
                          for (final f in found)
                            DriveRow(
                              item: f,
                              busy: _busy.contains(f.id),
                              subtitle: f.path.isEmpty
                                  ? 'In the clients folder'
                                  : f.path.join(' › '),
                              onTap: () => _tap(f),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
