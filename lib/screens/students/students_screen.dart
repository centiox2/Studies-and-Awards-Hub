import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/parts/buttons.dart'
    show AppButton, AppIconButton, WorkingWords;
import '../../widgets/parts/choices.dart' show AppChip, AppSegments;
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/phone_bits.dart';
import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../widgets/copy_link_button.dart';
import '../../widgets/detail_pane.dart';
import '../../services/edit_queue.dart';
import '../../services/favourites_service.dart';
import '../../services/client_file.dart';
import '../../services/opened_notes.dart';
import '../../services/table_copy.dart';
import '../../widgets/bulk_progress.dart';
import '../../widgets/star_button.dart';
import '../../widgets/table_columns.dart';
import '../../services/students_service.dart';
import '../../widgets/queued_edits.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/export_actions.dart';
import '../../services/students_export.dart';
import '../../services/todo_service.dart';
import '../todo/quick_todo.dart';
import '../todo/todo_client.dart' show studentClientKey;
import '../todo/todo_editor.dart' show todoDayLabel;
import '../applications/application_parts.dart'
    show StudentApplicationsSection, applicationsForStudent;
import '../daily_reports/bulk_bar.dart' show BulkAction, BulkBar;
import 'student_edit.dart';
import 'students_quick_view.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import 'students_table.dart';
import 'students_tools.dart';
import '../../widgets/app_select.dart';
import '../../widgets/mentions.dart';
import '../../services/spell_check.dart';
import '../open_link.dart';
import '../../services/drive_service.dart' show driveStatusProvider;
import '../revenue/payment_links.dart' show showPaymentDetails;
import '../drive/drive_files.dart' show StudentDriveFiles, showDriveSearch;
import '../../services/student_documents.dart';
import '../../repositories/application_repository.dart' show Application;
import 'client_path.dart';
import 'client_records.dart';
import 'client_timeline.dart';
import 'client_follow_up.dart';
import 'student_documents_section.dart';
import '../../widgets/parts/messages.dart';
import '../inbox/share_things.dart';
import '../templates/message_client.dart';
import '../tables/grid_find.dart' show showGridFind;
import '../tools/costs_view.dart' show workOutCostsFor;
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../widgets/parts/fields.dart';
import '../../widgets/steady_keyboard.dart';

/// Student tracker: the students in Airtable's STUDENT TRACKER, laid out
/// like Applications: My students / All students, four counts that filter
/// the list, the filters, then the students (grouped by status).
class StudentsScreen extends ConsumerStatefulWidget {
  const StudentsScreen({super.key});

  @override
  ConsumerState<StudentsScreen> createState() => _StudentsScreenState();
}

enum _Tab { mine, all, quick }

/// The students as rows (List) or as a grid with every column (Table).
enum _View { list, table }

/// How the list is ordered.
enum _Sort {
  status('Status (grouped)'),
  name('Student name (A–Z)'),
  note('Latest note: newest first'),
  step('Latest step: newest first'),
  department('Department'),
  airtable('As in the table');

  const _Sort(this.label);
  final String label;
}

/// "No status" in the Status filter and as a group.
const _noStatus = 'No status';

/// A set of filters saved under a name ("Visa stage, mine"), kept on this
/// device and applied with a tap.
class _SavedView {
  const _SavedView({
    required this.name,
    this.tab,
    this.search = '',
    this.stage,
    this.status,
    this.department,
    this.contact,
    this.quiet = false,
    this.expiring = false,
    this.starred = false,
    this.finished = false,
    this.sort,
  });

  final String name;
  final _Tab? tab;
  final String search;
  final StudentStage? stage;
  final String? status;
  final String? department;
  final String? contact;
  final bool quiet;

  /// Only those with a document expiring soon.
  final bool expiring;

  /// Only the starred ones.
  final bool starred;
  final bool finished;
  final _Sort? sort;

  Map<String, Object?> toJson() => {
    'name': name,
    'tab': ?tab?.name,
    if (search.isNotEmpty) 'search': search,
    'stage': ?stage?.name,
    'status': ?status,
    'department': ?department,
    'contact': ?contact,
    if (quiet) 'quiet': true,
    if (expiring) 'expiring': true,
    if (starred) 'starred': true,
    if (finished) 'finished': true,
    'sort': ?sort?.name,
  };

  static T? _enum<T extends Enum>(List<T> values, Object? name) =>
      values.where((v) => v.name == name).firstOrNull;

  factory _SavedView.fromJson(Map<String, Object?> j) => _SavedView(
    name: '${j['name'] ?? ''}',
    tab: _enum(_Tab.values, j['tab']),
    search: '${j['search'] ?? ''}',
    stage: _enum(StudentStage.values, j['stage']),
    status: j['status'] as String?,
    department: j['department'] as String?,
    contact: j['contact'] as String?,
    quiet: j['quiet'] == true,
    expiring: j['expiring'] == true,
    starred: j['starred'] == true,
    finished: j['finished'] == true,
    sort: _enum(_Sort.values, j['sort']),
  );

  /// The same filters (the name aside).
  bool sameAs(_SavedView o) =>
      tab == o.tab &&
      search.trim().toLowerCase() == o.search.trim().toLowerCase() &&
      stage == o.stage &&
      status == o.status &&
      department == o.department &&
      contact == o.contact &&
      quiet == o.quiet &&
      expiring == o.expiring &&
      starred == o.starred &&
      finished == o.finished &&
      sort == o.sort;
}

class _StudentsScreenState extends ConsumerState<StudentsScreen> {
  String? _error;
  bool _loading = false;

  /// Remembered on this device; unset until the first open, which picks My
  /// students for anyone who has some.
  late _Tab? _tabSaved = switch (ref.read(uiPrefProvider).get('students.tab')) {
    'mine' => _Tab.mine,
    'all' => _Tab.all,
    'quick' => _Tab.quick,
    _ => null,
  };
  set _tab(_Tab v) {
    _tabSaved = v;
    ref.read(uiPrefProvider).set('students.tab', v.name);
  }

  late _Sort _sortSaved = ref
      .read(uiPrefProvider)
      .pick('students.sort', _Sort.values, _Sort.status);
  _Sort get _sort => _sortSaved;
  set _sort(_Sort v) {
    _sortSaved = v;
    ref.read(uiPrefProvider).set('students.sort', v.name);
  }

  late _View _viewSaved = ref
      .read(uiPrefProvider)
      .pick('students.view', _View.values, _View.list);
  _View get _view => _viewSaved;
  set _view(_View v) {
    _viewSaved = v;
    ref.read(uiPrefProvider).set('students.view', v.name);
  }

  /// The page's height, for the table (which scrolls by itself).
  double _pageHeight = 800;

  final _search = TextEditingController();
  StudentStage? _stage;

  /// Only students with no note in [studentFollowUpDays] days.
  bool _quiet = false;

  /// Only students with a document expiring within 30 days (or lately
  /// expired).
  bool _expiring = false;
  String? _status;
  String? _department;
  String? _contact;

  /// Students marked "No further tracking needed" show only when asked.
  bool _finished = false;

  /// Only the starred students.
  bool _starredOnly = false;

  /// Starred students first (on unless turned off; on this device).
  late bool _starredFirstSaved =
      ref.read(uiPrefProvider).get('students.starredFirst') != 'off';
  bool get _starredFirst => _starredFirstSaved;
  set _starredFirst(bool v) {
    _starredFirstSaved = v;
    ref.read(uiPrefProvider).set('students.starredFirst', v ? 'on' : 'off');
  }

  /// Phones: the dropdowns fold away under a Filters button.
  /// Phones: the rows of the filter sheet as they are now, and how many
  /// students are listed; [_changes] says when they changed.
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

  /// Saved filters, on this device.
  late List<_SavedView> _views = _readViews();

  /// Students chosen to change together (null: not choosing).
  Set<String>? _chosen;
  bool _bulkBusy = false;

  /// A student to open once the list is read (from a notification).
  String? _openWhenRead;

  List<_SavedView> _readViews() {
    try {
      final raw = ref.read(uiPrefProvider).get('students.views');
      if (raw == null) return [];
      return [
        for (final v in jsonDecode(raw) as List)
          if (v is Map) _SavedView.fromJson(v.cast<String, Object?>()),
      ];
    } catch (_) {
      return [];
    }
  }

  void _writeViews() => ref
      .read(uiPrefProvider)
      .set('students.views', jsonEncode([for (final v in _views) v.toJson()]));

  /// The filters now, as a view called [name].
  _SavedView _current(String name, _Tab tab) => _SavedView(
    name: name,
    tab: tab,
    search: _search.text.trim(),
    stage: _stage,
    status: _status,
    department: _department,
    contact: _contact,
    quiet: _quiet,
    expiring: _expiring,
    starred: _starredOnly,
    finished: _finished,
    sort: _sort,
  );

  void _apply(_SavedView v, StudentsData data) {
    setState(() {
      _clearFilters();
      if (v.tab != null) _tab = v.tab!;
      _search.text = v.search;
      _stage = v.stage;
      _status = v.status;
      _department = v.department;
      _contact = v.contact;
      _quiet = v.quiet;
      _expiring = v.expiring;
      _starredOnly = v.starred;
      _finished = v.finished;
      if (v.sort != null) _sort = v.sort!;
    });
    if (v.finished && !data.withFinished) _load(withFinished: true);
  }

  Future<void> _saveView(_Tab tab) async {
    final name = await showAppDialog<String>(
      context: context,
      builder: (_) => const _ViewNameDialog(),
    );
    if (name == null || !mounted) return;
    setState(() {
      _views = [
        for (final v in _views)
          if (v.name.toLowerCase() != name.toLowerCase()) v,
        _current(name, tab),
      ];
    });
    _writeViews();
  }

