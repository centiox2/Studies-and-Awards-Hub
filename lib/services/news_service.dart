import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'news_digest.dart';

export 'news_digest.dart';

/// The countries the News Centre follows, in display order.
enum NewsCountry {
  australia('Australia'),
  uk('United Kingdom'),
  germany('Germany'),
  canada('Canada'),
  newZealand('New Zealand', 'new_zealand'),
  ireland('Ireland'),
  kenya('Kenya'),
  international('International');

  const NewsCountry(this.label, [String? code]) : code = code ?? '';
  final String label;
  final String code;

  /// The value stored online.
  String get id => code.isEmpty ? name : code;

  static NewsCountry? of(String? id) =>
      values.where((c) => c.id == id).firstOrNull;
}

enum NewsCategory {
  studentVisas('Student visas', 'student_visas'),
  immigrationPolicy('Immigration policy', 'immigration_policy'),
  visaFees('Visa fees', 'visa_fees'),
  financialRequirements('Financial requirements', 'financial_requirements'),
  workRights('Work rights', 'work_rights'),
  universityUpdates('University updates', 'university_updates'),
  scholarships('Scholarships', 'scholarships');

  const NewsCategory(this.label, this.id);
  final String label;
  final String id;

  static NewsCategory? of(String? id) =>
      values.where((c) => c.id == id).firstOrNull;
}

/// Who publishes a source.
enum SourceKind {
  official('Official', 'official'),
  news('News outlet', 'news');

  const SourceKind(this.label, this.id);
  final String label;
  final String id;

  static SourceKind of(String? id) =>
      values.where((k) => k.id == id).firstOrNull ?? official;
}

/// Why a story is in the highlights at the top of the News page.
enum NewsHighlight {
  featured('Featured', 'featured'),
  important('Important change', 'important'),
  breaking('Breaking', 'breaking');

  const NewsHighlight(this.label, this.id);
  final String label;
  final String id;

  static NewsHighlight? of(String? id) =>
      values.where((h) => h.id == id).firstOrNull;
}

/// Where a policy change stands, as the official source puts it.
enum ChangeStatus {
  proposed('Proposed', 'proposed'),
  announced('Announced', 'announced'),
  inEffect('In effect', 'in_effect');

  const ChangeStatus(this.label, this.id);
  final String label;
  final String id;

  static ChangeStatus? of(String? id) =>
      values.where((c) => c.id == id).firstOrNull;
}

class NewsArticle {
  const NewsArticle({
    required this.id,
    required this.title,
    required this.summary,
    required this.url,
    required this.publishedAt,
    required this.source,
    required this.sourceId,
    required this.language,
    required this.country,
    required this.categories,
    required this.status,
    required this.effectiveDate,
    required this.studentVisa,
    required this.important,
    required this.featured,
    required this.saved,
    this.imageUrl,
    this.sourceLogo,
    this.sourceKind = SourceKind.official,
    this.hidden = false,
    this.corrected = false,
    this.highlight,
  });

  final int id;
  final String title;
  final String summary;
  final Uri url;
  final DateTime publishedAt;
  final String source;
  final int sourceId;
  final String language;
  final NewsCountry? country;
  final List<NewsCategory> categories;
  final ChangeStatus? status;
  final DateTime? effectiveDate;
  final bool studentVisa;
  final bool important;
  final bool featured;
  final bool saved;

  /// The story's picture (from the feed or the page's preview image) and
  /// the publisher's logo, both loaded from the official site. Null when
  /// missing or not a plain https link.
  final Uri? imageUrl;
  final Uri? sourceLogo;

  /// An official authority, or a news outlet (no status, never highlighted).
  final SourceKind sourceKind;
  bool get isNews => sourceKind == SourceKind.news;

  /// Set on highlights only: why the story is there.
  final NewsHighlight? highlight;

  /// Admin only.
  final bool hidden;
  final bool corrected;

