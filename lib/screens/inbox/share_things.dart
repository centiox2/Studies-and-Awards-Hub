import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart';
import '../../services/grid_tables.dart';
import '../../services/inbox_service.dart';
import '../../services/news_service.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/chat/chat_composer.dart' show ChatShare;
import '../daily_reports/chat/chat_shared_card.dart';
import '../daily_reports/chat/chat_style.dart';
import '../daily_reports/chat/forward_dialog.dart' show pickChat;
import '../daily_reports/report_editor.dart' show reportSnack;
import '../tables/grid_find.dart' show pickGridRecord;
import 'pick_things.dart';

// ---- What's shared, as its card ---------------------------------------------
// (The online database makes the card each reader sees; these are what is
// shown until the message has gone.)

SharedCard _card(SharedKind kind, String link, Map<String, Object?> facts) =>
    SharedCard({'link': link, 'kind': kind.name, 'ok': true, ...facts});

String _date(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

SharedCard taskCard(ActivityReport t) =>
    _card(SharedKind.task, AppLink.task(t.id!).url, {
      'title': t.description,
      'status': t.status.code,
      'review': t.review.code,
      if (t.dueDate case final due?) 'due': _date(due),
      'who': t.userName,
    });

SharedCard recordCard(int table, String tableName, String rec, String name) =>
    _card(SharedKind.table, AppLink.record(table, rec).url, {
      'title': name,
      'about': tableName,
    });

SharedCard tableCard(int id, String name, [String about = '']) => _card(
  SharedKind.table,
  AppLink.table(id).url,
  {'title': name, 'about': about},
);

SharedCard studentCard(Student s) =>
    _card(SharedKind.student, AppLink(LinkKind.student, s.id).url, {
      'title': s.name,
      'status': s.status,
      'about': s.department,
      'who': s.contactName,
    });

SharedCard clientCard(String student) => _card(
  SharedKind.client,
  AppLink(LinkKind.client, student.trim()).url,
  {'title': student.trim()},
);

SharedCard newsCard(NewsArticle a) =>
    _card(SharedKind.news, 'sahub://news/${a.id}', {
      'title': a.title,
      'about': a.summary,
      'who': a.source,
      'url': '${a.url}',
      'at': a.publishedAt.toUtc().toIso8601String(),
    });

SharedCard revenueCard(DateTime from, DateTime to) => _card(
  SharedKind.revenue,
  'sahub://revenue/${_date(from)}/${_date(to)}',
  {'from': _date(from), 'to': _date(to)},
);

SharedCard pageCard(AppTab tab) =>
    _card(SharedKind.page, AppLink.page(tab).url, const {});

// ---- Choosing something to share --------------------------------------------

/// What this person can put with a message: only from pages they have.
ChatShare chatShare(ProviderContainer container) {
  final tabs = container.read(availableAppTabsProvider);
  Future<SharedCard?> one(
    BuildContext context, {
    required String title,
    required String hint,
    required Future<List<PickRow<SharedCard>>> Function(String words) rows,
    String Function(Object e) describe = describeReportError,
  }) async => (await pickThings<SharedCard>(
    context,
    title: title,
    hint: hint,
    keys: 'share',
    describe: describe,
    load: (words) async => [('', await rows(words))],
  ))?.firstOrNull;

  bool fits(String text, String words) =>
      text.toLowerCase().contains(words.toLowerCase());

  return ChatShare([
    if (tabs.contains(AppTab.dailyReports))
      (
        AppIcons.task,
        'Task',
        (context) => one(
          context,
          title: 'Share a task',
          hint: 'Search tasks',
          rows: (words) async => [
            for (final t
                in await container
                    .read(dailyReportsProvider)
                    .list(
                      ReportFilter(
                        search: words,
                        openOnly: words.isEmpty,
                        limit: 40,
                      ),
                    ))
              if (t.isSaved)
                PickRow(
                  taskCard(t),
                  id: '${t.id}',
                  title: t.description,
                  second: [
                    t.ref,
                    if (t.userName.isNotEmpty) t.userName,
                  ].join(' · '),
                ),
          ],
        ),
      ),
    if (tabs.contains(AppTab.tables)) ...[
      (
        AppIcons.table,
        'Record from Tables',
        (context) async {
          final r = await pickGridRecord(context);
          return r == null
              ? null
              : recordCard(r.table, r.tableName, r.rec, r.name);
        },
      ),
      (
        Icons.grid_on_outlined,
        'Table',
        (context) => one(
          context,
          title: 'Share a table',
          hint: 'Search tables',
          rows: (words) async => [
            for (final t in await container.read(gridTablesProvider.future))
              if (!t.archived && fits(t.name, words))
                PickRow(
                  tableCard(t.id, t.name, t.description),
                  id: '${t.id}',
                  title: t.name,
                  second: t.description,
                ),
          ],
        ),
      ),
    ],
    if (tabs.contains(AppTab.students))
      (
        AppIcons.student,
        'Student',
        (context) => one(
          context,
          title: 'Share a student',
          hint: 'Search students',
          describe: describeStudentsError,
          rows: (words) async {
            final data =
                container.read(studentsCacheProvider) ??
                await container.read(studentsProvider).read();
            return [
              for (final s
                  in data.students.where((s) => fits(s.name, words)).take(100))
                PickRow(
                  studentCard(s),
                  id: s.id,
                  title: s.name,
                  second: s.status,
                ),
            ];
          },
        ),
      ),
    if (tabs.contains(AppTab.applications))
      (
        AppIcons.application,
        'Client’s applications',
        (context) => one(
          context,
          title: 'Share a client',
          hint: 'Search clients',
          rows: (words) async {
            final byName = <String, (String, int)>{};
            for (final a
                in container.read(applicationRepositoryProvider).all()) {
              final name = a.student.trim();
              if (name.isEmpty || !fits(name, words)) continue;
              final had = byName[name.toLowerCase()];
              byName[name.toLowerCase()] = (
                had?.$1 ?? name,
                (had?.$2 ?? 0) + 1,
              );
            }
            return [
              for (final MapEntry(:key, value: (name, n))
                  in byName.entries.take(100))
                PickRow(
                  clientCard(name),
                  id: key,
                  title: name,
                  second: n == 1 ? '1 application' : '$n applications',
                ),
            ];
          },
        ),
      ),
    if (tabs.contains(AppTab.news))
      (
        Icons.newspaper_outlined,
        'News',
        (context) => one(
          context,
          title: 'Share news',
          hint: 'Search news',
          describe: newsErrorMessage,
          rows: (words) async => [
            for (final a
                in (await container
                        .read(newsServiceProvider)
                        .list(NewsQuery(text: words)))
                    .items)
              PickRow(
                newsCard(a),
                id: '${a.id}',
                title: a.title,
                second: a.source,
              ),
          ],
        ),
      ),
    if (container.read(seesRevenueProvider))
      (
        AppIcons.payment,
        'Revenue',
        (context) => one(
          context,
          title: 'Share revenue',
          hint: 'Search periods',
          rows: (words) async => [
            for (final (name, from, to) in _periods(DateTime.now()))
              if (fits(name, words))
                PickRow(
                  revenueCard(from, to),
                  id: name.toLowerCase().replaceAll(' ', '-'),
                  title: name,
                  second: from == to
                      ? DateFormat('EEEE d MMMM').format(from)
                      : '${DateFormat('d MMM').format(from)} to '
                            '${DateFormat('d MMM').format(to)}',
                ),
          ],
        ),
      ),
    (
      AppIcons.allPages,
      'Page',
      (context) => one(
        context,
        title: 'Share a page',
        hint: 'Search pages',
        rows: (words) async => [
          for (final e in container.read(menuEntriesProvider))
            if (e.page != MenuPage.inbox && fits(e.label, words))
              PickRow(
                pageCard(e.lead),
                id: e.lead.name,
                title: e.label,
                leading: Icon(e.icon, size: 20),
              ),
        ],
      ),
    ),
  ]);
}

/// The periods revenue is shared for, up to [now].
List<(String, DateTime, DateTime)> _periods(DateTime now) {
  final (y, m, d) = (now.year, now.month, now.day);
  final today = DateTime(y, m, d);
  final monday = DateTime(y, m, d - (now.weekday - 1));
  DateTime from(DateTime at, int days) =>
      DateTime(at.year, at.month, at.day + days);
  return [
    ('Today', today, today),
    ('Yesterday', from(today, -1), from(today, -1)),
    ('This week', monday, today),
    ('Last week', from(monday, -7), from(monday, -1)),
    ('This month', DateTime(y, m), today),
    ('Last month', DateTime(y, m - 1), DateTime(y, m, 0)),
  ];
}

// ---- From elsewhere in the app ----------------------------------------------

/// Whether this person has the Inbox. (Read, not watched: menus ask it as
/// they open.)
bool mayShareToChat(WidgetRef ref) =>
    ref.read(availableAppTabsProvider).contains(AppTab.inbox);

/// "Share to a chat": asks which one, and for a few words to go with it.
Future<void> shareToChat(BuildContext context, SharedCard card) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final to = await pickChat(context, title: 'Share to');
  if (to == null || !context.mounted) return;
  final sent = await showAppWindow<bool>(
    context: context,
    width: WindowWidth.small,
    builder: (_) => _ShareWindow(chat: to.id, name: to.name, card: card),
  );
  if (sent != true || messenger == null || !messenger.mounted) return;
  reportSnack(
    messenger,
    'Shared with ${to.name}',
    action: SnackBarAction(
      label: 'Open',
      onPressed: () => container
          .read(pendingLinkProvider.notifier)
          .open(AppLink.chat(to.id)),
    ),
  );
}

