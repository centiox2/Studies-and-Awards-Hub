import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/drive_service.dart';
import '../../services/student_documents.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../drive/drive_files.dart' show driveIcon, openDriveFile;
import '../revenue/payment_links.dart' show openLinkedTask;
import 'student_documents_section.dart' show expiryTone;
import '../../l10n/words.dart';

/// What a line of a client's timeline is.
enum TimelineKind {
  note('Notes', Icons.notes),
  step('Steps', Icons.flag_outlined),
  task('Tasks', Icons.task_alt),
  payment('Payments', Icons.payments_outlined),
  file('Files', Icons.insert_drive_file_outlined),
  application('Applications', Icons.school_outlined),
  document('Documents', Icons.event_busy_outlined);

  const TimelineKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// One thing about a client, on a day.
class TimelineEntry {
  const TimelineEntry({
    required this.kind,
    required this.at,
    required this.title,
    this.detail = '',
    this.item,
    this.timed = false,
  });

  final TimelineKind kind;
  final DateTime at;
  final String title;
  final String detail;

  /// What tapping it opens: the task, payment, file, application…
  final Object? item;

  /// [at] has a time of day worth showing (a file, a task).
  final bool timed;

  /// The same between rebuilds (which make new entries).
  String get id => '${kind.name}-${at.toIso8601String()}-${title.hashCode}';
}

final _dmy = RegExp(r'(?<!\d)(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})(?!\d)');
final _iso = RegExp(r'(?<!\d)(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)');

/// The entries of a client's notes, newest written first as the team
/// writes them ("08/12/2026 Mary - called"): each line with a date near
/// its start begins one; lines under it without a date belong to it.
/// Lines before the first date are left out (they have no day).
List<(DateTime, String)> datedNotes(String notes) {
  final out = <(DateTime, String)>[];
  DateTime? day;
  final words = <String>[];
  void flush() {
    final d = day;
    if (d != null && words.isNotEmpty) out.add((d, words.join('\n')));
    words.clear();
  }

  for (final raw in notes.split(RegExp(r'\r?\n'))) {
    final line = raw.trimRight();
    // Near its start: within the first 30 letters, the whole date (cut
    // short, "2026" would read as "20").
    RegExpMatch? near(RegExp date) {
      final m = date.firstMatch(line);
      return m != null && m.end <= 30 ? m : null;
    }

    final m = near(_dmy) ?? near(_iso);
    DateTime? found;
    if (m != null) {
      int y, mo, d;
      if (identical(m.pattern, _iso)) {
        y = int.parse(m[1]!);
        mo = int.parse(m[2]!);
        d = int.parse(m[3]!);
      } else {
        d = int.parse(m[1]!);
        mo = int.parse(m[2]!);
        y = int.parse(m[3]!);
      }
      if (y < 100) y += 2000;
      if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
        found = DateTime(y, mo, d);
      }
    }
    if (found != null) {
      flush();
      day = found;
      final rest = line
          .replaceRange(m!.start, m.end, '')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim()
          .replaceFirst(RegExp(r'^[\s:,;–—-]+'), '')
          .trim();
      if (rest.isNotEmpty) words.add(rest);
    } else if (day != null && line.trim().isNotEmpty) {
      words.add(line.trim());
    }
  }
  flush();
  return out;
}

