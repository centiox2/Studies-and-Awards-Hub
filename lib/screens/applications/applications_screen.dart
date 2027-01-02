import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/parts/choices.dart' show AppChip;
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/phone_bits.dart';
import '../../widgets/motion.dart';
import '../todo/quick_todo.dart';

import 'dart:async';
import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/app_links.dart';
import '../../widgets/copy_link_button.dart';
import '../../widgets/detail_pane.dart';
import '../../widgets/kept_pages.dart';
import '../../services/table_export.dart';
import '../../services/airtable_sync_service.dart';
import '../../services/favourites_service.dart';
import '../../services/table_copy.dart';
import '../../widgets/bulk_progress.dart';
import '../../widgets/star_button.dart';
import '../../widgets/table_columns.dart';
import '../daily_reports/bulk_bar.dart' show BulkAction, BulkBar;
import '../../services/file_delivery.dart';
import '../../services/photo_text.dart' show photoDropSupported;
import '../../services/print_views.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/panels.dart';
import 'application_parts.dart';
import 'applications_quick_view.dart';
import 'applications_table.dart';
import '../../services/search_text.dart';
import '../../services/students_service.dart' show studentLinksProvider;
import '../../widgets/app_select.dart';
import '../../widgets/mentions.dart';
import '../open_link.dart';
import '../inbox/share_things.dart';
import '../tables/grid_find.dart' show showGridFind;
import '../../state/mobile_navigation.dart' show availableAppTabsProvider;
import '../../widgets/parts/buttons.dart' show AppIconButton;
import '../../l10n/words.dart';
import '../../services/plain_error.dart';
import '../../widgets/parts/search_field.dart';
import '../../widgets/parts/fields.dart';

/// Applications: the Airtable "Applications Tracker", uploaded as its CSV
/// export. Shows where every application stands, grouped by status as in
/// Airtable, and what changed since the previous upload.
///
/// [canUpload]: the admin and the admin team load new CSVs; everyone else
/// sees the same, read-only.
class ApplicationsScreen extends ConsumerStatefulWidget {
  const ApplicationsScreen({super.key, required this.canUpload});

  final bool canUpload;

  @override
  ConsumerState<ApplicationsScreen> createState() => _ApplicationsScreenState();
}

class _ApplicationsScreenState extends ConsumerState<ApplicationsScreen> {
  final _search = TextEditingController();
  String? _status;
  String? _country;
  String? _assignee;
  String? _rto;
  bool _inProgressOnly = false;
  bool _offerOverdueOnly = false;

  /// Only the starred applications.
  bool _starredOnly = false;

  /// Starred applications first (on unless turned off; on this device).
  late bool _starredFirstSaved =
      ref.read(uiPrefProvider).get('applications.starredFirst') != 'off';
  bool get _starredFirst => _starredFirstSaved;
  set _starredFirst(bool v) {
    _starredFirstSaved = v;
    ref.read(uiPrefProvider).set('applications.starredFirst', v ? 'on' : 'off');
  }

  /// Applications chosen in the table (by key; null: not choosing).
  Set<String>? _chosen;
  bool _bulkBusy = false;

  /// The table, to ask for its rows in the order shown.
  final _tableOrder = TableOrder<Application>();

  /// Where Columns keeps the table's layout.
  static const _columnsKey = 'applications';
  // Remembered on this device (Settings-free): the page reopens as left.
  late _AppSort _sortSaved = ref
      .read(uiPrefProvider)
      .pick('applications.sort', _AppSort.values, _AppSort.stage);
  _AppSort get _sort => _sortSaved;
  set _sort(_AppSort v) {
    _sortSaved = v;
    ref.read(uiPrefProvider).set('applications.sort', v.name);
  }

  bool _dragging = false;
  bool _busy = false;
  bool _syncing = false;

  /// The upload whose changes are shown (null: the latest).
  int? _importId;

  /// Quick view (what happened and what's happening), the full list
  /// grouped by status, or the table with every column.
  // Remembered on this device (Settings-free): the page reopens as left.
  late _View _viewSaved = ref
      .read(uiPrefProvider)
      .pick('applications.view', _View.values, _View.quick);

  /// Phones show the list in place of the table (it needs the width).
  _View get _view =>
      _viewSaved == _View.table && MediaQuery.sizeOf(context).width < 600
      ? _View.list
      : _viewSaved;
  set _view(_View v) {
    _viewSaved = v;
    // Choosing is the table's: leaving it stops.
    _chosen = null;
    ref.read(uiPrefProvider).set('applications.view', v.name);
  }

  @override
  void dispose() {
    _search.dispose();
    _changes.dispose();
    super.dispose();
  }

  // Quick view is built once per data change (and day), then kept while
  // the list or table shows: switching back to it is instant, instead of
  // working through every application again.
  (int, bool, DateTime)? _quickFor;

  /// Quick view has been shown since the page opened (until then it isn't
  /// built at all).
  bool _quickShown = false;

  /// The first time: the page shows at once with placeholders, and Quick
  /// view's panels are worked out just after (the click answers straight
  /// away instead of the app seeming stuck).
  bool _quickReady = false;
  Widget? _quickBuilt;

