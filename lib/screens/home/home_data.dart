import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../l10n/language.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/follow_ups.dart';
import '../../services/grid_tables.dart';
import '../../services/leave_service.dart';
import '../../services/news_service.dart' show newsHighlightsProvider;
import '../../services/student_documents.dart';
import '../../services/students_service.dart';
import '../../services/todo_service.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../state/mobile_navigation.dart';
import '../dashboard/people_cards.dart' show overviewStudentsProvider;
import '../../l10n/words.dart';
import '../../models/dates.dart';

/// What Home shows, put together from what the app already keeps: the
/// tasks, to-dos, students, leave and notifications. The few things only
/// Home asks for are asked once the app is online, never waited for.

// ------------------------------------------------------------ The clock ---

/// The time in Nairobi, as a plain date and time (its fields only).
DateTime homeNow([DateTime? now]) {
  final n = nairobiNow(now);
  return DateTime(n.year, n.month, n.day, n.hour, n.minute);
}

/// Home's clock: moved on by the page while it shows ([HomeClock.tick]), so
/// the greeting and what's overdue keep up without a timer behind it.
final homeClockProvider = NotifierProvider<HomeClock, DateTime>(HomeClock.new);

class HomeClock extends Notifier<DateTime> {
  @override
  DateTime build() => homeNow();

  void tick() {
    final now = homeNow();
    if (now != state) state = now;
  }
}

/// "Good morning, Ellis".
String homeGreeting(DateTime now, String? fullName) {
  final part = now.hour < 12
      ? 'morning'
      : now.hour < 17
      ? 'afternoon'
      : 'evening';
  final first = (fullName ?? '').trim().split(RegExp(r'\s+')).first;
  return '${tr('Good $part')}${first.isEmpty ? '' : ', $first'}';
}

final homeGreetingProvider = Provider<String>((ref) {
  ref.watch(languageProvider);
  return homeGreeting(
    ref.watch(homeClockProvider),
    ref.watch(currentUserProvider.select((u) => u?.fullName)),
  );
});

// ------------------------------------------------------------ Needs you ---

/// Why something needs the person, in the order it shows.
enum HomeNeedKind {
  overdue,
  returned,
  dueToday,
  review,
  leave,
  mention,

  /// The day set to call a client again has come.
  callAgain,
  document,
  followUp,
}

/// One thing waiting for the person.
class HomeNeed {
  const HomeNeed({
    required this.kind,
    required this.id,
    required this.title,
    required this.detail,
    this.at,
    this.late = false,
    this.task,
    this.notification,
    this.studentId,
  });

  final HomeNeedKind kind;

  /// Its own among those of its [kind].
  final String id;
  final String title;
  final String detail;

  /// Earliest first among those of its [kind].
  final DateTime? at;

  /// Past its time.
  final bool late;

  /// The task to open, tick off or approve.
  final ActivityReport? task;
  final ReportNotification? notification;

  /// The one student it's about; null when there are several.
  final String? studentId;

  String get key => '${kind.name}-$id';
}

/// "3 pm", "3:30 pm".
String _clock(DateTime t) =>
    DateFormat(t.minute == 0 ? 'h a' : 'h:mm a').format(t).toLowerCase();

/// How many documents show one by one.
const _documentRows = 3;

