import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/daily_reports_service.dart';
import '../../services/file_delivery.dart';
import '../../state/app_state.dart';
import '../../widgets/motion.dart';

/// A task's files: each with its size, who added it and when; Open hands
/// it to the app the computer uses for that kind of file (a phone or the
/// browser saves a copy instead). Attach adds files (10 MB each); whoever
/// added one, or an admin, can remove it.
class TaskFiles extends ConsumerStatefulWidget {
  const TaskFiles({
    super.key,
    required this.task,
    required this.meta,
    required this.admin,
    this.onChanged,
  });

  final ActivityReport task;
  final ReportsMeta meta;
  final bool admin;

  /// A file was added or removed (the task's count changed).
  final VoidCallback? onChanged;

  @override
  ConsumerState<TaskFiles> createState() => _TaskFilesState();
}

class _TaskFilesState extends ConsumerState<TaskFiles> {
  List<ReportFile>? _files;

  /// The online database has no files yet (it needs the update).
  bool _unavailable = false;

  /// Couldn't reach the online database: files show once it's back.
  bool _offline = false;
  String? _error;

  /// Files being sent or fetched right now.
  final _busy = <String>{};

  static final _when = DateFormat('d MMM, HH:mm');

  @override
  void initState() {
    super.initState();
    _load();
  }

  DailyReportsService get _service => ref.read(dailyReportsProvider);

  Future<void> _load() async {
    try {
      final files = await _service.files(widget.task.id!);
      if (mounted) setState(() => _files = files);
    } on CloudException catch (e) {
      if (!mounted) return;
      setState(() {
        _files = const [];
        if (e.code == 'needs_update') {
          _unavailable = true;
        } else {
          _error = describeReportError(e);
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _files = const [];
          _offline = true;
        });
      }
    }
  }

  Future<void> _attach() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
      dialogTitle: 'Attach files',
    );
    if (picked == null || !mounted) return;
    for (final f in picked.files) {
      final bytes = f.bytes;
      if (bytes == null) continue;
      if (bytes.length > ReportFile.maxBytes) {
        setState(() => _error = '${f.name} is over 10 MB, too big to attach.');
        continue;
      }
      await _add(f.name, bytes);
    }
  }

  Future<void> _add(String name, Uint8List bytes) async {
    setState(() {
      _busy.add('add:$name');
      _error = null;
    });
    try {
      final saved = await _service.addFile(
        widget.task.id!,
        name: name,
        bytes: bytes,
      );
      if (!mounted) return;
      setState(() => _files = [...?_files, saved]);
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    } finally {
      if (mounted) setState(() => _busy.remove('add:$name'));
    }
  }

  Future<void> _open(ReportFile f) async {
    setState(() {
      _busy.add('open:${f.id}');
      _error = null;
    });
    try {
      final bytes = await _service.fileBytes(f.id);
      final opened = await launchFileBytes(name: f.name, bytes: bytes);
      if (!opened) {
        final dot = f.name.lastIndexOf('.');
        await saveFileBytes(
          dialogTitle: 'Save ${f.name}',
          defaultName: f.name,
          extensions: [if (dot > 0) f.name.substring(dot + 1)],
          bytes: bytes,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is CloudException
              ? describeReportError(e)
              : 'Couldn’t open ${f.name}: $e',
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove('open:${f.id}'));
    }
  }

  Future<void> _remove(ReportFile f) async {
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this file?'),
        content: Text('“${f.name}” is removed from the task for everyone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('file-remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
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

  static IconData _icon(String name) {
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
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final files = _files;
    final adding = _busy.any((b) => b.startsWith('add:'));
    return Column(
      key: const ValueKey('task-files'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  files == null || files.isEmpty
                      ? 'Files'
                      : 'Files · ${files.length}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!_unavailable && !_offline && files != null)
                TextButton.icon(
                  key: const ValueKey('file-attach'),
                  onPressed: adding ? null : _attach,
                  icon: adding
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.attach_file, size: 18),
                  label: const Text('Attach'),
                ),
            ],
          ),
        ),
        if (files == null)
          const LinearProgressIndicator()
        else if (_offline)
          Text(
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
        else if (files.isEmpty)
          Text('No files. Attach a document, a photo or a sheet.', style: muted)
        else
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
        ],
      ],
    );
  }

  Widget _row(ThemeData theme, Clarity c, ReportFile f) {
    final opening = _busy.contains('open:${f.id}');
    final mine = f.userId == widget.meta.myId || widget.admin;
    final by = f.userId == widget.meta.myId ? 'You' : f.userName;
    return InkWell(
      key: ValueKey('file-${f.id}'),
      onTap: opening ? null : () => _open(f),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Icon(_icon(f.name), size: 20, color: c.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    [
                      f.sizeText,
                      if (by.isNotEmpty) by,
                      if (f.createdAt != null) _when.format(f.createdAt!),
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (opening)
              const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                key: ValueKey('file-open-${f.id}'),
                tooltip: 'Open',
                onPressed: () => _open(f),
                icon: const Icon(Icons.open_in_new, size: 18),
              ),
            if (mine)
              IconButton(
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
