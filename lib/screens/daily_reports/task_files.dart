import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../services/file_delivery.dart' show pickWithData, readPicked;
import '../../widgets/app_dialog.dart';
import 'report_style.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/daily_reports_service.dart';
import '../../services/drive_service.dart';
import '../../services/photo_text.dart' show photoDropSupported;
import '../../services/risky_files.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import 'chat/chat_style.dart' show ChatColors;
import 'drive_link_picker.dart';
import 'file_actions.dart';
import 'file_preview.dart';
import 'report_editor.dart' show reportSnack;
import '../../l10n/words.dart';
import '../../services/plain_error.dart';
import '../../services/open_outside.dart';

/// A task's files: each with its size, who added it and when; Open hands
/// it to the app the computer uses for that kind of file (a phone or the
/// browser saves a copy instead). Attach adds files (10 MB each); From
/// Drive links files already in the office Google Drive (nothing is
/// uploaded). Whoever added one, or an admin, can remove it.
/// A file somebody chose: its name, how big it is, and what reads it.
typedef _Chosen = (String, int, Future<Uint8List?> Function());

class TaskFiles extends ConsumerStatefulWidget {
  const TaskFiles({
    super.key,
    required this.task,
    required this.meta,
    required this.admin,
    this.onChanged,
    this.onLoaded,
    this.canAttach = true,
  });

  final ActivityReport task;
  final ReportsMeta meta;
  final bool admin;

  /// A file was added or removed (the task's count changed).
  final VoidCallback? onChanged;

  /// The files are here: the checklist's steps can name theirs.
  final VoidCallback? onLoaded;

  /// False: files are shown and opened, not added (a reviewer, or someone
  /// only looking).
  final bool canAttach;

  @override
  ConsumerState<TaskFiles> createState() => TaskFilesState();
}

class TaskFilesState extends ConsumerState<TaskFiles> {
  List<ReportFile>? _files;

  /// The online database has no files yet (it needs the update).
  bool _unavailable = false;

  /// Couldn't reach the online database: files show once it's back.
  bool _offline = false;

  /// They couldn't be read for another reason: said, with Try again.
  bool _unread = false;
  String? _error;

  /// Files being sent or fetched right now.
  final _busy = <String>{};

  /// Files are being dragged over the list (Windows).
  bool _dragging = false;

  /// The task's client's Google Drive folder: new files go there.
  DriveFolder? _driveFolder;
  String? _driveStudent;

  /// Google Drive is connected: files can be linked from it.
  bool _driveReady = false;

  static final _day = DateFormat('d MMM');

  @override
  void initState() {
    super.initState();
    // The ones from last time at once; newer ones replace them.
    final id = widget.task.id;
    if (id != null) _files = ref.read(dailyReportsProvider).cachedFiles(id);
    _load();
  }

  ProviderSubscription<bool>? _line;

  /// They couldn't be read: once back online they are, by themselves.
  void _readOnceBack() => _line ??= ref.listenManual(
    cloudSyncProvider.select((s) => s.phase == SyncPhase.live),
    (_, live) {
      if (live && (_offline || _unread)) _load();
    },
  );

  @override
  void didUpdateWidget(TaskFiles oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Someone else added or took one off while it's open here.
    final count = widget.task.fileCount;
    if (count != oldWidget.task.fileCount &&
        _busy.isEmpty &&
        _files != null &&
        count != _files!.length) {
      _load();
    }
  }

  DailyReportsService get _service => ref.read(dailyReportsProvider);
  DriveService get _drive => ref.read(driveProvider);

  /// Where new files go in Drive, when Drive is set up and the task names
  /// a client with a folder. Without it they're kept with the task.
  Future<void> _findDriveFolder() async {
    if (!widget.canAttach) return;
    try {
      final status = await ref.read(driveStatusProvider.future);
      if (!status.ready || !mounted) return;
      setState(() => _driveReady = true);
      final target = await _drive.taskFolder(widget.task.id!);
      if (!mounted) return;
      setState(() {
        _driveFolder = target.folder;
        _driveStudent = target.student;
      });
    } catch (_) {
      // Drive not set up or not reachable: files stay with the task.
    }
  }

  /// The task was closed while its files were on their way: they still go,
  /// and any that couldn't is said at the bottom of the app.
  static void _saidLater(
    ScaffoldMessengerState? messenger,
    ActivityReport task,
    List<String> problems,
  ) {
    if (problems.isEmpty || messenger == null || !messenger.mounted) return;
    reportSnack(
      messenger,
      'Not added to “${task.description}”: ${problems.join('\n')}',
    );
  }

