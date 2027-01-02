import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/news_service.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/kept_pages.dart';
import '../../widgets/sliver_card.dart';
import 'country_flag.dart';
import 'news_highlights.dart';
import 'news_pictures.dart';
import 'news_reader_screen.dart';
import 'news_share.dart';
import 'news_sources_screen.dart';
import 'news_today.dart';
import '../../widgets/app_select.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';
import '../../services/open_outside.dart';
import '../../models/dates.dart';

/// Opens an article's official page in the browser. A provider so tests
/// can see what would be opened.
final newsLinkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => openOutside(uri),
);

/// Opens [a] on its own site, in the browser.
Future<void> openNewsSite(
  BuildContext context,
  WidgetRef ref,
  NewsArticle a,
) async {
  if (!a.safeLink) return;
  final opened = await ref.read(newsLinkOpenerProvider)(a.url);
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Couldn’t open the browser.')));
  }
}

/// The Immigration News Centre: official announcements from the
/// countries the team works with, newest first.
class NewsScreen extends ConsumerStatefulWidget {
  const NewsScreen({super.key});

  @override
  ConsumerState<NewsScreen> createState() => _NewsScreenState();
}

class _NewsScreenState extends ConsumerState<NewsScreen> {
  late final TextEditingController _search = TextEditingController(
    text: ref.read(newsQueryProvider).text,
  );
  final _scroll = ScrollController();
  Timer? _debounce;
  Timer? _live;

