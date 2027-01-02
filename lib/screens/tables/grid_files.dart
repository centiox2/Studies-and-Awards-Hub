import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/file_delivery.dart' show pickWithData, readPicked;
import '../../design/app_theme.dart';
import '../../services/camera_photo.dart' show cameraPhotoSupported;
import '../../services/cloud/cloud_api.dart' show CloudException;
import '../../services/drive_service.dart';
import '../../services/grid_edits.dart';
import '../../services/grid_tables.dart';
import '../../services/photo_text.dart' show photoDropSupported;
import '../../services/risky_files.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../daily_reports/drive_link_picker.dart';
import '../drive/drive_files.dart';
import 'grid_editing.dart';
import 'grid_photo.dart';
import '../../l10n/words.dart';

/// Why a file on a record couldn't be opened or added, in words.
String describeGridFileError(Object e) => switch (e is CloudException
    ? e.code
    : '') {
  'file_missing' => 'That file isn’t in Airtable any more.',
  'airtable_unreachable' => 'Airtable didn’t answer. Try again in a moment.',
  'too_many_files' =>
    'A record holds 100 files at most in one field. Remove one to add another.',
  'file_too_big' => 'That file is over 20 MB, too big to add.',
  'blocked_file_type' =>
    'Programs and scripts can’t be added. Send a document, photo or PDF '
        'instead.',
  'unknown_table' ||
  'unknown_column' ||
  'unknown_record' ||
  'unknown_file' ||
  'table_read_only' => describeGridError(e),
  // The online part is older than this app.
  'bad_request' => 'Files in tables need the online database update.',
  _ => describeDriveError(e),
};

/// The files in one cell, on a window of their own.
Future<void> showGridFiles(
  BuildContext context, {
  required GridField field,
  required String rec,
  required GridEditing editing,
}) => showAppDialog<void>(
  context: context,
  builder: (context) => AppDialog(
    key: const ValueKey('grid-files-dialog'),
    title: Text(field.name),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: GridFilesBox(
          table: editing.table,
          rec: rec,
          field: field,
          editing: editing,
        ),
      ),
    ),
    actions: [DismissButton('Close', onPressed: () => Navigator.pop(context))],
  ),
);

/// The files a cell holds: each opens; with [editing], files are added
/// (from this device, or ones already in the office Drive) and taken off.
class GridFilesBox extends ConsumerStatefulWidget {
  const GridFilesBox({
    super.key,
    required this.table,
    required this.rec,
    required this.field,
    this.editing,
  });

  final int table;
  final String rec;
  final GridField field;
  final GridEditing? editing;

  @override
  ConsumerState<GridFilesBox> createState() => _GridFilesBoxState();
}

class _GridFilesBoxState extends ConsumerState<GridFilesBox> {
  static const _most = 100;
  static const _maxBytes = 20 * 1024 * 1024;

  /// The file being opened.
  String? _opening;

  /// What is being sent now ("scan.pdf").
  String? _sending;
  bool _dragging = false;
  String? _error;

  int get _column => widget.field.id;
  DriveService get _drive => ref.read(driveProvider);

