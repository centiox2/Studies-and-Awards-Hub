import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/news_service.dart';
import '../../state/app_state.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/parts/logo_loading.dart';
import 'country_flag.dart';
import 'news_screen.dart' show newsLinkOpenerProvider;

/// The Today tab: the News AI's brief of the day's stories that could
/// help or hurt the agency, bad news first.
class NewsTodayView extends ConsumerWidget {
  const NewsTodayView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admin = ref.watch(isAdminProvider);
    return ref
        .watch(newsTodayProvider)
        .when(
          skipLoadingOnRefresh: true,
          skipLoadingOnReload: true,
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Skeleton(cards: 1, lines: 5),
          ),
          error: (error, _) => EmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'The news brief isn’t available right now',
            message: newsErrorMessage(error),
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(newsTodayProvider),
          ),
          data: (today) => _Brief(today: today, admin: admin),
        );
  }
}

class _Brief extends ConsumerStatefulWidget {
  const _Brief({required this.today, required this.admin});
  final NewsToday today;
  final bool admin;

  @override
  ConsumerState<_Brief> createState() => _BriefState();
}

class _BriefState extends ConsumerState<_Brief> {
  bool _starting = false;

  Future<void> _researchNow() async {
    setState(() => _starting = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    // (The page may be left before the answer comes.)
    final providers = ProviderScope.containerOf(context, listen: false);
    try {
      await ref.read(newsServiceProvider).researchNow();
      providers.read(newsDigestDayProvider.notifier).set(null);
      providers.invalidate(newsTodayProvider);
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(newsErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final today = widget.today;
    final digest = today.digest;
    final running = today.running || _starting;

    if (!today.configured && digest == null) {
      return EmptyState(
        key: const ValueKey('news-today-setup'),
        icon: Icons.auto_awesome_outlined,
        title: 'The news brief isn’t set up yet',
        message: widget.admin
            ? 'Add a Gemini key for the News AI in Settings. It then '
                  'researches the day’s news twice a day.'
            : 'An admin needs to add the News AI key in Settings.',
      );
    }

    final researchButton = widget.admin
        ? OutlinedButton.icon(
            key: const ValueKey('news-research-now'),
            onPressed: running || !today.configured ? null : _researchNow,
            icon: running
                ? const LogoLoading(size: 14)
                : const Icon(Icons.travel_explore, size: 18),
            label: Text(running ? 'Researching…' : 'Research now'),
          )
        : null;

    final days = today.days;
    final dayMenu = days.length > 1 && digest != null
        ? PopupMenuButton<DateTime>(
            key: const ValueKey('news-today-days'),
            tooltip: 'Earlier briefs',
            initialValue: digest.date,
            onSelected: (d) => ref
                .read(newsDigestDayProvider.notifier)
                .set(d == days.first ? null : d),
            itemBuilder: (_) => [
              for (final d in days)
                PopupMenuItem(
                  height: Dt.menuRow,
                  value: d,
                  child: Text(_day(d)),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history, size: 16, color: c.textMuted),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Earlier briefs',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  Icon(Icons.expand_more, size: 16, color: c.textMuted),
                ],
              ),
            ),
          )
        : null;

    final header = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              digest == null ? 'Today’s news brief' : _day(digest.date),
              key: const ValueKey('news-today-title'),
              style: theme.textTheme.titleLarge,
            ),
            if (digest?.generatedAt != null)
              Text(
                'Updated ${DateFormat('h:mm a').format(digest!.generatedAt!)}'
                ' · ${digest.items.length} '
                '${digest.items.length == 1 ? 'story' : 'stories'}',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [?dayMenu, ?researchButton],
        ),
      ],
    );

    final notices = <Widget>[
      if (running)
        _Notice(
          key: const ValueKey('news-today-running'),
          icon: Icons.travel_explore,
          color: c.textSecondary,
          text:
              'Researching today’s news. This takes a minute or two; the '
              'brief appears here when it’s ready.',
          progress: true,
        )
      else if (today.status == 'failed')
        _Notice(
          key: const ValueKey('news-today-failed'),
          icon: Icons.error_outline,
          color: c.warningFg,
          text:
              '${newsAiErrorMessage(today.error)}'
              '${digest == null ? '' : ' The last brief is shown.'}'
              '${widget.admin && today.errorDetail != null ? '\n${today.provider == 'openrouter' ? 'OpenRouter' : 'Google'} said: “${today.errorDetail}”' : ''}',
        ),
      if (digest != null &&
          today.isOld &&
          ref.watch(newsDigestDayProvider) == null &&
          !running)
        _Notice(
          key: const ValueKey('news-today-old'),
          icon: Icons.schedule,
          color: c.textSecondary,
          text: today.enabled
              ? 'Today’s brief isn’t ready yet. It’s prepared at 6:40 am '
                    'and 1:40 pm; this one is from ${_day(digest.date)}.'
              : 'This brief is from ${_day(digest.date)}. The daily '
                    'research is off.',
        ),
    ];

    if (digest == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 12),
          ...notices,
          if (!running)
            EmptyState(
              key: const ValueKey('news-today-empty'),
              icon: Icons.auto_awesome_outlined,
              title: 'No brief yet',
              message: today.enabled
                  ? 'The day’s news is researched at 6:40 am and 1:40 pm.'
                  : 'The daily research is off. '
                        '${widget.admin ? 'Use Research now, or turn it on in Settings.' : 'An admin can run it.'}',
            ),
        ],
      );
    }

    final groups = [
      for (final impact in NewsImpact.values)
        if (digest.of(impact).isNotEmpty) (impact, digest.of(impact)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const SizedBox(height: 12),
        ...notices,
        if (!digest.searched)
          _Notice(
            key: const ValueKey('news-today-no-search'),
            icon: Icons.travel_explore,
            color: c.warningFg,
            text: digest.provider == 'openrouter'
                ? 'Made without web search: the OpenRouter model gave no '
                      'sources, so this brief only sorts the articles the '
                      'app collected from its news sources. '
                      '${widget.admin ? 'Choose a model that searches the web (such as perplexity/sonar) in Settings.' : 'An admin can choose a model that searches the web.'}'
                : 'Made without web search: Google didn’t allow Google '
                      'Search on the News AI key’s plan, so this brief only '
                      'sorts the articles the app collected from its news '
                      'sources. '
                      '${widget.admin ? 'Turn on billing for the key’s Google project, or use OpenRouter in Settings.' : 'An admin can turn on web research.'}',
          ),
        _Card(
          key: const ValueKey('news-today-overview'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome, size: 16, color: c.accent),
                  const SizedBox(width: 8),
                  Text(
                    'In brief',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(digest.overview, style: theme.textTheme.bodyLarge),
              if (digest.items.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final impact in NewsImpact.values)
                      _CountChip(
                        impact: impact,
                        count: digest.of(impact).length,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        for (final (impact, items) in groups) ...[
          const SizedBox(height: 20),
          _SectionHeading(impact: impact, count: items.length),
          const SizedBox(height: 8),
          _Card(
            key: ValueKey('news-today-${impact.id}'),
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, item) in items.indexed)
                  _StoryRow(item: item, divider: i > 0),
              ],
            ),
          ),
        ],
        if (digest.watch.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('Keep an eye on', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          _Card(
            key: const ValueKey('news-today-keep-an-eye'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final w in digest.watch)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.visibility_outlined,
                            size: 16,
                            color: c.textMuted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(w, style: theme.textTheme.bodyMedium),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'Researched by AI with Google Search, from the last week’s news. '
          'Each link was opened, or found by the search, and its date '
          'checked before it was kept. Read the source before acting on it.',
          style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
        ),
      ],
    );
  }
}