/// Everything waiting, most pressing first. [tasks]: the person's own open
/// ones; [reviews] null: not read yet (or offline), so [toReview] says how
/// many there are. [names]: students by their record.
List<HomeNeed> homeNeeds({
  required DateTime now,
  List<ActivityReport> tasks = const [],
  List<ActivityReport>? reviews = const [],
  int toReview = 0,
  List<LeaveRequest> leave = const [],
  List<ReportNotification> mentions = const [],
  List<StudentDocument> documents = const [],
  List<FollowUp> calls = const [],
  List<Student> followUps = const [],
  Map<String, String> names = const {},
}) {
  final today = midnightOf(now);
  final out = <HomeNeed>[];
  for (final t in tasks) {
    if (!t.isOpen || t.isSnoozedOn(today)) continue;
    final id = '${t.id ?? t.clientOp}';
    if (t.review == ReviewState.returned) {
      final by = t.reviewedByName.isEmpty ? '' : ' by ${t.reviewedByName}';
      final why = t.lastReviewNote.trim();
      out.add(
        HomeNeed(
          kind: HomeNeedKind.returned,
          id: id,
          title: t.description,
          detail: 'Returned$by${why.isEmpty ? '' : ': $why'}',
          at: t.reviewedAt,
          late: true,
          task: t,
        ),
      );
      continue;
    }
    final at = t.dueAt;
    if (at == null || t.startsLater) continue;
    final day = midnightOf(at);
    final timed = t.dueMinute != null;
    if (day.isBefore(today) || (timed && at.isBefore(now))) {
      out.add(
        HomeNeed(
          kind: HomeNeedKind.overdue,
          id: id,
          title: t.description,
          detail:
              'Overdue · was due '
              '${day == today ? _clock(at) : Dates.dayMonth.format(day)}',
          at: at,
          late: true,
          task: t,
        ),
      );
    } else if (day == today) {
      out.add(
        HomeNeed(
          kind: HomeNeedKind.dueToday,
          id: id,
          title: t.description,
          detail: timed ? 'Due today, ${_clock(at)}' : 'Due today',
          at: at,
          task: t,
        ),
      );
    }
  }
  if (reviews == null) {
    if (toReview > 0) {
      out.add(
        HomeNeed(
          kind: HomeNeedKind.review,
          id: 'all',
          title:
              '$toReview ${toReview == 1 ? 'task' : 'tasks'} to look '
              'over',
          detail: 'Waiting for your review',
        ),
      );
    }
  } else {
    for (final t in reviews) {
      out.add(
        HomeNeed(
          kind: HomeNeedKind.review,
          id: '${t.id}',
          title: t.description,
          detail: [
            'For your review',
            if (t.userName.isNotEmpty) t.userName,
          ].join(' · '),
          at: t.submittedAt ?? t.date,
          task: t,
        ),
      );
    }
  }
  for (final r in leave) {
    out.add(
      HomeNeed(
        kind: HomeNeedKind.leave,
        id: '${r.id}',
        title: '${r.name} asked for leave',
        detail: [
          if (r.type != null) r.type!.name,
          leaveDates(r.start, r.end, today: today),
        ].join(' · '),
        at: r.start,
      ),
    );
  }
  for (final n in mentions) {
    out.add(
      HomeNeed(
        kind: HomeNeedKind.mention,
        id: '${n.id}',
        title: n.title,
        detail: n.detail,
        at: n.createdAt,
        notification: n,
      ),
    );
  }
  for (final f in calls) {
    if (f.day.isAfter(today)) continue;
    out.add(
      HomeNeed(
        kind: HomeNeedKind.callAgain,
        id: f.rec,
        title: 'Call ${names[f.rec] ?? 'a client'}',
        detail: [
          f.day == today
              ? 'For today'
              : 'Was for ${Dates.dayMonth.format(f.day)}',
          if (f.note.isNotEmpty) f.note,
        ].join(' · '),
        at: f.day,
        late: f.day.isBefore(today),
        studentId: f.rec,
      ),
    );
  }
  final soonest = [...documents]
    ..sort((a, b) => a.expiresOn.compareTo(b.expiresOn));
  // One too many: it shows itself, rather than "1 more".
  final shown = soonest.length == _documentRows + 1
      ? soonest.length
      : _documentRows;
  for (final d in soonest.take(shown)) {
    out.add(
      HomeNeed(
        kind: HomeNeedKind.document,
        id: '${d.id}',
        title: '${names[d.rec] ?? 'A client'}: ${d.name}',
        detail: d.when(today),
        at: d.expiresOn,
        late: d.daysLeft(today) <= 0,
        studentId: d.rec,
      ),
    );
  }
  if (soonest.length > shown) {
    out.add(
      HomeNeed(
        kind: HomeNeedKind.document,
        id: 'more',
        title: '${soonest.length - shown} more documents expiring',
        detail: 'Within 30 days',
        at: soonest[shown].expiresOn,
      ),
    );
  }
  if (followUps.length == 1) {
    final s = followUps.single;
    out.add(
      HomeNeed(
        kind: HomeNeedKind.followUp,
        id: s.id,
        title: '${s.name}: follow up',
        detail: s.noteDate == null
            ? 'No dated note yet'
            : 'Last note ${Dates.dayMonth.format(s.noteDate!)}',
        studentId: s.id,
      ),
    );
  } else if (followUps.isNotEmpty) {
    final first = [for (final s in followUps.take(2)) s.name].join(', ');
    final rest = followUps.length - 2;
    out.add(
      HomeNeed(
        kind: HomeNeedKind.followUp,
        id: 'all',
        title: '${followUps.length} students to follow up',
        detail:
            '$first${rest > 0 ? ' and $rest more' : ''} · no note in '
            '$studentFollowUpDays days',
      ),
    );
  }
  final far = DateTime(9999);
  final order = {for (final (i, n) in out.indexed) n: i};
  return out..sort((a, b) {
    final kind = a.kind.index - b.kind.index;
    if (kind != 0) return kind;
    // ("4 more" stays under those it follows.)
    final at = (a.at ?? far).compareTo(b.at ?? far);
    return at != 0 ? at : order[a]! - order[b]!;
  });
}