  /// News is collected every hour: what's shown is read again when it's
  /// older than this, so the page left open all day isn't yesterday's.
  static const _old = Duration(minutes: 20);
  DateTime _todayRead = DateTime.now();
  bool _active = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _live = Timer.periodic(const Duration(minutes: 5), (_) => _catchUp());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageActivity.of(context);
    if (active && !_active) Future.microtask(_catchUp);
    _active = active;
  }

  void _catchUp() {
    if (!mounted || !PageActivity.read(context)) return;
    // Not under someone reading further down.
    if (_scroll.hasClients && _scroll.offset > 200) return;
    final now = DateTime.now();
    final query = ref.read(newsQueryProvider);
    if (query.view == NewsView.today) {
      if (now.difference(_todayRead) < _old) return;
      _todayRead = now;
      ref.invalidate(newsTodayProvider);
    } else if (query.isDefault) {
      final feed = ref.read(newsFeedProvider);
      final read = feed.value?.readAt;
      if (feed.isLoading || read == null || now.difference(read) < _old) return;
      ref.invalidate(newsFeedProvider);
      ref.invalidate(newsHighlightsProvider);
    }
  }

  @override
  void dispose() {
    _live?.cancel();
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (ref.read(newsQueryProvider).view == NewsView.today) return;
    if (_scroll.position.extentAfter < 400) {
      unawaited(
        ref.read(newsFeedProvider.notifier).loadMore().catchError((_) {}),
      );
    }
  }

  void _setQuery(NewsQuery q) => ref.read(newsQueryProvider.notifier).set(q);

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      _setQuery(ref.read(newsQueryProvider).copyWith(text: text.trim()));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final query = ref.watch(newsQueryProvider);
    final todayView = query.view == NewsView.today;
    // The Today tab has its own data: the list isn't loaded behind it.
    final feed = todayView
        ? const AsyncValue<NewsFeedState>.data(NewsFeedState())
        : ref.watch(newsFeedProvider);
    final admin = ref.watch(isAdminProvider);
    final width = MediaQuery.sizeOf(context).width;
    final pad = clarityHPad(context);

    Widget pill(String label, bool selected, VoidCallback onTap, {Key? key}) =>
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Material(
            color: selected ? c.selectedBg : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rSm),
              side: BorderSide(color: selected ? c.borderStrong : c.border),
            ),
            child: InkWell(
              key: key,
              borderRadius: BorderRadius.circular(Dt.rSm),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? c.text : c.textMuted,
                  ),
                ),
              ),
            ),
          ),
        );

    final searchField = SearchField(
      key: const ValueKey('news-search'),
      controller: _search,
      onChanged: _onSearch,
      onSubmitted: (t) {
        _debounce?.cancel();
        _setQuery(query.copyWith(text: t.trim()));
      },
      onClear: () {
        _debounce?.cancel();
        _setQuery(ref.read(newsQueryProvider).copyWith(text: ''));
      },
      hint: 'Search news',
    );
    final countryMenu = PopupMenuButton<String>(
      key: const ValueKey('news-country'),
      tooltip: 'Country',
      initialValue: query.country?.id ?? 'all',
      onSelected: (v) =>
          _setQuery(query.copyWith(country: () => NewsCountry.of(v))),
      itemBuilder: (_) => [
        const PopupMenuItem(
          height: Dt.menuRow,
          key: ValueKey('news-country-all'),
          value: 'all',
          child: Text('All countries'),
        ),
        for (final country in NewsCountry.values)
          PopupMenuItem(
            height: Dt.menuRow,
            key: ValueKey('news-country-${country.id}'),
            value: country.id,
            child: Row(
              children: [
                CountryFlag(country, height: 13),
                const SizedBox(width: 10),
                Text(country.label),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rSm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.public, size: 16, color: c.textMuted),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                query.country?.label ?? 'All countries',
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
            Icon(Icons.expand_more, size: 16, color: c.textMuted),
          ],
        ),
      ),
    );
    final kindMenu = PopupMenuButton<String>(
      key: const ValueKey('news-kind'),
      tooltip: 'Sources',
      initialValue: query.kind?.id ?? 'all',
      onSelected: (v) => _setQuery(
        query.copyWith(kind: () => v == 'all' ? null : SourceKind.of(v)),
      ),
      itemBuilder: (_) => const [
        PopupMenuItem(
          height: Dt.menuRow,
          key: ValueKey('news-kind-all'),
          value: 'all',
          child: Text('All sources'),
        ),
        PopupMenuItem(
          height: Dt.menuRow,
          key: ValueKey('news-kind-official'),
          value: 'official',
          child: Text('Official sources'),
        ),
        PopupMenuItem(
          height: Dt.menuRow,
          key: ValueKey('news-kind-news'),
          value: 'news',
          child: Text('News outlets'),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rSm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.feed_outlined, size: 16, color: c.textMuted),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                switch (query.kind) {
                  null => 'All sources',
                  SourceKind.official => 'Official',
                  SourceKind.news => 'News outlets',
                },
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
            Icon(Icons.expand_more, size: 16, color: c.textMuted),
          ],
        ),
      ),
    );
    // Phones: the search gets its own row, so it isn't squeezed.
    final narrow = width < 600;
    final filters = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (narrow) ...[
          searchField,
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [countryMenu, kindMenu]),
        ] else
          Row(
            children: [
              Expanded(child: searchField),
              const SizedBox(width: 8),
              countryMenu,
              const SizedBox(width: 8),
              kindMenu,
            ],
          ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              pill(
                'All topics',
                query.category == null,
                () => _setQuery(query.copyWith(category: () => null)),
              ),
              for (final cat in NewsCategory.values)
                pill(
                  cat.label,
                  query.category == cat,
                  () => _setQuery(
                    query.copyWith(
                      category: () => query.category == cat ? null : cat,
                    ),
                  ),
                  key: ValueKey('news-category-${cat.id}'),
                ),
            ],
          ),
        ),
      ],
    );

    Widget one(Widget child) => SliverToBoxAdapter(child: child);
    final List<Widget> body = feed.when(
      // The shape of the feed while it loads.
      loading: () => [
        one(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Skeleton(cards: 2, lines: 6),
          ),
        ),
      ],
      error: (error, _) => [
        one(
          EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'News isn’t available right now',
            message: newsErrorMessage(error),
            onRetry: () => ref.refresh(newsFeedProvider.future),
          ),
        ),
      ],
      data: (state) {
        if (state.items.isEmpty) {
          return [
            one(
              EmptyState(
                icon: query.view == NewsView.saved
                    ? Icons.bookmark_border
                    : Icons.newspaper_outlined,
                title: query.view == NewsView.saved
                    ? 'No saved articles'
                    : query.isDefault
                    ? 'No news collected yet'
                    : 'Nothing matches',
                message: query.view == NewsView.saved
                    ? 'Save an article to find it here later.'
                    : query.isDefault
                    ? 'Official sources are checked every hour.'
                    : 'Try another search, country or topic.',
              ),
            ),
          ];
        }
        return [
          if (state.offlineCopy)
            one(
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Offline: showing the news saved on this device.',
                  key: const ValueKey('news-offline'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.warningFg,
                  ),
                ),
              ),
            ),
          SliverCard(
            sliver: SliverList.builder(
              itemCount: state.items.length,
              itemBuilder: (_, i) =>
                  _ArticleRow(article: state.items[i], divider: i > 0),
            ),
          ),
          if (state.more)
            one(
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Center(
                  child: state.loadingMore
                      ? const LogoLoading(size: 20)
                      : TextButton(
                          key: const ValueKey('news-more'),
                          onPressed: () => ref
                              .read(newsFeedProvider.notifier)
                              .loadMore()
                              .catchError((_) {}),
                          child: const TrText('Show more'),
                        ),
                ),
              ),
            ),
        ];
      },
    );

    return RefreshIndicator(
      onRefresh: () async {
        if (todayView) {
          try {
            ref.invalidate(newsTodayProvider);
            await ref.read(newsTodayProvider.future);
          } catch (_) {
            // The tab shows the error.
          }
          return;
        }
        ref.invalidate(newsHighlightsProvider);
        await ref.refresh(newsFeedProvider.future).catchError((_) {
          return const NewsFeedState();
        });
      },
      child: CustomScrollView(
        key: const ValueKey('news-page'),
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: EdgeInsets.only(top: width < 600 ? 4 : 12, bottom: 28),
            sliver: SliverWidth(
              max: Dt.contentMaxWidth,
              pad: pad,
              sliver: SliverMainAxisGroup(
                slivers: [
                  one(
                    UnderlineTabs<NewsView>(
                      key: const ValueKey('news-view'),
                      tabs: const [
                        (NewsView.today, 'Today'),
                        (NewsView.latest, 'Latest'),
                        (NewsView.important, 'Important'),
                        (NewsView.saved, 'Saved'),
                      ],
                      selected: query.view,
                      onChanged: (v) => _setQuery(query.copyWith(view: v)),
                      trailing: admin && width >= 600
                          ? OutlinedButton.icon(
                              key: const ValueKey('news-sources'),
                              onPressed: () => openNewsSources(context),
                              icon: const Icon(Icons.rss_feed, size: 18),
                              label: const Text('Sources'),
                            )
                          : admin
                          // Phones: its sign alone, so the tabs keep the room.
                          ? IconButton(
                              key: const ValueKey('news-sources'),
                              tooltip: 'Sources',
                              onPressed: () => openNewsSources(context),
                              icon: const Icon(Icons.rss_feed),
                            )
                          : null,
                    ),
                  ),
                  one(const SizedBox(height: 16)),
                  if (todayView)
                    one(const NewsTodayView())
                  else ...[
                    one(filters),
                    if (query.isDefault) one(const NewsHighlights()),
                    one(const SizedBox(height: 16)),
                    ...body,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _date(DateTime d) => Dates.dayMonthYear.format(d);

/// "Featured", with a star: apart from the status tags beside it.
class _FeaturedTag extends StatelessWidget {
  const _FeaturedTag();

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 3, 8, 3),
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(Dt.rTag),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 13, color: c.onAccent),
          const SizedBox(width: 3),
          // Very large text in a narrow card: shortened, never cut off.
          Flexible(
            child: Text(
              'Featured',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: Dt.font,
                fontSize: AppText.micro.fontSize,
                fontWeight: FontWeight.w600,
                color: c.onAccent,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.article);
  final NewsArticle article;

  @override
  Widget build(BuildContext context) => StatusPill(
    article.status!.label,
    tone: switch (article.status!) {
      ChangeStatus.proposed => PillTone.neutral,
      ChangeStatus.announced => PillTone.warning,
      ChangeStatus.inEffect => PillTone.positive,
    },
  );
}

class _ArticleRow extends ConsumerWidget {
  const _ArticleRow({required this.article, required this.divider});
  final NewsArticle article;
  final bool divider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final a = article;
    final phone = MediaQuery.sizeOf(context).width < 600;
    return InkWell(
      key: ValueKey('news-article-${a.id}'),
      onTap: () => showNewsArticle(context, a),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
        decoration: BoxDecoration(
          border: divider
              ? Border(top: BorderSide(color: c.borderSubtle))
              : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 14),
              child: phone
                  ? NewsPicture(article: a, width: 72, height: 54)
                  : NewsPicture(article: a, width: 120, height: 76),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: a.hidden ? c.textMuted : c.text,
                      decoration: a.hidden ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  if (a.summary.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      a.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (a.featured) const _FeaturedTag(),
                      if (a.status != null) _StatusPill(a),
                      if (a.isNews) const StatusPill('News'),
                      if (a.hidden) const StatusPill('Hidden'),
                      _Byline(
                        a,
                        parts: [
                          a.source,
                          a.country?.label ?? '',
                          _date(a.publishedAt),
                          if (a.effectiveDate != null)
                            'From ${_date(a.effectiveDate!)}',
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            _SaveButton(article: a),
          ],
        ),
      ),
    );
  }
}

/// "[logo] Source · Country · Date": the logo sits in the text so it
/// wraps with it. Only a real logo: initials are unreadable this small.
class _Byline extends StatelessWidget {
  const _Byline(this.article, {required this.parts, this.logoSize = 14});
  final NewsArticle article;
  final List<String> parts;
  final double logoSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text.rich(
      TextSpan(
        children: [
          if (article.sourceLogo != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: SourceLogo(
                  url: article.sourceLogo,
                  name: article.source,
                  size: logoSize,
                ),
              ),
            ),
          ...() {
            // The country's flag goes just before its name.
            final shown = parts.where((s) => s.isNotEmpty).toList();
            final country = article.country;
            return [
              for (var i = 0; i < shown.length; i++) ...[
                if (i > 0) const TextSpan(text: ' · '),
                if (country != null && shown[i] == country.label)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: CountryFlag(country, height: 10),
                    ),
                  ),
                TextSpan(text: shown[i]),
              ],
            ];
          }(),
        ],
      ),
      style: theme.textTheme.bodySmall?.copyWith(
        color: context.clarity.textMuted,
      ),
    );
  }
}