  void _deleteView(_SavedView v) {
    final before = _views;
    setState(
      () => _views = [
        for (final x in _views)
          if (x != v) x,
      ],
    );
    _writeViews();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('View “${v.name}” removed'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted) return;
            setState(() => _views = before);
            _writeViews();
          },
        ),
      ),
    );
  }

  /// A notification asked for My students to follow up (and perhaps one).
  void _onFocus(StudentsFocus? f) {
    if (f == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(studentsFocusProvider.notifier).done();
      final data = ref.read(studentsCacheProvider);
      final s = data?.students.where((x) => x.id == f.studentId).firstOrNull;
      // Students to follow up: My students, only those. A link to one
      // student (or a document expiry reminder) opens them over the page
      // as it is.
      if (f.followUps) {
        setState(() {
          _clearFilters();
          _tab = _Tab.mine;
          _view = _View.list;
          _quiet = true;
        });
      }
      final id = f.studentId;
      if (id == null) return;
      if (data != null && s != null) {
        showStudentDetails(context, s, data);
      } else {
        _openWhenRead = id;
        // Read already, and not in it: new since, or finished (those are
        // only read when asked for).
        if (data != null) _load(withFinished: true);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _onFocus(ref.read(studentsFocusProvider));
    ref.listenManual(studentsFocusProvider, (_, f) => _onFocus(f));
    // Changes made offline were sent: read what's there now.
    ref.listenManual(editsSentProvider, (_, _) {
      if (ref
          .read(editsSentProvider.notifier)
          .last
          .contains(EditArea.students)) {
        _load();
      }
    });
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _changes.dispose();
    super.dispose();
  }

  /// Opens with what was read last (if anything), then asks the online
  /// database whether anything changed: a few bytes when nothing did.
  int _loadSeq = 0;
  Future<void> _load({bool? withFinished}) async {
    final before = ref.read(studentsCacheProvider);
    // (Finished may have been turned on while its students are on the way.)
    final want = withFinished ?? ((before?.withFinished ?? false) || _finished);
    final seq = ++_loadSeq;
    setState(() => _loading = true);
    try {
      final data = await ref
          .read(studentsProvider)
          .read(since: before, withFinished: want);
      // Asked again since: that answer has everything this one has.
      if (!mounted || seq != _loadSeq) return;
      ref.read(studentsCacheProvider.notifier).put(data);
      setState(() {
        _error = null;
        _loading = false;
      });
      // Documents expiring soon, for the count and the filter.
      unawaited(ref.read(expiringDocumentsProvider.notifier).refresh());
      final open = _openWhenRead;
      if (open != null) {
        final s = data.students.where((x) => x.id == open).firstOrNull;
        if (s == null && !data.withFinished) {
          await _load(withFinished: true);
          return;
        }
        _openWhenRead = null;
        if (s != null) {
          showStudentDetails(context, s, data);
        } else {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: TrText(
                'That student isn’t in the list you can see any more.',
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = describeStudentsError(e);
        _loading = false;
      });
    }
  }

  void _clearFilters() => setState(() {
    _search.clear();
    _stage = null;
    _status = null;
    _department = null;
    _contact = null;
    _finished = false;
    _quiet = false;
    _expiring = false;
    _starredOnly = false;
  });

  bool get _filtered =>
      _search.text.trim().isNotEmpty ||
      _stage != null ||
      _quiet ||
      _expiring ||
      _status != null ||
      _department != null ||
      _contact != null ||
      _starredOnly ||
      _finished;

  void _showFinished(bool on, StudentsData data) {
    setState(() {
      _finished = on;
      _stage = null;
      _status = null;
    });
    if (on && !data.withFinished) _load(withFinished: true);
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(studentsCacheProvider);
    if (data == null) {
      return Center(
        child: _error == null
            // The page's shape while the list is read.
            // (Cut off on a short screen, never squeezed.)
            ? const SingleChildScrollView(
                physics: NeverScrollableScrollPhysics(),
                padding: EdgeInsets.all(24),
                child: Skeleton(cards: 2, lines: 8),
              )
            : EmptyMessage(
                icon: AppIcons.notSent,
                title: 'The students can’t be read now',
                text: _error,
                actions: [
                  TryAgainButton(
                    _load,
                    key: const ValueKey('students-retry'),
                    icon: AppIcons.refresh,
                  ),
                ],
              ),
      );
    }

    return LayoutBuilder(
      builder: (context, viewport) {
        final phone = viewport.maxWidth < 600;
        final pad = clarityHPad(context);
        _pageHeight = viewport.maxHeight;
        final items = _content(
          context,
          data,
          phone,
          slim: phone || AppLayout.portraitTablet(context),
        );
        // Every item the page's full width (up to the content width): a
        // student row stacked on a tablet is otherwise only as wide as its
        // text, and the rows' edges no longer line up.
        final width = math.min(
          Dt.contentMaxWidth,
          math.max(0.0, viewport.maxWidth - pad * 2),
        );
        return CopyRowsShortcut(
          onCopy: () => _copyChosen,
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.builder(
              key: const ValueKey('students-list'),
              padding: EdgeInsets.fromLTRB(pad, clarityTop(context), pad, 28),
              itemCount: items.length,
              itemBuilder: (context, i) => Center(
                child: SizedBox(width: width, child: items[i]),
              ),
            ),
          ),
        );
      },
    );
  }

  /// [slim] (phones, and tablets held upright): one line of chips over the
  /// list, its filters in a sheet.
  List<Widget> _content(
    BuildContext context,
    StudentsData data,
    bool phone, {
    required bool slim,
  }) {
    final tab = _tabSaved ?? (data.mine.isEmpty ? _Tab.all : _Tab.mine);
    _copyChosen = null;
    final header = _header(context, data, tab, phone);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // The Quick view tab: everyone's students for whoever sees them all,
    // else your own; those still being followed.
    if (tab == _Tab.quick) {
      final list = data.seesAll ? _Tab.all : _Tab.mine;
      final students = [
        for (final s in data.seesAll ? data.students : data.mine)
          if (!s.finished) s,
      ];
      void toList(void Function() pick) {
        _clearFilters();
        setState(() {
          _tab = list;
          _view = _View.list;
          pick();
        });
      }

      return [
        header,
        const SizedBox(height: 14),
        const _SamePersonBar(),
        StudentsQuickView(
          data: data,
          students: students,
          today: today,
          phone: phone,
          showContacts: data.seesAll,
          onOpen: (s) => showStudentDetails(context, s, data),
          onFollowUps: () => toList(() => _quiet = true),
          onContact: (who) => toList(() => _contact = who),
          onStatus: (status) => toList(() => _status = status),
        ),
      ];
    }
    final scope = tab == _Tab.mine ? data.mine : data.students;

    if (tab == _Tab.mine && data.mine.isEmpty && data.finishedMine == 0) {
      return [
        header,
        const SizedBox(height: 14),
        AppPanel(
          title: 'My students',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TrText(
                  'No students have you as their contact person (POC) yet. '
                  'When they do, they show here with everything about them.',
                  key: const ValueKey('students-none-mine'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  key: const ValueKey('students-see-all'),
                  onPressed: () => setState(() => _tab = _Tab.all),
                  child: const TrText('See all students'),
                ),
              ],
            ),
          ),
        ),
      ];
    }

    // What the counts, the status list and the rows start from.
    final terms = _search.text
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.client));
    final pool = [
      for (final s in scope)
        if (s.finished == _finished &&
            (!_starredOnly || starred.contains(s.id)) &&
            (_department == null || s.department == _department) &&
            (_contact == null || s.contactName.toLowerCase() == _contact) &&
            terms.every(s.searchText.contains))
          s,
    ];
    final expiringDocs = ref.watch(expiringDocumentsProvider);
    final docsOf = documentsByClient(expiringDocs ?? const []);
    final byStage = {for (final g in StudentStage.values) g: 0};
    var quiet = 0;
    var expiring = 0;
    for (final s in pool) {
      byStage[s.stage] = byStage[s.stage]! + 1;
      if (data.quiet(s, today)) quiet++;
      if (docsOf.containsKey(s.id)) expiring++;
    }
    final staged = [
      for (final s in pool)
        if ((_stage == null || s.stage == _stage) &&
            (!_quiet || data.quiet(s, today)) &&
            (!_expiring || docsOf.containsKey(s.id)))
          s,
    ];
    final byStatus = <String, int>{};
    for (final s in staged) {
      final k = s.status.isEmpty ? _noStatus : s.status;
      byStatus[k] = (byStatus[k] ?? 0) + 1;
    }
    final shown = [
      for (final s in staged)
        if (_status == null ||
            (s.status.isEmpty ? _noStatus : s.status) == _status)
          s,
    ];

    final chips = !slim
        ? const <Widget>[]
        : [
            AppChip(
              'All',
              key: const ValueKey('students-stage-all'),
              count: pool.length,
              selected: _stage == null && !_quiet && !_expiring,
              onTap: () => setState(() {
                _stage = null;
                _status = null;
                _quiet = false;
                _expiring = false;
              }),
            ),
            for (final g in StudentStage.values)
              AppChip(
                g.label,
                key: ValueKey('students-stage-${g.name}'),
                count: byStage[g],
                selected: _stage == g,
                onTap: () => setState(() {
                  _stage = _stage == g ? null : g;
                  _status = null;
                }),
              ),
            if (tab == _Tab.mine && !_finished && (quiet > 0 || _quiet))
              AppChip(
                'No update in $studentFollowUpDays days',
                key: const ValueKey('students-quiet'),
                count: quiet,
                selected: _quiet,
                onTap: () => setState(() => _quiet = !_quiet),
              ),
            if (expiringDocs != null &&
                !_finished &&
                (expiring > 0 || _expiring))
              AppChip(
                'Expiring soon',
                key: const ValueKey('students-expiring'),
                count: expiring,
                selected: _expiring,
                onTap: () => setState(() => _expiring = !_expiring),
              ),
          ];
    final tiles = [
      for (final g in StudentStage.values)
        _StageTile(
          key: ValueKey('students-stage-${g.name}'),
          label: g.label,
          caption: g.caption,
          count: byStage[g]!,
          selected: _stage == g,
          onTap: () => setState(() {
            _stage = _stage == g ? null : g;
            _status = null;
          }),
        ),
      // Your own students who've gone quiet: the ones to call.
      if (tab == _Tab.mine && !_finished)
        _StageTile(
          key: const ValueKey('students-quiet'),
          label: 'No update in $studentFollowUpDays days',
          caption: 'No dated note for over a month',
          count: quiet,
          warn: quiet > 0,
          selected: _quiet,
          onTap: () => setState(() => _quiet = !_quiet),
        ),
      // Documents (passport, visa…) expiring within 30 days, or lately
      // expired: once the online database has them.
      if (expiringDocs != null && !_finished && (expiring > 0 || _expiring))
        _StageTile(
          key: const ValueKey('students-expiring'),
          label: 'Expiring soon',
          caption: 'A document expires within 30 days',
          count: expiring,
          warn: expiring > 0,
          selected: _expiring,
          onTap: () => setState(() => _expiring = !_expiring),
        ),
    ];

    final choosing = _chosen;
    if (choosing != null &&
        choosing.isNotEmpty &&
        ref.watch(mayDoProvider(ActionRight.exportStudents))) {
      _copyChosen = () {
        final ordered = _inOrder(
          data,
          shown,
          ref.read(favouriteRefsProvider(FavouriteKind.client)),
        );
        _copy(data, tab, shown, [
          for (final s in ordered)
            if (choosing.contains(s.id)) s,
        ]);
      };
    }
    return [
      header,
      SizedBox(height: phone ? 4 : 14),
      if (choosing == null) const _SamePersonBar(),
      if (choosing != null) ...[
        AnimatedSwitcher(
          duration: Motion.of(context, Motion.fast),
          child: _bulkBar(data, tab, shown, choosing),
        ),
        const SizedBox(height: 12),
      ],
      if (!slim) ...[
        LayoutBuilder(
          builder: (context, box) => KpiGrid(
            orderKey: 'students',
            grouped: true,
            // Not room for all in a row (a tablet held upright): two even
            // rows.
            columns: box.maxWidth >= tiles.length * 160
                ? tiles.length
                : (tiles.length / 2).ceil(),
            children: tiles,
          ),
        ),
        const SizedBox(height: 12),
      ],
      _filtersPanel(
        context,
        data,
        tab,
        scope,
        byStatus,
        shown,
        chips,
        phone,
        slim: slim,
      ),
      ..._rows(context, data, tab, shown, phone, today),
    ];
  }

  // ---- Header ----------------------------------------------------------------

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

  Widget _header(
    BuildContext context,
    StudentsData data,
    _Tab tab,
    bool phone,
  ) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final warn = data.manages && data.lastError != null;
    final failed = _error != null;
    final String? line = failed
        ? 'Couldn’t refresh: $_error'
        : warn
        ? data.ownTable
              ? 'The list isn’t up to date'
              : 'Reading Airtable isn’t working'
        : data.lastOkAt == null
        ? null
        : data.ownTable
        ? 'From the app’s own table'
        : 'Synced from Airtable ${_when(data.lastOkAt!)}';
    final updated = line == null
        ? null
        : Tooltip(
            message: warn
                ? describeStudentsError(data.lastError!)
                : data.ownTable
                ? 'What changes on Tables shows here within a minute.'
                : data.tableId != null
                ? 'Filled from the app’s own table: what changes on Tables '
                      'shows here within a minute. What changes in Airtable '
                      'comes every 5 minutes, 8 am to 7 pm, Monday to '
                      'Saturday, and in full every night.'
                : 'Read from Airtable every 5 minutes, 8 am to 7 pm, Monday '
                      'to Saturday, and in full early every Monday. Pull down '
                      'or tap refresh to get the latest.',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (warn || failed) ...[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: c.negativeFg,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    line,
                    key: const ValueKey('students-updated'),
                    maxLines: phone ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: warn || failed ? c.negativeFg : c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          );
    final refresh = IconButton(
      key: const ValueKey('students-refresh'),
      tooltip: 'Refresh',
      onPressed: _loading ? null : _load,
      icon: _loading
          ? const LogoLoading()
          : const Icon(Icons.refresh, size: 20),
    );
    final driveSearch = (ref.watch(driveStatusProvider).value?.ready ?? false)
        ? IconButton(
            key: const ValueKey('students-drive-search'),
            tooltip: 'Search Google Drive',
            onPressed: () => showDriveSearch(context),
            icon: const Icon(Icons.manage_search, size: 20),
          )
        : null;
    final manage = !data.manages
        ? null
        : OutlinedButton.icon(
            key: const ValueKey('students-manage'),
            onPressed: () => _manage(data),
            icon: const Icon(Icons.visibility_outlined, size: 16),
            label: const TrText('Who sees what'),
          );
    const tabs = [
      (_Tab.mine, 'My students'),
      (_Tab.all, 'All students'),
      (_Tab.quick, 'Quick view'),
    ];
    void pick(_Tab t) => setState(() {
      _tab = t;
      _contact = null;
    });
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UnderlineTabs<_Tab>(
            key: const ValueKey('students-tabs'),
            tabs: tabs,
            selected: tab,
            onChanged: pick,
          ),
          // Pulling the list down reads it again; only trouble is said.
          if (updated != null && (warn || failed)) ...[
            const SizedBox(height: 12),
            updated,
          ],
        ],
      );
    }
    return UnderlineTabs<_Tab>(
      key: const ValueKey('students-tabs'),
      tabs: tabs,
      selected: tab,
      onChanged: pick,
      stackTrailingOnNarrow: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (updated != null) Flexible(child: updated),
          const SizedBox(width: 4),
          ?driveSearch,
          refresh,
          if (manage != null) ...[const SizedBox(width: 4), manage],
        ],
      ),
    );
  }

  // ---- Filters ---------------------------------------------------------------

  Widget _filtersPanel(
    BuildContext context,
    StudentsData data,
    _Tab tab,
    List<Student> scope,
    Map<String, int> byStatus,
    List<Student> shown,
    List<Widget> chips,
    bool phone, {
    required bool slim,
  }) {
    final theme = Theme.of(context);
    final c = context.clarity;

    Widget filter(
      String key,
      String label,
      String? value,
      List<(String, String)> options,
      ValueChanged<String?> onChanged,
    ) {
      // The chosen value stays listed even when nothing has it any more.
      final all = [
        ...options,
        if (value != null && !options.any((o) => o.$1 == value)) (value, value),
      ];
      return SizedBox(
        width: 200,
        child: AppField(
          label,
          child: AppSelect<String?>(
            key: ValueKey(key),
            value: value,
            isExpanded: true,
            isDense: true,
            style: theme.textTheme.bodyMedium,
            decoration: InputDecoration(isDense: true),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: TrText('All'),
              ),
              for (final (v, l) in all)
                DropdownMenuItem<String?>(
                  value: v,
                  child: Text(l, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => onChanged(v)),
          ),
        ),
      );
    }

    final statuses = byStatus.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final departments = {
      for (final s in scope)
        if (s.department.isNotEmpty && s.finished == _finished) s.department,
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final contacts = <String, String>{
      for (final s in data.students)
        if (!s.unassigned && !s.finished)
          s.contactName.toLowerCase(): s.contactName,
    };
    final contactKeys = contacts.keys.toList()..sort();
    final finishedCount = tab == _Tab.mine ? data.finishedMine : data.finished;
    final total = scope.where((s) => s.finished == _finished).length;

    final isAdmin = ref.watch(isAdminProvider);
    Future<void> workload() async {
      final who = await showStudentWorkload(context, data.students);
      if (who == null || who.isEmpty || !mounted) return;
      setState(() {
        _clearFilters();
        _tab = _Tab.all;
        _contact = who;
      });
    }

    // Everyone's students, so on both tabs; a person opens their list.
    final actions = <PhoneMenuItem>[
      if (data.seesAll)
        (
          key: const ValueKey('students-workload'),
          icon: Icons.groups_outlined,
          label: 'Workload',
          onTap: workload,
        ),
      if (isAdmin)
        (
          key: const ValueKey('students-check'),
          icon: Icons.rule,
          label: 'Check data',
          onTap: () => showStudentDataCheck(
            context,
            data,
            onOpen: (s) => showStudentDetails(context, s, data),
          ),
        ),
      // Choosing many: to change them (their own students, or anyone's
      // for those who see every student), star, copy or download them.
      if (shown.isNotEmpty &&
          _chosen == null &&
          ((ref.watch(mayDoProvider(ActionRight.editStudents)) &&
                  (data.manages || shown.any((s) => s.full))) ||
              ref.watch(mayDoProvider(ActionRight.exportStudents)) ||
              ref.watch(favouritesAvailableProvider)))
        (
          key: const ValueKey('students-select-mode'),
          icon: Icons.checklist_rtl,
          label: 'Select',
          onTap: () => setState(() => _chosen = {}),
        ),
      if (shown.isNotEmpty &&
          ref.watch(mayDoProvider(ActionRight.exportStudents)))
        (
          key: const ValueKey('students-excel'),
          icon: Icons.download_outlined,
          label: 'Download Excel',
          onTap: () => _download(data, tab, shown),
        ),
      // (A phone's screen is too narrow for a table.)
      if (slim && !phone) ...[
        (
          key: const ValueKey('students-view-other'),
          icon: _view == _View.table
              ? Icons.view_agenda_outlined
              : Icons.table_chart_outlined,
          label: _view == _View.table ? 'Show as a list' : 'Show as a table',
          onTap: () => setState(
            () => _view = _view == _View.table ? _View.list : _View.table,
          ),
        ),
        if (_view == _View.table && shown.isNotEmpty)
          (
            key: const ValueKey('students-columns'),
            icon: Icons.view_column_outlined,
            label: 'Columns',
            onTap: () => _chooseColumns(data, tab, shown),
          ),
      ],
      if (phone && (ref.watch(driveStatusProvider).value?.ready ?? false))
        (
          key: const ValueKey('students-drive-search'),
          icon: Icons.manage_search,
          label: 'Search Google Drive',
          onTap: () => showDriveSearch(context),
        ),
      if (phone && data.manages)
        (
          key: const ValueKey('students-manage'),
          icon: Icons.visibility_outlined,
          label: 'Who sees what',
          onTap: () => _manage(data),
        ),
    ];
    final columnsLayout = ref.watch(columnLayoutProvider(_columnsKey));
    final tools = <Widget>[
      if (_view == _View.table && shown.isNotEmpty)
        ColumnsButton(
          key: const ValueKey('students-columns'),
          changed: !columnsLayout.isStandard,
          onPressed: () => _chooseColumns(data, tab, shown),
        ),
      for (final a in actions)
        OutlinedButton.icon(
          key: a.key,
          onPressed: a.onTap,
          icon: Icon(a.icon, size: 16),
          label: Text(a.label),
        ),
    ];
    // Stars: only the starred ones, and starred first.
    final stars = ref.watch(favouritesAvailableProvider);
    final starredIds = ref.watch(favouriteRefsProvider(FavouriteKind.client));
    final starredCount = scope
        .where((s) => s.finished == _finished && starredIds.contains(s.id))
        .length;
    final search = SearchField(
      key: const ValueKey('students-search'),
      controller: _search,
      onChanged: (_) {
        // A link pasted in (a student's, a task's…): it opens.
        if (openTypedLink(context, ref, _search)) return;
        setState(() {});
      },
      hint: 'Name, status, department, note…',
      dense: !slim,
    );
    final loadingFinished = _finished && _loading && !data.withFinished;
    final none = Text(
      _finished ? 'No finished students match.' : 'No students match.',
      key: const ValueKey('students-empty'),
      style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
    );

    if (slim) {
      PhoneFilterRow<String?> row(
        String key,
        String label,
        String? value,
        List<(String, String)> options,
        ValueChanged<String?> onChanged,
      ) => PhoneFilterRow<String?>(
        key: ValueKey(key),
        label: label,
        value: value,
        items: {
          null: 'All',
          for (final (v, l) in options) v: l,
          // The chosen one stays listed even when nothing has it any more.
          if (value != null && !options.any((o) => o.$1 == value)) value: value,
        },
        onChanged: (v) => setState(() => onChanged(v)),
      );
      _shownCount = shown.length;
      _sheetRows = () => [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: search,
        ),
        if (_views.isNotEmpty || _filtered)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _viewsRow(context, data, tab),
          ),
        row('students-status', 'Status', _status, [
          for (final e in statuses) (e.key, '${e.key} (${e.value})'),
        ], (v) => _status = v),
        row('students-department', 'Department', _department, [
          for (final d in departments) (d, d),
        ], (v) => _department = v),
        if (tab == _Tab.all)
          row('students-contact', 'Contact person', _contact, [
            for (final k in contactKeys) (k, contacts[k]!),
          ], (v) => _contact = v),
        PhoneFilterRow<_Sort>(
          key: const ValueKey('students-sort'),
          label: 'Sort by',
          value: _sort,
          items: {for (final s in _Sort.values) s: s.label},
          onChanged: (v) => setState(() => _sort = v),
        ),
        if (stars)
          PhoneFilterSwitch(
            key: const ValueKey('students-starred'),
            label: 'Starred only ($starredCount)',
            value: _starredOnly,
            onChanged: (v) => setState(() => _starredOnly = v),
          ),
        if (stars && starredCount > 0 && !_starredOnly)
          PhoneFilterSwitch(
            key: const ValueKey('students-starred-first'),
            label: 'Starred first',
            value: _starredFirst,
            onChanged: (v) => setState(() => _starredFirst = v),
          ),
        PhoneFilterSwitch(
          key: const ValueKey('students-finished'),
          label: 'Finished ($finishedCount)',
          value: _finished,
          onChanged: (v) => _showFinished(v, data),
        ),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhoneListLine(
            key: const ValueKey('students-chips'),
            chips: chips,
            trailing: [
              PhoneFilterButton(
                key: const ValueKey('students-filters'),
                active: [
                  _status,
                  _department,
                  _contact,
                  if (_starredOnly) true,
                  if (_finished) true,
                  if (_search.text.trim().isNotEmpty) true,
                ].nonNulls.length,
                onPressed: () => showPhoneFilters(
                  context,
                  title: 'Show students',
                  changes: _changes,
                  build: (_) => _sheetRows(),
                  done: () => 'Show ${_many(_shownCount)}',
                  onClear: () => _filtered ? _clearFilters : null,
                ),
              ),
              PhoneMoreMenu(
                key: const ValueKey('students-more'),
                tooltip: 'More student actions',
                items: actions,
              ),
            ],
          ),
          if (loadingFinished)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Skeleton(lines: 4),
            )
          else if (shown.isEmpty) ...[
            const SizedBox(height: 24),
            Center(child: none),
            if (_filtered)
              Center(
                child: TextButton(
                  key: const ValueKey('students-clear'),
                  onPressed: _clearFilters,
                  child: const TrText('Clear filters'),
                ),
              ),
          ],
        ],
      );
    }

    final starChips = <Widget>[
      if (stars)
        FilterChip(
          key: const ValueKey('students-starred'),
          avatar: Icon(
            _starredOnly ? Icons.star : Icons.star_border,
            size: 16,
            color: c.warningFg,
          ),
          label: Text('Starred ($starredCount)'),
          tooltip: 'Only the students you starred',
          selected: _starredOnly,
          onSelected: (v) => setState(() => _starredOnly = v),
        ),
      if (stars && starredCount > 0 && !_starredOnly)
        FilterChip(
          key: const ValueKey('students-starred-first'),
          label: const TrText('Starred first'),
          tooltip: 'Show your starred students at the top',
          selected: _starredFirst,
          onSelected: (v) => setState(() => _starredFirst = v),
        ),
    ];
    final filters = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        SizedBox(width: 260, child: search),
        filter('students-status', 'Status', _status, [
          for (final e in statuses) (e.key, '${e.key} (${e.value})'),
        ], (v) => _status = v),
        filter('students-department', 'Department', _department, [
          for (final d in departments) (d, d),
        ], (v) => _department = v),
        if (tab == _Tab.all)
          filter('students-contact', 'Contact person', _contact, [
            for (final k in contactKeys) (k, contacts[k]!),
          ], (v) => _contact = v),
        SizedBox(
          width: 230,
          child: AppField(
            'Sort by',
            child: AppSelect<_Sort>(
              key: const ValueKey('students-sort'),
              value: _sort,
              isExpanded: true,
              isDense: true,
              style: theme.textTheme.bodyMedium,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.sort, size: 18),
              ),
              items: [
                for (final s in _Sort.values)
                  DropdownMenuItem(value: s, child: Text(s.label)),
              ],
              onChanged: (v) => setState(() => _sort = v ?? _Sort.status),
            ),
          ),
        ),
        FilterChip(
          key: const ValueKey('students-finished'),
          avatar: const Icon(Icons.task_alt, size: 16),
          label: Text('Finished ($finishedCount)'),
          tooltip: 'Students marked “No further tracking needed”',
          selected: _finished,
          onSelected: (v) => _showFinished(v, data),
        ),
        ...starChips,
      ],
    );

    final viewSwitch = AppSegments<_View>(
      key: const ValueKey('students-view'),
      options: const [(_View.list, 'List', null), (_View.table, 'Table', null)],
      icons: const {
        _View.list: Icons.view_agenda_outlined,
        _View.table: Icons.table_chart_outlined,
      },
      selected: _view,
      onChanged: (v) => setState(() => _view = v),
    );

    return AppPanel(
      // Keyed by the filters so the dropdowns show the current choice.
      key: ValueKey(
        'students-$tab-$_stage-$_status-$_department-$_contact-$_finished-'
        '$_quiet-$_expiring',
      ),
      title: tab == _Tab.mine ? 'My students' : 'All students',
      trailing: _filtered && shown.length != total
          ? '${shown.length} of $total'
          : '${shown.length}',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            filters,
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                viewSwitch,
                Wrap(spacing: 8, runSpacing: 8, children: tools),
              ],
            ),
            if (_views.isNotEmpty || _filtered) ...[
              const SizedBox(height: 10),
              _viewsRow(context, data, tab),
            ],
            if (_filtered) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_stage != null)
                    InputChip(
                      key: const ValueKey('students-stage-chip'),
                      label: Text(_stage!.label),
                      onDeleted: () => setState(() => _stage = null),
                    ),
                  if (_quiet)
                    InputChip(
                      key: const ValueKey('students-quiet-chip'),
                      label: Text('No update in $studentFollowUpDays days'),
                      onDeleted: () => setState(() => _quiet = false),
                    ),
                  if (_expiring)
                    InputChip(
                      key: const ValueKey('students-expiring-chip'),
                      label: const TrText('Expiring soon'),
                      onDeleted: () => setState(() => _expiring = false),
                    ),
                  TextButton.icon(
                    key: const ValueKey('students-clear'),
                    onPressed: _clearFilters,
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                    label: const TrText('Clear filters'),
                  ),
                ],
              ),
            ],
            if (loadingFinished)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Skeleton(lines: 4),
              )
            else if (shown.isEmpty)
              Padding(padding: const EdgeInsets.only(top: 12), child: none),
          ],
        ),
      ),
    );
  }

  /// Saved views as chips (the one matching the filters now is chosen),
  /// and Save view while filters are on.
  Widget _viewsRow(BuildContext context, StudentsData data, _Tab tab) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final now = _current('', tab);
    final matching = _views.where((v) => v.sameAs(now)).firstOrNull;
    return Wrap(
      key: const ValueKey('students-views'),
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_views.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bookmarks_outlined, size: 15, color: c.textMuted),
                const SizedBox(width: 6),
                TrText(
                  'Views',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
        for (final (i, v) in _views.indexed)
          InputChip(
            key: ValueKey('students-view-$i'),
            label: Text(v.name),
            selected: identical(v, matching),
            showCheckmark: false,
            selectedColor: c.accentSoft,
            side: BorderSide(
              color: identical(v, matching) ? c.accent : c.border,
            ),
            onPressed: () => _apply(v, data),
            onDeleted: () => _deleteView(v),
            deleteButtonTooltipMessage: 'Remove this view',
            deleteIcon: const Icon(Icons.close, size: 14),
          ),
        if (_filtered && matching == null)
          TextButton.icon(
            key: const ValueKey('students-view-save'),
            onPressed: () => _saveView(tab),
            icon: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const TrText('Save view'),
          ),
      ],
    );
  }

  // ---- Choosing many ---------------------------------------------------------

  static String _many(int n) => '$n ${n == 1 ? 'student' : 'students'}';

  /// The bar over the list while choosing students: what may be done with
  /// them (each as the person's rights allow).
  Widget _bulkBar(
    StudentsData data,
    _Tab tab,
    List<Student> shown,
    Set<String> choosing,
  ) {
    final edit = ref.watch(mayDoProvider(ActionRight.editStudents));
    final export = ref.watch(mayDoProvider(ActionRight.exportStudents));
    final stars = ref.watch(favouritesAvailableProvider);
    final starred = ref.watch(favouriteRefsProvider(FavouriteKind.client));
    final ordered = _inOrder(data, shown, starred);
    final chosen = [
      for (final s in ordered)
        if (choosing.contains(s.id)) s,
    ];
    // Only their contact person and those who see every student change a
    // student (the online database checks too).
    final changeable = chosen.any((s) => s.full);
    final hint = chosen.isEmpty
        ? 'Choose students first'
        : 'You can change only the students you look after';
    final steps = [
      for (final c in data.columns)
        if (c.isDate) c,
    ];
    final allStarred =
        chosen.isNotEmpty && chosen.every((s) => starred.contains(s.id));
    return BulkBar(
      key: const ValueKey('students-bulk'),
      // Those chosen that are still listed: every action works on these.
      count: chosen.length,
      busy: _bulkBusy,
      onDone: () => setState(() => _chosen = null),
      onAll: () =>
          setState(() => _chosen = {for (final s in ordered.take(100)) s.id}),
      actions: [
        if (edit &&
            (data.columnByName[Student.statusColumn]?.choices.isNotEmpty ??
                false))
          BulkAction(
            id: 'status',
            icon: Icons.label_outline,
            label: 'Status…',
            hint: hint,
            onPressed: changeable ? () => _bulkStatus(data, chosen) : null,
          ),
        if (edit && steps.isNotEmpty)
          BulkAction(
            id: 'step',
            icon: Icons.flag_outlined,
            label: 'Step date…',
            hint: hint,
            onPressed: changeable ? () => _bulkStep(data, chosen, steps) : null,
          ),
        if (edit && data.manages)
          BulkAction(
            id: 'contact',
            icon: Icons.person_outline,
            label: 'Contact person…',
            hint: chosen.length > 100
                ? 'Up to 100 at a time'
                : 'Choose students first',
            onPressed: chosen.isEmpty || chosen.length > 100
                ? null
                : () => _reassign(data, {for (final s in chosen) s.id}),
          ),
        if (stars)
          BulkAction(
            id: 'star',
            icon: allStarred ? Icons.star : Icons.star_border,
            label: allStarred ? 'Unstar' : 'Star',
            hint: 'Choose students first',
            onPressed: chosen.isEmpty
                ? null
                : () => _bulkStar(chosen, !allStarred),
          ),
        if (export)
          BulkAction(
            id: 'copy',
            icon: Icons.copy_all_outlined,
            label: 'Copy',
            hint: 'Choose students first',
            onPressed: chosen.isEmpty
                ? null
                : () => _copy(data, tab, shown, chosen),
          ),
        if (export)
          BulkAction(
            id: 'excel',
            icon: Icons.download_outlined,
            label: 'Download Excel',
            onPressed: chosen.isEmpty
                ? null
                : () => _download(data, tab, chosen),
          ),
      ],
    );
  }

  /// Ctrl+C while choosing: what copies the chosen students now (null:
  /// nothing to copy, or not allowed). Set as the page is built.
  VoidCallback? _copyChosen;

  /// [chosen] on the clipboard as a table: the columns the table shows,
  /// in its order, so it pastes into Excel or Google Sheets.
  Future<void> _copy(
    StudentsData data,
    _Tab tab,
    List<Student> shown,
    List<Student> chosen,
  ) async {
    if (chosen.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final t = studentsTableCopy(
      data,
      shown: shown,
      chosen: chosen,
      showContact: tab == _Tab.all,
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
  Future<void> _bulkStar(List<Student> chosen, bool on) async {
    final favs = ref.read(favouritesProvider.notifier);
    final todo = [
      for (final s in chosen)
        if (favs.isStarred(FavouriteKind.client, s.id) != on) s,
    ];
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _bulkBusy = true);
    final outcome = await runBulk<Student>(
      todo,
      apply: (s) => favs.set(FavouriteKind.client, s.id, on),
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
      await showBulkProblems(context, outcome, (s) => s.name);
    }
  }

  /// A new status for the chosen students the person may change.
  Future<void> _bulkStatus(StudentsData data, List<Student> chosen) async {
    final col = data.columnByName[Student.statusColumn];
    if (col == null) return;
    final can = [
      for (final s in chosen)
        if (s.full) s,
    ];
    final v = await pickStudentChoice(
      context,
      title: 'Status for ${_many(can.length)}',
      column: col,
      current: '',
      hint: 'Search statuses',
    );
    if (v == null || !mounted) return;
    final todo = [
      for (final s in can)
        if (s.status != v) s,
    ];
    await _bulkChange(
      title: 'Change status for ${_many(todo.length)}?',
      message: '${_many(todo.length)} will have the status “$v”.',
      skipped: chosen.length - can.length,
      already: can.length - todo.length,
      action: 'Change status',
      progress: 'Changing status',
      items: todo,
      apply: (q, s) => q.student(
        s.id,
        name: s.name,
        what: 'Status: $v',
        status: v,
        remember: false,
      ),
      done: (n) => 'Status changed to $v for ${_many(n)}',
    );
  }

  /// A step's date for the chosen students the person may change.
  Future<void> _bulkStep(
    StudentsData data,
    List<Student> chosen,
    List<StudentColumn> steps,
  ) async {
    final can = [
      for (final s in chosen)
        if (s.full) s,
    ];
    final step = await showAppDialog<StudentColumn>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const ValueKey('students-bulk-step'),
        title: Text('Which step, for ${_many(can.length)}?'),
        children: [
          for (final c in steps)
            SimpleDialogOption(
              key: ValueKey('bulk-step-${c.name}'),
              onPressed: () => Navigator.pop(context, c),
              child: Text(c.name),
            ),
        ],
      ),
    );
    if (step == null || !mounted) return;
    final pick = await pickStepDay(context, step: step.name);
    if (pick is! StepDay || !mounted) return;
    final day = pick.day;
    final when = DateFormat('d MMM y').format(day);
    final todo = [
      for (final s in can)
        if (s.date(step.name) != day) s,
    ];
    final replaced = todo.where((s) => s.date(step.name) != null).length;
    await _bulkChange(
      title: 'Set ${step.name} for ${_many(todo.length)}?',
      message:
          '${step.name} will be $when for ${_many(todo.length)}.'
          '${replaced > 0 ? ' $replaced already ${replaced == 1 ? 'has' : 'have'} another date: it’s replaced.' : ''}',
      skipped: chosen.length - can.length,
      already: can.length - todo.length,
      action: 'Set date',
      progress: 'Setting ${step.name}',
      items: todo,
      apply: (q, s) => q.student(
        s.id,
        name: s.name,
        what: '${step.name}: $when',
        steps: {step.name: day},
        remember: false,
      ),
      done: (n) => '${step.name} set to $when for ${_many(n)}',
    );
  }

  /// Asks, then changes [items] one by one through the queue (so changes
  /// made offline wait on this device), showing how far it got; then says
  /// how it went (and which didn't work, and why). Those that didn't stay
  /// chosen, to try again.
  Future<void> _bulkChange({
    required String title,
    required String message,
    required int skipped,
    required int already,
    required String action,
    required String progress,
    required List<Student> items,
    required Future<String?> Function(EditQueueNotifier, Student) apply,
    required String Function(int) done,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    if (items.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: TrText('Nothing to change: they have it already.'),
        ),
      );
      return;
    }
    final note = [
      if (skipped > 0)
        '${_many(skipped)} you don’t look after ${skipped == 1 ? 'is' : 'are'} '
            'left out.',
      if (already > 0)
        '${_many(already)} already ${already == 1 ? 'has' : 'have'} it.',
    ].join(' ');
    final ok = await confirmBulk(
      context,
      title: title,
      message: message,
      note: note.isEmpty ? null : note,
      action: action,
    );
    if (!ok || !mounted) return;
    setState(() => _bulkBusy = true);
    final queue = ref.read(editQueueProvider.notifier);
    final outcome = await runBulkWithProgress<Student>(
      context,
      title: '$progress…',
      items: items,
      apply: (s) => apply(queue, s),
      describe: describeStudentsError,
    );
    if (!mounted) return;
    setState(() {
      _bulkBusy = false;
      _chosen = outcome.failed.isEmpty
          ? null
          : {for (final (s, _) in outcome.failed) s.id};
    });
    if (outcome.allDone) {
      messenger.showSnackBar(SnackBar(content: Text(done(outcome.done))));
    } else {
      await showBulkProblems(context, outcome, (s) => s.name);
    }
    if (outcome.done > 0 && mounted) await _load();
  }

  /// Where Columns keeps this table's layout.
  static const _columnsKey = 'students';

  /// Show, hide and reorder the table's columns.
  Future<void> _chooseColumns(
    StudentsData data,
    _Tab tab,
    List<Student> shown,
  ) async {
    final layout = ref.read(columnLayoutProvider(_columnsKey));
    final next = await showColumnChooser(
      context,
      title: 'Table columns',
      columns: studentsTableColumns(data, shown, showContact: tab == _Tab.all),
      pinned: studentsNameColumn,
      layout: layout,
    );
    if (next != null) {
      ref.read(columnLayoutProvider(_columnsKey).notifier).set(next);
    }
  }

  /// The table, to ask for its rows in the order shown.
  final _tableOrder = TableOrder<Student>();

  /// [shown] as listed now: as the table shows them (by the heading
  /// chosen) when it's there, else [_ordered].
  List<Student> _inOrder(
    StudentsData data,
    List<Student> shown,
    Set<String> starred,
  ) {
    final table = _tableOrder();
    if (table != null && table.length == shown.length) return table;
    return _ordered(data, shown, starred);
  }

  /// [shown] in the page's order: the Sort by choice (by status: the
  /// groups in order), starred first when asked.
  List<Student> _ordered(
    StudentsData data,
    List<Student> shown,
    Set<String> starred,
  ) {
    final star = _starredFirst ? starred : const <String>{};
    if (_sort == _Sort.status) {
      final groups = _byStatus(shown);
      return [
        for (final g in groups.values) ...starredFirst(g, star, (s) => s.id),
      ];
    }
    int byDate(DateTime? x, DateTime? y) {
      if (x == null && y == null) return 0;
      if (x == null) return 1; // undated last
      if (y == null) return -1;
      return y.compareTo(x);
    }

    final flat = [...shown];
    switch (_sort) {
      case _Sort.name:
        flat.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case _Sort.note:
        flat.sort((a, b) => byDate(a.noteDate, b.noteDate));
      case _Sort.step:
        final steps = {
          for (final s in shown) s.id: latestStudentStep(s, data.columns),
        };
        flat.sort((a, b) => byDate(steps[a.id]?.$2, steps[b.id]?.$2));
      case _Sort.department:
        flat.sort((a, b) {
          if (a.department.isEmpty != b.department.isEmpty) {
            return a.department.isEmpty ? 1 : -1;
          }
          return a.department.toLowerCase().compareTo(
            b.department.toLowerCase(),
          );
        });
      case _Sort.airtable || _Sort.status:
        break;
    }
    return starredFirst(flat, star, (s) => s.id);
  }

  /// [shown] by status, the groups in their stage's order (biggest first
  /// within a stage).
  static Map<String, List<Student>> _byStatus(List<Student> shown) {
    final groups = <String, List<Student>>{};
    for (final s in shown) {
      groups
          .putIfAbsent(s.status.isEmpty ? _noStatus : s.status, () => [])
          .add(s);
    }
    final order = groups.keys.toList()
      ..sort((a, b) {
        final g = StudentStage.of(a).index.compareTo(StudentStage.of(b).index);
        return g != 0 ? g : groups[b]!.length.compareTo(groups[a]!.length);
      });
    return {for (final k in order) k: groups[k]!};
  }

  /// The admin and managers: a new contact person for the chosen students,
  /// written to Airtable.
  Future<void> _reassign(StudentsData data, Set<String> ids) async {
    final col = data.columnByName[Student.contactColumn];
    if (col == null) return;
    final who = await pickStudentChoice(
      context,
      title:
          'Contact person for ${ids.length} '
          '${ids.length == 1 ? 'student' : 'students'}',
      column: col,
      current: '',
      hint: 'Search people',
    );
    if (who == null || !mounted) return;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('students-reassign-confirm'),
        title: const TrText('Change contact person?'),
        content: Text(
          '${ids.length} ${ids.length == 1 ? 'student' : 'students'} will '
          'have $who as their contact person.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('students-reassign-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Change'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _bulkBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final n = await ref.read(studentsProvider).reassign(ids, who);
      if (!mounted) return;
      setState(() {
        _bulkBusy = false;
        _chosen = null;
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text('$n ${n == 1 ? 'student' : 'students'} now with $who'),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _bulkBusy = false);
      messenger.showSnackBar(SnackBar(content: Text(describeStudentsError(e))));
    }
  }

  // ---- Rows ------------------------------------------------------------------

  List<Widget> _rows(
    BuildContext context,
    StudentsData data,
    _Tab tab,
    List<Student> shown,
    bool phone,
    DateTime today,
  ) {
    if (shown.isEmpty) return const [];
    final docsOf = documentsByClient(
      ref.watch(expiringDocumentsProvider) ?? const [],
    );
    final theme = Theme.of(context);
    final muted = context.clarity.textMuted;
    final stars = ref.watch(favouritesAvailableProvider);
    final starredIds = ref.watch(favouriteRefsProvider(FavouriteKind.client));
    final steps = {
      for (final s in shown)
        if (s.full || data.shared.isNotEmpty)
          s.id: latestStudentStep(s, data.columns),
    };
    Widget row(
      Student s, {
      required bool first,
      required bool last,
      bool status = true,
    }) => _StudentRow(
      key: ValueKey('student-${s.id}'),
      student: s,
      data: data,
      step: steps[s.id],
      showContact: tab == _Tab.all,
      showStatus: status,
      quiet: data.quiet(s, today),
      expiry: docsOf[s.id]?.first,
      today: today,
      phone: phone,
      first: first,
      last: last,
      selected: _chosen?.contains(s.id),
      starred: stars && starredIds.contains(s.id),
      star: stars && _chosen == null && !phone
          ? StarButton(kind: FavouriteKind.client, id: s.id, what: s.name)
          : null,
      onTap: _chosen == null
          ? () => showStudentDetails(context, s, data)
          : () => setState(() {
              final c = _chosen!;
              c.contains(s.id) ? c.remove(s.id) : c.add(s.id);
            }),
    );

    final starred = starredIds;
    final table = !phone && _view == _View.table;
    if (table) return _table(data, tab, _ordered(data, shown, starred));
    if (_sort == _Sort.status) {
      final star = _starredFirst ? starred : const <String>{};
      final groups = {
        for (final e in _byStatus(shown).entries)
          e.key: starredFirst(e.value, star, (s) => s.id),
      };
      final statusColors = data.columnByName[Student.statusColumn]?.choices;
      return [
        for (final st in groups.keys) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
            child: Row(
              children: [
                Flexible(
                  child: TagChip(st, AirtableTags.named(statusColors?[st], st)),
                ),
                const SizedBox(width: 8),
                Text(
                  '${groups[st]!.length}',
                  style: theme.textTheme.labelLarge?.copyWith(color: muted),
                ),
              ],
            ),
          ),
          for (final (i, s) in groups[st]!.indexed)
            row(
              s,
              first: i == 0,
              last: i == groups[st]!.length - 1,
              status: false,
            ),
        ],
      ];
    }

    final flat = _ordered(data, shown, starred);
    return [
      const SizedBox(height: 10),
      for (final (i, s) in flat.indexed)
        row(s, first: i == 0, last: i == flat.length - 1),
    ];
  }

  /// The table: as tall as its rows, up to the page's height (then it
  /// scrolls by itself).
  List<Widget> _table(StudentsData data, _Tab tab, List<Student> ordered) => [
    const SizedBox(height: 10),
    SizedBox(
      height: math.min(
        (_pageHeight - 60).clamp(420.0, 1400.0),
        StudentsTable.heightFor(context, ordered.length),
      ),
      child: StudentsTable(
        order: _tableOrder,
        students: ordered,
        data: data,
        showContact: tab == _Tab.all,
        onOpen: (s) => showStudentDetails(context, s, data),
        layout: ref.watch(columnLayoutProvider(_columnsKey)),
        chosen: _chosen,
        onChoose: (s) => setState(() {
          final c = _chosen!;
          c.contains(s.id) ? c.remove(s.id) : c.add(s.id);
        }),
        stars: ref.watch(favouritesAvailableProvider),
        starred: ref.watch(favouriteRefsProvider(FavouriteKind.client)),
        // Already in the page's order (starred first when asked).
        starredFirst: _starredFirst,
      ),
    ),
  ];

  /// The students listed now, as an Excel workbook.
  Future<void> _download(
    StudentsData data,
    _Tab tab,
    List<Student> shown,
  ) async {
    final scope = tab == _Tab.mine ? 'My students' : 'All students';
    final what = [
      if (_finished) 'finished',
      ?_stage?.label,
      ?_status,
      ?_department,
      if (_contact != null) 'contact $_contact',
      if (_quiet) 'no update in $studentFollowUpDays days',
      if (_expiring) 'documents expiring soon',
      if (_search.text.trim().isNotEmpty) '“${_search.text.trim()}”',
    ];
    await deliverFile(
      context,
      dialogTitle: 'Save students as Excel',
      fileName:
          'students_${tab.name}_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx',
      extension: 'xlsx',
      bytes: studentsToExcel(
        shown,
        data,
        title: [
          'Students · $scope',
          if (what.isNotEmpty) what.join(', '),
        ].join(' · '),
      ),
    );
  }

  Future<void> _manage(StudentsData data) async {
    var synced = false;
    final saved = await showAppDialog<bool>(
      page: true,
      context: context,
      builder: (_) => _ManageDialog(data: data, onSynced: () => synced = true),
    );
    if (!mounted) return;
    if (saved == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: TrText('Students access saved')));
    }
    if (saved == true || synced) await _load();
  }
}