  factory NewsArticle.fromJson(Map<String, dynamic> j) => NewsArticle(
    id: (j['id'] as num).toInt(),
    title: j['title'] as String? ?? '',
    summary: j['summary'] as String? ?? '',
    url: Uri.parse(j['url'] as String),
    publishedAt: DateTime.parse(j['published_at'] as String).toLocal(),
    source: j['source'] as String? ?? '',
    sourceId: (j['source_id'] as num?)?.toInt() ?? 0,
    language: j['language'] as String? ?? 'en',
    country: NewsCountry.of(j['country'] as String?),
    categories: [
      for (final c in (j['categories'] as List? ?? const []))
        ?NewsCategory.of(c as String?),
    ],
    status: ChangeStatus.of(j['change_status'] as String?),
    effectiveDate: j['effective_date'] == null
        ? null
        : DateTime.tryParse(j['effective_date'] as String),
    studentVisa: j['student_visa'] == true,
    important: j['important'] == true,
    featured: j['featured'] == true,
    saved: j['saved'] == true,
    imageUrl: newsPictureUrl(j['image_url']),
    sourceLogo: newsPictureUrl(j['source_logo']),
    sourceKind: SourceKind.of(j['source_kind'] as String?),
    hidden: j['hidden'] == true,
    corrected: j['corrected'] == true,
    highlight: NewsHighlight.of(j['highlight'] as String?),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'summary': summary,
    'url': url.toString(),
    'published_at': publishedAt.toUtc().toIso8601String(),
    'source': source,
    'source_id': sourceId,
    'language': language,
    'country': country?.id,
    'categories': [for (final c in categories) c.id],
    'change_status': status?.id,
    'effective_date': effectiveDate?.toIso8601String().substring(0, 10),
    'student_visa': studentVisa,
    'important': important,
    'featured': featured,
    'saved': saved,
    'image_url': imageUrl?.toString(),
    'source_logo': sourceLogo?.toString(),
    'source_kind': sourceKind.id,
    'hidden': hidden,
    'corrected': corrected,
    'highlight': highlight?.id,
  };

  /// Only links back to the official page are opened.
  bool get safeLink => url.scheme == 'https' && url.host.isNotEmpty;

  NewsArticle copyWith({bool? saved}) =>
      NewsArticle.fromJson({...toJson(), 'saved': saved ?? this.saved});
}

/// A picture link the app may load: https with a host, nothing else.
Uri? newsPictureUrl(Object? raw) {
  if (raw is! String || raw.isEmpty || raw.length > 600) return null;
  final uri = Uri.tryParse(raw);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
      ? uri
      : null;
}

/// What the list shows.
class NewsQuery {
  const NewsQuery({
    this.text = '',
    this.country,
    this.category,
    this.view = NewsView.latest,
    this.kind,
  });

  final String text;
  final NewsCountry? country;
  final NewsCategory? category;
  final NewsView view;

  /// Null: every source.
  final SourceKind? kind;

  bool get isDefault =>
      text.isEmpty &&
      country == null &&
      category == null &&
      kind == null &&
      view == NewsView.latest;

  NewsQuery copyWith({
    String? text,
    NewsCountry? Function()? country,
    NewsCategory? Function()? category,
    NewsView? view,
    SourceKind? Function()? kind,
  }) => NewsQuery(
    text: text ?? this.text,
    country: country == null ? this.country : country(),
    category: category == null ? this.category : category(),
    view: view ?? this.view,
    kind: kind == null ? this.kind : kind(),
  );

  @override
  bool operator ==(Object other) =>
      other is NewsQuery &&
      other.text == text &&
      other.country == country &&
      other.category == category &&
      other.view == view &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(text, country, category, view, kind);
}

enum NewsView { today, latest, important, saved }

class NewsPage {
  const NewsPage(this.items, {required this.more});
  final List<NewsArticle> items;
  final bool more;
}

class NewsSource {
  const NewsSource({
    required this.id,
    required this.name,
    required this.country,
    required this.url,
    required this.language,
    required this.keywords,
    required this.enabled,
    required this.verifiedAt,
    required this.lastCheckedAt,
    required this.lastSuccessAt,
    required this.lastError,
    required this.failures,
    required this.articles,
    this.logoUrl,
    this.kind = SourceKind.official,
  });

  final int id;
  final String name;
  final NewsCountry? country;
  final String url;
  final String language;
  final List<String> keywords;
  final bool enabled;
  final DateTime? verifiedAt;
  final DateTime? lastCheckedAt;
  final DateTime? lastSuccessAt;
  final String? lastError;
  final int failures;
  final int articles;
  final Uri? logoUrl;
  final SourceKind kind;

  static DateTime? _time(Object? v) =>
      v == null ? null : DateTime.tryParse(v as String)?.toLocal();