/// The day in a line: "1 task overdue, 3 due today, 2 waiting for your
/// review".
String homeSummary(
  List<HomeNeed> needs, {
  required int reviews,
  required int todos,
}) {
  int of(HomeNeedKind k) => needs.where((n) => n.kind == k).length;
  final overdue = of(HomeNeedKind.overdue);
  final due = of(HomeNeedKind.dueToday);
  final returned = of(HomeNeedKind.returned);
  String tasks(int n) => '$n ${n == 1 ? 'task' : 'tasks'}';
  final parts = [
    if (overdue > 0) '${tasks(overdue)} overdue',
    if (due > 0) '${overdue > 0 ? '$due' : tasks(due)} due today',
    if (returned > 0)
      '${overdue + due > 0 ? '$returned' : tasks(returned)} returned to you',
    if (reviews > 0) '$reviews waiting for your review',
    if (todos > 0) '$todos ${todos == 1 ? 'to-do' : 'to-dos'} for today',
  ];
  if (parts.isNotEmpty) return parts.take(3).join(', ');
  if (needs.isNotEmpty) {
    return needs.length == 1
        ? '1 thing needs you'
        : '${needs.length} things need you';
  }
  return 'Nothing’s waiting for you';
}

/// Work waiting for this person's review, oldest first: asked for only
/// when the badge says there is some. Null: it couldn't be read.
final homeReviewsProvider = FutureProvider.autoDispose<List<ActivityReport>?>((
  ref,
) async {
  ref.watch(reportsChangedProvider);
  final n = ref.watch(reportBadgeProvider.select((b) => b?.toReview));
  if (n == null) return null;
  if (n == 0) return const [];
  try {
    return await ref
        .read(dailyReportsProvider)
        .list(const ReportFilter(toReview: true, limit: homeReviewsRead));
  } catch (_) {
    return null;
  }
});

/// The most reviews read for Home (the Team page has them all).
const homeReviewsRead = 20;

/// Mentions not read yet: asked for only when something's unread.
final homeMentionsProvider =
    FutureProvider.autoDispose<List<ReportNotification>>((ref) async {
      // (The newest too: one read as another came leaves the count.)
      final (n, _) = ref.watch(
        reportBadgeProvider.select((b) => (b?.unread ?? 0, b?.latest)),
      );
      if (n == 0) return const [];
      try {
        final all = await ref.read(reportNotificationsProvider).load();
        return [
          for (final x in all)
            if (x.mentionsYou && !x.read) x,
        ];
      } catch (_) {
        return const [];
      }
    });