/// One of the counts; tapping it lists only those students.
class _StageTile extends StatelessWidget {
  const _StageTile({
    super.key,
    required this.label,
    required this.caption,
    required this.count,
    required this.selected,
    required this.onTap,
    this.warn = false,
  });

  final String label;
  final String caption;

  /// The count is something to act on (shown in the warning colour).
  final bool warn;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = context.clarity;
    // A cell of the grouped counts (phones): the group is the card.
    final flat = KpiGroupCell.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: selected
            ? 'Showing ${label.toLowerCase()} only: tap to show all'
            : '$caption: tap to list them',
        child: Material(
          color: selected
              ? c.selectedBg
              : flat
              ? Colors.transparent
              : scheme.surfaceContainerLow,
          shape: flat
              ? const RoundedRectangleBorder()
              : RoundedRectangleBorder(
                  side: BorderSide(
                    color: selected ? c.accent : scheme.outline,
                    width: selected ? 1.5 : 1,
                  ),
                  borderRadius: BorderRadius.circular(Dt.rLg),
                ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: Dt.textMuted(theme),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$count',
                    style: Dt.tab(theme.textTheme.headlineMedium!).copyWith(
                      fontWeight: FontWeight.w600,
                      color: warn ? c.warningFg : null,
                    ),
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
        ),
      ),
    );
  }
}