  /// Reads the dates in the applications' notes ahead of Quick view (each
  /// is kept), a few thousandths of a second between two pictures, so the
  /// page goes on moving however many there are; then Quick view.
  void _getReady(
    List<Application> apps, [
    int from = 0,
    Map<String, ApplicationChange>? last,
  ]) {
    if (!mounted || _quickReady) return;
    final changes =
        last ?? ref.read(applicationRepositoryProvider).lastChanges();
    final now = DateTime.now();
    final clock = Stopwatch()..start();
    var i = from;
    while (i < apps.length && clock.elapsedMilliseconds < 6) {
      final a = apps[i++];
      a.datedNotes;
      if (a.inProgress) {
        ApplicationActivity.of(a, now, change: changes[a.key]);
      }
    }
    if (i == apps.length) return setState(() => _quickReady = true);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _getReady(apps, i, changes))
      ..scheduleFrame();
  }

  Widget _quick(
    List<Application> apps,
    List<ApplicationImport> imports,
    bool phone,
  ) {
    final now = DateTime.now();
    final key = (
      ref.read(dataVersionProvider),
      phone,
      DateTime(now.year, now.month, now.day),
    );
    if (_quickBuilt == null || _quickFor != key) {
      _quickFor = key;
      _quickBuilt = ApplicationsQuickView(
        apps: apps,
        imports: imports,
        phone: phone,
        onShowAll: _showAllFromQuick,
      );
    }
    return _quickBuilt!;
  }

  void _showAllFromQuick({String? status, bool inProgress = false}) =>
      setState(() {
        _view = _View.list;
        _status = status;
        _inProgressOnly = inProgress;
        _country = _assignee = _rto = null;
        _offerOverdueOnly = _starredOnly = false;
        _search.clear();
      });

  Future<void> _pickCsv() async {
    final bytes = await openFileBytes(
      dialogTitle: 'Upload the Applications Tracker CSV',
      extensions: const ['csv'],
    );
    if (bytes == null || !mounted) return;
    await _load(bytes, '');
  }

  /// Hand-made student links (and "not this student" marks) are kept
  /// online by application key: when an upload renamed keys, they move
  /// with them, or the app would go back to matching by name.
  Future<void> _moveLinks(Map<String, String> renamed) async {
    if (renamed.isEmpty) return;
    // (Also when this page is left meanwhile.)
    final container = ProviderScope.containerOf(context, listen: false);
    final notifier = container.read(studentLinksProvider.notifier);
    try {
      await notifier.ensure();
      final links = container.read(studentLinksProvider);
      if (links == null) return;
      for (final MapEntry(key: old, value: next) in renamed.entries) {
        if (!links.containsKey(old) || links.containsKey(next)) continue;
        await notifier.set(next, links[old]);
        await notifier.set(old, null, clear: true);
      }
    } catch (_) {
      // Best effort: offline or not allowed, names still match.
    }
  }

  static String _decodeCsv(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  Future<void> _load(List<int> bytes, String fileName) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      // A file saved again from Excel may be in Windows' own encoding:
      // read as UTF-8 that turns "José" into "Jos�", a new student whose
      // history is lost. Latin-1 reads those letters as they are.
      final text = _decodeCsv(bytes);
      final repo = ref.read(applicationRepositoryProvider);
      // Applications missing from the file are removed. Ask first when the
      // upload would remove more than a few, so a partial export (a filtered
      // view, a cut-off file) can't wipe the list without anyone noticing.
      final removing = repo.wouldRemove(text);
      final stored = repo.all().length;
      if (removing > 0 && (removing >= 10 || removing * 4 >= stored)) {
        final go = await showAppDialog<bool>(
          context: context,
          builder: (context) => AppDialog(
            title: const Text('Remove applications?'),
            content: Text(
              'This file is missing $removing of the $stored applications '
              'stored here, so they would be removed. If you downloaded a '
              'filtered view, download the full Grid view instead.',
            ),
            actions: [
              DismissButton(
                'Cancel',
                onPressed: () => Navigator.of(context).pop(false),
              ),
              FilledButton(
                key: const Key('confirm-remove-applications'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text('Remove $removing'),
              ),
            ],
          ),
        );
        if (go != true || !mounted) return;
      }
      final result = repo.importCsv(text, fileName: fileName);
      ref.read(dataVersionProvider.notifier).bump();
      unawaited(_moveLinks(result.renamed));
      setState(() => _importId = null);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.first
                ? '${result.total} applications loaded'
                : result.added + result.changed + result.removed == 0
                ? 'No changes since the last upload (${result.total} applications)'
                : [
                    if (result.changed > 0) '${result.changed} updated',
                    if (result.added > 0) '${result.added} new',
                    if (result.removed > 0) '${result.removed} removed',
                  ].join(' · '),
          ),
        ),
      );
    } on ApplicationCsvException catch (e) {
      if (!mounted) return;
      await showAppDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          title: const Text('Couldn’t read that file'),
          content: Text(
            '${e.message}\n\nIn Airtable: open the Applications Tracker, '
            'Grid view, then the view menu › Download CSV.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const TrText('OK'),
            ),
          ],
        ),
      );
    } catch (_) {
      // Anything else (the database, say): the import ran in one
      // transaction, so nothing changed, and the user is told.
      messenger.showSnackBar(
        const SnackBar(content: Text('Upload failed. Nothing was changed.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(dataVersionProvider);
    final repo = ref.read(applicationRepositoryProvider);
    final apps = repo.all();
    final imports = repo.imports();

    final page = LayoutBuilder(
      builder: (context, viewport) {
        final phone = viewport.maxWidth < 600;
        final pad = clarityHPad(context);
        if (apps.isEmpty) return _views(context, apps, imports, viewport);
        final quick = _view == _View.quick;
        if (quick && !_quickShown) {
          _quickShown = true;
          WidgetsBinding.instance.addPostFrameCallback((_) => _getReady(apps));
        }
        // Quick view stays where it is (built and laid out) behind the list
        // or table once it has been shown, so coming back to it is instant.
        return IndexedStack(
          index: quick ? 0 : 1,
          sizing: StackFit.expand,
          children: [
            TickerMode(
              enabled: quick,
              child: _quickShown
                  ? ListView(
                      key: const ValueKey('applications-quick-page'),
                      padding: EdgeInsets.fromLTRB(
                        pad,
                        clarityTop(context),
                        pad,
                        28,
                      ),
                      children: [
                        for (final item in [
                          _header(context, imports, phone),
                          const SizedBox(height: 14),
                          if (_quickReady)
                            _quick(apps, imports, phone)
                          else
                            const Skeleton(
                              key: ValueKey('applications-quick-loading'),
                              cards: 4,
                              lines: 6,
                            ),
                          const SizedBox(height: 12),
                          _updatesPanel(context, imports),
                        ])
                          Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: Dt.contentMaxWidth,
                              ),
                              child: item,
                            ),
                          ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            if (quick)
              const SizedBox.shrink()
            else
              _views(context, apps, imports, viewport),
          ],
        );
      },
    );

    if (!widget.canUpload || !photoDropSupported || _ownTable) return page;
    // Windows: drop the CSV onto the page.
    return DropTarget(
      enable: PageActivity.takesDrops(context),
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) async {
        setState(() => _dragging = false);
        final csv = details.files
            .where((f) => f.name.toLowerCase().endsWith('.csv'))
            .firstOrNull;
        if (csv == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Drop the .csv file from Airtable.')),
          );
          return;
        }
        try {
          await _load(await csv.readAsBytes(), csv.name);
        } catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Couldn’t read ${csv.name}. ${plainError('applications', e)}',
              ),
            ),
          );
        }
      },
      child: Stack(
        children: [
          page,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Theme.of(context).colorScheme.primary
                      .withValues(alpha: 0.10),
                  alignment: Alignment.center,
                  child: Text(
                    'Drop the Applications Tracker CSV',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The Airtable sync is on: applications come in by themselves, and
  /// "Sync now" fetches what changed straight away. The CSV upload stays as
  /// a fallback (a smaller button).
  bool get _airtable =>
      ref.watch(airtableStatusProvider).value?.enabled ?? false;

  /// The applications are the app's own table: a file from Airtable would
  /// only be written over by it, so there's nothing to upload.
  bool get _ownTable =>
      _airtable && (ref.watch(airtableStatusProvider).value?.ownTable ?? false);

  Future<void> _syncNow() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _syncing = true);
    try {
      final r = await ref.read(airtableSyncProvider).syncNow();
      if (!mounted) return;
      setState(() => _importId = null);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            r.error != null
                ? describeAirtableError(r.error!)
                : r.skipped == 'busy'
                ? 'A sync is already running — the changes appear in a moment.'
                : r.skipped != null
                ? 'The Airtable sync is switched off.'
                : r.nothingChanged
                ? 'Up to date (${r.total} applications)'
                : [
                    if (r.changed > 0) '${r.changed} updated',
                    if (r.added > 0) '${r.added} new',
                    if (r.removed > 0) '${r.removed} removed',
                  ].join(' · '),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(describeAirtableError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Widget _uploadButton() {
    final spinner = const LogoLoading(size: 14);
    if (_airtable) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!_ownTable) ...[
            IconButton(
              key: const ValueKey('upload-applications'),
              tooltip: 'Upload a CSV instead',
              onPressed: _busy || _syncing ? null : _pickCsv,
              icon: _busy ? spinner : const Icon(Icons.upload_file, size: 18),
            ),
            const SizedBox(width: 4),
          ],
          FilledButton.icon(
            key: const ValueKey('sync-airtable'),
            onPressed: _busy || _syncing ? null : _syncNow,
            icon: _syncing ? spinner : const Icon(Icons.sync, size: 16),
            label: const Text('Sync now'),
          ),
        ],
      );
    }
    return FilledButton.icon(
      key: const ValueKey('upload-applications'),
      onPressed: _busy ? null : _pickCsv,
      icon: _busy ? spinner : const Icon(Icons.upload_file, size: 16),
      label: const Text('Upload CSV'),
    );
  }

  Widget _empty(BuildContext context) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    return AppPanel(
      title: 'Applications',
      icon: Icons.school_outlined,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.canUpload
                  ? 'Upload the Applications Tracker from Airtable to see '
                        'every application here.'
                  : 'No applications yet. They show here as soon as there '
                        'are any.',
              style: theme.textTheme.bodyMedium,
            ),
            if (widget.canUpload) ...[
              const SizedBox(height: 8),
              Text(
                'In Airtable: Applications Tracker › Grid view › view menu › '
                'Download CSV. Then upload that file'
                '${photoDropSupported ? ' (or drop it on this page)' : ''}. '
                'Each new upload shows what changed.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
              const SizedBox(height: 16),
              _uploadButton(),
            ],
          ],
        ),
      ),
    );
  }

  /// The list or the table (or, with nothing uploaded, how to start).
  Widget _views(
    BuildContext context,
    List<Application> apps,
    List<ApplicationImport> imports,
    BoxConstraints viewport,
  ) {
    final phone = viewport.maxWidth < 600;
    final pad = clarityHPad(context);
    if (apps.isNotEmpty && _view == _View.table) {
      final shown = _filter(apps);
      final layout = ref.watch(columnLayoutProvider(_columnsKey));
      final stars = ref.watch(favouritesAvailableProvider);
      final chosen = _chosen;
      final table = ApplicationsTable(
        order: _tableOrder,
        apps: shown,
        total: apps.length,
        onOpen: (a) => showApplicationDetails(context, ref, a),
        layout: layout,
        stars: stars,
        starred: ref.watch(favouriteRefsProvider(FavouriteKind.application)),
        starredFirst: _starredFirst,
        chosen: chosen,
        onChoose: (a) => setState(() {
          final c = _chosen!;
          c.contains(a.key) ? c.remove(a.key) : c.add(a.key);
        }),
        tools: [
          ColumnsButton(
            key: const ValueKey('applications-columns'),
            changed: !layout.isStandard,
            onPressed: _chooseColumns,
          ),
          if (chosen == null && shown.isNotEmpty)
            OutlinedButton.icon(
              key: const ValueKey('applications-select-mode'),
              onPressed: () => setState(() => _chosen = {}),
              icon: const Icon(Icons.checklist_rtl, size: 16),
              label: const TrText('Select'),
            ),
        ],
      );
      // The same filters as the list's, above the table; the bar for the
      // chosen ones over them while choosing.
      final filters = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (chosen != null) ...[
            _bulkBar(shown, chosen),
            const SizedBox(height: 10),
          ],
          _filterBar(context, apps, table: true),
        ],
      );
      // Let the controls scroll when the keyboard, a short window, a
      // phone (the filters take room) or larger text leaves too little
      // room for the table.
      final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (phone || viewport.maxHeight < 640 * textScale) {
        return CopyRowsShortcut(
          onCopy: () => _copyChosen(shown),
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, clarityTop(context), pad, 28),
            children: [
              _header(context, imports, phone),
              const SizedBox(height: 14),
              filters,
              const SizedBox(height: 10),
              SizedBox(height: 420, child: table),
            ],
          ),
        );
      }
      // The table scrolls by itself, both ways. Same width and place as
      // the other views, so the tabs don't jump when switching.
      return CopyRowsShortcut(
        onCopy: () => _copyChosen(shown),
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad, clarityTop(context), pad, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(context, imports, phone),
                  const SizedBox(height: 14),
                  filters,
                  const SizedBox(height: 10),
                  Expanded(child: table),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final items = apps.isEmpty
        ? [_empty(context)]
        : _content(context, apps, imports, phone);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(pad, clarityTop(context), pad, 28),
      itemCount: items.length,
      itemBuilder: (context, i) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
          child: items[i],
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    List<Application> apps,
    List<ApplicationImport> imports,
    bool phone,
  ) {
    final now = DateTime.now();
    bool thisMonth(DateTime? d) =>
        d != null && d.year == now.year && d.month == now.month;
    final inProgress = apps.where((a) => a.inProgress).length;
    final offers = apps.where((a) => thisMonth(a.offerDate)).length;
    final coes = apps.where((a) => thisMonth(a.coeDate)).length;
    final done = apps
        .where((a) => ApplicationRepository.isDone(a.status))
        .length;
    final month = DateFormat('MMMM').format(now);
    final header = _header(context, imports, phone);

    if (_view == _View.quick) {
      return [
        header,
        const SizedBox(height: 14),
        _quick(apps, imports, phone),
        const SizedBox(height: 12),
        _updatesPanel(context, imports),
      ];
    }

    final tiles = [
      _Stat(
        label: 'In progress',
        value: '$inProgress',
        caption: 'Not done, on hold or stopped',
        onTap: () => setState(() {
          _inProgressOnly = true;
          _status = null;
        }),
      ),
      _Stat(label: 'Offer letters', value: '$offers', caption: 'In $month'),
      _Stat(label: 'COEs issued', value: '$coes', caption: 'In $month'),
      _Stat(
        label: 'All applications',
        value: '${apps.length}',
        caption: '$done COE issued/done',
      ),
    ];

    // Phones: the counts are chips over the list, and the stages its
    // headings.
    // (Tablets held upright too.)
    final slim = phone || AppLayout.portraitTablet(context);
    if (slim) {
      return [
        header,
        SizedBox(height: phone ? 4 : 10),
        ..._listPanel(context, apps, phone, slim: true),
      ];
    }
    return [
      header,
      const SizedBox(height: 14),
      KpiGrid(
        orderKey: 'applications.all',
        grouped: true,
        columns: 4,
        children: tiles,
      ),
      const SizedBox(height: 12),
      _stagePanel(context, apps),
      const SizedBox(height: 12),
      ..._listPanel(context, apps, phone),
    ];
  }

  /// Phones: the filter sheet's rows as they are now ([_changes] says when
  /// they changed), and how many applications are listed.
  List<Widget> Function() _sheetRows = () => const [];
  int _shownCount = 0;
  final _changes = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changes.value++;
    });
  }

  Widget _header(
    BuildContext context,
    List<ApplicationImport> imports,
    bool phone,
  ) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final latest = imports.firstOrNull;
    final viewSwitch = UnderlineTabs<_View>(
      key: const ValueKey('applications-view'),
      tabs: [
        (_View.quick, 'Quick view'),
        (_View.list, 'All applications'),
        // Not on phones (the same test as [_view]).
        if (MediaQuery.sizeOf(context).width >= 600) (_View.table, 'Table'),
      ],
      selected: _view,
      onChanged: (v) => setState(() => _view = v),
    );
    final airtable = ref.watch(airtableStatusProvider).value;
    final synced = airtable?.enabled ?? false;
    final warn = synced && airtable!.failing && widget.canUpload;
    final String? when = synced && airtable!.lastOkAt != null
        ? airtable.ownTable
              ? 'From the app’s own table'
              : 'Synced from Airtable ${_when(airtable.lastOkAt!)}'
        : latest == null
        ? null
        : 'Updated ${_when(latest.at)}'
              // Phones: no room for the device's name.
              '${latest.device.isEmpty || phone ? '' : ' on ${latest.device}'}';
    final updated = when == null && !warn
        ? null
        : Tooltip(
            message: warn
                ? describeAirtableError(airtable.lastError!)
                : synced
                ? airtable!.ownTable
                      ? 'What changes on Tables shows here within a minute.'
                      : airtable.fromTables
                      ? 'Filled from the app’s own table: what changes on '
                            'Tables shows here within a minute. What changes '
                            'in Airtable comes every 5 minutes, 8 am to 7 pm, '
                            'Monday to Saturday, and in full every night.'
                      : 'Airtable is read every 5 minutes, 8 am to 7 pm, '
                            'Monday to Saturday, and in full every night.'
                : '',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (warn) ...[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    warn ? 'Airtable sync isn’t working' : when!,
                    key: const ValueKey('applications-updated'),
                    // Phones: wrap to a second line rather than cut it off.
                    maxLines: phone ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: warn ? theme.colorScheme.error : muted,
                    ),
                  ),
                ),
              ],
            ),
          );
    final apps = ref.read(applicationRepositoryProvider).all();
    final download = apps.isEmpty || _view == _View.quick
        ? null
        // Small, so the header keeps room for the view switch.
        : IconButton.outlined(
            key: const ValueKey('applications-excel'),
            tooltip: _isFiltered
                ? 'Download to Excel: the applications shown, with these '
                      'filters'
                : 'Download to Excel: every application',
            onPressed: () => _download(apps),
            icon: const Icon(Icons.download_outlined, size: 18),
          );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (updated != null) Flexible(child: updated),
        if (download != null) ...[const SizedBox(width: 12), download],
        if (widget.canUpload) ...[const SizedBox(width: 12), _uploadButton()],
      ],
    );
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          viewSwitch,
          // The list has its own line for these.
          if (_view == _View.quick || apps.isEmpty)
            // (As high with the menu as without it.)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Dt.s40),
              child: Row(
                children: [
                  Expanded(child: updated ?? const SizedBox()),
                  _phoneMenu(apps),
                ],
              ),
            )
          else if (updated != null && warn) ...[
            const SizedBox(height: 12),
            updated,
          ],
          if (_busy || _syncing) const LinearProgressIndicator(minHeight: 2),
        ],
      );
    }
    return UnderlineTabs<_View>(
      key: const ValueKey('applications-view'),
      tabs: viewSwitch.tabs,
      selected: _view,
      onChanged: (v) => setState(() => _view = v),
      trailing: actions,
      stackTrailingOnNarrow: true,
    );
  }

  static String _when(DateTime t) {
    final now = DateTime.now();
    final day = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    final time = DateFormat('h:mm a').format(t);
    if (day == today) return 'today, $time';
    if (day == today.subtract(const Duration(days: 1))) {
      return 'yesterday, $time';
    }
    return '${DateFormat(t.year == now.year ? 'd MMM' : 'd MMM y').format(t)}, '
        '$time';
  }

  // ---- What changed --------------------------------------------------------

  Widget _updatesPanel(BuildContext context, List<ApplicationImport> imports) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final repo = ref.read(applicationRepositoryProvider);
    final shown =
        imports.where((i) => i.id == _importId).firstOrNull ??
        imports.firstOrNull;
    if (shown == null) return const SizedBox.shrink();
    final changes = repo.changesFor(shown.id);
    final byStudent = <String, List<ApplicationChange>>{};
    for (final c in changes) {
      byStudent.putIfAbsent(c.key, () => []).add(c);
    }
    final first = shown == imports.last && imports.length == 1;

    return AppPanel(
      title: 'Changes by upload',
      icon: Icons.notifications_active_outlined,
      trailingWidget: imports.length < 2
          ? null
          : AppSelect<int>(
              bare: true,
              key: const ValueKey('applications-upload-picker'),
              value: shown.id,

              isDense: true,
              style: theme.textTheme.labelMedium,
              items: [
                for (final i in imports)
                  DropdownMenuItem(
                    value: i.id,
                    child: Text('Upload ${_when(i.at)}'),
                  ),
              ],
              onChanged: (id) => setState(() => _importId = id),
            ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: byStudent.isEmpty
            ? Text(
                first || (shown.added == shown.total && shown.changed == 0)
                    ? 'First upload: ${shown.total} applications loaded. The '
                          'next upload will show what changed.'
                    : 'Nothing changed in this upload.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    [
                      if (shown.changed > 0) '${shown.changed} updated',
                      if (shown.added > 0) '${shown.added} new',
                      if (shown.removed > 0) '${shown.removed} removed',
                    ].join(' · '),
                    style: theme.textTheme.labelMedium?.copyWith(color: muted),
                  ),
                  const SizedBox(height: 6),
                  FirstFew(
                    key: ValueKey('changes-${shown.id}'),
                    items: byStudent.values.toList(),
                    row: (changes) => ApplicationUpdateRow(
                      student: changes.first.student,
                      changes: changes,
                      onTap: () =>
                          openApplicationByKey(context, ref, changes.first.key),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ---- By stage --------------------------------------------------------------

  Widget _stagePanel(BuildContext context, List<Application> apps) {
    final theme = Theme.of(context);
    final counts = <String, int>{};
    for (final a in apps) {
      final s = a.status.isEmpty ? 'No status' : a.status;
      counts[s] = (counts[s] ?? 0) + 1;
    }
    final stages = counts.keys.toList()
      ..sort(
        (a, b) =>
            ApplicationRepository.statusRank(a)
                .compareTo(ApplicationRepository.statusRank(b)),
      );
    final max = counts.values.fold<int>(1, (m, v) => v > m ? v : m);
    return AppPanel(
      title: 'By stage',
      icon: Icons.stacked_bar_chart,
      trailing: '${apps.length}',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: Column(
          children: [
            for (final s in stages)
              InkWell(
                onTap: () => setState(() {
                  _status = _status == s ? null : s;
                  _inProgressOnly = false;
                }),
                borderRadius: BorderRadius.circular(Dt.rSm),
                child: Tooltip(
                  message: '$s: ${counts[s]} — tap to list them',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 190,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TagChip(
                              s,
                              AirtableTags.status(s),
                              dense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: LayoutBuilder(
                            // A Clarity meter in the status tag's tone.
                            builder: (context, box) => ClipRRect(
                              borderRadius: BorderRadius.circular(Dt.rMark),
                              child: Container(
                                height: 6,
                                color: context.clarity.track,
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  width: (box.maxWidth * counts[s]! / max)
                                      .clamp(3, box.maxWidth)
                                      .toDouble(),
                                  decoration: BoxDecoration(
                                    color: clarityTagColors(
                                      AirtableTags.statusColor(s),
                                      theme.brightness,
                                    ).$2,
                                    borderRadius: BorderRadius.circular(
                                      Dt.rMark,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 34,
                          child: Text(
                            '${counts[s]}',
                            textAlign: TextAlign.right,
                            style: Dt.tab(theme.textTheme.labelLarge!),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---- Choosing many (the table) --------------------------------------------

  static String _many(int n) => '$n ${n == 1 ? 'application' : 'applications'}';

  /// [shown] in the order the table shows them.
  List<Application> _inOrder(List<Application> shown) {
    final table = _tableOrder();
    if (table != null && table.length == shown.length) return table;
    return applicationsAirtableOrder(shown);
  }

  List<Application> _chosenOf(List<Application> shown, Set<String> chosen) => [
    for (final a in _inOrder(shown))
      if (chosen.contains(a.key)) a,
  ];

  /// What Ctrl+C copies now (null: nothing chosen).
  VoidCallback? _copyChosen(List<Application> shown) {
    final chosen = _chosen;
    if (chosen == null || chosen.isEmpty) return null;
    return () => _copy(_chosenOf(shown, chosen));
  }

  /// The bar over the table while choosing applications. Applications are
  /// read from Airtable (changed there), so they're starred, copied or
  /// downloaded here, not changed.
  Widget _bulkBar(List<Application> shown, Set<String> chosenKeys) {
    final chosen = _chosenOf(shown, chosenKeys);
    final stars = ref.watch(favouritesAvailableProvider);
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.application));
    final allStarred =
        chosen.isNotEmpty && chosen.every((a) => starred.contains(a.key));
    return BulkBar(
      key: const ValueKey('applications-bulk'),
      count: chosen.length,
      busy: _bulkBusy,
      onDone: () => setState(() => _chosen = null),
      onAll: () => setState(() => _chosen = {for (final a in shown) a.key}),
      actions: [
        if (stars)
          BulkAction(
            id: 'star',
            icon: allStarred ? Icons.star : Icons.star_border,
            label: allStarred ? 'Unstar' : 'Star',
            hint: 'Choose applications first',
            onPressed: chosen.isEmpty
                ? null
                : () => _bulkStar(chosen, !allStarred),
          ),
        BulkAction(
          id: 'copy',
          icon: Icons.copy_all_outlined,
          label: 'Copy',
          hint: 'Choose applications first',
          onPressed: chosen.isEmpty ? null : () => _copy(chosen),
        ),
        BulkAction(
          id: 'excel',
          icon: Icons.download_outlined,
          label: 'Download Excel',
          hint: 'Choose applications first',
          onPressed: chosen.isEmpty ? null : () => _downloadChosen(chosen),
        ),
      ],
    );
  }

  /// [chosen] on the clipboard as a table, the columns as the table shows
  /// them.
  Future<void> _copy(List<Application> chosen) async {
    if (chosen.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final t = applicationsTableCopy(
      chosen,
      layout: ref.read(columnLayoutProvider(_columnsKey)),
    );
    await copyTable(t.headers, t.rows);
    // Said at once, not after notices still showing.
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(copiedRows(chosen.length)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Stars (or unstars) every one of [chosen].
  Future<void> _bulkStar(List<Application> chosen, bool on) async {
    final favs = ref.read(favouritesProvider.notifier);
    final todo = [
      for (final a in chosen)
        if (favs.isStarred(FavouriteKind.application, a.key) != on) a,
    ];
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _bulkBusy = true);
    final outcome = await runBulk<Application>(
      todo,
      apply: (a) => favs.set(FavouriteKind.application, a.key, on),
      describe: describeFavouriteError,
    );
    if (!mounted) return;
    setState(() => _bulkBusy = false);
    if (outcome.failed.isEmpty) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${on ? 'Starred' : 'Unstarred'} ${_many(todo.length)}',
          ),
        ),
      );
    } else {
      await showBulkProblems(context, outcome, (a) => a.student);
    }
  }

  /// Show, hide and reorder the table's columns.
  Future<void> _chooseColumns() async {
    final next = await showColumnChooser(
      context,
      title: 'Table columns',
      columns: applicationsTableColumns(),
      pinned: applicationsNameColumn,
      layout: ref.read(columnLayoutProvider(_columnsKey)),
    );
    if (next != null) {
      ref.read(columnLayoutProvider(_columnsKey).notifier).set(next);
    }
  }

  /// Starred only, and starred first.
  List<Widget> _starChips(List<Application> apps) {
    if (!ref.watch(favouritesAvailableProvider)) return const [];
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.application));
    final count = apps.where((a) => starred.contains(a.key)).length;
    final c = context.clarity;
    return [
      FilterChip(
        key: const ValueKey('applications-starred'),
        avatar: Icon(
          _starredOnly ? Icons.star : Icons.star_border,
          size: 16,
          color: c.warningFg,
        ),
        label: Text('Starred ($count)'),
        tooltip: 'Only the applications you starred',
        selected: _starredOnly,
        onSelected: (v) => setState(() => _starredOnly = v),
      ),
      if (count > 0 && !_starredOnly)
        FilterChip(
          key: const ValueKey('applications-starred-first'),
          label: const TrText('Starred first'),
          tooltip: 'Show your starred applications at the top',
          selected: _starredFirst,
          onSelected: (v) => setState(() => _starredFirst = v),
        ),
    ];
  }

  // ---- Filters (the list and the table share them) -------------------------

  bool get _isFiltered => _savable || _starredOnly;

  /// Filters that can be saved by name (Starred is the person's own).
  bool get _savable =>
      _status != null ||
      _country != null ||
      _assignee != null ||
      _rto != null ||
      _inProgressOnly ||
      _offerOverdueOnly ||
      _search.text.trim().isNotEmpty;

  /// [shown] in the chosen sort ("Stage" keeps the stage order, then by
  /// name).
  List<Application> _ordered(List<Application> shown) {
    final now = DateTime.now();
    int byDate(DateTime? x, DateTime? y, {bool newest = true}) {
      if (x == null && y == null) return 0;
      if (x == null) return 1; // undated last either way
      if (y == null) return -1;
      return newest ? y.compareTo(x) : x.compareTo(y);
    }

    String name(Application a) => a.student.toLowerCase();
    return [...shown]..sort(
      (x, y) => switch (_sort) {
        _AppSort.stage => switch (ApplicationRepository.statusRank(
          x.status.isEmpty ? 'No status' : x.status,
        ).compareTo(
          ApplicationRepository.statusRank(
            y.status.isEmpty ? 'No status' : y.status,
          ),
        )) {
          0 => name(x).compareTo(name(y)),
          final r => r,
        },
        _AppSort.name => name(x).compareTo(name(y)),
        _AppSort.appliedNewest => byDate(x.appDate, y.appDate),
        _AppSort.appliedOldest => byDate(x.appDate, y.appDate, newest: false),
        _AppSort.updated => byDate(x.updatedAt, y.updatedAt),
        _AppSort.milestone => byDate(x.lastStep, y.lastStep),
        _AppSort.offerWait => (y.offerWaitDays(now) ?? -1).compareTo(
          x.offerWaitDays(now) ?? -1,
        ),
      },
    );
  }

  /// The filters in words, for the top of a download.
  List<String> get _filterWords => [
    if (_status != null) 'Status: $_status',
    if (_country != null) 'Country: $_country',
    if (_assignee != null)
      'Handled by: ${_assignee == _noAssignee ? 'nobody' : _assignee}',
    if (_rto != null) 'School: $_rto',
    if (_inProgressOnly) 'In progress only',
    if (_offerOverdueOnly) 'Offer overdue only',
    if (_starredOnly) 'Starred only',
    if (_search.text.trim().isNotEmpty) 'Search: ${_search.text.trim()}',
  ];

  /// The applications on screen (with the filters applied), as Excel.
  Future<void> _download(List<Application> apps) {
    final shown = _ordered(_filter(apps));
    return _excel(
      shown,
      title: _isFiltered
          ? 'Applications · ${shown.length} of ${apps.length}'
          : 'Applications · all ${apps.length}',
      filters: _filterWords,
    );
  }

  /// The applications chosen in the table, as Excel.
  Future<void> _downloadChosen(List<Application> chosen) =>
      _excel(chosen, title: 'Applications · ${_many(chosen.length)} chosen');

  Future<void> _excel(
    List<Application> shown, {
    required String title,
    List<String> filters = const [],
  }) async {
    final now = DateTime.now();
    await saveTableAsExcel(
      context,
      ExportTable(
        title: title,
        filters: filters,
        sheet: 'Applications',
        headers: const [
          'Student',
          'School',
          'Country',
          'Status',
          'Handled by',
          'Documents',
          'Applied',
          'Offer',
          'COE',
          'Days waiting for offer',
          'To do',
          'Follow-up',
        ],
        rows: [
          for (final a in shown)
            [
              a.student,
              a.rto,
              a.country,
              a.status,
              a.assignee,
              a.docDate,
              a.appDate,
              a.offerDate,
              a.coeDate,
              a.offerWaitDays(now),
              a.todo,
              a.followUp,
            ],
        ],
        widths: const {0: 28, 1: 28, 2: 14, 3: 24, 4: 18, 10: 36, 11: 36},
      ),
      fileBase: 'applications',
    );
  }

  /// The applications the filters let through.
  List<Application> _filter(List<Application> apps) {
    final q = TextSearch(_search.text);
    final now = DateTime.now();
    final starred = _starredOnly
        ? ref.read(favouriteRefsProvider(FavouriteKind.application))
        : const <String>{};
    return [
      for (final a in apps)
        if ((!_starredOnly || starred.contains(a.key)) &&
            (_status == null ||
                (a.status.isEmpty ? 'No status' : a.status) == _status) &&
            (_country == null || a.country == _country) &&
            (_assignee == null ||
                (_assignee == _noAssignee
                    ? a.assignee.isEmpty
                    : a.assignee == _assignee)) &&
            (_rto == null || a.rto == _rto) &&
            (!_inProgressOnly || a.inProgress) &&
            (!_offerOverdueOnly || a.offerOverdue(now)) &&
            q.matchesAny([
              a.student,
              a.rto,
              a.country,
              a.status,
              a.assignee,
              a.todo,
              a.followUp,
            ]))
          a,
    ];
  }

  _SavedFilter get _current => _SavedFilter(
    name: '',
    status: _status,
    country: _country,
    assignee: _assignee,
    rto: _rto,
    inProgress: _inProgressOnly,
    offerOverdue: _offerOverdueOnly,
    search: _search.text.trim(),
  );

  void _apply(_SavedFilter f) => setState(() {
    _status = f.status;
    _country = f.country;
    _assignee = f.assignee;
    _rto = f.rto;
    _inProgressOnly = f.inProgress;
    _offerOverdueOnly = f.offerOverdue;
    // (Starred isn't part of a saved filter.)
    _starredOnly = false;
    _search.text = f.search;
  });

  void _clearFilters() => setState(() {
    _status = _country = _assignee = _rto = null;
    _inProgressOnly = _offerOverdueOnly = _starredOnly = false;
    _search.clear();
  });

  List<_SavedFilter> get _saved =>
      _SavedFilter.decode(ref.read(uiPrefProvider).get(_savedKey));

  void _storeSaved(List<_SavedFilter> list) => ref
      .read(uiPrefProvider)
      .set(_savedKey, jsonEncode([for (final f in list) f.toJson()]));

  Future<void> _saveCurrent() async {
    final label = (await showAppDialog<String>(
      context: context,
      builder: (context) => const _SaveFilterDialog(),
    ))?.trim();
    if (label == null || label.isEmpty || !mounted) return;
    final list = [
      for (final f in _saved)
        if (f.name.toLowerCase() != label.toLowerCase()) f,
      _current.named(label),
    ];
    _storeSaved(list);
    setState(() {});
  }

  Widget _searchField({bool dense = true}) => SearchField(
    key: const ValueKey('applications-search'),
    controller: _search,
    onChanged: (_) {
      // A link pasted in (a client's, a task's…): it opens.
      if (openTypedLink(context, ref, _search)) return;
      setState(() {});
    },
    hint: 'Student, school, note…',
    dense: dense,
  );

  /// The filters saved by name, saving those on now, and Clear.
  Wrap _savedRow(List<Application> apps) {
    // "My overdue offers": the signed-in person's own applications, when an
    // assignee in the file has their first name.
    final me = ref
        .watch(currentUserProvider)
        ?.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .first
        .toLowerCase();
    final myName = me == null || me.isEmpty
        ? null
        : apps
              .map((a) => a.assignee)
              .where(
                (n) => n.trim().split(RegExp(r'\s+')).first.toLowerCase() == me,
              )
              .firstOrNull;
    final saved = _saved;
    final current = _current;
    final mine = myName == null
        ? null
        : _SavedFilter(
            name: 'My overdue offers',
            assignee: myName,
            offerOverdue: true,
          );
    Widget chip(_SavedFilter f, {Key? key, VoidCallback? onDeleted}) =>
        InputChip(
          key: key,
          label: Text(f.name),
          selected: f.sameAs(current),
          showCheckmark: false,
          avatar: const Icon(Icons.bookmark_outline, size: 16),
          onPressed: () => f.sameAs(current) ? _clearFilters() : _apply(f),
          onDeleted: onDeleted,
          deleteButtonTooltipMessage: 'Forget',
        );
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (mine != null && !saved.any((f) => f.sameAs(mine)))
          chip(mine, key: const ValueKey('saved-filter-mine')),
        for (final f in saved)
          chip(
            f,
            key: ValueKey('saved-filter-${f.name}'),
            onDeleted: () {
              _storeSaved([
                for (final x in saved)
                  if (x.name != f.name) x,
              ]);
              setState(() {});
            },
          ),
        if (_savable && !saved.any((f) => f.sameAs(current)))
          TextButton.icon(
            key: const ValueKey('applications-save-filter'),
            onPressed: _saveCurrent,
            icon: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const Text('Save these filters'),
          ),
        if (_isFiltered)
          TextButton.icon(
            key: const ValueKey('applications-clear-filters'),
            onPressed: _clearFilters,
            icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
            label: const TrText('Clear filters'),
          ),
      ],
    );
  }

  /// The filters, the saved ones, and Clear. [table]: without the sort
  /// (the table sorts by its headings).
  Widget _filterBar(
    BuildContext context,
    List<Application> apps, {
    bool table = false,
  }) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    List<String> options(String Function(Application) f) =>
        (apps.map(f).where((v) => v.isNotEmpty).toSet().toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));

    Widget filter(
      String label,
      String? value,
      List<String> values,
      ValueChanged<String?> onChanged,
    ) => SizedBox(
      width: 200,
      child: AppField(
        label,
        child: AppSelect<String?>(
          value: value,
          isExpanded: true,
          isDense: true,
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(isDense: true),
          items: [
            const DropdownMenuItem(value: null, child: TrText('All')),
            // The chosen one stays listed even when nothing has it any more.
            for (final v in {...values, ?value})
              DropdownMenuItem(
                value: v,
                child: Text(v, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );

    final controls = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        SizedBox(width: 260, child: _searchField()),
        filter(
          'Status',
          _status,
          options((a) => a.status.isEmpty ? 'No status' : a.status)..sort(
            (a, b) =>
                ApplicationRepository.statusRank(a)
                    .compareTo(ApplicationRepository.statusRank(b)),
          ),
          (v) => setState(() => _status = v),
        ),
        filter(
          'Country',
          _country,
          options((a) => a.country),
          (v) => setState(() => _country = v),
        ),
        filter('Assignee', _assignee, [
          ...options((a) => a.assignee),
          if (apps.any((a) => a.assignee.isEmpty)) _noAssignee,
        ], (v) => setState(() => _assignee = v)),
        filter(
          'Institution',
          _rto,
          options((a) => a.rto),
          (v) => setState(() => _rto = v),
        ),
        if (!table)
          SizedBox(
            width: 230,
            child: AppField(
              'Sort by',
              child: AppSelect<_AppSort>(
                key: const ValueKey('applications-sort'),
                value: _sort,
                isExpanded: true,
                isDense: true,
                style: theme.textTheme.bodyMedium,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.sort, size: 18),
                ),
                items: [
                  for (final s in _AppSort.values)
                    DropdownMenuItem(value: s, child: Text(s.label)),
                ],
                onChanged: (v) => setState(() => _sort = v ?? _AppSort.stage),
              ),
            ),
          ),
        FilterChip(
          key: const ValueKey('applications-in-progress'),
          label: const Text('In progress only'),
          selected: _inProgressOnly,
          onSelected: (v) => setState(() => _inProgressOnly = v),
        ),
        FilterChip(
          key: const ValueKey('applications-offer-overdue'),
          avatar: const Icon(Icons.notifications_active_outlined, size: 16),
          label: Text(
            'Offer letter overdue '
            '(${apps.where((a) => a.offerOverdue(now)).length})',
          ),
          selected: _offerOverdueOnly,
          onSelected: (v) => setState(() => _offerOverdueOnly = v),
        ),
        ..._starChips(apps),
      ],
    );

    final savedRow = _savedRow(apps);
    return KeyedSubtree(
      // Keyed by the filters so the dropdowns show the current choice.
      key: ValueKey(
        'apps-$_status-$_country-$_assignee-$_rto-$_inProgressOnly-'
        '$_offerOverdueOnly-$_sort',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          controls,
          if (savedRow.children.isNotEmpty) ...[
            const SizedBox(height: 8),
            savedRow,
          ],
        ],
      ),
    );
  }

  // ---- The list --------------------------------------------------------------

  /// Phones: what else the page does.
  Widget _phoneMenu(List<Application> apps) => PhoneMoreMenu(
    key: const ValueKey('applications-more'),
    items: [
      if (apps.isNotEmpty && _view != _View.quick)
        (
          key: const ValueKey('applications-excel'),
          icon: Icons.download_outlined,
          label: 'Download Excel',
          onTap: () => _download(apps),
        ),
      if (widget.canUpload && !_busy && !_syncing) ...[
        if (_airtable)
          (
            key: const ValueKey('sync-airtable'),
            icon: Icons.sync,
            label: 'Sync now',
            onTap: _syncNow,
          ),
        if (!_ownTable)
          (
            key: const ValueKey('upload-applications'),
            icon: Icons.upload_file,
            label: 'Upload a CSV',
            onTap: _pickCsv,
          ),
      ],
    ],
  );

  /// [menu]: with the page's other actions (a tablet has them above).
  Widget _phoneLine(
    List<Application> apps,
    List<Application> shown, {
    required bool menu,
  }) {
    final now = DateTime.now();
    List<String> options(String Function(Application) f) =>
        (apps.map(f).where((v) => v.isNotEmpty).toSet().toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
    Map<String?, String> choices(List<String> values, String? value) => {
      null: 'All',
      for (final v in values) v: v,
      // The chosen one stays listed even when nothing has it any more.
      value: ?value,
    };
    final stars = ref.watch(favouritesAvailableProvider);
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.application));
    final starredCount = apps.where((a) => starred.contains(a.key)).length;
    final overdue = apps.where((a) => a.offerOverdue(now)).length;
    final saved = _savedRow(apps);
    _shownCount = shown.length;
    _sheetRows = () => [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: _searchField(dense: false),
      ),
      if (saved.children.isNotEmpty)
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: saved),
      PhoneFilterRow<String?>(
        key: const ValueKey('applications-status'),
        label: 'Status',
        value: _status,
        items: choices(
          options((a) => a.status.isEmpty ? 'No status' : a.status)..sort(
            (a, b) =>
                ApplicationRepository.statusRank(a)
                    .compareTo(ApplicationRepository.statusRank(b)),
          ),
          _status,
        ),
        onChanged: (v) => setState(() => _status = v),
      ),
      PhoneFilterRow<String?>(
        key: const ValueKey('applications-country'),
        label: 'Country',
        value: _country,
        items: choices(options((a) => a.country), _country),
        onChanged: (v) => setState(() => _country = v),
      ),
      PhoneFilterRow<String?>(
        key: const ValueKey('applications-assignee'),
        label: 'Assignee',
        value: _assignee,
        items: choices([
          ...options((a) => a.assignee),
          if (apps.any((a) => a.assignee.isEmpty)) _noAssignee,
        ], _assignee),
        onChanged: (v) => setState(() => _assignee = v),
      ),
      PhoneFilterRow<String?>(
        key: const ValueKey('applications-institution'),
        label: 'Institution',
        value: _rto,
        items: choices(options((a) => a.rto), _rto),
        onChanged: (v) => setState(() => _rto = v),
      ),
      PhoneFilterRow<_AppSort>(
        key: const ValueKey('applications-sort'),
        label: 'Sort by',
        value: _sort,
        items: {for (final s in _AppSort.values) s: s.label},
        onChanged: (v) => setState(() => _sort = v),
      ),
      if (stars && starredCount > 0 && !_starredOnly)
        PhoneFilterSwitch(
          key: const ValueKey('applications-starred-first'),
          label: 'Starred first',
          value: _starredFirst,
          onChanged: (v) => setState(() => _starredFirst = v),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PhoneListLine(
          key: const ValueKey('applications-chips'),
          chips: [
            AppChip(
              'All',
              key: const ValueKey('applications-all'),
              count: apps.length,
              selected: !_inProgressOnly && !_offerOverdueOnly && !_starredOnly,
              onTap: () => setState(() {
                _inProgressOnly = _offerOverdueOnly = _starredOnly = false;
              }),
            ),
            AppChip(
              'In progress',
              key: const ValueKey('applications-in-progress'),
              count: apps.where((a) => a.inProgress).length,
              selected: _inProgressOnly,
              onTap: () => setState(() => _inProgressOnly = !_inProgressOnly),
            ),
            if (overdue > 0 || _offerOverdueOnly)
              AppChip(
                'Offer letter overdue',
                key: const ValueKey('applications-offer-overdue'),
                count: overdue,
                selected: _offerOverdueOnly,
                onTap: () =>
                    setState(() => _offerOverdueOnly = !_offerOverdueOnly),
              ),
            if (stars && (starredCount > 0 || _starredOnly))
              AppChip(
                'Starred',
                key: const ValueKey('applications-starred'),
                count: starredCount,
                selected: _starredOnly,
                onTap: () => setState(() => _starredOnly = !_starredOnly),
              ),
          ],
          trailing: [
            PhoneFilterButton(
              key: const ValueKey('applications-filters'),
              active: [
                _status,
                _country,
                _assignee,
                _rto,
                if (_search.text.trim().isNotEmpty) _search.text,
              ].nonNulls.length,
              onPressed: () => showPhoneFilters(
                context,
                title: 'Show applications',
                changes: _changes,
                build: (_) => _sheetRows(),
                done: () => 'Show ${_many(_shownCount)}',
                onClear: () => _isFiltered ? _clearFilters : null,
              ),
            ),
            if (menu) _phoneMenu(apps),
          ],
        ),
        if (shown.isEmpty) ...[
          const SizedBox(height: 24),
          Center(
            child: Text(
              'No applications match.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.textMuted),
            ),
          ),
          Center(
            child: TextButton(
              key: const ValueKey('applications-clear-filters'),
              onPressed: _clearFilters,
              child: const TrText('Clear filters'),
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _listPanel(
    BuildContext context,
    List<Application> apps,
    bool phone, {
    bool slim = false,
  }) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final shown = _filter(apps);
    final groups = <String, List<Application>>{};
    for (final a in shown) {
      groups
          .putIfAbsent(a.status.isEmpty ? 'No status' : a.status, () => [])
          .add(a);
    }
    final order = groups.keys.toList()
      ..sort(
        (a, b) =>
            ApplicationRepository.statusRank(a)
                .compareTo(ApplicationRepository.statusRank(b)),
      );
    // Any sort but "Stage" shows one flat list (each row with its status).
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.application));
    final star = _starredFirst ? starred : const <String>{};
    final stars = ref.watch(favouritesAvailableProvider);
    final flat = starredFirst(_ordered(shown), star, (a) => a.key);
    for (final k in groups.keys) {
      groups[k] = starredFirst(groups[k]!, star, (a) => a.key);
    }
    Widget? starOf(Application a) => stars
        ? StarButton(
            kind: FavouriteKind.application,
            id: a.key,
            what: a.student,
          )
        : null;

    final filtered = _isFiltered;
    return [
      if (slim)
        _phoneLine(apps, shown, menu: phone)
      else
        AppPanel(
          title: 'Applications',
          icon: Icons.school_outlined,
          trailing: filtered
              ? '${shown.length} of ${apps.length}'
              : '${apps.length}',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _filterBar(context, apps),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'No applications match.',
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ),
              ],
            ),
          ),
        ),
      // Rows are separate list items so a long list scrolls smoothly.
      if (_sort != _AppSort.stage) ...[
        const SizedBox(height: 10),
        for (final (i, a) in flat.indexed)
          ApplicationRow(
            app: a,
            phone: phone,
            showStatus: true,
            first: i == 0,
            last: i == flat.length - 1,
            starred: stars && starred.contains(a.key),
            star: starOf(a),
            onTap: () => showApplicationDetails(context, ref, a),
          ),
      ] else
        for (final s in order) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
            child: Row(
              children: [
                Flexible(child: TagChip(s, AirtableTags.status(s))),
                const SizedBox(width: 8),
                Text(
                  '${groups[s]!.length}',
                  style: theme.textTheme.labelLarge?.copyWith(color: muted),
                ),
              ],
            ),
          ),
          for (final (i, a) in groups[s]!.indexed)
            ApplicationRow(
              app: a,
              phone: phone,
              first: i == 0,
              last: i == groups[s]!.length - 1,
              starred: stars && starred.contains(a.key),
              star: starOf(a),
              onTap: () => showApplicationDetails(context, ref, a),
            ),
        ],
    ];
  }
}

