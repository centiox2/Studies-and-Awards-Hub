import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/news_service.dart';
import '../../widgets/motion.dart';

/// Loads a news picture or logo. Pictures come straight from the official
/// site; a provider so tests can supply them without the network.
final newsImageProvider = Provider<ImageProvider Function(Uri url)>(
  (ref) =>
      (url) => NetworkImage(url.toString()),
);

/// Two letters for a publisher without a logo: "UK Visas and Immigration"
/// gives "UV", "BAMF – Meldungen" gives "BM".
String sourceInitials(String name) {
  final words = name
      .split(RegExp(r'[^A-Za-zÀ-ÿ0-9]+'))
      .where((w) => w.isNotEmpty && w[0].toUpperCase() == w[0])
      .toList();
  if (words.isEmpty) {
    return name.isEmpty ? '?' : name.characters.first.toUpperCase();
  }
  return words.take(2).map((w) => w.characters.first.toUpperCase()).join();
}

/// The publisher's logo, or its initials when there is none or it can't
/// be shown.
class SourceLogo extends ConsumerWidget {
  const SourceLogo({
    super.key,
    required this.url,
    required this.name,
    this.size = 16,
  });

  final Uri? url;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final radius = BorderRadius.circular(size * 0.22);
    final initials = Container(
      key: const ValueKey('news-logo-initials'),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: radius,
        border: Border.all(color: c.border),
      ),
      child: Text(
        sourceInitials(name),
        maxLines: 1,
        style: TextStyle(
          fontSize: size * 0.4,
          height: 1,
          fontWeight: FontWeight.w600,
          color: c.textSecondary,
        ),
      ),
    );
    final link = url;
    if (link == null) return Semantics(label: name, child: initials);
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Semantics(
      label: '$name logo',
      image: true,
      child: ClipRRect(
        borderRadius: radius,
        child: Image(
          key: ValueKey('news-logo-$link'),
          image: ResizeImage.resizeIfNeeded(
            pixels,
            null,
            ref.watch(newsImageProvider)(link),
          ),
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => initials,
          frameBuilder: (_, child, frame, sync) =>
              frame == null && !sync ? initials : child,
        ),
      ),
    );
  }
}

/// The story's picture. Without one (or while it fails to load) the
/// publisher's logo stands in, on a quiet tile, so rows and cards keep
/// their shape.
class NewsPicture extends ConsumerWidget {
  const NewsPicture({
    super.key,
    required this.article,
    required this.width,
    required this.height,
    this.borderRadius,
  });

  final NewsArticle article;
  final double width;
  final double height;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final radius = borderRadius ?? BorderRadius.circular(Dt.rSm);
    final logoSize = (height * 0.42).clamp(18.0, 44.0);
    final stand = Container(
      key: ValueKey('news-picture-logo-${article.id}'),
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: radius,
        border: Border.all(color: c.borderSubtle),
      ),
      child: SourceLogo(
        url: article.sourceLogo,
        name: article.source,
        size: logoSize,
      ),
    );
    final link = article.imageUrl;
    if (link == null) return stand;
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).ceil();
    return ClipRRect(
      borderRadius: radius,
      child: Image(
        key: ValueKey('news-picture-${article.id}'),
        image: ResizeImage.resizeIfNeeded(
          pixels,
          null,
          ref.watch(newsImageProvider)(link),
        ),
        width: width,
        height: height,
        fit: BoxFit.cover,
        semanticLabel: 'Picture for ${article.title}',
        errorBuilder: (_, _, _) => stand,
        frameBuilder: (_, child, frame, sync) => sync
            ? child
            : AnimatedSwitcher(
                duration: Motion.of(context, Motion.medium),
                child: frame == null ? stand : child,
              ),
      ),
    );
  }
}
