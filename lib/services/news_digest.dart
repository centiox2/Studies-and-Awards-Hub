import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import 'news_service.dart';

/// How a story could affect the agency.
enum NewsImpact {
  bad('Could hurt us', 'bad'),
  good('Could help us', 'good'),
  watch('Worth watching', 'watch');

  const NewsImpact(this.label, this.id);
  final String label;
  final String id;

  static NewsImpact of(String? id) =>
      values.where((v) => v.id == id).firstOrNull ?? watch;
}

/// What a story in the brief is about.
enum NewsTopic {
  visas('Visas', 'visas'),
  costs('Fees and funds', 'costs'),
  work('Work rights', 'work'),
  study('Universities', 'study'),
  scholarships('Scholarships', 'scholarships'),
  travel('Travel', 'travel'),
  kenya('Kenya', 'kenya'),
  other('Other', 'other');

  const NewsTopic(this.label, this.id);
  final String label;
  final String id;

  static NewsTopic of(String? id) =>
      values.where((v) => v.id == id).firstOrNull ?? other;
}

/// One story in the day's brief. Its link was opened (or found by the
/// search) and its date checked before it was stored.
class DigestItem {
  const DigestItem({
    required this.title,
    required this.summary,
    required this.why,
    required this.impact,
    required this.country,
    required this.topic,
    required this.url,
    required this.source,
    required this.publishedAt,
    required this.dateChecked,
  });

  final String title;
  final String summary;
  final String why;
  final NewsImpact impact;
  final NewsCountry? country;
  final NewsTopic topic;

  /// Null when not a plain https link (never opened then).
  final Uri? url;
  final String source;
  final DateTime? publishedAt;

  /// False when the page gave no date and the AI's date was used.
  final bool dateChecked;

  factory DigestItem.fromJson(Map<String, dynamic> j) {
    final link = Uri.tryParse(j['url'] as String? ?? '');
    return DigestItem(
      title: j['title'] as String? ?? '',
      summary: j['summary'] as String? ?? '',
      why: j['why'] as String? ?? '',
      impact: NewsImpact.of(j['impact'] as String?),
      country: NewsCountry.of(j['country'] as String?),
      topic: NewsTopic.of(j['topic'] as String?),
      url: link != null && link.scheme == 'https' && link.host.isNotEmpty
          ? link
          : null,
      source: j['source'] as String? ?? '',
      publishedAt: DateTime.tryParse(j['published_at'] as String? ?? ''),
      dateChecked: j['date_checked'] == true,
    );
  }
}

/// The day's news brief.
class NewsDigest {
  const NewsDigest({
    required this.date,
    required this.generatedAt,
    required this.overview,
    required this.items,
    required this.watch,
    this.searched = true,
    this.provider = 'gemini',
  });

  final DateTime date;
  final DateTime? generatedAt;
  final String overview;
  final List<DigestItem> items;
  final List<String> watch;

  /// False when the model didn't search the web (not allowed on the key's
  /// plan, or it gave no sources) and only the articles the app collected
  /// were sorted.
  final bool searched;

  /// `gemini` or `openrouter`: which service wrote the brief.
  final String provider;

  List<DigestItem> of(NewsImpact impact) => [
    for (final i in items)
      if (i.impact == impact) i,
  ];

  factory NewsDigest.fromJson(Map<String, dynamic> j) {
    final content = Map<String, dynamic>.from(j['content'] as Map? ?? {});
    return NewsDigest(
      date: DateTime.parse(j['date'] as String),
      generatedAt: DateTime.tryParse(j['generated_at'] as String? ?? '')
          ?.toLocal(),
      overview: content['overview'] as String? ?? '',
      items: [
        for (final i in content['items'] as List? ?? const [])
          if (i is Map) DigestItem.fromJson(Map<String, dynamic>.from(i)),
      ],
      watch: [for (final w in content['watch'] as List? ?? const []) '$w'],
      searched: content['search'] != false,
      // From the brief itself: the day's row names the latest run, which
      // may be another provider's. Briefs from before this was stored
      // were all Gemini's.
      provider: content['provider'] == 'openrouter' ? 'openrouter' : 'gemini',
    );
  }
}

/// Today's brief and how today's research stands.
class NewsToday {
  const NewsToday({
    required this.today,
    required this.configured,
    required this.enabled,
    required this.status,
    required this.error,
    this.errorDetail,
    this.provider = 'gemini',
    required this.digest,
    required this.days,
  });

