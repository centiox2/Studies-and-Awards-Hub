import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/airtable_tags.dart';
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/chart_tip.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart' show Skeleton, showAppDialog;
import '../../widgets/panels.dart';
import '../../widgets/parts/search_field.dart';
import '../../l10n/words.dart';
import '../students/students_screen.dart' show showStudentDetails;

// Pieces the Quick view, the list, the table, the details and Student
// tracker share, so an application looks the same wherever it is shown.

/// How long an offer letter has been awaited, in the same words and colour
/// everywhere: amber past a week, red past three.
class OfferWaitPill extends StatelessWidget {
  const OfferWaitPill(this.days, {super.key});

  final int days;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Waiting $days days for an offer letter',
    child: StatusPill(
      'Offer: $days days',
      tone: days > 21 ? PillTone.negative : PillTone.warning,
    ),
  );
}

/// An application's tags, always in the same order and size: the offer
/// wait (when overdue), the status (when asked), school, country and who
/// handles it.
class ApplicationTags extends StatelessWidget {
  const ApplicationTags(
    this.app, {
    super.key,
    this.status = false,
    this.country = true,
    this.offerWait = true,
  });

  final Application app;
  final bool status;
  final bool country;

  /// False where the wait is already shown beside it.
  final bool offerWait;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final wait = offerWait && app.offerOverdue(now)
        ? app.offerWaitDays(now)
        : null;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (wait != null) OfferWaitPill(wait),
        if (status && app.status.isNotEmpty)
          TagChip(app.status, AirtableTags.status(app.status), dense: true),
        if (app.rto.isNotEmpty)
          TagChip(app.rto, AirtableTags.rto(app.rto), dense: true),
        if (country && app.country.isNotEmpty)
          TagChip(app.country, AirtableTags.country(app.country), dense: true),
        if (app.assignee.isNotEmpty)
          TagChip(
            app.assignee,
            AirtableTags.assignee(app.assignee),
            dense: true,
          ),
      ],
    );
  }
}

/// A student's name as every view shows it.
TextStyle? applicationNameStyle(ThemeData theme) => theme.textTheme.titleSmall;

// ---- Time to offer and COE, by institution -----------------------------

/// How long one institution takes: from application to offer letter, and
/// from offer letter to COE, over the applications that have both dates.
class InstitutionTimeline {
  const InstitutionTimeline({
    required this.rto,
    required this.offers,
    required this.daysToOffer,
    required this.coes,
    required this.daysToCoe,
    required this.waiting,
  });

  final String rto;

  /// Applications with both an application and an offer date.
  final int offers;

  /// Average days from application to offer (null: none to go on).
  final double? daysToOffer;

  /// Applications with both an offer and a COE date.
  final int coes;
  final double? daysToCoe;

  /// Submitted, in progress and still waiting for the offer.
  final int waiting;
}

/// Each institution's timeline, the busiest first. Dates out of order (an
/// offer before the application) are typing slips and are left out.
List<InstitutionTimeline> institutionTimelines(
  List<Application> apps, {
  DateTime? today,
}) {
  final now = today ?? DateTime.now();
  final toOffer = <String, List<int>>{};
  final toCoe = <String, List<int>>{};
  final waiting = <String, int>{};
  int days(DateTime a, DateTime b) =>
      midnightOf(b).difference(midnightOf(a)).inDays;
  for (final a in apps) {
    final rto = a.rto.trim();
    if (rto.isEmpty) continue;
    if (a.appDate != null &&
        a.offerDate != null &&
        !a.offerDate!.isBefore(a.appDate!)) {
      (toOffer[rto] ??= []).add(days(a.appDate!, a.offerDate!));
    }
    if (a.offerDate != null &&
        a.coeDate != null &&
        !a.coeDate!.isBefore(a.offerDate!)) {
      (toCoe[rto] ??= []).add(days(a.offerDate!, a.coeDate!));
    }
    if (a.offerWaitDays(now) != null) {
      waiting[rto] = (waiting[rto] ?? 0) + 1;
    }
  }
  double? avg(List<int>? xs) =>
      xs == null || xs.isEmpty ? null : xs.reduce((x, y) => x + y) / xs.length;
  final rtos = {...toOffer.keys, ...toCoe.keys};
  return [
    for (final r in rtos)
      InstitutionTimeline(
        rto: r,
        offers: toOffer[r]?.length ?? 0,
        daysToOffer: avg(toOffer[r]),
        coes: toCoe[r]?.length ?? 0,
        daysToCoe: avg(toCoe[r]),
        waiting: waiting[r] ?? 0,
      ),
  ]..sort((x, y) {
    final n = (y.offers + y.coes).compareTo(x.offers + x.coes);
    return n != 0 ? n : x.rto.toLowerCase().compareTo(y.rto.toLowerCase());
  });
}