class _SaveButton extends ConsumerWidget {
  const _SaveButton({required this.article});
  final NewsArticle article;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    return IconButton(
      key: ValueKey('news-save-${article.id}'),
      tooltip: article.saved ? 'Remove from saved' : 'Save',
      onPressed: () => ref
          .read(newsFeedProvider.notifier)
          .setSaved(article, !article.saved)
          .catchError((Object e) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(newsErrorMessage(e))));
          }),
      icon: Icon(
        article.saved ? Icons.bookmark : Icons.bookmark_border,
        size: 20,
        color: article.saved ? c.accent : c.textMuted,
      ),
    );
  }
}

/// The article: what the official source says, where it's from, and a
/// link to read it in full there.
Future<void> showNewsArticle(BuildContext context, NewsArticle article) =>
    showAppDialog<void>(
      page: true,
      context: context,
      builder: (_) => _ArticleDialog(articleId: article.id, initial: article),
    );

class _ArticleDialog extends ConsumerWidget {
  const _ArticleDialog({required this.articleId, required this.initial});
  final int articleId;
  final NewsArticle initial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // The latest copy from the list (saved state changes while open).
    final a =
        ref
            .watch(newsFeedProvider)
            .value
            ?.items
            .where((x) => x.id == articleId)
            .firstOrNull ??
        initial.copyWith(
          saved: ref.watch(newsSavedHereProvider)[articleId] ?? initial.saved,
        );
    final admin = ref.watch(isAdminProvider);
    Future<void> open() => openNewsSite(context, ref, a);
    final story = Column(
      key: const ValueKey('news-details'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (a.imageUrl != null) ...[
          LayoutBuilder(
            builder: (context, box) => NewsPicture(
              article: a,
              width: box.maxWidth,
              // The usual shape of an official preview picture.
              height: (box.maxWidth / 1.91).clamp(120.0, 260.0),
            ),
          ),
          const SizedBox(height: 16),
        ],
        _Byline(
          a,
          logoSize: 18,
          parts: [a.source, a.country?.label ?? '', _date(a.publishedAt)],
        ),
        const SizedBox(height: 8),
        SelectableText(a.title, style: theme.textTheme.titleLarge),
        if (a.isNews) ...[
          const SizedBox(height: 14),
          Container(
            key: const ValueKey('news-outlet-note'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.surfaceRaised,
              borderRadius: BorderRadius.circular(Dt.rSm),
              border: Border.all(color: c.border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const StatusPill('News'),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'A news report, not an official announcement. '
                    'Check the official source before advising '
                    'clients.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (a.status != null || a.featured) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.surfaceRaised,
              borderRadius: BorderRadius.circular(Dt.rSm),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (a.featured) const _FeaturedTag(),
                    if (a.status != null) _StatusPill(a),
                    if (a.effectiveDate != null)
                      Text(
                        'Effective ${_date(a.effectiveDate!)}',
                        key: const ValueKey('news-effective'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                if (a.status != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    a.corrected
                        ? 'Checked and set by an admin. Confirm the '
                              'details on the official page before '
                              'advising clients.'
                        : 'Worked out from the official source’s '
                              'wording. Confirm the details on the '
                              'official page before advising clients.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (a.summary.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Summary from the source', style: microLabel(theme)),
          const SizedBox(height: 6),
          SelectableText(a.summary, style: theme.textTheme.bodyMedium),
        ],
        if (a.language == 'de') ...[
          const SizedBox(height: 8),
          Text(
            'This source publishes in German.',
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ],
        if (a.categories.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final cat in a.categories) StatusPill(cat.label)],
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'Source: ${a.source}\n${a.url}',
          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            if (admin)
              TextButton.icon(
                key: const ValueKey('news-edit'),
                onPressed: () => showNewsArticleEditor(context, a),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const TrText('Edit'),
              ),
            OutlinedButton.icon(
              key: const ValueKey('news-details-save'),
              onPressed: () => ref
                  .read(newsFeedProvider.notifier)
                  .setSaved(a, !a.saved)
                  .catchError((Object e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(newsErrorMessage(e))),
                    );
                  }),
              icon: Icon(
                a.saved ? Icons.bookmark : Icons.bookmark_border,
                size: 18,
              ),
              label: Text(a.saved ? 'Saved' : 'Save'),
            ),
            NewsShareButton(article: a),
            OutlinedButton.icon(
              key: const ValueKey('news-open'),
              onPressed: a.safeLink ? open : null,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Official site'),
            ),
            FilledButton.icon(
              key: const ValueKey('news-read'),
              onPressed: a.safeLink
                  ? () {
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      navigator.push(
                        MaterialPageRoute<void>(
                          builder: (_) => NewsReaderScreen(article: a),
                        ),
                      );
                    }
                  : null,
              icon: const Icon(Icons.article_outlined, size: 18),
              label: const Text('Read full article'),
            ),
          ],
        ),
      ],
    );
    if (PhonePageScope.here(context)) {
      return PhonePageFrame(
        title: Text(a.isNews ? 'News' : 'Announcement'),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          child: story,
        ),
      );
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: story,
        ),
      ),
    );
  }
}