/// Everything known about a client, as timeline lines: upcoming (soonest
/// first) and what happened (newest first).
({List<TimelineEntry> upcoming, List<TimelineEntry> past}) buildTimeline({
  required DateTime today,
  String notes = '',
  Student? student,
  List<StudentColumn> steps = const [],
  List<ClientTask> tasks = const [],
  List<RevenueEntry> payments = const [],
  List<DriveItem> files = const [],
  List<(Application, ApplicationChange)> changes = const [],
  List<StudentDocument> documents = const [],
}) {
  final day = DateUtils.dateOnly(today);
  final all = <TimelineEntry>[
    for (final (d, text) in datedNotes(notes))
      TimelineEntry(kind: TimelineKind.note, at: d, title: text),
    if (student != null)
      for (final col in steps)
        if (student.date(col.name) case final d?)
          TimelineEntry(
            kind: TimelineKind.step,
            at: DateUtils.dateOnly(d),
            title: col.name,
            item: col,
          ),
    for (final t in tasks)
      TimelineEntry(
        kind: TimelineKind.task,
        at: t.createdAt,
        timed: true,
        title: t.description,
        detail: [
          if (t.visa) 'Visa task',
          if (t.userName.isNotEmpty) t.userName,
          _taskStatus(t.status),
        ].join(' · '),
        item: t,
      ),
    for (final p in payments)
      TimelineEntry(
        kind: TimelineKind.payment,
        at: DateUtils.dateOnly(p.date),
        title: p.purpose.isNotEmpty
            ? p.purpose
            : (p.isRefund ? 'Refund' : 'Payment'),
        detail: p.note,
        item: p,
      ),
    for (final f in files)
      if (f.modified != null && !f.folder)
        TimelineEntry(
          kind: TimelineKind.file,
          at: f.modified!.toLocal(),
          timed: true,
          title: f.name,
          detail: [
            'Changed in Drive',
            if (f.sizeText.isNotEmpty) f.sizeText,
          ].join(' · '),
          item: f,
        ),
    for (final (a, ch) in changes)
      TimelineEntry(
        kind: TimelineKind.application,
        at: ch.at.toLocal(),
        timed: true,
        title: switch (ch.field) {
          'added' => 'Application added',
          'removed' => 'Application removed',
          _ =>
            '${ApplicationRepository.fieldLabels[ch.field] ?? ch.field}: '
                '${ch.oldValue.isEmpty ? '—' : ch.oldValue} → '
                '${ch.newValue.isEmpty ? '—' : ch.newValue}',
        },
        detail: [
          if (a.rto.isNotEmpty) a.rto,
          if (a.country.isNotEmpty) a.country,
        ].join(' · '),
        item: a,
      ),
    for (final d in documents)
      TimelineEntry(
        kind: TimelineKind.document,
        at: DateUtils.dateOnly(d.expiresOn),
        title: '${d.name} expires',
        detail: d.note,
        item: d,
      ),
  ];
  final upcoming = [
    for (final e in all)
      if (DateUtils.dateOnly(e.at).isAfter(day)) e,
  ]..sort((a, b) => a.at.compareTo(b.at));
  final past = [
    for (final e in all)
      if (!DateUtils.dateOnly(e.at).isAfter(day)) e,
  ]..sort((a, b) => b.at.compareTo(a.at));
  return (upcoming: upcoming, past: past);
}

/// The task's status as Daily reports says it ("Doing", "Done").
String _taskStatus(String s) => ReportStatus.fromCode(s).label;

/// [entries] by month ("December 2026"), in the order given.
List<(String, List<TimelineEntry>)> byMonth(List<TimelineEntry> entries) {
  final out = <(String, List<TimelineEntry>)>[];
  final fmt = DateFormat('MMMM y');
  for (final e in entries) {
    final label = fmt.format(e.at);
    if (out.isEmpty || out.last.$1 != label) out.add((label, []));
    out.last.$2.add(e);
  }
  return out;
}

/// A client's timeline: notes, steps, tasks, payments, Drive files,
/// application changes and documents, newest first and by month; what's
/// still to come above. Tapping a line opens what it's about.
class ClientTimeline extends ConsumerStatefulWidget {
  const ClientTimeline({
    super.key,
    required this.student,
    required this.notes,
    required this.steps,
    required this.payments,
    required this.applications,
    required this.documents,
    this.onEditStep,
    this.onOpenDocument,
    this.onOpenApplication,
  });

  final Student student;

  /// The whole notes (or the latest entry, while the rest are read).
  final String notes;
  final List<StudentColumn> steps;
  final List<RevenueEntry> payments;
  final List<Application> applications;
  final List<StudentDocument> documents;
  final void Function(StudentColumn step)? onEditStep;
  final void Function(StudentDocument doc)? onOpenDocument;
  final void Function(Application a)? onOpenApplication;

  @override
  ConsumerState<ClientTimeline> createState() => _ClientTimelineState();
}

class _ClientTimelineState extends ConsumerState<ClientTimeline> {
  List<ClientTask>? _tasks;
  List<DriveItem>? _files;
  bool _tasksFailed = false;
  bool _filesFailed = false;
  TimelineKind? _only;
  final _open = <String>{};
  final _busy = <Object>{};

  @override
  void initState() {
    super.initState();
    _loadTasks();
    _loadFiles();
  }

  Future<void> _loadTasks() async {
    setState(() => _tasksFailed = false);
    try {
      final t = await ref
          .read(studentDocumentsProvider)
          .tasks(widget.student.id);
      if (mounted) setState(() => _tasks = t);
    } catch (_) {
      if (mounted) {
        setState(() {
          _tasks = const [];
          _tasksFailed = true;
        });
      }
    }
  }