/// Reads the documents that expire soon once online, if the Student
/// tracker hasn't already.
final _homeDocumentsProvider = FutureProvider.autoDispose<void>((ref) async {
  ref.watch(currentUserProvider.select((u) => u?.id));
  if (!ref.watch(cloudSyncProvider.select((s) => s.phase == SyncPhase.live))) {
    return;
  }
  if (ref.read(expiringDocumentsProvider) != null) return;
  await ref.read(expiringDocumentsProvider.notifier).refresh();
});

/// Reads one's own follow-ups once online, if they haven't been.
final _homeCallsProvider = FutureProvider.autoDispose<void>((ref) async {
  ref.watch(currentUserProvider.select((u) => u?.id));
  if (!ref.watch(cloudSyncProvider.select((s) => s.phase == SyncPhase.live))) {
    return;
  }
  if (ref.read(myFollowUpsProvider) != null) return;
  await ref.read(myFollowUpsProvider.notifier).refresh();
});

/// The to-dos for today: overdue first, then starred, then by day.
final homeTodosProvider = Provider.autoDispose<List<TodoItem>>((ref) {
  if (!ref.watch(availableAppTabsProvider).contains(AppTab.todo)) {
    return const [];
  }
  // A time passing makes one overdue.
  ref.watch(homeClockProvider);
  final today = todoToday();
  return [
    for (final t in ref.watch(todoListProvider))
      if (!t.deleted &&
          !t.archived &&
          !t.done &&
          (t.overdue || (t.planned != null && !t.planned!.isAfter(today))))
        t,
  ]..sort((a, b) {
    final late = (b.overdue ? 1 : 0) - (a.overdue ? 1 : 0);
    if (late != 0) return late;
    final star = (b.starred ? 1 : 0) - (a.starred ? 1 : 0);
    if (star != 0) return star;
    final due = (a.due ?? DateTime(9999)).compareTo(b.due ?? DateTime(9999));
    return due != 0 ? due : a.order.compareTo(b.order);
  });
});

/// What needs the person, and the line that sums up their day.
class HomeDay {
  const HomeDay({
    required this.needs,
    required this.summary,
    required this.loaded,
  });

  final List<HomeNeed> needs;
  final String summary;

  /// The tasks are here (from this device or online).
  final bool loaded;
}

final homeDayProvider = Provider.autoDispose<HomeDay>((ref) {
  final tabs = ref.watch(availableAppTabsProvider);
  final now = ref.watch(homeClockProvider);
  final today = midnightOf(now);

  final hasTasks = tabs.contains(AppTab.dailyReports);
  final start = hasTasks ? ref.watch(reportViewProvider) : null;
  final badge = hasTasks ? ref.watch(reportBadgeProvider) : null;
  final toReview = badge?.toReview ?? start?.badge.toReview ?? 0;
  final reviews = hasTasks && toReview > 0
      ? ref.watch(homeReviewsProvider).value
      : const <ActivityReport>[];
  // (Also without Tasks and reports: a record's comments mention people.)
  final mentions = ref.watch(accountsEnabledProvider)
      ? ref.watch(homeMentionsProvider).value ?? const <ReportNotification>[]
      : const <ReportNotification>[];

  final leave = ref.watch(leaveAvailableProvider)
      ? ref.watch(upcomingLeaveProvider).value?.toApprove ??
            const <LeaveRequest>[]
      : const <LeaveRequest>[];

  StudentsData? students;
  var documents = const <StudentDocument>[];
  var calls = const <FollowUp>[];
  if (tabs.contains(AppTab.students)) {
    ref.watch(overviewStudentsProvider);
    ref.watch(_homeDocumentsProvider);
    students = ref.watch(studentsCacheProvider);
    documents = ref.watch(expiringDocumentsProvider) ?? const [];
    ref.watch(_homeCallsProvider);
    calls = ref.watch(myFollowUpsProvider) ?? const [];
  }
  // Their own students' documents; everyone's for someone who looks after
  // none (they are told of them all).
  final mine = {for (final s in students?.mine ?? const <Student>[]) s.id};
  final names = {
    for (final s in students?.students ?? const <Student>[]) s.id: s.name,
  };

  final needs = homeNeeds(
    now: now,
    tasks: start?.tasks ?? const [],
    reviews: reviews,
    toReview: toReview,
    leave: leave,
    mentions: mentions,
    documents: [
      if (students != null)
        for (final d in documents)
          if (mine.isEmpty ? names.containsKey(d.rec) : mine.contains(d.rec)) d,
    ],
    calls: calls,
    followUps: [
      for (final s in students?.mine ?? const <Student>[])
        // (One with a day to call has been thought of.)
        if (needsFollowUp(s, today) && !calls.any((f) => f.rec == s.id)) s,
    ],
    names: names,
  );
  return HomeDay(
    needs: needs,
    summary: homeSummary(
      needs,
      // The list is read up to a point; the badge knows them all.
      reviews: reviews == null || reviews.length >= homeReviewsRead
          ? toReview
          : reviews.length,
      todos: ref.watch(homeTodosProvider).length,
    ),
    loaded: !hasTasks || start != null,
  );
});