/// The newest milestone reached: "COE 15 Jan 2026", "Offer 4 Sep 2025"…
String applicationMilestone(Application a) {
  String d(DateTime t) =>
      DateFormat(t.year == DateTime.now().year ? 'd MMM' : 'd MMM y').format(t);
  if (a.coeDate != null) return 'COE ${d(a.coeDate!)}';
  if (a.offerDate != null) return 'Offer ${d(a.offerDate!)}';
  if (a.appDate != null) return 'Applied ${d(a.appDate!)}';
  if (a.docDate != null) return 'Docs ${d(a.docDate!)}';
  return '';
}

/// One application in the list: name, school, country, who handles it,
/// the latest milestone and the to-do note.
class ApplicationRow extends StatelessWidget {
  const ApplicationRow({
    super.key,
    required this.app,
    required this.phone,
    required this.onTap,
    this.showStatus = false,
    this.first = true,
    this.last = true,
    this.star,
    this.starred = false,
  });

  final bool starred;

  /// The star that keeps it first (null: none).
  final Widget? star;

  final Application app;
  final bool phone;
  final VoidCallback onTap;

  /// First / last row of its card: the top / bottom edge and corners.
  final bool first;
  final bool last;

  /// Show the status too (in a flat, sorted list rather than grouped).
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final scheme = theme.colorScheme;
    final milestone = applicationMilestone(app);
    if (this.phone) {
      final overdue = app.offerOverdue(DateTime.now());
      return PhoneRecordRow(
        name: app.student,
        starred: starred,
        last: last,
        onTap: onTap,
        lineColor: overdue ? context.clarity.warningFg : null,
        line: overdue
            ? 'Waiting ${app.offerWaitDays(DateTime.now())} days for an offer'
            : [
                if (milestone.isNotEmpty) milestone,
                if (app.rto.isNotEmpty) app.rto,
                if (app.assignee.isNotEmpty) app.assignee,
              ].join(' · '),
        end: showStatus && app.status.isNotEmpty
            ? TagChip(app.status, AirtableTags.status(app.status), dense: true)
            : null,
      );
    }
    // Tablets too: the one-line desktop layout only fits a wide window.
    final phone = MediaQuery.sizeOf(context).width < 1100;
    final tags = ApplicationTags(app, status: showStatus);
    final note = app.todo.isEmpty
        ? null
        : MentionText(
            app.todo.replaceAll(RegExp(r'\s+'), ' '),
            maxLines: phone ? 3 : 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          );
    final radius = BorderRadius.vertical(
      top: first ? const Radius.circular(Dt.rMd) : Radius.zero,
      bottom: last ? const Radius.circular(Dt.rMd) : Radius.zero,
    );
    final edge = BorderSide(color: scheme.outline);
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          // Card edges, so a group's rows read as one card (Clarity): the
          // first row has the top edge, the last the bottom one, and the
          // rows between are split by a faint line.
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border(
              left: edge,
              right: edge,
              top: first ? edge : BorderSide.none,
              bottom: last ? edge : BorderSide.none,
            ),
          ),
          foregroundDecoration: last
              ? null
              : BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: scheme.outlineVariant),
                  ),
                ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            app.student,
                            style: applicationNameStyle(theme),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (milestone.isNotEmpty)
                          Text(
                            milestone,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: muted,
                            ),
                          ),
                        if (star != null) ...[
                          const SizedBox(width: 4),
                          SizedBox(height: 22, child: star),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    tags,
                    if (note != null) ...[const SizedBox(height: 4), note],
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 200,
                      child: Text(
                        app.student,
                        style: applicationNameStyle(theme),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(width: 280, child: tags),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 110,
                      child: Text(milestone, style: theme.textTheme.bodySmall),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: note ?? const SizedBox()),
                    if (star != null) ...[
                      const SizedBox(width: 8),
                      SizedBox(height: 22, child: star),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

/// What changed for one student in an upload, in words and tags.
class ApplicationUpdateRow extends StatelessWidget {
  const ApplicationUpdateRow({
    super.key,
    required this.student,
    required this.changes,
    this.onTap,
    this.dense = false,
  });

  final String student;
  final List<ApplicationChange> changes;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: dense ? 5 : 7, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(student, style: theme.textTheme.titleSmall),
            const SizedBox(height: 3),
            for (final c in changes)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: describeApplicationChange(context, c, muted),
              ),
          ],
        ),
      ),
    );
  }
}