String _shortDate(DateTime t) =>
    DateFormat(t.year == DateTime.now().year ? 'd MMM' : 'd MMM y').format(t);

/// A student's tags: status, department and contact person, in Airtable's
/// colours.
List<Widget> _tags(
  Student s,
  StudentsData data, {
  required bool status,
  required bool contact,
  bool dense = true,
}) {
  (Color, Color) colour(String column, String value) =>
      AirtableTags.named(data.columnByName[column]?.choices[value], value);
  return [
    if (status && s.status.isNotEmpty)
      TagChip(s.status, colour(Student.statusColumn, s.status), dense: dense),
    if (s.department.isNotEmpty)
      TagChip(
        s.department,
        colour(Student.departmentColumn, s.department),
        dense: dense,
      ),
    if (contact && s.unassigned)
      TagChip(
        'No contact person',
        AirtableTags.named('grayLight2', ''),
        dense: dense,
      )
    else if (contact && !s.finished)
      TagChip(
        s.visa ? '${s.contactName} · visa' : s.contactName,
        colour(Student.contactColumn, s.poc),
        dense: dense,
      )
    else if (!contact && s.visa)
      StatusPill('Visa stage', tone: PillTone.accent),
  ];
}

/// One student in the list: name, tags, the latest step and latest note.
class _StudentRow extends StatelessWidget {
  const _StudentRow({
    super.key,
    required this.student,
    required this.data,
    required this.step,
    required this.showContact,
    required this.showStatus,
    required this.phone,
    required this.first,
    this.quiet = false,
    this.expiry,
    required this.today,
    required this.last,
    required this.onTap,
    this.selected,
    this.star,
    this.starred = false,
  });