  final DateTime today;
  final bool configured;
  final bool enabled;

  /// 'waiting', 'running', 'ready' or 'failed' (today's run).
  final String status;
  final String? error;

  /// What the provider said when it refused (the quota's name or its
  /// message).
  final String? errorDetail;

  /// `gemini` or `openrouter`: the provider chosen in Settings.
  final String provider;

  /// The brief for the chosen day, or the latest before it.
  final NewsDigest? digest;

  /// Days that have a brief, newest first.
  final List<DateTime> days;

  bool get running => status == 'running';

  /// The brief shown is from an earlier day.
  bool get isOld => digest != null && !_sameDay(digest!.date, today);

  factory NewsToday.fromJson(Map<String, dynamic> j) => NewsToday(
    today: DateTime.parse(j['today'] as String),
    configured: j['configured'] == true,
    enabled: j['enabled'] == true,
    status: j['status'] as String? ?? 'waiting',
    error: j['error'] as String?,
    errorDetail: j['error_detail'] as String?,
    provider: j['provider'] == 'openrouter' ? 'openrouter' : 'gemini',
    digest: j['digest'] is Map
        ? NewsDigest.fromJson(Map<String, dynamic>.from(j['digest'] as Map))
        : null,
    days: [
      for (final d in j['days'] as List? ?? const []) ?DateTime.tryParse('$d'),
    ],
  );
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Why today's research failed, in plain words.
String newsAiErrorMessage(String? code) => switch (code) {
  'gemini_key_rejected' =>
    'The News AI key was refused. An admin can replace it in Settings.',
  'gemini_quota_exceeded' =>
    'Google refused the News AI key: its Google project has no usage '
        'left on its plan. Check the plan and billing for that project, or '
        'use a key from another project.',
  'gemini_no_quota' =>
    'The News AI key’s Google project has no allowance for this model or '
        'for Google Search. Turn on billing for that project, or change the '
        'model in Settings.',
  'gemini_rate_limited' =>
    'Too many requests to Google in a minute. Try again shortly.',
  'gemini_model_unavailable' =>
    'The News AI model isn’t available. An admin can change it in Settings.',
  'news_ai_key_required' => 'Add a News AI key in Settings.',
  'openrouter_key_rejected' =>
    'OpenRouter refused the News AI key. An admin can replace it in '
        'Settings.',
  'openrouter_no_credits' =>
    'OpenRouter says the account has no credits for this model. Choose a '
        'free model in Settings, or add credits on OpenRouter.',
  'openrouter_rate_limited' =>
    'OpenRouter’s limit for this model was reached (free models allow only '
        'a few requests a minute and a day). Try again later.',
  'openrouter_model_unavailable' =>
    'OpenRouter doesn’t offer that model. An admin can check the model id '
        'in Settings.',
  'openrouter_model_not_chat' =>
    'That OpenRouter model can’t write the brief (it isn’t a chat model). '
        'An admin can choose a chat model, such as perplexity/sonar, in '
        'Settings.',
  'openrouter_temporarily_unavailable' =>
    'The OpenRouter model is busy or down. Try again shortly.',
  'openrouter_request_invalid' =>
    'OpenRouter refused the request. An admin can check the model in '
        'Settings.',
  'gemini_timeout' ||
  'openrouter_timeout' ||
  'timeout' => 'The research took too long. Try again.',
  _ => 'Today’s research didn’t finish. Try again later.',
};

/// The brief for [newsDigestDayProvider]'s day (null: today). Refreshes
/// every few seconds while research is running.
final newsTodayProvider = FutureProvider.autoDispose<NewsToday>((ref) async {
  ref.watch(currentUserProvider.select((u) => u?.id));
  final day = ref.watch(newsDigestDayProvider);
  final result = await ref.watch(newsServiceProvider).today(day: day);
  if (result.running && ref.mounted) {
    final timer = Timer(const Duration(seconds: 5), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return result;
}, retry: newsRetry);

final newsDigestDayProvider =
    NotifierProvider<NewsDigestDayNotifier, DateTime?>(
      NewsDigestDayNotifier.new,
    );

class NewsDigestDayNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;
  void set(DateTime? day) => state = day;
}

final newsAiSettingsProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return ref.watch(newsServiceProvider).aiSettings();
  },
);