/// One change as a line: tags for statuses, plain words for the rest.
Widget describeApplicationChange(
  BuildContext context,
  ApplicationChange c,
  Color muted,
) {
  final theme = Theme.of(context);
  final small = theme.textTheme.bodySmall!;
  String date(String iso) {
    final d = DateTime.tryParse(iso);
    return d == null ? iso : DateFormat('d MMM y').format(d);
  }

  Widget words(String s) => Text(s, style: small);
  Widget line(List<Widget> parts) => Wrap(
    spacing: 6,
    runSpacing: 3,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: parts,
  );

  switch (c.field) {
    case 'added':
      return line([
        words('New application'),
        if (c.newValue.isNotEmpty)
          TagChip(c.newValue, AirtableTags.status(c.newValue), dense: true),
      ]);
    case 'removed':
      return line([
        words('No longer in the tracker'),
        if (c.oldValue.isNotEmpty) ...[
          words('(was'),
          TagChip(c.oldValue, AirtableTags.status(c.oldValue), dense: true),
          words(')'),
        ],
      ]);
    case 'status':
      return line([
        words('Status'),
        if (c.oldValue.isNotEmpty)
          Opacity(
            opacity: 0.55,
            child: TagChip(
              c.oldValue,
              AirtableTags.status(c.oldValue),
              dense: true,
            ),
          ),
        words(c.oldValue.isEmpty ? 'set to' : 'to'),
        TagChip(c.newValue, AirtableTags.status(c.newValue), dense: true),
      ]);
    case 'doc_date' || 'app_date' || 'offer_date' || 'coe_date':
      final label = ApplicationRepository.fieldLabels[c.field]!;
      return words(
        c.newValue.isEmpty
            ? '$label date cleared'
            : c.oldValue.isEmpty
            ? '$label ${date(c.newValue)}'
            : '$label changed from ${date(c.oldValue)} to ${date(c.newValue)}',
      );
    case 'todo' || 'follow_up':
      final label = ApplicationRepository.fieldLabels[c.field]!;
      return Text(
        c.newValue.isEmpty
            ? '$label cleared'
            : '$label: ${c.newValue.replaceAll(RegExp(r'\s+'), ' ')}',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: small.copyWith(color: muted),
      );
    default:
      final label = ApplicationRepository.fieldLabels[c.field] ?? c.field;
      return words(
        c.newValue.isEmpty
            ? '$label cleared (was ${c.oldValue})'
            : c.oldValue.isEmpty
            ? '$label: ${c.newValue}'
            : '$label changed from ${c.oldValue} to ${c.newValue}',
      );
  }
}