// ------------------------------------------------------------- Continue ---

/// What was opened lately and can still be opened: a page, student, task or
/// table that was taken away (or is gone) isn't named.
final homeRecentProvider = Provider.autoDispose<List<RecentItem>>((ref) {
  final tabs = ref.watch(availableAppTabsProvider);
  final own = ref.watch(linkedStaffProvider)?.id;
  final items = [
    for (final r in ref.watch(recentlyViewedProvider))
      if (tabs.contains(linkTab(r.link)) ||
          (r.link.kind == LinkKind.staff && r.link.id == '$own'))
        r,
  ];
  if (items.isEmpty) return items;
  bool has(LinkKind k) => items.any((r) => r.link.kind == k);
  final tables = has(LinkKind.table)
      ? {
          for (final t
              in ref.watch(gridTablesProvider).value ?? const <GridTable>[])
            if (!t.archived) '${t.id}': t.name,
        }
      : const <String, String>{};
  final data = has(LinkKind.student) ? ref.watch(studentsCacheProvider) : null;
  // (Finished students may not be in the list read.)
  final students = data == null || !data.withFinished
      ? null
      : {for (final s in data.students) s.id};
  if (has(LinkKind.client)) ref.watch(dataVersionProvider);
  final clients = has(LinkKind.client)
      ? {for (final a in ref.read(applicationRepositoryProvider).all()) a.key}
      : const <String>{};
  return [
    for (final r in items)
      if (switch (r.link.kind) {
        LinkKind.table => tables.containsKey(r.link.id),
        LinkKind.student => students?.contains(r.link.id) ?? true,
        LinkKind.client => clients.contains(r.link.id),
        _ => true,
      })
        // A table's name as it is now.
        r.link.kind == LinkKind.table
            ? RecentItem(
                link: r.link,
                title: tables[r.link.id]!,
                subtitle: r.subtitle,
                at: r.at,
              )
            : r,
  ];
});

// -------------------------------------------------------------- Refresh ---

/// Pulled down on a phone: what Home shows, read again.
Future<void> refreshHome(WidgetRef ref) async {
  final tabs = ref.read(availableAppTabsProvider);
  ref.read(homeClockProvider.notifier).tick();
  ref.read(reportsChangedProvider.notifier).bump();
  ref.read(leaveVersionProvider.notifier).bump();
  ref.invalidate(newsHighlightsProvider);
  final waits = <Future<void>>[
    ref.read(todoListProvider.notifier).refresh(),
    ref.read(gridTablesProvider.notifier).refresh(),
    if (tabs.contains(AppTab.students)) ...[
      ref.read(expiringDocumentsProvider.notifier).refresh(),
      ref.read(myFollowUpsProvider.notifier).refresh(),
      ref
          .read(studentsCacheProvider.notifier)
          .load(ref.read(studentsProvider))
          // Offline: the ones here stay.
          .catchError((_) {}),
    ],
  ];
  await Future.wait(waits);
}