  Future<void> _open(GridFile f) async {
    if (_opening != null) return;
    setState(() {
      _opening = f.id;
      _error = null;
    });
    try {
      await openDriveFile(
        context,
        _drive,
        DriveItem(id: f.id, name: f.name, mime: f.mime, size: f.size),
        load: () async {
          try {
            return await _drive.gridOpen(
              widget.table,
              widget.rec,
              _column,
              f.id,
            );
          } finally {
            // Read: a preview may stay open over this.
            if (mounted) setState(() => _opening = null);
          }
        },
        describe: describeGridFileError,
      );
    } catch (e) {
      if (mounted) setState(() => _error = describeGridFileError(e));
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  Future<void> _choose() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: pickWithData,
        dialogTitle: 'Add files',
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The file chooser didn’t open. Try again.');
      }
      return;
    }
    if (picked == null || !mounted) return;
    await _addAll([
      for (final f in picked.files)
        (f.name, () async => f.size > _maxBytes ? null : await readPicked(f)),
    ]);
  }

  Future<void> _dropped(DropDoneDetails details) async {
    setState(() => _dragging = false);
    final files = <(String, Future<Uint8List?> Function())>[];
    for (final f in details.files) {
      try {
        // Too big to add: not read, however big it is.
        if (f is DropItemDirectory) continue;
        final big = await f.length() > _maxBytes;
        files.add((f.name, () async => big ? null : await f.readAsBytes()));
      } catch (_) {
        // A folder, or a file that can't be read.
      }
    }
    if (!mounted) return;
    if (_sending != null) {
      setState(
        () => _error =
            'Wait until the files being added are done, then drop these '
            'again.',
      );
      return;
    }
    if (files.isEmpty) {
      setState(() => _error = 'Only files can be dropped here, not folders.');
      return;
    }
    await _addAll(files);
  }

  /// Each read when it's its turn. (Nothing read: it was too big.)
  Future<void> _addAll(List<(String, Future<Uint8List?> Function())> files) =>
      _each([
        for (final (name, read) in files)
          (
            name,
            (drive) async {
              if (riskyFileName(name)) {
                throw CloudException('blocked_file_type');
              }
              final bytes = await read();
              if (bytes == null || bytes.length > _maxBytes) {
                throw CloudException('file_too_big');
              }
              return drive.gridAdd(
                widget.table,
                widget.rec,
                _column,
                name: name,
                bytes: bytes,
              );
            },
          ),
      ]);

  /// Android: whether a photo waiting from before was looked for.
  bool _photoSought = false;

  String get _cell => '${widget.table}/${widget.rec}/$_column';

  Future<void> _photo() async {
    setState(() => _error = null);
    final wrong = await takeGridPhoto(
      context,
      ref,
      cell: _cell,
      add: _addPhoto,
    );
    if (mounted && wrong != null) setState(() => _error = wrong);
  }

  /// Adds a photo, or throws. Tried again after no answer came: it may have
  /// got there all the same.
  Future<void> _addPhoto(String name, Uint8List bytes) async {
    final data = ref.read(gridDataProvider(widget.table).notifier);
    final drive = _drive;
    if (bytes.length > _maxBytes) throw CloudException('file_too_big');
    await data.arrived;
    if (_photoTried == name) {
      await data.refresh();
      final row = gridDataShown(ref.read(gridDataProvider(widget.table)))
          ?.rowByRec[widget.rec];
      if (GridFile.of(row?[widget.field]).any((f) => f.name == name)) return;
    }
    _photoTried = name;
    data.took(
      await drive.gridAdd(
        widget.table,
        widget.rec,
        _column,
        name: name,
        bytes: bytes,
      ),
    );
  }

  String? _photoTried;

  Future<void> _fromDrive(int room) async {
    final picked = await pickDriveFiles(
      context,
      room: room,
      holder: 'record',
      most: _most,
    );
    if (picked == null || !mounted) return;
    await _each([
      for (final f in picked)
        (
          f.name,
          (drive) => drive.gridLink(widget.table, widget.rec, _column, f.id),
        ),
    ]);
  }

  /// Sends each of [all], also when this is closed meanwhile; the ones that
  /// couldn't be sent are said afterwards.
  Future<void> _each(
    List<(String, Future<Map<String, Object?>> Function(DriveService))> all,
  ) async {
    if (all.isEmpty || _sending != null) return;
    final data = ref.read(gridDataProvider(widget.table).notifier);
    final drive = _drive;
    final editing = widget.editing;
    final wrong = <String>[];
    setState(() => _error = null);
    try {
      for (final (name, send) in all) {
        if (mounted) setState(() => _sending = name);
        try {
          // A record just added has to be there first.
          await data.arrived;
          data.took(await send(drive));
        } catch (e) {
          final why = describeGridFileError(e);
          wrong.add(all.length > 1 ? '$name: $why' : why);
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _sending = null;
          _error = wrong.isEmpty ? null : wrong.join('\n');
        });
      } else if (wrong.isNotEmpty) {
        editing?.say(
          all.length > 1 ? 'Not added: ${wrong.join('\n')}' : wrong.single,
        );
      }
    }
  }

  Future<void> _remove(GridRow row, GridFile f) async {
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: const Text('Take this file off?'),
        content: SizedBox(
          width: 380,
          child: Text(
            '“${f.name}” is taken off this record for everyone. It can be put '
            'back from the record’s History.',
          ),
        ),
        actions: [
          DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
          FilledButton(
            key: const ValueKey('grid-file-remove-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Take it off'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    // As it is now: something may have been added meanwhile.
    final now =
        gridDataShown(ref.read(gridDataProvider(widget.table)))
            ?.rowByRec[row.rec] ??
        row;
    final left = [
      for (final x in now[widget.field] as List? ?? const [])
        if (x is! Map || x['id'] != f.id) x,
    ];
    await widget.editing!.save(now, {widget.field: left.isEmpty ? null : left});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final data = gridDataShown(ref.watch(gridDataProvider(widget.table)));
    final row = data?.rowByRec[widget.rec];
    final files = GridFile.of(row?[widget.field]);
    final edit =
        widget.editing != null &&
        (data?.mayEdit ?? false) &&
        gridCanEdit(data?.fieldById[widget.field.id] ?? widget.field);
    final drive = edit ? ref.watch(driveStatusProvider) : null;
    final connected = drive?.value?.connected ?? false;
    final may = edit && connected && row != null;
    final sending = _sending;
    final what = cameraPhotoSupported ? 'Files and photos' : 'Files';
    final room = _most - files.length;
    // Browsing the office Drive comes with Tasks and reports.
    final browse =
        may &&
        ref.watch(availableAppTabsProvider).contains(AppTab.dailyReports);

    final photos = may && cameraPhotoSupported;
    if (photos && !_photoSought) {
      _photoSought = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) findGridPhoto(context, ref, cell: _cell, add: _addPhoto);
      });
    }

    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final f in files) _row(theme, c, row!, f, edit),
        if (files.isEmpty && !may && !edit)
          Text('—', style: TextStyle(color: c.textMuted)),
        if (sending != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const LogoLoading(),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Adding $sending…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ),
              ],
            ),
          ),
        if (may)
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: ValueKey('grid-files-add-${widget.field.id}'),
                onPressed: sending != null || room <= 0 ? null : _choose,
                icon: const Icon(Icons.attach_file, size: 16),
                label: const Text('Add files'),
              ),
              if (photos)
                TextButton.icon(
                  key: ValueKey('grid-files-photo-${widget.field.id}'),
                  onPressed: sending != null || room <= 0 ? null : _photo,
                  icon: const Icon(Icons.photo_camera_outlined, size: 16),
                  label: const Text('Take photo'),
                ),
              if (browse)
                TextButton.icon(
                  key: ValueKey('grid-files-drive-${widget.field.id}'),
                  onPressed: sending != null || room <= 0
                      ? null
                      : () => _fromDrive(room),
                  icon: const Icon(Icons.add_to_drive_outlined, size: 16),
                  label: const TrText('From Drive'),
                ),
            ],
          )
        // Said once it's known; not while it's being looked up.
        else if (drive != null && (drive.hasValue || drive.hasError))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              drive.hasError
                  ? '$what can be added when you’re online.'
                  : '$what can be added once an admin connects Google Drive '
                        'in Settings › Connections.',
              key: ValueKey('grid-files-off-${widget.field.id}'),
              style: muted,
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _error!,
              key: ValueKey('grid-files-error-${widget.field.id}'),
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ),
      ],
    );
    if (!may || !photoDropSupported) return list;
    // Windows: files dropped on it are added.
    return DropTarget(
      enable: PageActivity.takesDrops(context),
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _dropped,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        foregroundDecoration: _dragging
            ? BoxDecoration(
                border: Border.all(color: c.accent, width: 1.5),
                borderRadius: BorderRadius.circular(Dt.rSm),
              )
            : null,
        child: list,
      ),
    );
  }

  Widget _row(ThemeData theme, Clarity c, GridRow row, GridFile f, bool edit) {
    final item = DriveItem(id: f.id, name: f.name, mime: f.mime, size: f.size);
    final opening = _opening == f.id;
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey('grid-file-${f.id}'),
        borderRadius: BorderRadius.circular(Dt.rSm),
        onTap: opening ? null : () => _open(f),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 38),
          child: Row(
            children: [
              opening
                  ? const LogoLoading(size: 14)
                  : Icon(driveIcon(item), size: 18, color: c.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  f.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              if (item.sizeText.isNotEmpty) ...[
                const SizedBox(width: 10),
                Text(
                  item.sizeText,
                  style: Dt.tab(theme.textTheme.bodySmall!)
                      .copyWith(color: c.textMuted),
                ),
              ],
              if (edit)
                IconButton(
                  key: ValueKey('grid-file-remove-${f.id}'),
                  tooltip: 'Take this file off',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _remove(row, f),
                  icon: Icon(Icons.close, size: 16, color: c.textMuted),
                )
              else
                const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}
