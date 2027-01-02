import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../database/fast_dates.dart' show midnightOf;
import '../../../design/app_theme.dart';
import '../../../repositories/revenue_repository.dart' show formatMoney;
import '../../../services/app_links.dart';
import '../../../services/grid_tables.dart';
import '../../../services/grid_view_config.dart';
import '../../../services/news_service.dart';
import '../../../services/profile_service.dart' show staffDirectoryProvider;
import '../../../state/app_state.dart';
import '../../../widgets/parts/parts.dart';
import '../../../widgets/week_label.dart' show shortRangeLabel;
import '../../news/news_screen.dart' show showNewsArticle;
import '../../open_link.dart' show openAppLink;
import '../../revenue/revenue_screen.dart' show payerOf;
import '../report_editor.dart' show reportSnack;
import 'chat_style.dart';
import '../../../models/dates.dart';

IconData sharedIcon(SharedCard card) => switch (card.kind) {
  SharedKind.task => Icons.task_alt,
  SharedKind.table => Icons.table_chart_outlined,
  SharedKind.student => Icons.person_search_outlined,
  SharedKind.client => Icons.school_outlined,
  SharedKind.news => Icons.newspaper_outlined,
  SharedKind.revenue => Icons.payments_outlined,
  SharedKind.payment => Icons.receipt_long_outlined,
  SharedKind.page => sharedTab(card)?.icon ?? Icons.web_asset_outlined,
  null => Icons.link_rounded,
};

/// The page a page's card is about.
AppTab? sharedTab(SharedCard card) => AppLink.parse(card.link)?.tab;

/// What a card is called: the task, the record, the page's name.
String sharedTitle(SharedCard card) => switch (card.kind) {
  SharedKind.page => sharedTab(card)?.label ?? 'A page',
  SharedKind.revenue => 'Revenue',
  SharedKind.payment => paymentName(card.title),
  _ => card.title.isEmpty ? 'No name' : card.title,
};

/// A payment in a few words: who paid, else its note.
String paymentName(String note) =>
    payerOf(note) ?? (note.trim().isEmpty ? 'Payment' : note.trim());

/// The article a news card is about, as much of it as the card holds.
NewsArticle? _article(SharedCard card) {
  final id = int.tryParse(card.link.split('/').last);
  final url = Uri.tryParse(card.text('url'));
  if (id == null || url == null) return null;
  return NewsArticle(
    id: id,
    title: card.title,
    summary: card.text('about'),
    url: url,
    publishedAt: card.date('at')?.toLocal() ?? DateTime.now(),
    source: card.text('who'),
    sourceId: 0,
    language: 'en',
    country: null,
    categories: const [],
    status: null,
    effectiveDate: null,
    studentVisa: false,
    important: false,
    featured: false,
    saved: false,
  );
}

/// Opens what's shared, where it lives in the app.
Future<void> openSharedCard(
  BuildContext context,
  WidgetRef ref,
  SharedCard card,
) async {
  switch (card.kind) {
    case SharedKind.news:
      if (_article(card) case final a?) await showNewsArticle(context, a);
    case SharedKind.revenue:
      final to = card.date('to');
      final today = midnightOf(DateTime.now());
      if (to != null) {
        ref
            .read(revenueDateProvider.notifier)
            .set(to.isAfter(today) ? today : to);
      }
      ref.read(appActionsProvider).selectTab(AppTab.revenue);
    case SharedKind.payment:
      await showPaymentCard(context, card);
    default:
      final link = AppLink.parse(card.link);
      if (link != null) {
        await openAppLink(context, ref, link);
        return;
      }
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger != null) {
        reportSnack(messenger, 'Update S&A Hub to open this.');
      }
  }
}

/// A shared payment: all of it, and the way to its day in Revenue for those
/// who have that page.
Future<void> showPaymentCard(BuildContext context, SharedCard card) =>
    showAppWindow<void>(
      context: context,
      width: WindowWidth.small,
      builder: (_) => _PaymentWindow(card),
    );

class _PaymentWindow extends ConsumerWidget {
  const _PaymentWindow(this.card);