  /// Phones say it beside the name; the star itself is on their page.
  final bool starred;

  /// The star that keeps them first (null: none, as while choosing).
  final Widget? star;

  /// Their soonest document expiring (within 30 days, or lately expired).
  final StudentDocument? expiry;
  final DateTime today;

  /// Chosen (while choosing students); null when not choosing.
  final bool? selected;

  final Student student;
  final StudentsData data;
  final (String, DateTime)? step;
  final bool showContact;
  final bool showStatus;
  final bool phone;

  /// No note in [studentFollowUpDays] days.
  final bool quiet;

  /// First / last row of its card: the top / bottom edge and corners.
  final bool first;
  final bool last;
  final VoidCallback onTap;

  /// Phones: who it is, one line about them (first what needs doing), and
  /// their status at the end unless they're listed under it.
  Widget _onPhone(BuildContext context) {
    final c = context.clarity;
    final s = student;
    final doc = expiry;
    return PhoneRecordRow(
      name: s.name,
      starred: starred,
      selected: selected,
      selectKey: ValueKey('student-select-${s.id}'),
      last: last,
      onTap: onTap,
      lineKey: doc != null
          ? ValueKey('student-expiry-${s.id}')
          : quiet
          ? ValueKey('student-quiet-${s.id}')
          : null,
      lineColor: doc != null
          ? (expiryTone(doc.level(today)) == PillTone.negative
                ? c.negativeFg
                : c.warningFg)
          : quiet
          ? c.warningFg
          : null,
      line: doc != null
          ? '${doc.name}: ${doc.when(today).replaceFirst('E', 'e')}'
          : quiet
          ? 'No update in $studentFollowUpDays days'
          : [
              if (step case final p?) '${p.$1} ${_shortDate(p.$2)}',
              if (s.department.isNotEmpty) s.department,
              if (showContact)
                s.unassigned ? 'No contact person' : s.contactName,
            ].join(' · '),
      end: !showStatus || s.status.isEmpty
          ? null
          : TagChip(
              s.status,
              AirtableTags.named(
                data.columnByName[Student.statusColumn]?.choices[s.status],
                s.status,
              ),
              dense: true,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (phone) return _onPhone(context);
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final scheme = theme.colorScheme;
    final s = student;
    // Tablets too: the one-line layout only fits a wide window.
    final narrow = MediaQuery.sizeOf(context).width < 1100;
    final tags = Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        ..._tags(s, data, status: showStatus, contact: showContact),
        if (quiet)
          StatusPill(
            'No update in $studentFollowUpDays days',
            key: ValueKey('student-quiet-${s.id}'),
            tone: PillTone.warning,
          ),
        if (expiry case final d?)
          StatusPill(
            '${d.name}: ${d.when(today).replaceFirst('E', 'e')}',
            key: ValueKey('student-expiry-${s.id}'),
            tone: expiryTone(d.level(today)),
          ),
      ],
    );
    final stepText = step == null ? '' : '${step!.$1} ${_shortDate(step!.$2)}';
    final note = s.latestNote.isEmpty
        ? null
        : MentionText(
            s.latestNote,
            maxLines: narrow ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          );
    final radius = BorderRadius.vertical(
      top: first ? const Radius.circular(Dt.rMd) : Radius.zero,
      bottom: last ? const Radius.circular(Dt.rMd) : Radius.zero,
    );
    final edge = BorderSide(color: scheme.outline);
    final chosen = selected ?? false;
    return Material(
      color: chosen ? context.clarity.accentSoft : scheme.surfaceContainerLow,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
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
          padding: EdgeInsets.fromLTRB(selected == null ? 20 : 10, 11, 20, 11),
          child: _withBox(
            context,
            narrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.name,
                              style: theme.textTheme.titleSmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (star != null) SizedBox(height: 22, child: star),
                        ],
                      ),
                      if (tags.children.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        tags,
                      ],
                      if (stepText.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.flag_outlined, size: 14, color: muted),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                stepText,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (note != null) ...[const SizedBox(height: 4), note],
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 210,
                        child: Text(
                          s.name,
                          style: theme.textTheme.titleSmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(width: 300, child: tags),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 170,
                        child: Text(
                          stepText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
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
      ),
    );
  }