/// The Quick view card: days to offer and to COE per institution.
class InstitutionTimelinePanel extends StatefulWidget {
  const InstitutionTimelinePanel({super.key, required this.apps});

  final List<Application> apps;

  @override
  State<InstitutionTimelinePanel> createState() =>
      _InstitutionTimelinePanelState();
}

class _InstitutionTimelinePanelState extends State<InstitutionTimelinePanel> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final rows = institutionTimelines(widget.apps);
    final shown = _all ? rows : rows.take(6).toList();
    String d(double? v) => v == null ? '–' : '${v.round()}';
    final head = theme.textTheme.labelSmall?.copyWith(color: muted);
    final num = Dt.tab(theme.textTheme.bodyMedium!);
    return AppPanel(
      key: const ValueKey('institution-timeline'),
      title: 'Time to offer and COE',
      icon: Icons.timelapse_outlined,
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: rows.isEmpty
            ? Text(
                'Shows once applications have their offer letter dates.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Average days, by institution',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Expanded(child: SizedBox()),
                      SizedBox(
                        width: 64,
                        child: Text(
                          'To offer',
                          textAlign: TextAlign.right,
                          style: head,
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: Text(
                          'To COE',
                          textAlign: TextAlign.right,
                          style: head,
                        ),
                      ),
                    ],
                  ),
                  for (final r in shown)
                    ChartTip(
                      key: ValueKey('timeline-${r.rto}'),
                      message: [
                        if (r.offers > 0)
                          'Offer: ${r.daysToOffer!.round()} days on average '
                              'over ${r.offers} '
                              '${r.offers == 1 ? 'application' : 'applications'}',
                        if (r.coes > 0)
                          'COE: ${r.daysToCoe!.round()} days after the offer, '
                              'over ${r.coes}',
                        if (r.waiting > 0) '${r.waiting} waiting for an offer',
                      ].join('\n'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TagChip(
                                  r.rto,
                                  AirtableTags.rto(r.rto),
                                  dense: true,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 64,
                              child: Text(
                                d(r.daysToOffer),
                                textAlign: TextAlign.right,
                                style: num,
                              ),
                            ),
                            SizedBox(
                              width: 64,
                              child: Text(
                                d(r.daysToCoe),
                                textAlign: TextAlign.right,
                                style: num,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (rows.length > 6)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const ValueKey('timeline-all'),
                        onPressed: () => setState(() => _all = !_all),
                        child: Text(
                          _all ? 'Show fewer' : 'Show all ${rows.length}',
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

// ---- Applications and Student tracker: the same person -----------------

String _nameKey(String s) =>
    (s
            .toLowerCase()
            .replaceAll(RegExp(r'#\d+'), ' ')
            .replaceAll(RegExp(r'[^a-z\s]'), ' ')
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .toList()
          ..sort())
        .join(' ');

final _appNames = Expando<String>();
String _appName(Application a) => _appNames[a] ??= _nameKey(a.student);

/// The students of a list by [_nameKey], worked out once per list: the
/// Conversion card asks for hundreds of applications at a time.
final _byName = Expando<Map<String, List<Student>>>();
Map<String, List<Student>> _studentsByName(List<Student> students) =>
    _byName[students] ??= () {
      final found = <String, List<Student>>{};
      for (final s in students) {
        final name = _nameKey(s.name);
        // (One word alone is too little to go on: [sameStudentName].)
        if (name.contains(' ')) (found[name] ??= []).add(s);
      }
      return found;
    }();

/// The students [app] is for: the one linked by hand, none when the
/// same-name student was marked as not theirs, else those with the same
/// name.
List<Student> studentsForApplication(
  Application app,
  List<Student> students,
  Map<String, String?>? links,
) {
  if (links != null && links.containsKey(app.key)) {
    final id = links[app.key];
    return [
      for (final s in students)
        if (s.id == id) s,
    ];
  }
  return [...?_studentsByName(students)[_appName(app)]];
}

/// A student's applications: linked by hand, or with the same name and not
/// linked elsewhere.
List<Application> applicationsForStudent(
  Student s,
  Iterable<Application> apps,
  Map<String, String?>? links,
) {
  final name = _nameKey(s.name);
  final named = name.contains(' ');
  return [
    for (final a in apps)
      if (links != null && links.containsKey(a.key)
          ? links[a.key] == s.id
          : named && _appName(a) == name)
        a,
  ];
}

/// The same person in Applications and Student tracker: the same name
/// words in any order, ignoring case, dots and extra spaces ("Kamau
/// Wanjiru" is "wanjiru  kamau"). One word alone is too little to go on.
bool sameStudentName(String a, String b) {
  final x = _nameKey(a);
  return x.contains(' ') && x == _nameKey(b);
}

/// In an application's details: the same person in Student tracker, with
/// their stage and contact person. Loads Student tracker when needed.
class StudentLinkSection extends ConsumerStatefulWidget {
  const StudentLinkSection({super.key, required this.app});

  final Application app;

  @override
  ConsumerState<StudentLinkSection> createState() => _StudentLinkSectionState();
}

class _StudentLinkSectionState extends ConsumerState<StudentLinkSection> {
  bool _failed = false;

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(availableAppTabsProvider).contains(AppTab.students)) {
      if (ref.read(studentsCacheProvider) == null) _load();
      ref.read(studentLinksProvider.notifier).ensure();
    }
  }

  Future<void> _link(String? id, {bool clear = false}) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(studentLinksProvider.notifier)
          .set(widget.app.key, id, clear: clear);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            clear
                ? 'Matched by name again'
                : id == null
                ? 'Not linked to that student'
                : 'Linked to the student',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(describeStudentsError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick(StudentsData data) async {
    final s = await showAppDialog<Student>(
      page: true,
      context: context,
      builder: (_) =>
          _StudentPickDialog(students: data.students, hint: widget.app.student),
    );
    if (s != null && mounted) await _link(s.id);
  }

  /// [finished]: those not followed up any more as well.
  Future<void> _load({bool finished = false}) async {
    if (_failed || finished) {
      setState(() {
        _failed = false;
        _busy = finished;
      });
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final before = ref.read(studentsCacheProvider);
      final data = await ref
          .read(studentsProvider)
          .read(since: before, withFinished: finished);
      if (!mounted) return;
      ref.read(studentsCacheProvider.notifier).put(data);
    } catch (e) {
      if (!mounted) return;
      if (finished) {
        messenger?.showSnackBar(
          SnackBar(content: Text(describeStudentsError(e))),
        );
      } else {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && finished) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(availableAppTabsProvider).contains(AppTab.students)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final data = ref.watch(studentsCacheProvider);
    final Widget body;
    if (data == null) {
      body = _failed
          ? Row(
              children: [
                Expanded(
                  child: TrText('Couldn’t load the students.', style: muted),
                ),
                TextButton(
                  key: const ValueKey('app-student-retry'),
                  onPressed: _load,
                  child: const TrText('Try again'),
                ),
              ],
            )
          : const Skeleton(lines: 2);
    } else {
      final links = ref.watch(studentLinksProvider);
      final byHand = links?.containsKey(widget.app.key) ?? false;
      final found = studentsForApplication(widget.app, data.students, links);
      final actions = Wrap(
        spacing: 4,
        children: [
          TextButton.icon(
            key: const ValueKey('app-student-pick'),
            onPressed: _busy ? null : () => _pick(data),
            icon: const Icon(Icons.link, size: 16),
            label: Text(found.isEmpty ? 'Link a student…' : 'Link another…'),
          ),
          if (!byHand && found.isNotEmpty)
            TextButton.icon(
              key: const ValueKey('app-student-unlink'),
              onPressed: _busy ? null : () => _link(null),
              icon: const Icon(Icons.link_off, size: 16),
              label: const Text('Not this student'),
            ),
          if (byHand)
            TextButton.icon(
              key: const ValueKey('app-student-reset'),
              onPressed: _busy ? null : () => _link(null, clear: true),
              icon: const Icon(Icons.restart_alt, size: 16),
              label: const Text('Match by name'),
            ),
        ],
      );
      body = found.isEmpty
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  byHand
                      ? 'Not linked to a student.'
                      : 'No student with this name in Students.',
                  style: muted,
                ),
                actions,
                // (Linked or named the same, but finished: those are only
                // read when asked for.)
                if (!data.withFinished && data.finished > 0)
                  TextButton.icon(
                    key: const ValueKey('app-student-finished'),
                    onPressed: _busy ? null : () => _load(finished: true),
                    icon: const Icon(Icons.manage_search, size: 16),
                    label: const TrText('Look among finished students'),
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in found)
                  InkWell(
                    key: ValueKey('app-student-${s.id}'),
                    onTap: () => showStudentDetails(context, s, data),
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              [
                                s.name,
                                if (s.status.trim().isNotEmpty) s.status.trim(),
                                if (s.poc.trim().isNotEmpty) s.poc,
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (byHand)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Tooltip(
                                message: 'Linked by hand',
                                child: Icon(
                                  Icons.link,
                                  key: const ValueKey('app-student-by-hand'),
                                  size: 16,
                                  color: Dt.textMuted(theme),
                                ),
                              ),
                            ),
                          const Icon(Icons.chevron_right, size: 18),
                        ],
                      ),
                    ),
                  ),
                actions,
              ],
            );
    }
    return Padding(
      key: const ValueKey('app-student-link'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('In Students', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          body,
        ],
      ),
    );
  }
}

