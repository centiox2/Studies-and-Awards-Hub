import '../../widgets/motion.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/news_reader.dart';
import '../../services/news_service.dart';
import '../../widgets/clarity.dart';
import 'news_pictures.dart';
import 'news_share.dart';
import 'news_screen.dart' show newsLinkOpenerProvider;
import '../../l10n/words.dart';

/// Downloads an official page. A provider so tests can serve pages.
final newsPageLoaderProvider = Provider<Future<String> Function(Uri url)>(
  (ref) =>
      (url) => downloadNewsPage(url),
);

ReaderPage _extract((String, Uri, String) job) =>
    extractArticle(job.$1, job.$2, title: job.$3);

/// The readable article for a link, read fresh each time it is opened
/// and kept only while the reader is open.
final newsReaderProvider = FutureProvider.autoDispose
    .family<ReaderPage, (Uri, String)>((ref, args) async {
      final (url, title) = args;
      final source = await ref.read(newsPageLoaderProvider)(url);
      // Large pages are read off the UI thread.
      return source.length > 200000
          ? compute(_extract, (source, url, title))
          : _extract((source, url, title));
      // No automatic retries: a failing site is not asked again and again;
      // the reader offers "Try again".
    }, retry: (_, _) => null);

/// The full article inside the app, read from the official page.
class NewsReaderScreen extends ConsumerWidget {
  const NewsReaderScreen({super.key, required this.article});
  final NewsArticle article;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // The latest copy (saved changes while reading).
    final a =
        ref
            .watch(newsFeedProvider)
            .value
            ?.items
            .where((x) => x.id == article.id)
            .firstOrNull ??
        article.copyWith(
          saved: ref.watch(newsSavedHereProvider)[article.id] ?? article.saved,
        );
    final args = (a.url, a.title);
    final page = kIsWeb ? null : ref.watch(newsReaderProvider(args));
    Future<void> openSite() async {
      if (!a.safeLink) return;
      final opened = await ref.read(newsLinkOpenerProvider)(a.url);
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t open the browser.')),
        );
      }
    }

    final status = a.status;
    final date = DateFormat('d MMM yyyy');
    return Scaffold(
      appBar: AppBar(
        title: Text(a.source, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            key: const ValueKey('news-reader-save'),
            tooltip: a.saved ? 'Remove from saved' : 'Save',
            onPressed: () => ref
                .read(newsFeedProvider.notifier)
                .setSaved(a, !a.saved)
                .catchError((Object e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(newsErrorMessage(e))));
                }),
            icon: Icon(
              a.saved ? Icons.bookmark : Icons.bookmark_border,
              color: a.saved ? c.accent : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              key: const ValueKey('news-reader-open'),
              onPressed: a.safeLink ? openSite : null,
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Official site'),
            ),
          ),
        ],
      ),
      body: SelectionArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth.clamp(0.0, 720.0);
            final side = (box.maxWidth - width) / 2 + (width < 600 ? 16 : 24);
            final inner = box.maxWidth - side * 2;
            return ListView(
              key: const ValueKey('news-reader'),
              padding: EdgeInsets.fromLTRB(side, 20, side, 48),
              children: [
                if (a.imageUrl != null) ...[
                  NewsPicture(
                    article: a,
                    width: inner,
                    height: (inner / 1.91).clamp(140.0, 340.0),
                  ),
                  const SizedBox(height: 20),
                ],
                Row(
                  children: [
                    if (a.sourceLogo != null) ...[
                      SourceLogo(url: a.sourceLogo, name: a.source, size: 18),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        [
                          a.source,
                          a.country?.label ?? '',
                          date.format(a.publishedAt),
                        ].where((s) => s.isNotEmpty).join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(a.title, style: theme.textTheme.headlineSmall),
                if (status != null || a.effectiveDate != null) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (status != null)
                        StatusPill(
                          status.label,
                          tone: switch (status) {
                            ChangeStatus.proposed => PillTone.neutral,
                            ChangeStatus.announced => PillTone.warning,
                            ChangeStatus.inEffect => PillTone.positive,
                          },
                        ),
                      if (a.effectiveDate != null)
                        Text(
                          'Effective ${date.format(a.effectiveDate!)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 20),
                Divider(color: c.borderSubtle, height: 1),
                const SizedBox(height: 20),
                if (page == null)
                  _Unavailable(
                    message:
                        'The browser version can’t load other sites’ pages '
                        'inside the app. Read it on the official site.',
                    onOpen: a.safeLink ? openSite : null,
                  )
                else
                  page.when(
                    loading: () => Padding(
                      key: const ValueKey('news-reader-loading'),
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Column(
                        children: [
                          // The article's shape while it loads.
                          const Skeleton(lines: 6),
                          const SizedBox(height: 4),
                          Text(
                            'Loading the article from ${a.url.host}…',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    error: (e, _) => _Unavailable(
                      message: e is ReaderException
                          ? e.message
                          : 'The page couldn’t be shown.',
                      onOpen: a.safeLink ? openSite : null,
                      onRetry: () => ref.invalidate(newsReaderProvider(args)),
                    ),
                    data: (p) => Column(
                      key: const ValueKey('news-reader-body'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final b in p.blocks)
                          // The story picture is shown above already.
                          if (b.image == null || b.image != a.imageUrl)
                            _Block(b, maxWidth: inner),
                        const SizedBox(height: 28),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: c.surfaceRaised,
                            borderRadius: BorderRadius.circular(Dt.rSm),
                            border: Border.all(color: c.borderSubtle),
                          ),
                          child: Text(
                            a.isNews
                                ? 'A news report from ${a.url.host}, shown '
                                      'when you opened it; the app doesn’t '
                                      'keep a copy. It is not an official '
                                      'announcement: check the official '
                                      'source before advising clients.'
                                : 'Shown from the official page at '
                                      '${a.url.host} when you opened it; the '
                                      'app doesn’t keep a copy. Check the '
                                      'official page before advising '
                                      'clients.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 20),
                // Read: now it can go to a colleague, a to-do or a task.
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: NewsShareButton(article: a),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.message, this.onOpen, this.onRetry});
  final String message;
  final VoidCallback? onOpen;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Container(
      key: const ValueKey('news-reader-error'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(Dt.rSm),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (onRetry != null)
                OutlinedButton(
                  key: const ValueKey('news-reader-retry'),
                  onPressed: onRetry,
                  child: const TrText('Try again'),
                ),
              FilledButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Read on official site'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// "1.", "(a)", "ST 1.2." and similar: the page already numbers the item.
final _numbered = RegExp(r'^(\(?[0-9a-zA-Z]{1,4}[.)]|[A-Z]{1,4} ?[0-9])');

class _Block extends ConsumerWidget {
  const _Block(this.block, {required this.maxWidth});
  final ReaderBlock block;
  final double maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final body = AppText.bodyTouch.copyWith(color: c.text, height: 1.6);
    final b = block;
    switch (b.kind) {
      case ReaderBlockKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 8),
          child: Text(
            b.text,
            style: switch (b.level) {
              2 => theme.textTheme.titleLarge,
              3 => theme.textTheme.titleMedium,
              _ => theme.textTheme.titleSmall,
            },
          ),
        );
      case ReaderBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(b.text, style: body),
        );
      case ReaderBlockKind.bullet || ReaderBlockKind.numbered:
        final marker = b.kind == ReaderBlockKind.bullet
            ? '•'
            : _numbered.hasMatch(b.text)
            ? ''
            : '${b.number}.';
        return Padding(
          padding: EdgeInsets.only(left: 18.0 * (b.level - 1), bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (marker.isNotEmpty)
                SizedBox(
                  width: 24,
                  child: Text(marker, style: body.copyWith(color: c.textMuted)),
                ),
              Expanded(child: Text(b.text, style: body)),
            ],
          ),
        );
      case ReaderBlockKind.quote:
        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.only(left: 14),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: c.accent, width: 3)),
          ),
          child: Text(
            b.text,
            style: body.copyWith(
              fontStyle: FontStyle.italic,
              color: c.textSecondary,
            ),
          ),
        );
      case ReaderBlockKind.image:
        final pixels = (maxWidth * MediaQuery.devicePixelRatioOf(context))
            .ceil();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 380),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Dt.rSm),
              child: Image(
                key: ValueKey('news-reader-image-${b.image}'),
                image: ResizeImage.resizeIfNeeded(
                  pixels,
                  null,
                  ref.watch(newsImageProvider)(b.image!),
                ),
                fit: BoxFit.contain,
                // A picture that won't load is left out.
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        );
    }
  }
}
