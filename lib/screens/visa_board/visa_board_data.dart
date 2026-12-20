import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/daily_report.dart';
import '../../services/cloud/cloud_api.dart' show CloudException;
import '../../services/daily_reports_service.dart';

/// The most tasks `visa_board` sends.
const visaBoardLimit = 1000;

/// One open visa task on the board: its checklist steps, how many are
/// ticked and which are still to do.
class VisaBoardItem {
  VisaBoardItem._(this.task);

  /// A visa task as the board shows it; null for a task without a visa.
  static VisaBoardItem? of(ActivityReport task) =>
      task.visa == null ? null : VisaBoardItem._(task);

  final ActivityReport task;

  /// Every step of the checklist (documents and the rest alike).
  List<CheckItem> get steps => task.checklist;

  TaskVisa get visa => task.visa!;

  int get ticked => steps.where((d) => d.done).length;
  int get total => steps.length;

  /// 0–1; a task with no steps yet counts as not started.
  double get progress => total == 0 ? 0 : ticked / total;

  /// The steps not ticked yet, in the list's order.
  List<String> get missing => [
    for (final d in steps)
      if (!d.done) d.text,
  ];

  /// The country it's for (a visa task has one).
  String? get country => task.countries.firstOrNull;

  bool get hasFolder => visa.folderId != null;

  /// 'folder_missing' or 'no_access' when the last Drive check couldn't
  /// look in the folder.
  String? get checkError => hasFolder ? visa.checkError : null;

  /// When the folder was last looked in (null: never, or no folder).
  DateTime? get checkedAt => hasFolder ? visa.checkedAt : null;

  bool get complete => total > 0 && ticked == total;
}

enum VisaSort {
  due('Due soonest'),
  missingMost('Missing most'),
  stalest('Stalest check'),
  client('Client A–Z');

  const VisaSort(this.label);
  final String label;
}

/// What the board shows: one country and one person, or all, in one order.
class VisaBoardView {
  const VisaBoardView({
    this.country,
    this.assignee,
    this.sort = VisaSort.due,
    this.query = '',
    this.problemsOnly = false,
  });

  final String? country;

  /// The person the task is for (their user id).
  final int? assignee;
  final VisaSort sort;

  /// Words in the client, visa type, person or a missing document.
  final String query;

  /// Only tasks whose folder couldn't be checked.
  final bool problemsOnly;

  VisaBoardView copyWith({
    Object? country = _keep,
    Object? assignee = _keep,
    VisaSort? sort,
    String? query,
    bool? problemsOnly,
  }) => VisaBoardView(
    country: identical(country, _keep) ? this.country : country as String?,
    assignee: identical(assignee, _keep) ? this.assignee : assignee as int?,
    sort: sort ?? this.sort,
    query: query ?? this.query,
    problemsOnly: problemsOnly ?? this.problemsOnly,
  );

  bool get filtered =>
      country != null ||
      assignee != null ||
      problemsOnly ||
      query.trim().isNotEmpty;
}

const _keep = Object();

/// [items] picked and ordered by [view]. Ties keep due-date order, then
/// task number, so the list doesn't jump about.
List<VisaBoardItem> arrangeVisaBoard(
  List<VisaBoardItem> items,
  VisaBoardView view,
) {
  final words = view.query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  bool hits(VisaBoardItem i) {
    if (words.isEmpty) return true;
    final text = [
      i.visa.client,
      i.visa.type,
      i.task.userName,
      i.task.description,
      ...i.missing,
    ].join(' ').toLowerCase();
    return words.every(text.contains);
  }

  final out = [
    for (final i in items)
      if ((view.country == null || i.country == view.country) &&
          (view.assignee == null || i.task.userId == view.assignee) &&
          (!view.problemsOnly || i.checkError != null) &&
          hits(i))
        i,
  ];
  int byDue(VisaBoardItem a, VisaBoardItem b) {
    final ad = a.task.dueDate, bd = b.task.dueDate;
    if (ad != bd) {
      if (ad == null) return 1;
      if (bd == null) return -1;
      return ad.compareTo(bd);
    }
    return (a.task.id ?? 0).compareTo(b.task.id ?? 0);
  }

  // Stalest first: a folder never looked in, then the oldest check; tasks
  // without a folder (ticked by hand) last.
  int staleRank(VisaBoardItem i) => !i.hasFolder
      ? 2
      : i.checkedAt == null
      ? 0
      : 1;

  out.sort(
    (a, b) => switch (view.sort) {
      VisaSort.due => byDue(a, b),
      VisaSort.missingMost => switch (b.missing.length.compareTo(
        a.missing.length,
      )) {
        0 => byDue(a, b),
        final c => c,
      },
      VisaSort.stalest => switch (staleRank(a).compareTo(staleRank(b))) {
        0 when a.checkedAt != null && b.checkedAt != null => switch (a
            .checkedAt!
            .compareTo(b.checkedAt!)) {
          0 => byDue(a, b),
          final c => c,
        },
        0 => byDue(a, b),
        final c => c,
      },
      VisaSort.client => switch (_clientOf(a)
          .toLowerCase()
          .compareTo(_clientOf(b).toLowerCase())) {
        0 => byDue(a, b),
        final c => c,
      },
    },
  );
  return out;
}

String _clientOf(VisaBoardItem i) =>
    i.visa.client.isEmpty ? i.task.description : i.visa.client;

/// The board's numbers for [items] (what's shown): tasks, steps ticked of
/// all, tasks with every step done, and folders that couldn't be checked.
({int tasks, int ticked, int total, int problems, int ready}) visaBoardTotals(
  List<VisaBoardItem> items,
) => (
  tasks: items.length,
  ticked: items.fold(0, (s, i) => s + i.ticked),
  total: items.fold(0, (s, i) => s + i.total),
  problems: items.where((i) => i.checkError != null).length,
  ready: items.where((i) => i.complete).length,
);

/// Every open visa task the signed-in person may see (the online database
/// decides, as for the task lists). Reloaded when a task changes.
final visaBoardProvider = FutureProvider.autoDispose<List<VisaBoardItem>>((
  ref,
) async {
  ref.watch(reportsChangedProvider);
  final tasks = await loadVisaTasks(ref.read(dailyReportsProvider));
  return [for (final t in tasks) ?VisaBoardItem.of(t)];
});

/// The open visa tasks, from `visa_board`; before that is online, from the
/// open tasks list (the same people see the same tasks either way).
Future<List<ActivityReport>> loadVisaTasks(DailyReportsService service) async {
  try {
    final rows = await service.call('visa_board', const {});
    return [
      for (final r in (rows as List? ?? const []))
        if (r is Map) ActivityReport.fromJson(r.cast<String, Object?>()),
    ];
  } on CloudException catch (e) {
    if (e.code != 'needs_update') rethrow;
    final open = await service.listAll(const ReportFilter(openOnly: true));
    return [
      for (final t in open)
        if (t.visa != null) t,
    ];
  }
}