  factory NewsSource.fromJson(Map<String, dynamic> j) => NewsSource(
    id: (j['id'] as num).toInt(),
    name: j['name'] as String? ?? '',
    country: NewsCountry.of(j['country'] as String?),
    url: j['url'] as String? ?? '',
    language: j['language'] as String? ?? 'en',
    keywords: [for (final k in (j['keywords'] as List? ?? const [])) '$k'],
    enabled: j['enabled'] == true,
    verifiedAt: _time(j['verified_at']),
    lastCheckedAt: _time(j['last_checked_at']),
    lastSuccessAt: _time(j['last_success_at']),
    lastError: j['last_error'] as String?,
    failures: (j['failures'] as num?)?.toInt() ?? 0,
    articles: (j['articles'] as num?)?.toInt() ?? 0,
    logoUrl: newsPictureUrl(j['logo_url']),
    kind: SourceKind.of(j['kind'] as String?),
  );
}

class NewsRun {
  const NewsRun({
    required this.trigger,
    required this.startedAt,
    required this.finishedAt,
    required this.ok,
    required this.failed,
    required this.added,
  });
  final String trigger;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final int ok;
  final int failed;
  final int added;

  factory NewsRun.fromJson(Map<String, dynamic> j) => NewsRun(
    trigger: j['trigger'] as String? ?? '',
    startedAt: DateTime.parse(j['started_at'] as String).toLocal(),
    finishedAt: NewsSource._time(j['finished_at']),
    ok: (j['sources_ok'] as num?)?.toInt() ?? 0,
    failed: (j['sources_failed'] as num?)?.toInt() ?? 0,
    added: (j['added'] as num?)?.toInt() ?? 0,
  );
}

/// What the error codes from the server mean, for people.
String newsErrorMessage(Object error) {
  final text = '$error';
  // The server answered, but has no News functions yet (PGRST202).
  if (text.contains('needs_update') || text.contains('PGRST202')) {
    return 'News isn’t set up on the server yet. An admin needs to apply '
        'the News update to the online database.';
  }
  if (text.contains('not_allowed')) {
    return 'Your account doesn’t include the News page. Ask an admin.';
  }
  if (text.contains('admin_required')) return 'Only an admin can do that.';
  if (text.contains('collection_running')) {
    return 'A collection is already running. Try again in a minute.';
  }
  if (text.contains('source_not_verified')) {
    return 'Check this source first. It can be turned on once a check '
        'succeeds.';
  }
  if (text.contains('invalid_url')) {
    return 'Enter the feed’s full https:// address.';
  }
  if (text.contains('research_running')) {
    return 'Research is already running. It takes a minute or two.';
  }
  if (text.contains('news_ai_key_required')) {
    return 'Add a News AI key in Settings first.';
  }
  if (error is CloudException && error.code == 'busy') {
    return 'The server is busy with another News job. Try again in a minute.';
  }
  if (text.contains('job_not_configured')) {
    return 'Collection isn’t set up on the server yet.';
  }
  if (text.contains('not_signed_in')) return 'Sign in again to read the news.';
  return 'Couldn’t reach the news service. Check your connection.';
}

/// Plain-language reason a source last failed.
String sourceErrorLabel(String code) => switch (code) {
  'timeout' => 'Didn’t respond in time',
  'too_large' => 'Feed too large',
  'not_a_feed' => 'Not an RSS or Atom feed',
  'fetch_failed' => 'Couldn’t connect',
  _ when code.startsWith('http_') => 'Server error ${code.substring(5)}',
  _ => code,
};

class NewsService {
  NewsService(this._call);
  final Future<Object?> Function(String, [Map<String, Object?>?]) _call;

  static const pageSize = 30;

  Future<NewsPage> list(NewsQuery q, {NewsArticle? after}) async {
    final result = await _call('news_list', {
      'p_query': q.text.trim().isEmpty ? null : q.text.trim(),
      'p_country': q.country?.id,
      'p_category': q.category?.id,
      'p_saved': q.view == NewsView.saved,
      'p_important': q.view == NewsView.important,
      'p_before_at': after?.publishedAt.toUtc().toIso8601String(),
      'p_before_id': after?.id,
      'p_limit': pageSize,
      'p_kind': q.kind?.id,
    });
    final map = Map<String, dynamic>.from(result as Map);
    return NewsPage([
      for (final j in map['items'] as List)
        NewsArticle.fromJson(Map<String, dynamic>.from(j as Map)),
    ], more: map['more'] == true);
  }

  Future<List<NewsArticle>> highlights() async => [
    for (final j in (await _call('news_highlights') as List))
      NewsArticle.fromJson(Map<String, dynamic>.from(j as Map)),
  ];

  Future<void> bookmark(int id, bool saved) =>
      _call('news_bookmark', {'p_article': id, 'p_saved': saved});