  /// The newest few files in their Drive folder (not inside its folders).
  Future<void> _loadFiles() async {
    setState(() {
      _filesFailed = false;
      _files = null;
    });
    // Drive's status not read yet: wait for it rather than leave the files
    // out. Not connected (or unknown): no files.
    bool ready;
    try {
      ready = (await ref.read(driveStatusProvider.future)).ready;
    } catch (_) {
      ready = false;
    }
    if (!mounted) return;
    if (!ready) {
      setState(() => _files = const []);
      return;
    }
    try {
      final d = await ref.read(driveProvider).student(widget.student.id);
      final files = [
        for (final f in d.files)
          if (!f.folder && f.modified != null) f,
      ]..sort((a, b) => b.modified!.compareTo(a.modified!));
      if (mounted) setState(() => _files = files.take(8).toList());
    } catch (_) {
      if (mounted) {
        setState(() {
          _files = const [];
          _filesFailed = true;
        });
      }
    }
  }

  Future<void> _tap(TimelineEntry e) async {
    switch (e.item) {
      case final ClientTask t:
        await openLinkedTask(context, ref, t.id);
      case final DriveItem f:
        setState(() => _busy.add(f));
        try {
          await openDriveFile(context, ref.read(driveProvider), f);
        } catch (err) {
          if (mounted) {
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(SnackBar(content: Text(describeDriveError(err))));
          }
        } finally {
          if (mounted) setState(() => _busy.remove(f));
        }
      case final Application a:
        widget.onOpenApplication?.call(a);
      case final StudentDocument d:
        widget.onOpenDocument?.call(d);
      case final StudentColumn col:
        widget.onEditStep?.call(col);
      case final RevenueEntry p:
        await _showPayment(p);
      default:
        // A note: shown whole, or folded again.
        setState(
          () => _open.contains(e.id) ? _open.remove(e.id) : _open.add(e.id),
        );
    }
  }

  Future<void> _showPayment(RevenueEntry p) {
    final currency = ref.read(currencyProvider);
    return showAppDialog<void>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodySmall?.copyWith(
          color: context.clarity.textMuted,
        );
        Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 96, child: Text(label, style: muted)),
              Expanded(child: SelectableText(value)),
            ],
          ),
        );
        return AppDialog(
          key: const ValueKey('timeline-payment'),
          title: Text(p.isRefund ? 'Refund' : 'Payment'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line('Amount', formatMoney(p.amountCents, currency)),
                line('Day', DateFormat('EEEE d MMMM y').format(p.date)),
                if (p.purpose.isNotEmpty) line('For', p.purpose),
                if (p.note.isNotEmpty) line('Payer', p.note),
              ],
            ),
          ),
          actions: [
            DismissButton('Close', onPressed: () => Navigator.pop(context)),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final today = DateUtils.dateOnly(DateTime.now());
    final repo = ref.read(applicationRepositoryProvider);
    final t = buildTimeline(
      today: today,
      notes: widget.notes,
      student: widget.student,
      steps: widget.steps,
      tasks: _tasks ?? const [],
      payments: widget.payments,
      files: _files ?? const [],
      changes: [
        for (final a in widget.applications)
          for (final ch in repo.historyOf(a.key).take(40)) (a, ch),
      ],
      documents: widget.documents,
    );
    final kinds = {
      for (final e in [...t.upcoming, ...t.past]) e.kind,
    };
    bool shown(TimelineEntry e) => _only == null || e.kind == _only;
    final upcoming = t.upcoming.where(shown).toList();
    final past = t.past.where(shown).take(200).toList();
    final loading = _tasks == null || _files == null;

    Widget group(String label, List<TimelineEntry> entries, {Key? key}) =>
        Column(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6),
              child: Row(
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: c.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${entries.length}', style: muted),
                  const SizedBox(width: 10),
                  Expanded(child: Divider(height: 1, color: c.borderSubtle)),
                ],
              ),
            ),
            for (final (i, e) in entries.indexed)
              _Line(
                entry: e,
                today: today,
                last: i == entries.length - 1,
                open: _open.contains(e.id),
                busy: _busy.contains(e.item),
                onTap: _canOpen(e) ? () => _tap(e) : null,
              ),
          ],
        );

    return Column(
      key: const ValueKey('client-timeline'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kinds.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final k in [null, ...TimelineKind.values])
                  if (k == null || kinds.contains(k))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: ValueKey('timeline-only-${k?.name ?? 'all'}'),
                        label: Text(k?.label ?? 'All'),
                        avatar: k == null ? null : Icon(k.icon, size: 15),
                        selected: _only == k,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        selectedColor: c.accentSoft,
                        side: BorderSide(
                          color: _only == k ? c.accent : c.border,
                        ),
                        onSelected: (_) => setState(() => _only = k),
                      ),
                    ),
              ],
            ),
          ),
        if (loading)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Skeleton(lines: 2),
          ),
        if (_tasksFailed || _filesFailed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Icon(Icons.cloud_off_outlined, size: 15, color: c.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _tasksFailed && _filesFailed
                        ? 'Tasks and Drive files couldn’t be read.'
                        : _tasksFailed
                        ? 'Tasks couldn’t be read.'
                        : 'Drive files couldn’t be read.',
                    key: const ValueKey('timeline-partial'),
                    style: muted,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    if (_tasksFailed) _loadTasks();
                    if (_filesFailed) _loadFiles();
                  },
                  child: const TrText('Try again'),
                ),
              ],
            ),
          ),
        if (upcoming.isNotEmpty)
          group(
            'Coming up',
            upcoming,
            key: const ValueKey('timeline-upcoming'),
          ),
        for (final (label, entries) in byMonth(past))
          group(label, entries, key: ValueKey('timeline-month-$label')),
        if (!loading && upcoming.isEmpty && past.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: TrText(
              'Nothing dated about them yet: notes with a date, step dates, '
              'tasks about them, payments and Drive files show here.',
              key: const ValueKey('timeline-empty'),
              style: muted,
            ),
          ),
      ],
    );
  }

  bool _canOpen(TimelineEntry e) => switch (e.item) {
    StudentColumn() => widget.onEditStep != null,
    StudentDocument() => widget.onOpenDocument != null,
    Application() => widget.onOpenApplication != null,
    null => e.kind == TimelineKind.note,
    _ => true,
  };
}

