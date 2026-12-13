import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_theme.dart';
import '../../services/drive_service.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../drive/drive_files.dart' show DriveList, DriveRow;

/// Settings › Connections › Google Drive (admins): connect the office
/// Google account once, then choose the folder that holds the destination
/// folders (and in them, each client's folder).
class DriveSection extends ConsumerStatefulWidget {
  const DriveSection({super.key});

  @override
  ConsumerState<DriveSection> createState() => _DriveSectionState();
}

class _DriveSectionState extends ConsumerState<DriveSection> {
  bool _busy = false;
  bool _waiting = false;

  /// Google's page, to copy into another browser (the one signed in as
  /// the office account). Good for one use, for 15 minutes.
  Uri? _url;
  bool _copied = false;
  String? _error;

  DriveService get _service => ref.read(driveProvider);

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = describeDriveError(e));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(driveStatusProvider);
      }
    }
  }

  Future<void> _connect() => _run(() async {
    final url = await _service.connectUrl();
    if (mounted) {
      setState(() {
        _url = url;
        _copied = false;
      });
    }
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened) throw Exception('browser');
    if (mounted) setState(() => _waiting = true);
  });

  Future<void> _disconnect() async {
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect Google Drive?'),
        content: const Text(
          'Nobody sees Drive files in the app until it’s connected again, '
          'and which folder is whose is forgotten. Nothing in Drive is '
          'deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('drive-disconnect-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run(() async {
      await _service.disconnect();
      _waiting = false;
    });
  }

  Future<void> _chooseRoot(DriveStatus s) async {
    final picked = await showAppDialog<DriveItem>(
      page: true,
      context: context,
      builder: (_) => _FolderPicker(start: s.rootId),
    );
    if (picked == null || !mounted) return;
    await _run(() => _service.setRoot(picked.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      height: 1.45,
    );
    final async = ref.watch(driveStatusProvider);
    final s = async.value;
    final spinner = const SizedBox.square(
      dimension: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );

    Widget line(IconData icon, String label, String value, {Key? key}) =>
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            key: key,
            children: [
              Icon(icon, size: 18, color: c.textSecondary),
              const SizedBox(width: 10),
              SizedBox(width: 120, child: Text(label, style: muted)),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );

    final List<Widget> body;
    if (s == null) {
      body = [
        if (async.isLoading)
          Align(alignment: Alignment.centerLeft, child: spinner)
        else
          Text(
            async.hasError
                ? describeDriveError(async.error!)
                : 'Can’t check right now — it needs the internet.',
            style: muted,
          ),
      ];
    } else if (!s.configured) {
      body = [
        Text(
          'The server needs the Google keys first: in the Supabase dashboard, '
          'Edge Functions › Secrets, add GOOGLE_CLIENT_ID and '
          'GOOGLE_CLIENT_SECRET from the Google Cloud project’s OAuth client.',
          key: const ValueKey('drive-not-configured'),
          style: muted,
        ),
      ];
    } else if (!s.connected) {
      body = [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('drive-connect'),
              onPressed: _busy ? null : _connect,
              icon: _busy ? spinner : const Icon(Icons.add_link, size: 18),
              label: const Text('Connect Google Drive'),
            ),
            if (_waiting && _url != null)
              OutlinedButton.icon(
                key: const ValueKey('drive-copy-link'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: '$_url'));
                  if (mounted) setState(() => _copied = true);
                },
                icon: Icon(_copied ? Icons.check : Icons.copy, size: 18),
                label: Text(_copied ? 'Link copied' : 'Copy the link'),
              ),
            if (_waiting)
              OutlinedButton.icon(
                key: const ValueKey('drive-check'),
                onPressed: () => ref.invalidate(driveStatusProvider),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('I’ve connected it'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _waiting
              ? 'Finish on Google’s page in the browser (sign in as the '
                    'office account and allow Drive), then come back here. '
                    'Office account in another browser? Copy the link and '
                    'paste it there straight away (it works once, for 15 '
                    'minutes); don’t copy the address once Google’s page has '
                    'opened.'
              : 'Opens Google in the browser: sign in as the office account '
                    'and allow Drive. Google may say the app isn’t verified; '
                    'it’s yours, so choose Advanced › Go to S&A Hub.',
          style: muted,
        ),
      ];
    } else {
      body = [
        line(
          Icons.account_circle_outlined,
          'Account',
          s.email ?? 'Connected',
          key: const ValueKey('drive-account'),
        ),
        line(
          Icons.folder_outlined,
          'Clients folder',
          s.rootName ?? 'Not chosen yet',
          key: const ValueKey('drive-root'),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            (s.rootId == null ? FilledButton.icon : OutlinedButton.icon)(
              key: const ValueKey('drive-choose-root'),
              onPressed: _busy ? null : () => _chooseRoot(s),
              icon: const Icon(Icons.drive_folder_upload_outlined, size: 18),
              label: Text(
                s.rootId == null
                    ? 'Choose the clients folder'
                    : 'Change the clients folder',
              ),
            ),
            TextButton.icon(
              key: const ValueKey('drive-disconnect'),
              onPressed: _busy ? null : _disconnect,
              icon: const Icon(Icons.link_off, size: 18),
              label: const Text('Disconnect'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          s.rootId == null
              ? 'Pick the folder that holds the destination folders. Only '
                    'it and what’s inside can be seen in the app.'
              : 'Everyone who opens Student tracker sees each client’s '
                    'folder on their page, and can search and upload. Only '
                    'this folder and what’s inside can be seen.',
          style: muted,
        ),
      ];
    }

    return AppPanel(
      title: 'Google Drive',
      icon: Icons.add_to_drive_outlined,
      trailing: s == null
          ? null
          : !s.connected
          ? 'Not connected'
          : s.rootId == null
          ? 'Choose a folder'
          : 'Connected',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          key: const ValueKey('drive-section'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Client files from the office Google Drive, on each client’s '
              'page and in task files. The account’s key stays on the '
              'server; staff don’t need its password.',
              style: muted,
            ),
            const SizedBox(height: 12),
            ...body,
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const ValueKey('drive-settings-error'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Goes through the Drive's folders one level at a time; returns the one
/// chosen.
class _FolderPicker extends ConsumerStatefulWidget {
  const _FolderPicker({this.start});

  final String? start;

  @override
  ConsumerState<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends ConsumerState<_FolderPicker> {
  DriveItem? _folder;
  String? _up;
  List<DriveItem>? _folders;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _go(null);
  }

  Future<void> _go(String? id) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ref.read(driveProvider).folders(id);
      if (!mounted) return;
      setState(() {
        _folder = r.folder;
        _up = id == null ? null : r.up;
        _folders = r.folders;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeDriveError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final folder = _folder;
    final folders = _folders;
    final atTop = _up == null;
    return AlertDialog(
      key: const ValueKey('drive-folder-picker'),
      title: const Text('Choose the clients folder'),
      content: SizedBox(
        width: 480,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('drive-picker-up'),
                  tooltip: 'Up',
                  onPressed: atTop || _loading ? null : () => _go(_up),
                  icon: const Icon(Icons.arrow_upward, size: 18),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    folder?.name ?? 'My Drive',
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_loading)
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_error != null)
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
              ),
            Expanded(
              child: folders == null
                  ? const SizedBox()
                  : folders.isEmpty
                  ? Text(
                      'No folders in here.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    )
                  : SingleChildScrollView(
                      child: DriveList(
                        children: [
                          for (final f in folders)
                            DriveRow(
                              item: f,
                              onTap: _loading ? null : () => _go(f.id),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('drive-picker-choose'),
          onPressed: folder == null || atTop || _loading
              ? null
              : () => Navigator.pop(context, folder),
          child: Text(
            folder == null || atTop ? 'Open a folder' : 'Use “${folder.name}”',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