  Future<(List<NewsSource>, List<NewsRun>)> sources() async {
    final map = Map<String, dynamic>.from(await _call('news_sources') as Map);
    return (
      [
        for (final j in map['sources'] as List)
          NewsSource.fromJson(Map<String, dynamic>.from(j as Map)),
      ],
      [
        for (final j in map['runs'] as List)
          NewsRun.fromJson(Map<String, dynamic>.from(j as Map)),
      ],
    );
  }

  Future<void> saveSource({
    int? id,
    required String name,
    required NewsCountry country,
    required String url,
    required String language,
    required List<String> keywords,
    required bool enabled,
    SourceKind kind = SourceKind.official,
  }) => _call('news_source_save', {
    'p_id': id,
    'p_name': name.trim(),
    'p_country': country.id,
    'p_url': url.trim(),
    'p_language': language,
    'p_keywords': keywords,
    'p_enabled': enabled,
    'p_kind': kind.id,
  });

  Future<void> updateArticle(
    int id, {
    bool? featured,
    bool? hidden,
    NewsCountry? country,
    List<NewsCategory>? categories,
    String? status,
    DateTime? effectiveDate,
    bool clearEffectiveDate = false,
  }) => _call('news_article_update', {
    'p_id': id,
    'p_featured': featured,
    'p_hidden': hidden,
    'p_country': country?.id,
    'p_categories': categories == null
        ? null
        : [for (final c in categories) c.id],
    'p_status': status,
    // (Nothing leaves it as it is, so taking it off has a word of its own.)
    'p_effective_date': clearEffectiveDate
        ? '-infinity'
        : effectiveDate?.toIso8601String().substring(0, 10),
  });

  Future<void> collectNow({int? source}) =>
      _call('news_collect_now', {'p_source': source});

  /// The day's news brief (today when [day] is null).
  Future<NewsToday> today({DateTime? day}) async => NewsToday.fromJson(
    Map<String, dynamic>.from(
      await _call('news_today', {
        if (day != null) 'p_date': day.toIso8601String().substring(0, 10),
      }) as Map,
    ),
  );

  /// Admin: start today's research now.
  Future<void> researchNow() => _call('news_ai_research_now');

  /// Admin: the News AI's settings (never the key itself).
  Future<Map<String, dynamic>> aiSettings() async =>
      Map<String, dynamic>.from(await _call('news_ai_settings') as Map);

  /// Admin: saves the News AI settings. [provider] is `gemini` or
  /// `openrouter`; [model] and [key] are that provider's, and [key]
  /// replaces its saved key. The other provider's settings are kept.
  Future<void> configureAi({
    required bool enabled,
    required String model,
    String? key,
    String provider = 'gemini',
  }) {
    final replacement = key?.trim();
    return _call('news_ai_configure', {
      'p_enabled': enabled,
      'p_model': model.trim(),
      'p_provider': provider,
      if (replacement != null && replacement.isNotEmpty) 'p_key': replacement,
    });
  }
}

final newsServiceProvider = Provider<NewsService>(
  (ref) =>
      NewsService(ref.read(cloudSyncProvider.notifier).callAsUserWhenReady),
);

final newsQueryProvider = NotifierProvider<NewsQueryNotifier, NewsQuery>(
  NewsQueryNotifier.new,
);

class NewsQueryNotifier extends Notifier<NewsQuery> {
  @override
  NewsQuery build() => const NewsQuery();
  void set(NewsQuery q) => state = q;
}

/// The list for the current query, a page at a time. The first page of
/// the default view is kept on this device, so the news can still be read
/// offline (marked as a saved copy).
class NewsFeedState {
  const NewsFeedState({
    this.items = const [],
    this.more = false,
    this.loadingMore = false,
    this.offlineCopy = false,
    this.readAt,
  });
  final List<NewsArticle> items;
  final bool more;
  final bool loadingMore;
  final bool offlineCopy;

  /// When its first page was read.
  final DateTime? readAt;

  NewsFeedState copyWith({
    List<NewsArticle>? items,
    bool? more,
    bool? loadingMore,
    bool? offlineCopy,
  }) => NewsFeedState(
    items: items ?? this.items,
    more: more ?? this.more,
    loadingMore: loadingMore ?? this.loadingMore,
    offlineCopy: offlineCopy ?? this.offlineCopy,
    readAt: readAt,
  );
}

/// Retries only network failures, twice and quickly; an answer from the
/// server (not allowed, needs an update) is shown at once.
Duration? newsRetry(int count, Object error) =>
    error is CloudException || count >= 2 ? null : const Duration(seconds: 2);