  final SharedCard card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final day = card.date('date');
    final cents = card.number('cents');
    return AppWindow(
      title: cents < 0 ? 'Refund' : 'Payment',
      width: WindowWidth.small,
      cancel: 'Close',
      main: day == null || !ref.watch(seesRevenueProvider)
          ? null
          : AppButton(
              'Show in Revenue',
              key: const ValueKey('payment-in-revenue'),
              kind: ButtonKind.main,
              onPressed: () {
                final actions = ref.read(appActionsProvider);
                ref.read(revenueDateProvider.notifier).set(day);
                Navigator.of(context).pop();
                actions.selectTab(AppTab.revenue);
              },
            ),
      child: Column(
        key: const ValueKey('payment-window'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatMoney(cents, ref.watch(currencyProvider)),
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: Dt.s2),
          Text(
            paymentName(card.title),
            style: theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: Dt.s12),
          Divider(height: 1, color: c.border),
          const SizedBox(height: Dt.s8),
          for (final (what, value) in [
            if (day != null) ('Day', Dates.longDayYear.format(day)),
            if (card.text('about').isNotEmpty) ('For', card.text('about')),
            if (card.title.isNotEmpty) ('Details', card.title),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(76),
                    child: Text(
                      what,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      value,
                      style: theme.textTheme.bodyMedium,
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

/// Something of the app in a message: what it is, its name and the few
/// facts that matter, as they are now. Pressed, it opens.
class ChatSharedCard extends ConsumerWidget {
  const ChatSharedCard({
    super.key,
    required this.card,
    required this.width,
    required this.soft,
    required this.base,
    required this.small,
    this.going = false,
  });

  final SharedCard card;
  final double width;
  final Color soft;
  final TextStyle base;
  final TextStyle small;

  /// Its message is still on its way.
  final bool going;

  static final _day = Dates.dayMonth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final ok = card.ok;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall!.copyWith(color: small.color);
    final fact = text.labelMedium!.copyWith(
      color: base.color,
      fontWeight: FontWeight.w400,
    );
    final (line, facts) = ok ? _about(ref) : ('', const <(String, String)>[]);
    return SizedBox(
      width: width,
      child: Material(
        color: soft,
        borderRadius: BorderRadius.circular(Dt.rMd),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: !ok || going ? null : () => openSharedCard(context, ref, card),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.neutralBg,
                        borderRadius: BorderRadius.circular(Dt.rSm),
                      ),
                      child: Icon(
                        ok ? sharedIcon(card) : Icons.lock_outline_rounded,
                        size: 20,
                        color: ok ? c.textSecondary : c.textMuted,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ok ? sharedTitle(card) : sharedName(card),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall!.copyWith(color: base.color),
                          ),
                          Text(
                            ok ? line : 'Not open to you, or it’s gone',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (facts.isNotEmpty) const SizedBox(height: 7),
                for (final (what, value) in facts)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 1, 2, 1),
                    child: what.isEmpty
                        ? Text(
                            value,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: fact,
                          )
                        : Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: Text(
                                  what,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: muted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 3,
                                child: what == 'Status'
                                    ? Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: AppTag(value),
                                      )
                                    : Text(
                                        value,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: fact,
                                      ),
                              ),
                            ],
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The line under its name, and its facts.
  (String, List<(String, String)>) _about(WidgetRef ref) {
    final who = card.text('who');
    String join(List<String> parts) =>
        parts.where((p) => p.isNotEmpty).join(' · ');
    switch (card.kind) {
      case SharedKind.task:
        final review = ReviewState.fromCode(card.text('review'));
        final due = card.date('due');
        return (
          join(['Task', who]),
          [
            if (card.text('status').isNotEmpty)
              (
                'Status',
                review == ReviewState.none
                    ? ReportStatus.fromCode(card.text('status')).label
                    : review.label,
              ),
            if (due != null) ('Due', _day.format(due)),
          ],
        );
      case SharedKind.table:
        return _record(ref);
      case SharedKind.student:
        return (
          join(['Student', card.text('about')]),
          [
            if (card.text('status').isNotEmpty) ('Status', card.text('status')),
            if (who.isNotEmpty) ('Contact', who),
          ],
        );
      case SharedKind.client:
        return (
          'Client',
          [
            for (final a in card.list('applications').take(3))
              (
                [
                  for (final k in ['rto', 'country'])
                    if ('${a[k] ?? ''}'.trim().isNotEmpty) '${a[k]}'.trim(),
                ].join(', '),
                '${a['status'] ?? ''}'.trim(),
              ),
          ].where((f) => f.$1.isNotEmpty && f.$2.isNotEmpty).toList(),
        );
      case SharedKind.news:
        final at = card.date('at')?.toLocal();
        return (
          join(['News', who, if (at != null) _day.format(at)]),
          [if (card.text('about').isNotEmpty) ('', card.text('about'))],
        );
      case SharedKind.revenue:
        return _revenue(ref);
      case SharedKind.payment:
        final day = card.date('date');
        return (
          join([
            card.number('cents') < 0 ? 'Refund' : 'Payment',
            if (day != null) _day.format(day),
          ]),
          [
            (
              'Amount',
              formatMoney(card.number('cents'), ref.watch(currencyProvider)),
            ),
            if (card.text('about').isNotEmpty) ('For', card.text('about')),
          ],
        );
      case SharedKind.page:
        return ('Page in S&A Hub', const []);
      case null:
        return ('Update S&A Hub to see this', const []);
    }
  }

  (String, List<(String, String)>) _revenue(WidgetRef ref) {
    final from = card.date('from');
    final to = card.date('to');
    if (from == null || to == null) return ('', const []);
    final currency = ref.watch(currencyProvider);
    final cents = card.number('cents');
    final before = card.number('before_cents');
    final n = card.number('count');
    return (
      from == to ? _day.format(from) : shortRangeLabel(from, to),
      [
        if (!going) ...[
          ('Received', formatMoney(cents, currency)),
          ('Payments', '$n'),
          (
            from == to ? 'Day before' : 'Before that',
            formatMoney(before, currency),
          ),
        ],
      ],
    );
  }

  (String, List<(String, String)>) _record(WidgetRef ref) {
    final table = card.json['table'];
    if (table is! Map) {
      return (
        card.link.split('/').length > 4 ? card.text('about') : 'Table',
        [
          if (card.link.split('/').length <= 4 && card.text('about').isNotEmpty)
            ('', card.text('about')),
        ],
      );
    }
    final j = table.cast<String, Object?>();
    final data = GridData.fromJson({...j, 'full': true});
    final row = data.rows.firstOrNull;
    final people = data.fields.any((f) => f.type == GridType.people)
        ? ref.watch(staffDirectoryProvider).value
        : null;
    final words = GridWords(
      people: {for (final p in people ?? const []) p.id: p.fullName},
    );
    return (
      '${j['name'] ?? ''}',
      [
        if (row != null)
          for (final f in data.fields.skip(1))
            if (f.type != GridType.links && f.type != GridType.files)
              if (words.text(f, row[f]).trim() case final t when t.isNotEmpty)
                (f.name, GridWords.oneLine(t)),
      ].take(4).toList(),
    );
  }
}
