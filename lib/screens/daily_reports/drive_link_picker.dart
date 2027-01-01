import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/drive_service.dart';
import '../../services/risky_files.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/parts/messages.dart';
import '../drive/drive_files.dart' show driveIcon;
import 'report_style.dart';
import '../../l10n/words.dart';

/// Picks files that are already in the office Google Drive, to link to a
/// task (or another [holder]): nothing is uploaded, and whoever can see it
/// opens them from Drive. [room]: how many more files it can hold, of
/// [most].
Future<List<DriveItem>?> pickDriveFiles(
  BuildContext context, {
  required int room,
  String holder = 'task',
  int most = 20,
}) => showAppDialog<List<DriveItem>>(
  page: true,
  context: context,
  builder: (_) => ReportTheme(
    child: DriveLinkPicker(room: room, holder: holder, most: most),
  ),
);

/// Search the office Drive (or paste a Drive link), or go through its
/// folders; tick files and link them.
class DriveLinkPicker extends ConsumerStatefulWidget {
  const DriveLinkPicker({
    super.key,
    required this.room,
    this.holder = 'task',
    this.most = 20,
  });

  final int room;
  final String holder;
  final int most;

  @override
  ConsumerState<DriveLinkPicker> createState() => _DriveLinkPickerState();
}

class _DriveLinkPickerState extends ConsumerState<DriveLinkPicker> {
  final _query = TextEditingController();
  Timer? _typing;

  DriveBrowse? _here;

  /// Search results (null: browsing).
  List<DriveItem>? _found;
  bool _loading = false;
  String? _error;

  /// Ticked files, in the order they were ticked.
  final _chosen = <String, DriveItem>{};

  /// The folder last asked for.
  String? _asking;

  /// Answers to older requests are dropped.
  int _asked = 0;

  static final _when = DateFormat('d MMM y');

  @override
  void initState() {
    super.initState();
    _go(null);
  }

  @override
  void dispose() {
    _typing?.cancel();
    _query.dispose();
    super.dispose();
  }

  DriveService get _drive => ref.read(driveProvider);

  Future<void> _go(String? folderId) async {
    final asked = ++_asked;
    _asking = folderId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _drive.browse(folderId);
      if (!mounted || asked != _asked) return;
      setState(() {
        _here = r;
        _found = null;
      });
    } catch (e) {
      if (mounted && asked == _asked) {
        setState(() => _error = describeDriveError(e));
      }
    } finally {
      if (mounted && asked == _asked) setState(() => _loading = false);
    }
  }

  void _typed(String text) {
    _typing?.cancel();
    final t = text.trim();
    if (t.isEmpty) {
      _asked++;
      setState(() {
        _found = null;
        _loading = false;
        _error = null;
      });
      // Searched before the folders had come: they're read now.
      if (_here == null) _go(null);
      return;
    }
    if (t.length < 2) return;
    _typing = Timer(const Duration(milliseconds: 350), () => _search(t));
  }

  Future<void> _search(String text) async {
    final asked = ++_asked;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _drive.findAll(text);
      if (!mounted || asked != _asked) return;
      setState(() => _found = r);
    } catch (e) {
      if (mounted && asked == _asked) {
        setState(() => _error = describeDriveError(e));
      }
    } finally {
      if (mounted && asked == _asked) setState(() => _loading = false);
    }
  }

  /// What couldn't be read, once more.
  Future<void> _again() {
    final t = _query.text.trim();
    return t.length < 2 ? _go(_asking) : _search(t);
  }

  void _openFolder(DriveItem f) {
    if (_query.text.isNotEmpty) {
      _query.clear();
      _typing?.cancel();
    }
    _go(f.id);
  }

  bool _full() => _chosen.length >= widget.room;

  void _toggle(DriveItem f) {
    setState(() {
      if (_chosen.remove(f.id) == null && !_full()) _chosen[f.id] = f;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final here = _here;
    final found = _found;
    final searching = found != null;
    final items = searching ? found : [...?here?.files, ...?here?.drives];
    final n = _chosen.length;
    return AppDialog(
      key: const ValueKey('drive-link-picker'),
      title: const TrText('Link files from Google Drive'),
      content: SizedBox(
        width: 560,
        // Shorter phones keep the buttons on screen.
        height: (MediaQuery.sizeOf(context).height - 320).clamp(240.0, 480.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Nothing is uploaded: whoever can see this ${widget.holder} opens the '
              'file from Drive.',
              style: muted,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('drive-link-search'),
              controller: _query,
              onChanged: _typed,
              onSubmitted: (t) {
                _typing?.cancel();
                if (t.trim().length >= 2) _search(t.trim());
              },
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: 'Search Drive, or paste a link',
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        onPressed: () {
                          _query.clear();
                          _typed('');
                        },
                        icon: const Icon(Icons.close, size: 18),
                      ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  Expanded(
                    child: searching
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              found.isEmpty
                                  ? 'Nothing found'
                                  : '${found.length} found',
                              style: theme.textTheme.labelLarge,
                            ),
                          )
                        : _Trail(
                            trail: here?.trail ?? const [],
                            onTap: _loading ? null : (f) => _go(f.id),
                          ),
                  ),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: LogoLoading(),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: LoadFailed(
                  _error!,
                  key: const ValueKey('drive-link-error'),
                  onRetry: _again,
                ),
              ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        here == null && found == null
                            ? ''
                            : searching
                            ? 'No files named like that that you can open.'
                            : 'This folder is empty.',
                        style: muted,
                      ),
                    )
                  : Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: c.borderSubtle),
                        borderRadius: BorderRadius.circular(Dt.rSm),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        key: const ValueKey('drive-link-list'),
                        itemCount: items.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: c.borderSubtle),
                        itemBuilder: (context, i) {
                          final f = items[i];
                          final risky = !f.folder && riskyFileName(f.name);
                          final ticked = _chosen.containsKey(f.id);
                          return _PickRow(
                            item: f,
                            ticked: ticked,
                            sharedDrive:
                                !searching &&
                                (here?.drives.any((d) => d.id == f.id) ??
                                    false),
                            subtitle: [
                              if (risky)
                                'Programs can’t be linked'
                              else if (f.folder)
                                searching ? 'Folder' : ''
                              else if (f.isGoogleDoc)
                                'Google file · opens as PDF'
                              else if (f.sizeText.isNotEmpty)
                                f.sizeText,
                              if (searching && f.where.isNotEmpty)
                                'in ${f.where}',
                              if (!f.folder && f.modified != null)
                                _when.format(f.modified!),
                            ].where((s) => s.isNotEmpty).join(' · '),
                            onTap: _loading && f.folder
                                ? null
                                : f.folder
                                ? () => _openFolder(f)
                                : risky || (!ticked && _full())
                                ? null
                                : () => _toggle(f),
                          );
                        },
                      ),
                    ),
            ),
            if (_full() && widget.room > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'That’s as many as this ${widget.holder} can hold '
                  '(${widget.most} files).',
                  style: muted,
                ),
              ),
            if (widget.room <= 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'This ${widget.holder} already has ${widget.most} files. Remove one to link '
                  'another.',
                  style: muted,
                ),
              ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton.icon(
          key: const ValueKey('drive-link-done'),
          onPressed: n == 0
              ? null
              : () => Navigator.pop(context, _chosen.values.toList()),
          icon: const Icon(Icons.add_link, size: 18),
          label: Text(
            n == 0
                ? 'Link files'
                : n == 1
                ? 'Link 1 file'
                : 'Link $n files',
          ),
        ),
      ],
    );
  }
}

