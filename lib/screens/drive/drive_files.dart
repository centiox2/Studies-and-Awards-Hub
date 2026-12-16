import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart' show ReportFile;
import '../../services/drive_service.dart';
import '../../services/file_delivery.dart';
import '../../widgets/motion.dart';
import '../daily_reports/file_preview.dart';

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
Future<void> openDriveFile(
  BuildContext context,
  DriveService drive,
  DriveItem f,
) async {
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
      load: () => drive.download(f.id),
      onOpen: hand,
      onSave: save,
    );
    return;
  }
  await hand(await drive.download(f.id));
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
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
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

  @override
  ConsumerState<StudentDriveFiles> createState() => _StudentDriveFilesState();
}

class _StudentDriveFilesState extends ConsumerState<StudentDriveFiles> {
  StudentDrive? _drive;

  /// Folders gone into, inside theirs: (id, name).
  final _trail = <(String, String)>[];
  List<DriveItem>? _inside;
  bool _loading = true;
  String? _error;
  final _busy = <String>{};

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
    final files = await _service.list(f.id);
    if (!mounted) return;
    setState(() {
      _trail.add((f.id, f.name));
      _inside = files;
    });
  });

  Future<void> _back(int keep) => _run('back', () async {
    final trail = _trail.take(keep).toList();
    final files = trail.isEmpty
        ? await _service.list(_drive!.folder!.id)
        : await _service.list(trail.last.$1);
    if (!mounted) return;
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
        withData: true,
        dialogTitle: 'Upload to ${widget.name}’s folder',
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'The file chooser didn’t open.');
      return;
    }
    if (picked == null || !mounted) return;
    await _run('upload', () async {
      for (final f in picked!.files) {
        final bytes = f.bytes;
        if (bytes == null) {
          if (mounted) {
            setState(() => _error = '${f.name} couldn’t be read, not sent.');
          }
          continue;
        }
        if (bytes.length > ReportFile.maxDriveBytes) {
          if (mounted) {
            setState(() => _error = '${f.name} is over 20 MB, too big.');
          }
          continue;
        }
        await _service.upload(here, name: f.name, bytes: bytes);
      }
      final files = await _service.list(here);
      // Moved to another folder meanwhile: these aren't its files (it
      // loads its own).
      if (!mounted || _here != here) return;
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
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final d = _drive;
    final folder = d?.folder;
    final uploading = _busy.contains('upload');

    final head = Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Row(
        children: [
          Text('Files', style: theme.textTheme.titleSmall),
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
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_outlined, size: 16),
              label: const Text('Upload'),
            ),
            PopupMenuButton<String>(
              key: const ValueKey('drive-folder-menu'),
              tooltip: 'More',
              icon: Icon(Icons.more_horiz, size: 18, color: c.textMuted),
              onSelected: (v) {
                if (v == 'unlink') _unlink();
                if (v == 'refresh') _load();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'refresh', child: Text('Refresh')),
                PopupMenuItem(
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
        child: LinearProgressIndicator(),
      );
    } else if (d == null) {
      body = Row(
        children: [
          Expanded(child: Text(_error ?? '', style: muted)),
          TextButton(onPressed: _load, child: const Text('Try again')),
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

    return Column(
      key: const ValueKey('student-drive'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        body,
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
  }

  Widget _crumb(ThemeData theme, Clarity c, String text, VoidCallback onTap) =>
      InkWell(
        borderRadius: BorderRadius.circular(4),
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
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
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
    setState(() {
      _busy.add(f.id);
      _error = null;
    });
    try {
      if (f.folder) {
        final files = await _service.list(f.id);
        if (mounted) setState(() => _folder = (f, files));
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
    return AlertDialog(
      key: const ValueKey('drive-search'),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      title: const Text('Search Google Drive'),
      content: SizedBox(
        width: 560,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('drive-search-field'),
              controller: _text,
              autofocus: true,
              onChanged: _changed,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: 'A client, passport, offer letter…',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
              ),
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
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
