import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../widgets/kept_pages.dart';
import '../../services/news_service.dart';
import '../../state/app_used.dart';
import '../../state/app_visibility.dart';
import '../../widgets/motion.dart';
import 'country_flag.dart';
import 'news_pictures.dart';
import 'news_screen.dart';
import '../../models/dates.dart';

/// How long each story stays before the next one slides in.
const highlightInterval = Duration(seconds: 7);

/// Big cards for featured stories, important changes and breaking news,
/// one at a time as a slideshow: it moves on by itself (not while the
/// pointer is over it, when nobody has touched the app for a minute, or when
/// the system asks for less motion), and can
/// be swiped, stepped with the arrows or jumped with the dots.
class NewsHighlights extends ConsumerStatefulWidget {
  const NewsHighlights({super.key});

  @override
  ConsumerState<NewsHighlights> createState() => _NewsHighlightsState();
}

class _NewsHighlightsState extends ConsumerState<NewsHighlights> {
  final _pages = PageController();
  Timer? _timer;
  int _index = 0;
  bool _hovered = false;

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  void _restartTimer(int count) {
    _timer?.cancel();
    _timer = null;
    if (count < 2 || MediaQuery.disableAnimationsOf(context)) return;
    _timer = Timer.periodic(highlightInterval, (_) {
      if (!mounted || _hovered || !_pages.hasClients) return;
      if (!PageActivity.read(context) || !ref.read(appInFrontProvider)) return;
      if (!ref.read(appUsedProvider)) return;
      // (As many as there are now: the news is read again meanwhile.)
      final now = ref.read(newsHighlightsProvider).value?.length ?? 0;
      if (now > 1) _go((_index + 1) % now, now);
    });
  }

  void _go(int page, int count) {
    if (!_pages.hasClients) return;
    final target = page % count;
    final time = Motion.of(context, Motion.slow);
    // Wrapping round jumps instead of sliding back past every story.
    if ((target - _index).abs() > 1 || time == Duration.zero) {
      _pages.jumpToPage(target);
    } else {
      _pages.animateToPage(target, duration: time, curve: Motion.curve);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(newsHighlightsProvider).value ?? const [];
    if (items.isEmpty) {
      _timer?.cancel();
      _timer = null;
      return const SizedBox.shrink();
    }
    final count = items.length;
    if (_index >= count) _index = 0;
    // (Kept listening, to know whether someone is there.)
    ref.listen(appUsedProvider, (_, _) {});
    if (_timer == null && count > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _timer == null) _restartTimer(count);
      });
    }
    final theme = Theme.of(context);
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 600;
          final height = box.maxWidth >= 900
              ? 260.0
              : wide
              ? 250.0
              : 240.0;
          return Column(
            key: const ValueKey('news-highlights'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'IMPORTANT & BREAKING',
                      style: microLabel(theme),
                    ),
                  ),
                  if (count > 1) ...[
                    Text(
                      '${_index + 1} of $count',
                      key: const ValueKey('news-highlight-position'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: const ValueKey('news-highlight-prev'),
                      tooltip: 'Previous story',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _go(_index - 1 + count, count);
                        _restartTimer(count);
                      },
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      key: const ValueKey('news-highlight-next'),
                      tooltip: 'Next story',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _go(_index + 1, count);
                        _restartTimer(count);
                      },
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              MouseRegion(
                onEnter: (_) => _hovered = true,
                onExit: (_) => _hovered = false,
                child: SizedBox(
                  height: height,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Dt.rMd),
                    child: PageView.builder(
                      key: const ValueKey('news-highlight-pages'),
                      controller: _pages,
                      itemCount: count,
                      onPageChanged: (i) {
                        setState(() => _index = i);
                      },
                      itemBuilder: (context, i) => _Slide(
                        article: items[i],
                        width: box.maxWidth,
                        height: height,
                        wide: wide,
                      ),
                    ),
                  ),
                ),
              ),
              if (count > 1) ...[
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < count; i++)
                      Semantics(
                        button: true,
                        label: 'Story ${i + 1} of $count',
                        selected: i == _index,
                        child: InkWell(
                          key: ValueKey('news-highlight-dot-$i'),
                          customBorder: const StadiumBorder(),
                          onTap: () {
                            _go(i, count);
                            _restartTimer(count);
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: AnimatedContainer(
                              duration: Motion.of(context, Motion.medium),
                              width: i == _index ? 18 : 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: i == _index ? c.accent : c.border,
                                borderRadius: BorderRadius.circular(Dt.rTag),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _Slide extends ConsumerWidget {
  const _Slide({
    required this.article,
    required this.width,
    required this.height,
    required this.wide,
  });

  final NewsArticle article;
  final double width;
  final double height;
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = article;
    final theme = Theme.of(context);
    const white = Colors.white;
    final picture = a.imageUrl;
    // Country and date first: on a phone the source's name is what gets
    // cut short.
    final byline = [
      if (a.country != null) a.country!.label,
      Dates.dayMonthYear.format(a.publishedAt),
      a.source,
      if (a.effectiveDate != null)
        'From ${Dates.dayMonthYear.format(a.effectiveDate!)}',
    ].where((s) => s.isNotEmpty).join(' · ');
    return Material(
      color: const Color(0xFF16213A),
      child: InkWell(
        key: ValueKey('news-highlight-${a.id}'),
        onTap: () => showNewsArticle(context, a),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (picture != null)
              NewsPicture(
                article: a,
                width: width,
                height: height,
                borderRadius: BorderRadius.zero,
              )
            else
              // No picture: a dark card with the publisher's logo.
              Align(
                alignment: const Alignment(0.82, -0.62),
                child: Opacity(
                  opacity: 0.9,
                  child: SourceLogo(
                    url: a.sourceLogo,
                    name: a.source,
                    size: wide ? 72 : 56,
                  ),
                ),
              ),
            // Keeps the words readable on any picture.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.35, 1],
                  colors: [
                    Color(0x00000000),
                    Color(0x33000000),
                    Color(0xE6000000),
                  ],
                ),
              ),
            ),
            Positioned(
              left: wide ? 24 : 16,
              right: wide ? 24 : 16,
              bottom: wide ? 22 : 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (a.highlight != null) _ReasonBadge(a.highlight!),
                      if (a.status != null)
                        _Badge(a.status!.label, const Color(0x40FFFFFF)),
                      if (a.isNews) const _Badge('News', Color(0x40FFFFFF)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    a.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style:
                        (wide
                                ? theme.textTheme.headlineSmall
                                : theme.textTheme.titleLarge)
                            ?.copyWith(
                              color: white,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                  ),
                  if (wide && a.summary.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      a.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: const Color(0xD9FFFFFF),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (a.country != null) ...[
                        CountryFlag(a.country!, height: 13),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          byline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: const Color(0xCCFFFFFF),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReasonBadge extends StatelessWidget {
  const _ReasonBadge(this.reason);
  final NewsHighlight reason;

  @override
  Widget build(BuildContext context) => _Badge(
    reason.label,
    switch (reason) {
      NewsHighlight.breaking => const Color(0xFFD92D20),
      NewsHighlight.important => const Color(0xFFB54708),
      NewsHighlight.featured => const Color(0xFF155EEF),
    },
    key: ValueKey('news-highlight-reason-${reason.id}'),
    icon: reason == NewsHighlight.breaking ? Icons.bolt : null,
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, this.color, {super.key, this.icon});
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(Dt.rTag),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 3),
        ],
        Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: AppText.smallest.fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}