final newsFeedProvider = AsyncNotifierProvider<NewsFeedNotifier, NewsFeedState>(
  NewsFeedNotifier.new,
  retry: newsRetry,
);

/// Stories saved or taken off Saved here, by id: an open story that isn't
/// in the list (a highlight, or one just taken off Saved) still shows it.
final newsSavedHereProvider = NotifierProvider<NewsSavedHere, Map<int, bool>>(
  NewsSavedHere.new,
);

class NewsSavedHere extends Notifier<Map<int, bool>> {
  @override
  Map<int, bool> build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return const {};
  }

  void set(int id, bool saved) => state = {...state, id: saved};
}

class NewsFeedNotifier extends AsyncNotifier<NewsFeedState> {
  String get _cacheKey =>
      'news.cache.${ref.read(currentUserProvider)?.id ?? 0}';

  @override
  Future<NewsFeedState> build() async {
    final query = ref.watch(newsQueryProvider);
    ref.watch(currentUserProvider.select((u) => u?.id));
    final service = ref.watch(newsServiceProvider);
    try {
      final page = await service.list(query);
      if (query.isDefault) {
        ref
            .read(uiPrefProvider)
            .set(
              _cacheKey,
              jsonEncode([for (final a in page.items) a.toJson()]),
            );
      }
      return NewsFeedState(
        items: page.items,
        more: page.more,
        readAt: DateTime.now(),
      );
    } catch (error) {
      final cached = query.isDefault ? _cached() : null;
      if (cached != null && cached.isNotEmpty) {
        return NewsFeedState(
          items: cached,
          offlineCopy: true,
          readAt: DateTime.now(),
        );
      }
      rethrow;
    }
  }

  List<NewsArticle>? _cached() {
    final raw = ref.read(uiPrefProvider).get(_cacheKey);
    if (raw == null) return null;
    try {
      return [
        for (final j in jsonDecode(raw) as List)
          NewsArticle.fromJson(Map<String, dynamic>.from(j as Map)),
      ];
    } catch (_) {
      return null;
    }
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null ||
        !current.more ||
        current.loadingMore ||
        current.items.isEmpty) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true));
    final query = ref.read(newsQueryProvider);
    // Something else was looked for meanwhile, or it was read again: this
    // page isn't that list's.
    bool same() =>
        ref.mounted &&
        ref.read(newsQueryProvider) == query &&
        (state.value?.loadingMore ?? false) &&
        state.value?.readAt == current.readAt;
    try {
      final page = await ref
          .read(newsServiceProvider)
          .list(query, after: current.items.last);
      if (!same()) return;
      // (With what was saved or taken off Saved while it was read.)
      final now = state.value!;
      final seen = {for (final a in now.items) a.id};
      state = AsyncData(
        now.copyWith(
          items: [
            ...now.items,
            for (final a in page.items)
              if (!seen.contains(a.id)) a,
          ],
          more: page.more,
          loadingMore: false,
        ),
      );
    } catch (_) {
      if (same()) state = AsyncData(state.value!.copyWith(loadingMore: false));
      rethrow;
    }
  }

  /// Saves or unsaves, showing the change at once and undoing it if the
  /// server refuses.
  Future<void> setSaved(NewsArticle article, bool saved) async {
    void apply(bool value) {
      final current = state.value;
      if (current == null) return;
      final inSavedView = ref.read(newsQueryProvider).view == NewsView.saved;
      state = AsyncData(
        current.copyWith(
          items: [
            for (final a in current.items)
              if (a.id != article.id)
                a
              else if (!(inSavedView && !value))
                a.copyWith(saved: value),
          ],
        ),
      );
    }

    final here = ref.read(newsSavedHereProvider.notifier);
    here.set(article.id, saved);
    apply(saved);
    try {
      await ref.read(newsServiceProvider).bookmark(article.id, saved);
      ref.invalidate(newsHighlightsProvider);
    } catch (_) {
      if (ref.mounted) here.set(article.id, !saved);
      ref.invalidateSelf();
      rethrow;
    }
  }
}

final newsHighlightsProvider = FutureProvider.autoDispose<List<NewsArticle>>((
  ref,
) {
  ref.watch(currentUserProvider.select((u) => u?.id));
  return ref.watch(newsServiceProvider).highlights();
}, retry: newsRetry);

final newsSourcesProvider =
    FutureProvider.autoDispose<(List<NewsSource>, List<NewsRun>)>((ref) {
      ref.watch(currentUserProvider.select((u) => u?.id));
      return ref.watch(newsServiceProvider).sources();
    }, retry: newsRetry);
