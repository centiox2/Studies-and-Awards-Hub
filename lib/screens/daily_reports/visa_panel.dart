import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/drive_service.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import 'task_countries.dart';
import 'visa_assign.dart' show visaCountryName;
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';

final _checkedTime = DateFormat('HH:mm');
final _checkedDay = DateFormat('EEE d MMM, HH:mm');

/// A visa task's client, visa and Drive folder, in its panel: open the
/// folder, see when Drive was last checked, check it now, and (whoever
/// gave it) choose another folder.
class VisaPanel extends ConsumerStatefulWidget {
  const VisaPanel({
    super.key,
    required this.task,
    required this.canChange,
    required this.onChecked,
    required this.onFolder,
  });

  final ActivityReport task;

  /// Whoever gave it (or its owner) may choose another folder.
  final bool canChange;

  /// The task as it is after "Check now".
  final ValueChanged<ActivityReport> onChecked;

  /// A new folder was chosen: save the task with [visa].
  final Future<void> Function(TaskVisa visa) onFolder;

  @override
  ConsumerState<VisaPanel> createState() => _VisaPanelState();
}

class _VisaPanelState extends ConsumerState<VisaPanel> {
  bool _checking = false;
  String? _note;

  TaskVisa get _visa => widget.task.visa!;

  /// Still being worked on: what Drive finds can change its ticks.
  bool get _open =>
      widget.task.status != ReportStatus.done &&
      (widget.task.review == ReviewState.none ||
          widget.task.review == ReviewState.returned);

  Future<void> _check() async {
    final id = widget.task.id;
    if (id == null || _checking) return;
    setState(() {
      _checking = true;
      _note = null;
    });
    try {
      final saved = await ref.read(driveProvider).visaCheck(id);
      if (!mounted) return;
      final diff = saved.checkedCount - widget.task.checkedCount;
      setState(() {
        _checking = false;
        // A folder that's gone says so itself.
        _note = saved.visa?.checkError != null
            ? null
            : diff == 0
            ? 'Checked just now: nothing new.'
            : diff > 0
            ? 'Checked just now: $diff more ticked.'
            : 'Checked just now: ${-diff} unticked (files gone).';
      });
      widget.onChecked(saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _note = describeDriveError(e);
        });
      }
    }
  }

  Future<void> _openFolder() async {
    var opened = false;
    try {
      opened = await launchUrl(
        _visa.folderUrl!,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // Said below.
    }
    if (!opened && mounted) {
      setState(() => _note = 'The browser didn’t open. Copy the link instead.');
    }
  }

  Future<void> _copy() async {
    final url = _visa.folderUrl;
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: '$url'));
    if (mounted) setState(() => _note = 'Folder link copied.');
  }

  Future<void> _changeFolder() async {
    final folder = await showAppDialog<VisaFolder>(
      context: context,
      builder: (_) => const _FolderLinkDialog(),
    );
    if (folder == null || !mounted) return;
    await widget.onFolder(
      TaskVisa(
        type: _visa.type,
        rec: _visa.rec,
        client: _visa.client,
        folderId: folder.id,
        folderName: folder.name,
        folderPath: folder.pathText,
      ),
    );
  }

  String _checkedText(DateTime at) {
    final now = DateTime.now();
    final today =
        at.year == now.year && at.month == now.month && at.day == now.day;
    return 'Drive checked ${today ? 'at ${_checkedTime.format(at)}' : _checkedDay.format(at)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final v = _visa;
    final country = widget.task.countries.firstOrNull;
    final hasFolder = v.folderId != null;
    final missing = v.checkError == 'folder_missing';
    final notTheirs = v.checkError == 'no_access';
    return Container(
      key: const ValueKey('visa-panel'),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.badge_outlined, size: 17, color: c.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      v.client.isEmpty ? 'Visa' : v.client,
                      key: const ValueKey('visa-panel-client'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (country != null) ...[
                          TaskFlags([country], height: 11, named: false),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            [
                              if (country != null) visaCountryName(country),
                              v.type,
                            ].where((s) => s.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: c.borderSubtle),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                missing || notTheirs
                    ? Icons.folder_off_outlined
                    : Icons.folder_outlined,
                size: 18,
                color: missing || notTheirs ? c.negativeFg : c.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  !hasFolder
                      ? 'No Drive folder: documents are ticked by hand.'
                      : v.folderPath.isNotEmpty
                      ? v.folderPath
                      : v.folderName,
                  key: const ValueKey('visa-panel-folder'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: hasFolder ? theme.textTheme.bodyMedium : muted,
                ),
              ),
            ],
          ),
          if (notTheirs) ...[
            const SizedBox(height: 6),
            Text(
              'This folder isn’t a folder of a client everyone on this task '
              'can see, so it isn’t checked. ${widget.canChange ? 'Choose the client’s own folder.' : 'Whoever gave the task can choose the client’s own folder.'}',
              key: const ValueKey('visa-panel-not-theirs'),
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ],
          if (missing) ...[
            const SizedBox(height: 6),
            Text(
              'This folder isn’t in the clients folder in Drive any more '
              '(moved or deleted). ${widget.canChange ? 'Choose it again.' : 'Whoever gave the task can choose it again.'}',
              key: const ValueKey('visa-panel-missing'),
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (hasFolder)
                TextButton.icon(
                  key: const ValueKey('visa-panel-open'),
                  onPressed: _openFolder,
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const TrText('Open in Drive'),
                ),
              if (hasFolder)
                TextButton.icon(
                  key: const ValueKey('visa-panel-copy'),
                  onPressed: _copy,
                  icon: const Icon(Icons.link, size: 16),
                  label: const TrText('Copy link'),
                ),
              if (widget.canChange && _open)
                TextButton.icon(
                  key: const ValueKey('visa-panel-change'),
                  onPressed: _changeFolder,
                  icon: const Icon(Icons.drive_file_move_outlined, size: 16),
                  label: Text(hasFolder ? 'Change folder' : 'Add a folder'),
                ),
              if (hasFolder && _open)
                TextButton.icon(
                  key: const ValueKey('visa-panel-check'),
                  onPressed: _checking ? null : _check,
                  icon: _checking
                      ? const LogoLoading(size: 14)
                      : const Icon(Icons.refresh, size: 16),
                  label: const TrText('Check now'),
                ),
            ],
          ),
          if (hasFolder) ...[
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                _note ??
                    (v.checkedAt == null
                        ? 'Not checked yet. Drive is checked every hour, '
                              '8am–7pm, Monday to Saturday.'
                        : '${_checkedText(v.checkedAt!)}. Checked every hour, '
                              '8am–7pm, Monday to Saturday.'),
                key: const ValueKey('visa-panel-checked'),
                style: muted,
              ),
            ),
          ] else if (_note != null)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(_note!, style: muted),
            ),
        ],
      ),
    );
  }
}