/// On a student's page in Student tracker: their applications, with the
/// status and school. Tap one for its details.
class StudentApplicationsSection extends ConsumerWidget {
  const StudentApplicationsSection({
    super.key,
    required this.studentName,
    required this.onOpen,
    this.student,
  });

  final String studentName;

  /// The student (their links made by hand count too).
  final Student? student;
  final void Function(Application) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(availableAppTabsProvider).contains(AppTab.applications)) {
      return const SizedBox.shrink();
    }
    ref.watch(dataVersionProvider);
    final links = ref.watch(studentLinksProvider);
    if (links == null) ref.read(studentLinksProvider.notifier).ensure();
    final all = ref.read(applicationRepositoryProvider).all();
    final apps = student != null
        ? applicationsForStudent(student!, all, links)
        : [
            for (final a in all)
              if (sameStudentName(a.student, studentName)) a,
          ];
    if (apps.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('student-applications'),
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            apps.length == 1 ? 'Application' : 'Applications',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          for (final a in apps)
            InkWell(
              key: ValueKey('student-application-${a.key}'),
              onTap: () => onOpen(a),
              borderRadius: BorderRadius.circular(Dt.rSm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(child: ApplicationTags(a, status: true)),
                    const Icon(Icons.chevron_right, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A student chosen from Student tracker, searched by name.
class _StudentPickDialog extends StatefulWidget {
  const _StudentPickDialog({required this.students, required this.hint});
  final List<Student> students;

  /// The application's name, to start the search from its surname.
  final String hint;

  @override
  State<_StudentPickDialog> createState() => _StudentPickDialogState();
}

class _StudentPickDialogState extends State<_StudentPickDialog> {
  late final _search = TextEditingController(
    text: widget.hint.trim().split(RegExp(r'\s+')).last,
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final words = _search.text
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    final shown = [
      for (final s in widget.students)
        if (words.every(s.name.toLowerCase().contains)) s,
    ].take(60).toList();
    return AppDialog(
      key: const ValueKey('student-pick-dialog'),
      title: const Text('Link to a student'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchField(
              key: const ValueKey('student-pick-search'),
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              hint: 'Student name',
              // Enter chooses the only one left.
              onSubmitted: (_) {
                if (shown.length == 1) Navigator.pop(context, shown.single);
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'No student matches.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final s = shown[i];
                        return ListTile(
                          key: ValueKey('student-pick-${s.id}'),
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(Dt.rSm),
                          ),
                          title: Text(s.name),
                          subtitle: Text(
                            [
                              if (s.status.isNotEmpty) s.status,
                              if (!s.unassigned) s.poc,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.pop(context, s),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
      ],
    );
  }
}