String _day(DateTime d) => DateFormat('EEEE d MMMM').format(d);

Color _impactColor(Clarity c, NewsImpact impact) => switch (impact) {
  NewsImpact.bad => c.negativeFg,
  NewsImpact.good => c.positiveFg,
  NewsImpact.watch => c.warningFg,
};

IconData _impactIcon(NewsImpact impact) => switch (impact) {
  NewsImpact.bad => Icons.trending_down,
  NewsImpact.good => Icons.trending_up,
  NewsImpact.watch => Icons.visibility_outlined,
};

class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: child,
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.icon,
    required this.color,
    required this.text,
    this.progress = false,
  });
  final IconData icon;
  final Color color;
  final String text;
  final bool progress;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: color),
              ),
            ),
          ],
        ),
        if (progress) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
      ],
    ),
  );
}

class _CountChip extends StatelessWidget {
  const _CountChip({required this.impact, required this.count});
  final NewsImpact impact;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final color = count == 0 ? c.textMuted : _impactColor(c, impact);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(color: count == 0 ? c.border : color),
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_impactIcon(impact), size: 14, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$count ${impact.label.toLowerCase()}',
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.impact, required this.count});
  final NewsImpact impact;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final color = _impactColor(c, impact);
    return Row(
      children: [
        Icon(_impactIcon(impact), size: 18, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            impact.label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: color),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: c.textMuted),
        ),
      ],
    );
  }
}

class _StoryRow extends ConsumerWidget {
  const _StoryRow({required this.item, required this.divider});
  final DigestItem item;
  final bool divider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final url = item.url;
    final date = item.publishedAt;
    final byline = [
      if (item.source.isNotEmpty) item.source,
      if (date != null)
        '${DateFormat('d MMM').format(date)}'
            '${item.dateChecked ? '' : ' (date not confirmed)'}',
    ].join(' · ');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: url == null
            ? null
            : () async {
                final messenger = ScaffoldMessenger.maybeOf(context);
                if (await ref.read(newsLinkOpenerProvider)(url)) return;
                messenger?.showSnackBar(
                  const SnackBar(content: Text('Couldn’t open the browser.')),
                );
              },
        child: Container(
          decoration: BoxDecoration(
            border: divider
                ? Border(top: BorderSide(color: c.borderSubtle))
                : null,
          ),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (item.country != null) ...[
                    CountryFlag(item.country!, height: 12),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      [
                        if (item.country != null) item.country!.label,
                        item.topic.label,
                      ].join(' · '),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(item.title, style: theme.textTheme.titleSmall),
              if (item.summary.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  item.summary,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.textSecondary,
                  ),
                ),
              ],
              if (item.why.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.only(left: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: _impactColor(c, item.impact),
                        width: 3,
                      ),
                    ),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'Why it matters: ',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: c.text,
                          ),
                        ),
                        TextSpan(text: item.why),
                      ],
                    ),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      byline,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                  if (url != null)
                    Icon(Icons.open_in_new, size: 14, color: c.textMuted),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