/// Paste a Drive folder's link; checked to be inside the clients folder.
class _FolderLinkDialog extends ConsumerStatefulWidget {
  const _FolderLinkDialog();

  @override
  ConsumerState<_FolderLinkDialog> createState() => _FolderLinkDialogState();
}

class _FolderLinkDialogState extends ConsumerState<_FolderLinkDialog> {
  final _link = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    final text = _link.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final f = await ref.read(driveProvider).visaFolder(text);
      if (mounted) Navigator.of(context).pop(f);
    } catch (e) {
      if (!mounted) return;
      final code = e is CloudException ? e.code : '';
      setState(() {
        _busy = false;
        _error = switch (code) {
          'not_allowed' =>
            'That folder isn’t inside the clients folder in Drive.',
          'bad_request' => 'That isn’t a link to a Drive folder.',
          _ => describeDriveError(e),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialog(
      title: const TrText('The client’s Drive folder'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppField(
              'Folder link',
              child: TextField(
                key: const ValueKey('visa-panel-link'),
                controller: _link,
                autofocus: true,
                enabled: !_busy,
                onSubmitted: (_) => _use(),
                decoration: const InputDecoration(
                  hintText: 'https://drive.google.com/drive/folders/…',
                  prefixIcon: Icon(Icons.link, size: 18),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _error ??
                  'In Drive, open the folder and copy the link from the '
                      'address bar (or Share › Copy link).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: _error == null
                    ? Clarity.of(theme).textMuted
                    : theme.colorScheme.error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
        FilledButton(
          key: const ValueKey('visa-panel-link-use'),
          onPressed: _busy ? null : _use,
          child: WorkingWords(_busy, const TrText('Use this folder')),
        ),
      ],
    );
  }
}