/// Admin: feature or hide an article, and correct its country, topics,
/// status and effective date.
Future<void> showNewsArticleEditor(BuildContext context, NewsArticle article) =>
    showAppDialog<void>(
      page: true,
      context: context,
      builder: (_) => _ArticleEditor(article: article),
    );

class _ArticleEditor extends ConsumerStatefulWidget {
  const _ArticleEditor({required this.article});
  final NewsArticle article;

  @override
  ConsumerState<_ArticleEditor> createState() => _ArticleEditorState();
}

class _ArticleEditorState extends ConsumerState<_ArticleEditor> {
  late bool _featured = widget.article.featured;
  late bool _hidden = widget.article.hidden;
  late NewsCountry? _country = widget.article.country;
  late final Set<NewsCategory> _categories = {...widget.article.categories};
  late ChangeStatus? _status = widget.article.status;
  late DateTime? _effective = widget.article.effectiveDate;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    // Closed while saving: the lists still show the change.
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await ref
          .read(newsServiceProvider)
          .updateArticle(
            widget.article.id,
            featured: _featured,
            hidden: _hidden,
            country: _country,
            categories: [
              for (final c in NewsCategory.values)
                if (_categories.contains(c)) c,
            ],
            status: _status?.id ?? 'none',
            effectiveDate: _effective,
            clearEffectiveDate:
                _effective == null && widget.article.effectiveDate != null,
          );
      container.invalidate(newsFeedProvider);
      container.invalidate(newsHighlightsProvider);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = newsErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialog(
      title: const Text('Edit article'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.article.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
              SwitchListTile(
                key: const ValueKey('news-edit-featured'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Featured'),
                subtitle: const Text('Pinned at the top for everyone'),
                value: _featured,
                onChanged: (v) => setState(() => _featured = v),
              ),
              SwitchListTile(
                key: const ValueKey('news-edit-hidden'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Hidden'),
                subtitle: const Text('Only admins see it'),
                value: _hidden,
                onChanged: (v) => setState(() => _hidden = v),
              ),
              const SizedBox(height: 8),
              AppField(
                'Country',
                child: AppSelect<NewsCountry>(
                  key: const ValueKey('news-edit-country'),
                  value: _country,
                  decoration: const InputDecoration(),
                  items: [
                    for (final c in NewsCountry.values)
                      DropdownMenuItem(value: c, child: Text(c.label)),
                  ],
                  onChanged: (v) => setState(() => _country = v),
                ),
              ),
              const SizedBox(height: 12),
              Text('Topics', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cat in NewsCategory.values)
                    FilterChip(
                      key: ValueKey('news-edit-category-${cat.id}'),
                      label: Text(cat.label),
                      selected: _categories.contains(cat),
                      onSelected: (on) => setState(
                        () =>
                            on ? _categories.add(cat) : _categories.remove(cat),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              AppField(
                'Change status',
                child: AppSelect<ChangeStatus?>(
                  key: const ValueKey('news-edit-status'),
                  value: _status,
                  decoration: const InputDecoration(),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('Not a policy change'),
                    ),
                    for (final s in ChangeStatus.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (v) => setState(() => _status = v),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _effective == null
                          ? 'No effective date'
                          : 'Effective ${_date(_effective!)}',
                    ),
                  ),
                  if (_effective != null)
                    TextButton(
                      key: const ValueKey('news-edit-date-clear'),
                      onPressed: () => setState(() => _effective = null),
                      child: const TrText('Clear'),
                    ),
                  TextButton(
                    key: const ValueKey('news-edit-date'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _effective ?? DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2040),
                      );
                      if (picked != null && mounted) {
                        setState(() => _effective = picked);
                      }
                    },
                    child: const TrText('Set date'),
                  ),
                ],
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.clarity.negativeFg,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
        FilledButton(
          key: const ValueKey('news-edit-save'),
          onPressed: _saving ? null : _save,
          child: WorkingWords(_saving, const TrText('Save')),
        ),
      ],
    );
  }
}