/// Where you are: My Drive › Visa › Canada; each step goes back there.
class _Trail extends StatelessWidget {
  const _Trail({required this.trail, required this.onTap});

  final List<DriveItem> trail;
  final void Function(DriveItem)? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    // Kept to the left; a long trail scrolls so the folder you're in shows.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        key: const ValueKey('drive-link-trail'),
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Row(
            children: [
              for (final (i, f) in trail.indexed) ...[
                if (i > 0)
                  Icon(Icons.chevron_right, size: 16, color: c.textMuted),
                if (i == trail.length - 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      f.name,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else
                  TextButton(
                    key: ValueKey('drive-link-trail-${f.id}'),
                    style: TextButton.styleFrom(
                      foregroundColor: c.textSecondary,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onTap == null ? null : () => onTap!(f),
                    child: Text(f.name),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A folder (tap to go in) or a file (tap to tick).
class _PickRow extends StatelessWidget {
  const _PickRow({
    required this.item,
    required this.ticked,
    required this.subtitle,
    required this.onTap,
    this.sharedDrive = false,
  });

  final DriveItem item;
  final bool ticked;
  final String subtitle;
  final VoidCallback? onTap;
  final bool sharedDrive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final off = onTap == null && !item.folder;
    return Material(
      color: ticked ? c.accentSoft : Colors.transparent,
      child: InkWell(
        key: ValueKey('drive-link-item-${item.id}'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
            child: Row(
              children: [
                Icon(
                  sharedDrive ? Icons.folder_shared_outlined : driveIcon(item),
                  size: 20,
                  color: off
                      ? c.textMuted
                      : item.folder
                      ? c.accent
                      : c.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: off ? c.textMuted : null,
                        ),
                      ),
                      if (subtitle.isNotEmpty || sharedDrive)
                        Text(
                          sharedDrive ? 'Shared drive' : subtitle,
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
                const SizedBox(width: 8),
                if (item.folder)
                  Icon(Icons.chevron_right, size: 18, color: c.textMuted)
                else
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 140),
                    child: Icon(
                      ticked
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      key: ValueKey(ticked),
                      size: 20,
                      color: ticked ? c.accent : c.borderStrong,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