/// One line: its icon on the rail, what it is, and when.
class _Line extends StatelessWidget {
  const _Line({
    required this.entry,
    required this.today,
    required this.last,
    required this.open,
    required this.busy,
    required this.onTap,
  });

  final TimelineEntry entry;
  final DateTime today;
  final bool last;
  final bool open;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final e = entry;
    final (Color tint, Color fg) = switch (e.kind) {
      TimelineKind.note => (c.neutralBg, c.textSecondary),
      TimelineKind.step => (c.accentSoft, c.accent),
      TimelineKind.task => (c.noticeBg, c.noticeFg),
      TimelineKind.payment => (c.positiveBg, c.positiveFg),
      TimelineKind.file => (c.neutralBg, c.textSecondary),
      TimelineKind.application => (c.accentSoft, c.accent),
      TimelineKind.document => switch (expiryTone(
        (e.item as StudentDocument).level(today),
      )) {
        PillTone.negative => (
          c.negativeFg.withValues(alpha: 0.12),
          c.negativeFg,
        ),
        PillTone.warning => (c.warningBg, c.warningFg),
        _ => (c.neutralBg, c.textSecondary),
      },
    };
    final icon = switch (e.item) {
      final DriveItem f => driveIcon(f),
      final StudentDocument d => d.kind.icon,
      final ClientTask t when t.done => Icons.task_alt,
      ClientTask() => Icons.radio_button_unchecked,
      _ => e.kind.icon,
    };
    final when = e.timed
        ? DateFormat(
            e.at.year == today.year ? 'd MMM, h:mm a' : 'd MMM y, h:mm a',
          ).format(e.at)
        : DateFormat(e.at.year == today.year ? 'EEE d MMM' : 'd MMM y')
              .format(e.at);
    final trailing = switch (e.item) {
      final StudentDocument d => StatusPill(
        d.when(today),
        tone: expiryTone(d.level(today)),
      ),
      _ => null,
    };
    return InkWell(
      key: ValueKey('timeline-${e.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 30,
              child: Column(
                children: [
                  const SizedBox(height: 6),
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: tint,
                      borderRadius: BorderRadius.circular(Dt.rSm),
                    ),
                    child: busy
                        ? Center(
                            child: LogoLoading(
                              size: 14,
                              color: fg,
                              plain: true,
                            ),
                          )
                        : Icon(icon, size: 15, color: fg),
                  ),
                  if (!last)
                    Expanded(
                      child: Container(
                        width: 1.5,
                        margin: const EdgeInsets.symmetric(vertical: 3),
                        color: c.borderSubtle,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 7, 4, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.title,
                      maxLines: open ? null : 2,
                      overflow: open ? null : TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: e.kind == TimelineKind.note
                            ? FontWeight.w400
                            : FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [when, if (e.detail.isNotEmpty) e.detail].join(' · '),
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
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 8),
                child: Align(alignment: Alignment.topRight, child: trailing),
              )
            else if (onTap != null && e.kind != TimelineKind.note)
              Padding(
                padding: const EdgeInsets.only(top: 10, left: 4),
                child: Icon(Icons.chevron_right, size: 16, color: c.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}