  /// [child] with the box that chooses it, while choosing.
  Widget _withBox(BuildContext context, Widget child) {
    final on = selected;
    if (on == null) return child;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 32,
          height: 24,
          child: Checkbox(
            key: ValueKey('student-select-${student.id}'),
            value: on,
            visualDensity: VisualDensity.compact,
            onChanged: (_) => onTap(),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(child: child),
      ],
    );
  }
}

/// A name for the filters on now.
class _ViewNameDialog extends StatefulWidget {
  const _ViewNameDialog();

  @override
  State<_ViewNameDialog> createState() => _ViewNameDialogState();
}

class _ViewNameDialogState extends State<_ViewNameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final v = _name.text.trim();
    if (v.isNotEmpty) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    key: const ValueKey('students-view-dialog'),
    title: const TrText('Save this view'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'The tab, filters, search and sort on now, kept on this device '
            'under a name. Tap it to see them again.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.clarity.textMuted),
          ),
          const SizedBox(height: 12),
          AppField(
            'Name',
            child: TextField(
              key: const ValueKey('students-view-name'),
              controller: _name,
              autofocus: true,
              maxLength: 40,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                hintText: 'Visa stage, no update',
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      FilledButton(
        key: const ValueKey('students-view-name-save'),
        onPressed: _name.text.trim().isEmpty ? null : _save,
        child: const TrText('Save'),
      ),
    ],
  );
}

/// Everything about one student that the signed-in person may see.
Future<void> showStudentDetails(
  BuildContext context,
  Student s,
  StudentsData data,
) {
  noteViewed(
    ProviderScope.containerOf(context, listen: false),
    AppLink(LinkKind.student, s.id),
    s.name,
    subtitle: s.status.isEmpty ? 'Students' : s.status,
  );
  return showDetails<void>(
    context: context,
    builder: (_) => _StudentDialog(student: s, data: data),
  );
}

/// "12 names may be the same person", for whoever says so.
class _SamePersonBar extends ConsumerWidget {
  const _SamePersonBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(clientQuestionsProvider).value?.length ?? 0;
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Dt.s16),
      child: AppNote(
        key: const ValueKey('students-same-person'),
        icon: Icons.people_outline,
        title: n == 1
            ? 'Two names may be the same person'
            : '${n >= 40 ? '40 or more' : n} pairs of names may be the same '
                  'person',
        text: 'Say so once, and everything about them is on one page.',
        action: AppButton(
          'Look',
          key: const ValueKey('students-same-person-look'),
          size: ButtonSize.small,
          onPressed: () => showClientQuestions(context),
        ),
      ),
    );
  }
}

enum _Part { details, timeline, records }

class _StudentDialog extends ConsumerStatefulWidget {
  const _StudentDialog({required this.student, required this.data});
  final Student student;
  final StudentsData data;

  @override
  ConsumerState<_StudentDialog> createState() => _StudentDialogState();
}

class _StudentDialogState extends ConsumerState<_StudentDialog> {
  /// The whole notes (the list has only the latest entry of each).
  Map<String, String>? _notes;
  bool _notesFailed = false;

  /// The student and the list as they are now: changed here, they're read
  /// again.
  late Student _s = widget.student;
  late StudentsData _data = widget.data;

  /// What's being saved to Airtable: "status", "contact", "note", a step.
  String? _busy;

  /// Their documents and expiry dates (kept in the app); null while read.
  List<StudentDocument>? _docs;
  String? _docsError;

  /// Their details, everything by date, or every record in the tables.
  _Part _part = _Part.details;
  bool get _timeline => _part == _Part.timeline;

  /// Every payment of theirs, not only the first ten.
  bool _allPayments = false;

  List<StudentColumn> get _visible => [
    for (final col in _data.columns)
      if (!Student.basic.contains(col.name) &&
          (_s.full || _data.shared.contains(col.name)))
        col,
  ];

  bool get _hasNotes =>
      _visible.any((col) => col.isNotes && _s.text(col.name).isNotEmpty);