class _ShareWindow extends ConsumerStatefulWidget {
  const _ShareWindow({
    required this.chat,
    required this.name,
    required this.card,
  });

  final int chat;
  final String name;
  final SharedCard card;

  @override
  ConsumerState<_ShareWindow> createState() => _ShareWindowState();
}

class _ShareWindowState extends ConsumerState<_ShareWindow> {
  final _words = TextEditingController();
  late final String _key = 'share-${DateTime.now().microsecondsSinceEpoch}';
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(inboxServiceProvider)
          .send(
            widget.chat,
            _words.text,
            // Pressed again after a lost answer, it isn't sent twice.
            key: _key,
            card: widget.card.link,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = describeInboxError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ChatColors.of(context);
    final base = Theme.of(context).textTheme.bodyMedium!
        .copyWith(color: c.theirsText);
    return AppWindow(
      title: 'Share to ${widget.name}',
      width: WindowWidth.small,
      main: AppButton(
        'Send',
        key: const ValueKey('share-send'),
        kind: ButtonKind.main,
        working: _sending,
        onPressed: _send,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (_, box) => ChatSharedCard(
              card: widget.card,
              width: box.maxWidth,
              soft: c.theirsSoft,
              base: base,
              small: Theme.of(context).textTheme.bodySmall!
                  .copyWith(color: c.theirsMuted),
              going: true,
            ),
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Message',
            key: const ValueKey('share-words'),
            controller: _words,
            optional: true,
            lines: 2,
            autofocus: !context.sizes.isTouch,
            error: _error,
            hint: 'Each person sees only what they may open.',
          ),
        ],
      ),
    );
  }
}