  /// Files already in the office Drive, linked to the task one by one;
  /// each that couldn't be is said afterwards.
  Future<void> _linkFromDrive() async {
    final room = 20 - (_files?.length ?? 0);
    setState(() => _error = null);
    final picked = await pickDriveFiles(context, room: room);
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() => _busy.add('link'));
    final problems = <String>[];
    final (task, drive, service) = (widget.task, _drive, _service);
    final changed = widget.onChanged;
    // The app's own: the task's window may be closed by then.
    final messenger = context
        .findRootAncestorStateOfType<ScaffoldMessengerState>();
    var added = false;
    try {
      for (final item in picked) {
        try {
          final saved = await drive.taskLink(task.id!, item.id);
          added = true;
          if (!mounted) continue;
          setState(() {
            final files = [...?_files];
            if (!files.any((x) => x.id == saved.id)) files.add(saved);
            _files = files;
          });
        } catch (e) {
          final why = describeDriveError(e);
          problems.add(picked.length > 1 ? '${item.name}: $why' : why);
        }
      }
    } finally {
      if (added) {
        service.onChanged?.call();
        changed?.call();
      }
      if (mounted) {
        setState(() {
          _busy.remove('link');
          _error = problems.isEmpty ? null : problems.join('\n');
        });
      } else {
        _saidLater(messenger, task, problems);
      }
    }
  }

  /// The file where it is in Google Drive, in the browser.
  Future<void> _openInDrive(ReportFile f) async {
    final url = f.driveUrl;
    if (url == null) return;
    if (!await openOutside(url) && mounted) {
      setState(() => _error = 'Couldn’t open the browser for ${f.name}.');
    }
  }

  Future<Uint8List> _bytes(ReportFile f) =>
      f.inDrive ? _drive.taskDownload(f.id) : _service.fileBytes(f.id);

  Future<void> _load() async {
    try {
      final files = await _service.files(widget.task.id!);
      if (mounted) {
        setState(() {
          _files = files;
          if (_unread) _error = null;
          _offline = _unread = false;
        });
        widget.onLoaded?.call();
      }
      unawaited(_findDriveFolder());
    } on CloudException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.code == 'needs_update') {
          _files ??= const [];
          _unavailable = true;
        } else {
          _unread = _files == null;
          _files ??= const [];
          _error = describeReportError(e);
        }
      });
      if (_unread) _readOnceBack();
    } catch (_) {
      if (mounted) {
        // (Those from last time still show.)
        setState(() {
          _offline = _files?.isEmpty ?? true;
          _files ??= const [];
        });
        _readOnceBack();
      }
    }
  }

  /// Asks for files and attaches them; those that were, for a step of the
  /// checklist to be about.
  Future<List<ReportFile>> attach() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: pickWithData,
        dialogTitle: 'Attach files',
      );
    } catch (_) {
      // The file chooser itself failed on this device: not the
      // connection, so not said as one.
      if (mounted) {
        setState(
          () => _error = photoDropSupported
              ? 'The file chooser didn’t open. Try again, or drag the '
                    'file onto this task.'
              : 'The file chooser didn’t open. Try again.',
        );
      }
      return const [];
    }
    if (picked == null || !mounted) return const [];
    return _addAll([
      for (final f in picked.files) (f.name, f.size, () => readPicked(f)),
    ]);
  }

  /// Dropped from the computer (Windows): each attached, one by one.
  Future<void> _dropped(DropDoneDetails details) async {
    setState(() => _dragging = false);
    final files = <_Chosen>[];
    final big = <String>[];
    for (final f in details.files) {
      try {
        // Far too big: said, never read into memory.
        if (f is DropItemDirectory) continue;
        final size = await f.length();
        if (size > ReportFile.maxDriveBytes) {
          big.add(
            '${f.name} is over '
            '${ReportFile.maxDriveBytes ~/ (1024 * 1024)} MB, too big to '
            'attach.',
          );
          continue;
        }
        files.add((f.name, size, f.readAsBytes));
      } catch (_) {
        // A folder, or a file that can't be read: skipped.
      }
    }
    if (!mounted) return;
    if (files.isEmpty) {
      setState(
        () => _error = big.isEmpty
            ? 'Only files can be dropped here, not folders.'
            : big.join('\n'),
      );
      return;
    }
    await _addAll(files, big);
  }

  /// Attaches each of [files]; every one that couldn't be attached is
  /// said afterwards (a later one going up doesn't hide it), with those in
  /// [before]. Closing the task doesn't stop them.
  Future<List<ReportFile>> _addAll(
    List<_Chosen> files, [
    List<String> before = const [],
  ]) async {
    final done = <ReportFile>[];
    if (!mounted) return done;
    final problems = [...before];
    final (task, drive, service) = (widget.task, _drive, _service);
    final toDrive = _driveFolder != null;
    final changed = widget.onChanged;
    // The app's own: the task's window may be closed by then.
    final messenger = context
        .findRootAncestorStateOfType<ScaffoldMessengerState>();
    void said() {
      if (mounted) {
        setState(() => _error = problems.isEmpty ? null : problems.join('\n'));
      }
    }

    said();
    for (final (name, size, read) in files) {
      if (riskyFileName(name)) {
        problems.add(
          '$name is a program or script, so it can’t be attached. Send '
          'a document, photo or PDF instead.',
        );
        said();
        continue;
      }
      final limit = toDrive ? ReportFile.maxDriveBytes : ReportFile.maxBytes;
      if (size > limit) {
        problems.add(
          '$name is over ${limit ~/ (1024 * 1024)} MB, too big to attach.',
        );
        said();
        continue;
      }
      if (mounted) setState(() => _busy.add('add:$name'));
      try {
        // Only this one is in memory, while it goes up.
        final bytes = await read();
        if (bytes == null) {
          problems.add('$name couldn’t be read.');
          said();
          continue;
        }
        final saved = toDrive
            ? await drive.taskUpload(task.id!, name: name, bytes: bytes)
            : await service.addFile(task.id!, name: name, bytes: bytes);
        done.add(saved);
        if (toDrive) service.onChanged?.call();
        if (mounted) setState(() => _files = [...?_files, saved]);
        changed?.call();
      } catch (e) {
        final why = describeReportError(e);
        problems.add(files.length > 1 ? '$name: $why' : why);
        said();
      } finally {
        if (mounted) setState(() => _busy.remove('add:$name'));
      }
    }
    if (!mounted) _saidLater(messenger, task, problems);
    return done;
  }

  /// What a file is called; null: it isn't (or not yet) among the task's.
  String? nameOf(int id) => _files?.where((f) => f.id == id).firstOrNull?.name;

  /// Opens the file a step is about.
  void show(int id) {
    final f = _files?.where((f) => f.id == id).firstOrNull;
    if (f != null) _view(f);
  }

  /// Photos, PDFs and text open in a window here; anything else in the
  /// computer's own app.
  Future<void> _view(ReportFile f) async {
    if (previewKindOf(f.openName) == PreviewKind.none) return _open(f);
    await showFilePreview(
      context,
      file: f.isGoogleFile
          ? ReportFile(
              id: f.id,
              reportId: f.reportId,
              name: f.openName,
              size: f.size,
              mime: 'application/pdf',
            )
          : f,
      load: () => _bytes(f),
      onOpen: (bytes) => openReportFile(f, bytes),
      onSave: (bytes) => saveReportFile(f, bytes),
    );
  }

  Future<void> _open(ReportFile f) async {
    setState(() {
      _busy.add('open:${f.id}');
      _error = null;
    });
    try {
      final bytes = await _bytes(f);
      await openReportFile(f, bytes);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is CloudException
              ? describeReportError(e)
              : 'Couldn’t open ${f.name}. ${plainError('task files', e)}',
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove('open:${f.id}'));
    }
  }

  Future<void> _remove(ReportFile f) async {
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
          title: const TrText('Remove this file?'),
          content: Text(
            f.inDrive
                ? '“${f.name}” is removed from the task for everyone. It '
                      'stays in Google Drive.'
                : '“${f.name}” is removed from the task for everyone.',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
            FilledButton(
              key: const ValueKey('file-remove-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const TrText('Remove'),
            ),
          ],
        ),
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await _service.deleteFile(f.id);
      if (!mounted) return;
      setState(() => _files = [...?_files]..removeWhere((x) => x.id == f.id));
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    }
  }

  static IconData _icon(ReportFile f) {
    if (f.mime == 'application/vnd.google-apps.spreadsheet') {
      return Icons.table_chart_outlined;
    }
    if (f.isGoogleFile) return Icons.description_outlined;
    final name = f.name;
    final ext = name.contains('.')
        ? name.substring(name.lastIndexOf('.') + 1).toLowerCase()
        : '';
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

  @override
  Widget build(BuildContext context) {
    final list = _list(context);
    final files = _files;
    // Windows: files dropped on the list are attached.
    if (!widget.canAttach ||
        !photoDropSupported ||
        _unavailable ||
        _offline ||
        files == null) {
      return list;
    }
    final c = Clarity.of(Theme.of(context));
    return DropTarget(
      enable: PageActivity.takesDrops(context),
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _dropped,
      child: AnimatedContainer(
        key: const ValueKey('files-drop'),
        duration: Motion.of(context, Motion.fast),
        padding: EdgeInsets.all(_dragging ? 6 : 0),
        decoration: BoxDecoration(
          color: _dragging ? c.accentSoft : null,
          border: _dragging ? Border.all(color: c.accent, width: 1.5) : null,
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: list,
      ),
    );
  }

  Widget _list(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final files = _files;
    final adding = _busy.any((b) => b.startsWith('add:'));
    final linking = _busy.contains('link');
    final canAdd =
        widget.canAttach &&
        !_unavailable &&
        !_offline &&
        !_unread &&
        files != null;
    final link = TextButton.styleFrom(
      foregroundColor: ChatColors.of(context).link,
      visualDensity: VisualDensity.compact,
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      textStyle: theme.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    );
    const spinner = LogoLoading(size: 14);
    return Column(
      key: const ValueKey('task-files'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text.rich(
                TextSpan(
                  text: 'Files',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  children: [
                    if (files != null && !_offline && !_unread && !_unavailable)
                      TextSpan(
                        text: files.isEmpty
                            ? '   None yet'
                            : '   ${files.length}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                  ],
                ),
                key: const ValueKey('files-title'),
              ),
            ),
            if (canAdd)
              Wrap(
                children: [
                  if (_driveReady)
                    TextButton.icon(
                      key: const ValueKey('file-link-drive'),
                      style: link,
                      onPressed: linking || adding ? null : _linkFromDrive,
                      icon: linking
                          ? spinner
                          : const Icon(Icons.add_to_drive_outlined, size: 16),
                      label: const TrText('From Drive'),
                    ),
                  Tooltip(
                    message: photoDropSupported
                        ? 'Or drop files here'
                        : 'A document, photo or sheet',
                    child: TextButton.icon(
                      key: const ValueKey('file-attach'),
                      style: link,
                      onPressed: adding || linking ? null : attach,
                      icon: adding ? spinner : const Icon(Icons.add, size: 16),
                      label: const TrText('Attach a file'),
                    ),
                  ),
                ],
              ),
          ],
        ),
        if (_driveFolder case final folder? when widget.canAttach)
          Padding(
            key: const ValueKey('files-drive-target'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(Icons.add_to_drive_outlined, size: 15, color: c.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'New files go to ${_driveStudent ?? 'the client'}’s '
                    'Drive folder (${[if (folder.destination.isNotEmpty) folder.destination, folder.name].join(' › ')}).',
                    style: muted,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        if (files == null)
          const Skeleton(lines: 2)
        else if (_offline)
          TrText(
            'Files show when you’re online.',
            key: const ValueKey('files-offline'),
            style: muted,
          )
        else if (_unavailable)
          Text(
            'Files can’t be attached yet: the online database needs the '
            'update that adds them.',
            key: const ValueKey('files-unavailable'),
            style: muted,
          )
        else if (files.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: c.borderSubtle),
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
            child: Column(
              children: [
                for (final (i, f) in files.indexed) ...[
                  if (i > 0) Divider(height: 1, color: c.borderSubtle),
                  _row(theme, c, f),
                ],
              ],
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            key: const ValueKey('files-error'),
            style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
          ),
          if (_unread)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('files-again'),
                style: link,
                onPressed: _load,
                child: const TrText('Try again'),
              ),
            ),
        ],
      ],
    );
  }

  Widget _row(ThemeData theme, Clarity c, ReportFile f) {
    final opening = _busy.contains('open:${f.id}');
    final mine = f.userId == widget.meta.myId || widget.admin;
    final by = f.userId == widget.meta.myId
        ? 'You'
        : f.userName.trim().split(RegExp(r'\s+')).first;
    return InkWell(
      key: ValueKey('file-${f.id}'),
      onTap: opening ? null : () => _view(f),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Icon(_icon(f), size: 20, color: c.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    [
                      if (!f.isGoogleFile) f.sizeText,
                      if (f.linked)
                        'Linked from Drive'
                      else if (f.inDrive)
                        'Google Drive',
                      if (by.isNotEmpty) by,
                      if (f.createdAt != null) _day.format(f.createdAt!),
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (!opening && previewKindOf(f.openName) != PreviewKind.none)
              IconButton(
                visualDensity: VisualDensity.compact,
                key: ValueKey('file-preview-${f.id}'),
                tooltip: 'Preview',
                onPressed: () => _view(f),
                icon: const Icon(Icons.visibility_outlined, size: 18),
              ),
            if (opening)
              const Padding(padding: EdgeInsets.all(12), child: LogoLoading())
            else
              IconButton(
                visualDensity: VisualDensity.compact,
                key: ValueKey('file-open-${f.id}'),
                tooltip: 'Open in app',
                onPressed: () => _open(f),
                icon: const Icon(Icons.open_in_new, size: 18),
              ),
            if (f.driveUrl != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                key: ValueKey('file-drive-${f.id}'),
                tooltip: 'Open in Google Drive',
                onPressed: () => _openInDrive(f),
                icon: const Icon(Icons.open_in_browser, size: 18),
              ),
            if (mine)
              IconButton(
                visualDensity: VisualDensity.compact,
                key: ValueKey('file-remove-${f.id}'),
                tooltip: 'Remove',
                onPressed: () => _remove(f),
                icon: Icon(Icons.delete_outline, size: 18, color: c.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}