  /// Writes a change online, then reads the list again so the page
  /// and this window show it. Returns whether it worked.
  Future<bool> _save(
    String what,
    String done,
    Future<String?> Function(EditQueueNotifier) write,
  ) async {
    setState(() => _busy = what);
    final service = ref.read(studentsProvider);
    // (The window may be closed before the answer comes.)
    final cache = ref.read(studentsCacheProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final who = ref.read(currentUserProvider)?.id;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final String? notes;
      try {
        notes = await write(ref.read(editQueueProvider.notifier));
      } on EditWaiting {
        // Offline: kept on this device and sent when the connection is
        // back (shown under "Waiting to send" meanwhile).
        if (!mounted) return true;
        setState(() => _busy = null);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: TrText(
              'Saved on this device. It’s sent when you’re back online.',
            ),
            duration: Duration(seconds: 4),
          ),
        );
        return true;
      }
      // Saved from here on: a failed re-read mustn't say "Not saved", or
      // the note would be added twice when tried again.
      var refreshed = true;
      try {
        final data = await service.read(
          since: container.read(studentsCacheProvider),
          withFinished: _data.withFinished,
        );
        if (container.read(currentUserProvider)?.id != who) return true;
        cache.put(data);
        if (!mounted) return true;
        _data = data;
        _s = data.students.firstWhere((x) => x.id == _s.id, orElse: () => _s);
      } catch (_) {
        refreshed = false;
      }
      if (!mounted) return true;
      setState(() {
        if (notes != null) {
          _notes = {...?_notes, Student.notesColumn: notes};
        }
        _busy = null;
      });
      _docsWhenFull();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            refreshed ? done : '$done. Couldn’t refresh: reopen to see it.',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
      return true;
    } catch (e) {
      if (!mounted) {
        // Closed already: said at the bottom of the app.
        if (messenger != null && messenger.mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                '${_s.name}: not saved. ${describeStudentsError(e)}',
              ),
            ),
          );
        }
        return false;
      }
      setState(() => _busy = null);
      // Not awaited: the field and buttons are ready again behind it.
      unawaited(
        showAppDialog<void>(
          context: context,
          builder: (context) => AppDialog(
            key: const ValueKey('student-save-error'),
            title: const TrText('Not saved'),
            content: Text(describeStudentsError(e)),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const TrText('OK'),
              ),
            ],
          ),
        ),
      );
      return false;
    }
  }

  Future<void> _editStatus() async {
    final col = _data.columnByName[Student.statusColumn];
    if (col == null) return;
    final v = await pickStudentChoice(
      context,
      title: 'Status for ${_s.name}',
      column: col,
      current: _s.status,
      hint: 'Search statuses',
    );
    if (v == null || v == _s.status || !mounted) return;
    await _save(
      'status',
      'Status changed to $v',
      (q) => q.student(_s.id, name: _s.name, what: 'Status: $v', status: v),
    );
  }

  Future<void> _editContact() async {
    final col = _data.columnByName[Student.contactColumn];
    if (col == null) return;
    final v = await pickStudentChoice(
      context,
      title: 'Contact person for ${_s.name}',
      column: col,
      current: _s.poc,
      hint: 'Search people',
    );
    if (v == null || v == _s.poc || !mounted) return;
    await _save(
      'contact',
      'Contact person changed to $v',
      (q) => q.student(
        _s.id,
        name: _s.name,
        what: 'Contact person: $v',
        contact: v,
      ),
    );
  }

  Future<void> _editStep(StudentColumn step) async {
    final pick = await pickStepDay(
      context,
      step: step.name,
      current: _s.date(step.name),
    );
    if (pick == null || !mounted) return;
    final day = switch (pick) {
      StepDay(:final day) => day,
      StepCleared() => null,
    };
    await _save(
      step.name,
      day == null
          ? '${step.name} cleared'
          : '${step.name} set to ${DateFormat('d MMM y').format(day)}',
      (q) => q.student(
        _s.id,
        name: _s.name,
        what: day == null
            ? '${step.name} cleared'
            : '${step.name}: ${DateFormat('d MMM y').format(day)}',
        steps: {step.name: day},
      ),
    );
  }

  bool _docsLoading = false;

  Future<void> _loadDocs() async {
    if (_docsLoading) return;
    _docsLoading = true;
    setState(() => _docsError = null);
    try {
      final docs = await ref.read(studentDocumentsProvider).list(_s.id);
      if (mounted) setState(() => _docs = docs);
    } catch (e) {
      if (mounted) setState(() => _docsError = describeDocumentError(e));
    } finally {
      _docsLoading = false;
    }
  }

  /// Their documents, once the whole record can be seen (it may have
  /// been only the basics when this opened).
  void _docsWhenFull() {
    if (_s.full && _docs == null && _docsError == null) _loadDocs();
  }

  Future<void> _openDocument(StudentDocument d) async {
    final saved = await showStudentDocumentEditor(
      context,
      rec: _s.id,
      name: _s.name,
      doc: d,
    );
    if (saved != null && mounted) setState(() => _docs = saved);
  }

  @override
  void initState() {
    super.initState();
    _docsWhenFull();
    if (_s.full) OpenedNotes.client(_s.id);
    if (_hasNotes) _loadNotes();
    // Read again (after changes made offline were sent, say): shown here.
    ref.listenManual(studentsCacheProvider, (_, data) {
      if (data == null || !mounted || _busy != null) return;
      final now = data.students.where((x) => x.id == _s.id).firstOrNull;
      setState(() {
        _data = data;
        if (now != null) _s = now;
      });
      _docsWhenFull();
      if (_hasNotes) _loadNotes();
    });
  }

  Future<void> _loadNotes() async {
    setState(() => _notesFailed = false);
    try {
      final notes = await ref.read(studentsProvider).notes(widget.student.id);
      if (mounted) setState(() => _notes = notes);
    } catch (_) {
      if (mounted) setState(() => _notesFailed = true);
    }
  }

  Future<bool> _addNote(String note) => _save(
    'note',
    'Note added',
    (q) => q.student(_s.id, name: _s.name, what: 'Note', note: note),
  );

  /// Phones: the note is written over the page, above the keyboard.
  Future<void> _writeNote(String writer) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => KeyboardRoom(
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: StudentNoteComposer(
          writer: writer,
          autofocus: true,
          onAdd: (note) async {
            final ok = await _addNote(note);
            if (ok && sheet.mounted) Navigator.of(sheet).pop();
            return ok;
          },
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = _s;
    final data = _data;
    final page = PhonePageScope.here(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final phone = MediaQuery.sizeOf(context).width < 600;
    // Their contact person and whoever sees every student change them;
    // the admin and managers also change who looks after them.
    final canEdit = s.full;
    // Notes stay open; status, steps and who looks after them can be taken
    // away by an admin.
    final mayChange =
        canEdit && ref.watch(mayDoProvider(ActionRight.editStudents));
    final writer = (ref.watch(currentUserProvider)?.fullName ?? '')
        .trim()
        .split(' ')
        .first;
    final hasNotesColumn =
        data.columnByName[Student.notesColumn]?.isNotes ?? false;
    final checks = [
      for (final col in _visible)
        if (col.isCheck) col,
    ];
    final dates = [
      for (final col in _visible)
        if (col.isDate) col,
    ];
    final others = [
      for (final col in _visible)
        if (!col.isCheck &&
            !col.isDate &&
            !col.isNotes &&
            s.text(col.name).isNotEmpty)
          col,
    ];
    final notes = [
      for (final col in _visible)
        if (col.isNotes && s.text(col.name).isNotEmpty) col,
    ];
    final reached = dates.where((col) => s.date(col.name) != null).length;

    Widget field(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: LayoutBuilder(
        builder: (context, box) {
          final caption = Text(label, style: muted);
          if (box.maxWidth < 400) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [caption, const SizedBox(height: 4), value],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 150, child: caption),
              Expanded(child: value),
            ],
          );
        },
      ),
    );
    Widget heading(String text, [String? aside]) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Row(
        children: [
          Flexible(child: Text(text, style: theme.textTheme.titleSmall)),
          if (aside != null) ...[
            const SizedBox(width: 8),
            Flexible(child: Text(aside, style: muted)),
          ],
        ],
      ),
    );
    Widget left(Widget w) => Align(alignment: Alignment.centerLeft, child: w);
    (Color, Color) colour(String column, String value) =>
        AirtableTags.named(data.columnByName[column]?.choices[value], value);

    final todo = ref.watch(availableAppTabsProvider).contains(AppTab.todo);
    // (Signed-in accounts keep costs; without one there are none to see.)
    final costs =
        s.full &&
        ref.watch(currentUserProvider) != null &&
        ref.watch(availableAppTabsProvider).contains(AppTab.converter);
    final tables = ref.watch(availableAppTabsProvider).contains(AppTab.tables);
    void addTodo() => showQuickTodo(
      context,
      title: 'Follow up ${s.name} ',
      clientKey: studentClientKey(s.id),
      clientName: s.name,
    );
    // Payments whose payer or account has this student's name (or, less
    // sure, their surname): for those who see Revenue.
    ref.watch(dataVersionProvider);
    final seesMoney =
        ref.watch(seesRevenueProvider) &&
        ref.watch(availableAppTabsProvider).contains(AppTab.revenue);
    final payments = seesMoney
        ? ref
              .read(revenueRepositoryProvider)
              .paymentsForStudent(s.name, studentId: s.id)
        : const <(RevenueEntry, PaymentMatch)>[];
    final byName = [
      for (final (e, m) in payments)
        if (m != PaymentMatch.surname) e,
    ];
    final bySurname = [
      for (final (e, m) in payments)
        if (m == PaymentMatch.surname) e,
    ];
    final currency = ref.watch(currencyProvider);
    Widget paymentLine(RevenueEntry e) => InkWell(
      key: ValueKey('student-payment-${e.id}'),
      onTap: () => showPaymentDetails(context, e),
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: page ? 12 : 6),
        child: Row(
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(92),
              child: Text(DateFormat('d MMM y').format(e.date), style: muted),
            ),
            Expanded(
              child: Text(
                [if (e.purpose.isNotEmpty) e.purpose, e.note].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatMoney(e.amountCents, currency),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: e.isRefund ? theme.colorScheme.error : null,
              ),
            ),
          ],
        ),
      ),
    );

    // Their applications (by name, or linked by hand), for the timeline.
    final links = _timeline ? ref.watch(studentLinksProvider) : null;
    if (_timeline && links == null) {
      ref.read(studentLinksProvider.notifier).ensure();
    }
    final apps =
        _timeline &&
            ref.watch(availableAppTabsProvider).contains(AppTab.applications)
        ? applicationsForStudent(
            s,
            ref.read(applicationRepositoryProvider).all(),
            links,
          )
        : const <Application>[];

    // Your to-dos about this student, not done first.
    final linked = todo
        ? ([
            for (final t in ref.watch(todoListProvider))
              if (!t.archived &&
                  !t.team &&
                  t.clientKey == studentClientKey(s.id))
                t,
          ]..sort((a, b) => a.done == b.done ? 0 : (a.done ? 1 : -1)))
        : const <TodoItem>[];

    // (Without it, offline say, the page is as it was.)
    final file = s.full ? ref.watch(clientFileProvider(s.id)).value : null;

    return AppDialog(
      title: Row(
        children: [
          Expanded(child: Text(s.name)),
          StarButton(
            kind: FavouriteKind.client,
            id: s.id,
            what: s.name,
            size: 20,
            compact: false,
          ),
          CopyLinkButton(
            AppLink(LinkKind.student, s.id),
            what: 'this student',
            onShare: mayShareToChat(ref)
                ? () => shareToChat(context, studentCard(s))
                : null,
          ),
          if (s.full)
            AppIconButton(
              Icons.chat_outlined,
              key: const ValueKey('student-message'),
              name: 'Message them',
              onPressed: () =>
                  showMessageClient(context, student: s, data: data),
            ),
          if (costs && !page)
            AppIconButton(
              Icons.calculate_outlined,
              key: const ValueKey('student-costs'),
              name: 'Work out their costs',
              onPressed: () => workOutCostsFor(context, ref, s.name),
            ),
          if (tables && !page)
            AppIconButton(
              Icons.table_view_outlined,
              key: const ValueKey('student-records'),
              name: 'Find their records in Tables',
              onPressed: () => showGridFind(context, query: s.name),
            ),
          if (page && (costs || tables || s.full && data.recordOpens(s)))
            PhoneMoreMenu(
              key: const ValueKey('student-more'),
              items: [
                if (costs)
                  (
                    key: const ValueKey('student-costs'),
                    icon: Icons.calculate_outlined,
                    label: 'Work out their costs',
                    onTap: () => workOutCostsFor(context, ref, s.name),
                  ),
                if (tables)
                  (
                    key: const ValueKey('student-records'),
                    icon: Icons.table_view_outlined,
                    label: 'Find their records in Tables',
                    onTap: () => showGridFind(context, query: s.name),
                  ),
                if (s.full && data.recordOpens(s))
                  (
                    key: const ValueKey('student-airtable'),
                    icon: Icons.open_in_new,
                    label: data.recordLabel,
                    onTap: () => openStudentRecord(context, ref, s, data),
                  ),
              ],
            ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            key: const ValueKey('student-details'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // How far they are (docs/client-file.md).
              if (file?.path case final path?) ...[
                ClientPathCard(path, contact: file!.contact),
                const SizedBox(height: Dt.s12),
              ],
              // Details, or everything about them by date.
              if (s.full)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: UnderlineTabs<_Part>(
                    key: const ValueKey('student-view'),
                    tabs: [
                      const (_Part.details, 'Details'),
                      const (_Part.timeline, 'Timeline'),
                      if (file?.client != null)
                        const (_Part.records, 'All records'),
                    ],
                    badges: {
                      if (file != null && file.records.isNotEmpty)
                        _Part.records: (
                          '${file.records.length}',
                          file.asks.isNotEmpty,
                        ),
                    },
                    selected: _part,
                    onChanged: (v) => setState(() => _part = v),
                  ),
                ),
              if (_part == _Part.records && s.full)
                ClientRecordsSection(rec: s.id, name: s.name)
              else if (_timeline && s.full)
                ClientTimeline(
                  key: ValueKey('client-timeline-${s.id}'),
                  student: s,
                  notes:
                      _notes?[Student.notesColumn] ??
                      s.text(Student.notesColumn),
                  steps: dates,
                  payments: byName,
                  applications: apps,
                  documents: _docs ?? const [],
                  onEditStep: mayChange ? _editStep : null,
                  onOpenDocument: _openDocument,
                  onOpenApplication: (a) =>
                      showApplicationDetails(context, ref, a),
                )
              else ...[
                // Changes made offline, not sent yet.
                QueuedEditsBox(area: EditArea.students, target: s.id),
                field(
                  'Status',
                  left(
                    EditableTag(
                      key: const ValueKey('student-status-edit'),
                      tooltip: 'Change the status',
                      busy: _busy == 'status',
                      onEdit:
                          mayChange &&
                              (data
                                      .columnByName[Student.statusColumn]
                                      ?.choices
                                      .isNotEmpty ??
                                  false)
                          ? _editStatus
                          : null,
                      child: s.status.isEmpty
                          ? const Text('—')
                          : TagChip(
                              s.status,
                              colour(Student.statusColumn, s.status),
                              wrap: true,
                            ),
                    ),
                  ),
                ),
                field(
                  'Department',
                  left(
                    s.department.isEmpty
                        ? const Text('—')
                        : TagChip(
                            s.department,
                            colour(Student.departmentColumn, s.department),
                            wrap: true,
                          ),
                  ),
                ),
                field(
                  'Contact person',
                  left(
                    EditableTag(
                      key: const ValueKey('student-contact-edit'),
                      tooltip: 'Change who looks after them',
                      busy: _busy == 'contact',
                      onEdit:
                          data.manages &&
                              mayChange &&
                              (data
                                      .columnByName[Student.contactColumn]
                                      ?.choices
                                      .isNotEmpty ??
                                  false)
                          ? _editContact
                          : null,
                      child: s.unassigned
                          ? const TrText('No contact person yet')
                          : s.finished
                          ? const TrText('No further tracking needed')
                          : Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TagChip(
                                  s.contactName,
                                  colour(Student.contactColumn, s.poc),
                                ),
                                if (s.visa)
                                  const StatusPill(
                                    'Visa stage',
                                    tone: PillTone.accent,
                                  ),
                              ],
                            ),
                    ),
                  ),
                ),
                if (!s.full) ...[
                  const SizedBox(height: 8),
                  Container(
                    key: const ValueKey('student-limited'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.noticeBg,
                      border: Border.all(color: c.noticeBorder),
                      borderRadius: BorderRadius.circular(Dt.rMd),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.lock_outline, size: 16, color: c.noticeFg),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TrText(
                            'You see the basics. Everything else is for their '
                            'contact person, managers, and anyone an admin or '
                            'manager allows.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.noticeFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (dates.isNotEmpty) ...[
                  heading('Progress', '$reached of ${dates.length} steps'),
                  StudentTimeline(
                    student: s,
                    steps: dates,
                    busyStep: _busy,
                    onEdit: mayChange ? _editStep : null,
                  ),
                ],
                // The day to call them again (kept in the app).
                if (s.full) ClientFollowUpSection(rec: s.id, name: s.name),
                // Passport, visa… and when each expires (kept in the app).
                if (s.full)
                  StudentDocumentsSection(
                    rec: s.id,
                    name: s.name,
                    docs: _docs,
                    error: _docsError,
                    onRetry: _loadDocs,
                    onChanged: (docs) => setState(() => _docs = docs),
                  ),
                if (checks.isNotEmpty) ...[
                  heading(
                    'Checklist',
                    '${checks.where((col) => s.checked(col.name)).length} of '
                        '${checks.length} done',
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final col in checks)
                        SizedBox(
                          key: ValueKey('check-${col.name}'),
                          width: phone ? 140 : 168,
                          child: Row(
                            children: [
                              Icon(
                                s.checked(col.name)
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                size: 16,
                                color: s.checked(col.name)
                                    ? c.positiveFg
                                    : c.textMuted,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  col.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: s.checked(col.name)
                                      ? theme.textTheme.bodyMedium
                                      : theme.textTheme.bodyMedium?.copyWith(
                                          color: c.textMuted,
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
                if (others.isNotEmpty) ...[
                  heading('More'),
                  for (final col in others)
                    field(
                      col.name,
                      col.choices.isNotEmpty
                          ? left(
                              TagChip(
                                s.text(col.name),
                                AirtableTags.named(
                                  col.choices[s.text(col.name)],
                                  s.text(col.name),
                                ),
                                wrap: true,
                              ),
                            )
                          : Text(s.text(col.name)),
                    ),
                ],
                // The same person in Applications (by name).
                StudentApplicationsSection(
                  studentName: s.name,
                  student: s,
                  onOpen: (a) => showApplicationDetails(context, ref, a),
                ),
                // Their folder in the office Google Drive.
                if (ref.watch(driveStatusProvider).value?.ready ?? false)
                  StudentDriveFiles(rec: s.id, name: s.name),
                if (seesMoney) ...[
                  heading(
                    'Payments',
                    byName.isEmpty
                        ? null
                        : '${formatMoney(byName.fold<int>(0, (t, e) => t + e.amountCents), currency)} '
                              'in ${byName.length} '
                              '${byName.length == 1 ? 'payment' : 'payments'}',
                  ),
                  if (byName.isEmpty)
                    TrText(
                      'No payment was put on them, or has this name as the payer or '
                      'account.',
                      style: muted,
                    ),
                  for (final e in _allPayments ? byName : byName.take(10))
                    paymentLine(e),
                  if (!_allPayments && byName.length > 10)
                    left(
                      TextButton(
                        key: const ValueKey('student-payments-all'),
                        onPressed: () => setState(() => _allPayments = true),
                        child: Text('Show all ${byName.length}'),
                      ),
                    ),
                  if (bySurname.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    TrText(
                      'Same surname, perhaps a parent:',
                      key: const ValueKey('student-payments-surname'),
                      style: theme.textTheme.labelMedium,
                    ),
                    const SizedBox(height: 4),
                    for (final e in bySurname.take(5)) paymentLine(e),
                    if (bySurname.length > 5)
                      Text('and ${bySurname.length - 5} more', style: muted),
                  ],
                ],
                if (linked.isNotEmpty) ...[
                  heading('Your to-dos'),
                  for (final t in linked)
                    Padding(
                      key: ValueKey('student-todo-${t.id}'),
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Icon(
                            t.done
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            size: 16,
                            color: t.done
                                ? Dt.statusGreen(theme.brightness)
                                : c.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t.title,
                              style: t.done
                                  ? muted?.copyWith(
                                      decoration: TextDecoration.lineThrough,
                                    )
                                  : null,
                            ),
                          ),
                          if (!t.done && (t.due ?? t.planned) != null)
                            Text(
                              todoDayLabel((t.due ?? t.planned)!),
                              style: muted,
                            ),
                        ],
                      ),
                    ),
                ],
                // Notes: a dated line added here goes to the top of them.
                if (canEdit &&
                    !page &&
                    hasNotesColumn &&
                    !notes.any((col) => col.name == Student.notesColumn)) ...[
                  heading(Student.notesColumn),
                  StudentNoteComposer(writer: writer, onAdd: _addNote),
                ],
                for (final col in notes) ...[
                  heading(col.name),
                  if (canEdit && !page && col.name == Student.notesColumn) ...[
                    StudentNoteComposer(writer: writer, onAdd: _addNote),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(Dt.rMd),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        selectableMentions(
                          context,
                          _notes?[col.name] ?? s.text(col.name),
                          key: ValueKey('student-notes-${col.name}'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.5,
                          ),
                        ),
                        if (_notes == null && !_notesFailed) ...[
                          const SizedBox(height: 8),
                          const Skeleton(lines: 1),
                        ],
                        if (_notesFailed)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const ValueKey('student-notes-retry'),
                              onPressed: _loadNotes,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const TrText(
                                'Only the latest entry: load the rest',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (page) ...[
          if (todo)
            OutlinedButton(
              key: const ValueKey('student-todo'),
              onPressed: addTodo,
              child: const TrText('Add to-do'),
            ),
          if (canEdit && hasNotesColumn)
            FilledButton(
              key: const ValueKey('student-add-note'),
              onPressed: _busy == null ? () => _writeNote(writer) : null,
              child: const TrText('Add note'),
            ),
        ] else ...[
          if (s.full && data.recordOpens(s))
            TextButton.icon(
              key: const ValueKey('student-airtable'),
              onPressed: () => openStudentRecord(context, ref, s, data),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(data.recordLabel),
            ),
          if (todo)
            TextButton.icon(
              key: const ValueKey('student-todo'),
              onPressed: addTodo,
              icon: const Icon(Icons.add_task, size: 16),
              label: const TrText('Add to my to-do'),
            ),
        ],
        DismissButton('Close', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}

/// The admin and managers: which columns everyone sees, who sees every
/// student, and which account each contact name means.
class _ManageDialog extends ConsumerStatefulWidget {
  const _ManageDialog({required this.data, required this.onSynced});
  final StudentsData data;

  /// Changes were checked for here: the page reads the list again after,
  /// whether or not anything else is saved.
  final VoidCallback onSynced;

  @override
  ConsumerState<_ManageDialog> createState() => _ManageDialogState();
}

class _ManageDialogState extends ConsumerState<_ManageDialog> {
  late final Set<String> _shared = {...widget.data.shared};
  StudentsAccess? _access;
  final Map<int, bool> _seesAll = {};

  /// Contact name -> user id, null (nobody) or "auto"; only those changed.
  final Map<String, Object?> _contacts = {};
  bool _busy = false;
  String? _error;
  String? _syncNote;

  @override
  void initState() {
    super.initState();
    _loadAccess();
  }

  Future<void> _loadAccess() async {
    setState(() => _error = null);
    try {
      final access = await ref.read(studentsProvider).access();
      if (!mounted) return;
      setState(() {
        _access = access;
        for (final p in access.people) {
          _seesAll[p.id] = p.seesAll;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeStudentsError(e));
    }
  }

  Future<void> _save() async {
    final access = _access;
    if (access == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final changedPeople = {
        for (final p in access.people)
          if (_seesAll[p.id] != p.seesAll) p.id: _seesAll[p.id]!,
      };
      await ref
          .read(studentsProvider)
          .saveSettings(
            shared: _shared,
            seesAll: changedPeople,
            contacts: _contacts,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeStudentsError(e);
        });
      }
    }
  }

  Future<void> _sync() async {
    setState(() {
      _busy = true;
      _syncNote = null;
    });
    String note;
    try {
      note = await ref.read(studentsProvider).syncNow();
      widget.onSynced();
    } catch (e) {
      note = describeStudentsError(e);
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _syncNote = note;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final data = widget.data;
    final access = _access;
    Widget heading(String title, String help) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 2),
          Text(help, style: muted),
        ],
      ),
    );
    final optional = [
      for (final col in data.columns)
        if (!Student.basic.contains(col.name)) col,
    ];
    final contacts = [
      for (final ct in access?.contacts ?? const <StudentContact>[])
        if (!ct.name.toUpperCase().startsWith('NO FURTHER TRACKING') &&
            ct.name.toLowerCase() != 'unassigned')
          ct,
    ];
    final people = access?.people ?? const <StudentViewer>[];
    final calls = access?.callsThisMonth ?? data.callsThisMonth;
    return AppDialog(
      title: const TrText('Who sees what'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Everyone sees each student’s name, status, department and '
                'contact person. Their contact person sees everything about '
                'them, and so do admins, directors and managers.',
                style: muted,
              ),
              heading(
                'Columns everyone sees',
                'Ticked columns show for every student, to everyone.',
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final col in optional)
                    FilterChip(
                      key: ValueKey('share-${col.name}'),
                      label: Text(col.name),
                      selected: _shared.contains(col.name),
                      onSelected: _busy
                          ? null
                          : (v) => setState(
                              () => v
                                  ? _shared.add(col.name)
                                  : _shared.remove(col.name),
                            ),
                    ),
                ],
              ),
              if (access == null && _error == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: AppLoading(),
                ),
              if (access != null) ...[
                heading(
                  'People who see every student',
                  'Everything about every student, like a manager.',
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in people)
                      FilterChip(
                        key: ValueKey('sees-all-${p.id}'),
                        label: Text(p.always ? '${p.name} · always' : p.name),
                        selected: p.always || (_seesAll[p.id] ?? false),
                        onSelected: _busy || p.always
                            ? null
                            : (v) => setState(() => _seesAll[p.id] = v),
                      ),
                  ],
                ),
              ],
              if (contacts.isNotEmpty) ...[
                heading(
                  'Contact names',
                  'The contact person (POC) and whose account it '
                      'is. Names are matched by first name; change any that '
                      'are wrong.',
                ),
                for (final ct in contacts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${ct.name} (${ct.students})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 220,
                          child: AppSelect<Object?>(
                            key: ValueKey('contact-${ct.name}'),
                            value: _contacts.containsKey(ct.name)
                                ? _contacts[ct.name]
                                : ct.byHand
                                ? ct.userId
                                : 'auto',
                            isExpanded: true,
                            decoration: const InputDecoration(isDense: true),
                            items: [
                              DropdownMenuItem<Object?>(
                                value: 'auto',
                                child: Text(
                                  ct.byHand
                                      ? 'Match by name'
                                      : 'By name: ${people.where((p) => p.id == ct.userId).firstOrNull?.name ?? 'nobody'}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const DropdownMenuItem<Object?>(
                                value: null,
                                child: TrText('Nobody'),
                              ),
                              for (final p in people)
                                DropdownMenuItem<Object?>(
                                  value: p.id,
                                  child: Text(
                                    p.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _contacts[ct.name] = v),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (data.ownTable)
                heading(
                  'Where the students come from',
                  'The app’s own table, on the Tables page. A change made '
                      'there shows here within a few minutes.',
                )
              else if (data.tableId != null)
                heading(
                  'Where the students come from',
                  'The table on the Tables page, kept in step with Airtable. '
                      'A change made in either shows here within a few '
                      'minutes.',
                )
              else
                heading(
                  'Reading from Airtable',
                  'Read every 5 minutes, 8 am to 7 pm, Monday to Saturday, '
                      'and in full early every Monday. It stops at 65,000 of '
                      'the month’s 100,000 Airtable calls so Applications '
                      'keeps the rest.',
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('students-sync'),
                    onPressed: _busy ? null : _sync,
                    icon: const Icon(Icons.sync, size: 16),
                    label: const TrText('Check for changes now'),
                  ),
                  if (_syncNote != null)
                    Text(
                      _syncNote!,
                      key: const ValueKey('students-sync-note'),
                      style: muted,
                    ),
                ],
              ),
              if (calls != null && !data.ownTable) ...[
                const SizedBox(height: 8),
                Text(
                  '${NumberFormat.decimalPattern('en').format(calls)} of '
                  '100,000 Airtable calls used this month (Students '
                  'and Applications together).',
                  key: const ValueKey('students-calls'),
                  style: muted,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
                if (access == null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _loadAccess,
                      child: const TrText('Try again'),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton(
          key: const ValueKey('students-manage-save'),
          onPressed: _busy || access == null ? null : _save,
          child: WorkingWords(_busy, const TrText('Save')),
        ),
      ],
    );
  }
}