/// Opens the application with [key]; says so when it isn't there any more.
void openApplicationByKey(BuildContext context, WidgetRef ref, String key) {
  final app = ref
      .read(applicationRepositoryProvider)
      .all()
      .where((a) => a.key == key)
      .firstOrNull;
  if (app != null) {
    showApplicationDetails(context, ref, app);
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('That application isn’t in Applications any more.'),
    ),
  );
}

/// Everything about one application, with its history of changes.
Future<void> showApplicationDetails(
  BuildContext context,
  WidgetRef ref,
  Application a,
) {
  noteViewed(
    ProviderScope.containerOf(context, listen: false),
    AppLink(LinkKind.client, a.key),
    a.student,
    subtitle: [
      if (a.status.isNotEmpty) a.status,
      if (a.rto.isNotEmpty) a.rto,
    ].join(' · '),
  );
  final history = ref.read(applicationRepositoryProvider).historyOf(a.key);
  return showDetails<void>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      final muted = Dt.textMuted(theme);
      String d(DateTime? t) =>
          t == null ? '—' : DateFormat('d MMM y').format(t);
      Widget field(String label, Widget value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: LayoutBuilder(
          builder: (context, box) {
            final caption = Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            );
            // Larger letters need a wider place for the names too.
            final scaler = MediaQuery.textScalerOf(context);
            if (box.maxWidth < scaler.scale(400)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [caption, const SizedBox(height: 4), value],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: scaler.scale(150), child: caption),
                Expanded(child: value),
              ],
            );
          },
        ),
      );
      Widget text(String s) =>
          Text(s.isEmpty ? '—' : s, style: theme.textTheme.bodyMedium);
      final page = PhonePageScope.here(context);
      void addTodo() => showQuickTodo(
        context,
        title: 'Follow up ${a.student} ',
        clientKey: a.key,
        clientName: a.student,
      );
      // Their rows on Tables: where an application is changed.
      final tables = ref.read(availableAppTabsProvider).contains(AppTab.tables);
      void find() => showGridFind(context, query: a.student);
      void printApplication() => savePrintable(
        context,
        fileName:
            'application_${a.student.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}',
        build: (fonts) => applicationToPdf(a, history, fonts: fonts),
      );
      return AppDialog(
        title: Row(
          children: [
            Expanded(child: Text(a.student)),
            StarButton(
              kind: FavouriteKind.application,
              id: a.key,
              what: a.student,
              size: 20,
              compact: false,
            ),
            CopyLinkButton(
              AppLink(LinkKind.client, a.key),
              what: 'this application',
              onShare: mayShareToChat(ref)
                  ? () => shareToChat(context, clientCard(a.student))
                  : null,
            ),
            if (!page && tables)
              AppIconButton(
                Icons.table_view_outlined,
                key: const ValueKey('application-records'),
                name: 'Find their records in Tables',
                onPressed: find,
              ),
            if (page)
              PhoneMoreMenu(
                key: const ValueKey('application-more'),
                items: [
                  if (tables)
                    (
                      key: const ValueKey('application-records'),
                      icon: Icons.table_view_outlined,
                      label: 'Find their records in Tables',
                      onTap: find,
                    ),
                  (
                    key: const ValueKey('application-print'),
                    icon: Icons.print_outlined,
                    label: 'Print application',
                    onTap: printApplication,
                  ),
                ],
              ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (a.offerWaitDays(DateTime.now()) case final days?
                    when a.offerOverdue(DateTime.now())) ...[
                  OfferReminderBox(app: a, days: days),
                  const SizedBox(height: 12),
                ],
                field(
                  'Status',
                  Align(
                    alignment: Alignment.centerLeft,
                    child: a.status.isEmpty
                        ? text('')
                        : TagChip(
                            a.status,
                            AirtableTags.status(a.status),
                            wrap: true,
                          ),
                  ),
                ),
                field(
                  'RTO',
                  Align(
                    alignment: Alignment.centerLeft,
                    child: a.rto.isEmpty
                        ? text('')
                        : TagChip(a.rto, AirtableTags.rto(a.rto), wrap: true),
                  ),
                ),
                field(
                  'Country',
                  Align(
                    alignment: Alignment.centerLeft,
                    child: a.country.isEmpty
                        ? text('')
                        : TagChip(
                            a.country,
                            AirtableTags.country(a.country),
                            wrap: true,
                          ),
                  ),
                ),
                field(
                  'Assignee',
                  Align(
                    alignment: Alignment.centerLeft,
                    child: a.assignee.isEmpty
                        ? text('')
                        : TagChip(
                            a.assignee,
                            AirtableTags.assignee(a.assignee),
                          ),
                  ),
                ),
                field('Documents submitted', text(d(a.docDate))),
                field('Application submitted', text(d(a.appDate))),
                field('Offer letter received', text(d(a.offerDate))),
                field('COE issued', text(d(a.coeDate))),
                field('To do', text(a.todo)),
                if (a.followUp.isNotEmpty) field('Follow-up', text(a.followUp)),
                StudentLinkSection(app: a),
                const SizedBox(height: 10),
                TrText('History', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                if (history.isEmpty)
                  Text(
                    'No changes since it was first uploaded.',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  )
                else
                  for (final h in history)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 90,
                            child: Text(
                              DateFormat('d MMM y').format(h.at),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                          Expanded(
                            child: describeApplicationChange(context, h, muted),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
        actions: [
          if (page)
            FilledButton(
              key: const ValueKey('application-todo'),
              onPressed: addTodo,
              child: const TrText('Add to-do'),
            )
          else ...[
            TextButton.icon(
              key: const ValueKey('application-todo'),
              onPressed: addTodo,
              icon: const Icon(Icons.add_task, size: 16),
              label: const TrText('Add to my to-do'),
            ),
            TextButton.icon(
              key: const ValueKey('application-print'),
              onPressed: printApplication,
              icon: const Icon(Icons.print_outlined, size: 16),
              label: const TrText('Print'),
            ),
          ],
          DismissButton('Close', onPressed: () => Navigator.of(context).pop()),
        ],
      );
    },
  );
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.caption,
    this.onTap,
  });

  final String label;
  final String value;
  final String caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // A cell of the grouped counts (phones): the group is the card.
    final flat = KpiGroupCell.of(context);
    return Material(
      color: flat ? Colors.transparent : scheme.surfaceContainerLow,
      shape: flat
          ? const RoundedRectangleBorder()
          : RoundedRectangleBorder(
              side: BorderSide(color: scheme.outline),
              borderRadius: BorderRadius.circular(Dt.rLg),
            ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: flat
              ? const EdgeInsets.fromLTRB(14, 12, 14, 12)
              : const EdgeInsets.fromLTRB(20, 16, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: Dt.textMuted(theme),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: Dt.tab(theme.textTheme.headlineMedium!)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Dt.textMuted(theme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _View { quick, list, table }

/// "Waiting 12 days for an offer letter": shown on an application whose
/// offer letter is overdue (more than a week since it was submitted).
class OfferReminderBox extends StatelessWidget {
  const OfferReminderBox({super.key, required this.app, required this.days});
  final Application app;
  final int days;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      key: const ValueKey('offer-reminder'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.noticeBg,
        border: Border.all(color: c.noticeBorder),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.notifications_active_outlined,
            size: 18,
            color: c.noticeFg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Waiting $days days for an offer letter',
                  style: TextStyle(
                    fontFamily: Dt.font,
                    fontSize: AppText.strong.fontSize,
                    fontWeight: FontWeight.w600,
                    color: c.noticeFg,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Submitted ${DateFormat('d MMM y').format(app.appDate!)}'
                  '${app.rto.isEmpty ? '' : ' to ${app.rto}'}. Follow up '
                  'with the institution'
                  '${app.assignee.isEmpty ? '' : ' (${app.assignee})'}.',
                  style: TextStyle(
                    fontFamily: Dt.font,
                    fontSize: AppText.cell.fontSize,
                    height: 1.45,
                    color: c.noticeFg,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "No assignee" in the Assignee filter.
const _noAssignee = 'No assignee';

/// How the All applications list is ordered.
enum _AppSort {
  stage('Stage (grouped)'),
  name('Student name (A–Z)'),
  appliedNewest('Applied: newest first'),
  appliedOldest('Applied: oldest first'),
  updated('Recently updated'),
  milestone('Latest milestone'),
  offerWait('Waiting longest for offer');

  const _AppSort(this.label);
  final String label;
}

/// Asks for a saved filter's name; pops with it.
class _SaveFilterDialog extends StatefulWidget {
  const _SaveFilterDialog();

  @override
  State<_SaveFilterDialog> createState() => _SaveFilterDialogState();
}

class _SaveFilterDialogState extends State<_SaveFilterDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: const Text('Save these filters'),
    content: SizedBox(
      width: 360,
      child: AppField(
        'Name',
        child: TextField(
          key: const ValueKey('saved-filter-name'),
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'My overdue offers'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
      ),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
      FilledButton(
        key: const ValueKey('saved-filter-save'),
        onPressed: () => Navigator.of(context).pop(_name.text),
        child: const TrText('Save'),
      ),
    ],
  );
}

/// Filters saved on this device under a name ("My overdue offers").
class _SavedFilter {
  const _SavedFilter({
    required this.name,
    this.status,
    this.country,
    this.assignee,
    this.rto,
    this.inProgress = false,
    this.offerOverdue = false,
    this.search = '',
  });

  final String name;
  final String? status;
  final String? country;
  final String? assignee;
  final String? rto;
  final bool inProgress;
  final bool offerOverdue;
  final String search;

  _SavedFilter named(String n) => _SavedFilter(
    name: n,
    status: status,
    country: country,
    assignee: assignee,
    rto: rto,
    inProgress: inProgress,
    offerOverdue: offerOverdue,
    search: search,
  );

  /// The same filters (whatever the name).
  bool sameAs(_SavedFilter o) =>
      status == o.status &&
      country == o.country &&
      assignee == o.assignee &&
      rto == o.rto &&
      inProgress == o.inProgress &&
      offerOverdue == o.offerOverdue &&
      search.toLowerCase() == o.search.toLowerCase();

  Map<String, Object?> toJson() => {
    'name': name,
    if (status != null) 'status': status,
    if (country != null) 'country': country,
    if (assignee != null) 'assignee': assignee,
    if (rto != null) 'rto': rto,
    if (inProgress) 'in_progress': true,
    if (offerOverdue) 'offer_overdue': true,
    if (search.isNotEmpty) 'search': search,
  };

  static List<_SavedFilter> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final m in (jsonDecode(raw) as List).cast<Map<String, Object?>>())
          if (m['name'] case final String name when name.isNotEmpty)
            _SavedFilter(
              name: name,
              status: m['status'] as String?,
              country: m['country'] as String?,
              assignee: m['assignee'] as String?,
              rto: m['rto'] as String?,
              inProgress: m['in_progress'] == true,
              offerOverdue: m['offer_overdue'] == true,
              search: (m['search'] as String?) ?? '',
            ),
      ];
    } on FormatException {
      return const [];
    } on TypeError {
      return const [];
    }
  }
}

const _savedKey = 'applications.saved_filters';
