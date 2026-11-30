// The in-app reader: the official page is downloaded when someone opens
// it, and only its readable part (headings, paragraphs, lists, pictures)
// is shown. Nothing is stored or sent anywhere; the News Centre itself
// still keeps only links and short summaries.
import 'dart:async';
import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

enum ReaderBlockKind { heading, paragraph, bullet, numbered, quote, image }

class ReaderBlock {
  const ReaderBlock(
    this.kind,
    this.text, {
    this.level = 2,
    this.image,
    this.number = 0,
  });

  final ReaderBlockKind kind;
  final String text;

  /// Heading level (2–4) or list depth (1–3).
  final int level;
  final Uri? image;

  /// Position in a numbered list, from 1.
  final int number;

  @override
  String toString() => '${kind.name}($level): $text${image ?? ''}';
}

class ReaderPage {
  const ReaderPage(this.blocks);
  final List<ReaderBlock> blocks;

  int get words => blocks
      .where((b) => b.kind != ReaderBlockKind.image)
      .fold(0, (n, b) => n + b.text.split(' ').length);
}

/// Why a page couldn't be shown in the app.
class ReaderException implements Exception {
  const ReaderException(this.code);

  /// 'unsafe_link', `http_<status>`, 'not_html', 'too_large', 'timeout',
  /// 'offline' or 'no_text'.
  final String code;

  String get message => switch (code) {
    'no_text' =>
      'This page has no article text the app can show (it may be a form '
          'or a document). Open it on the official site.',
    'timeout' => 'The official site took too long to answer.',
    'offline' =>
      'The official site couldn’t be reached. Check the internet '
          'connection and try again.',
    'too_large' => 'This page is too large to show in the app.',
    'not_html' =>
      'This link is a file, not a web page. Open it on the '
          'official site.',
    'unsafe_link' => 'Only secure (https) official pages open in the app.',
    _ when code.startsWith('http_') =>
      'The official site answered with an error (${code.substring(5)}).',
    _ => 'The page couldn’t be shown.',
  };

  @override
  String toString() => 'ReaderException($code)';
}

const _maxBytes = 4 * 1024 * 1024;
const _maxBlocks = 600;

/// Downloads an official page (https only, with a time and size limit).
Future<String> downloadNewsPage(
  Uri url, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  if (url.scheme != 'https' || url.host.isEmpty) {
    throw const ReaderException('unsafe_link');
  }
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final request = http.Request('GET', url)
      ..headers['Accept'] = 'text/html,application/xhtml+xml'
      ..headers['User-Agent'] = 'SAHubNewsReader/1.0';
    final response = await c.send(request).timeout(timeout);
    if (response.statusCode >= 400) {
      throw ReaderException('http_${response.statusCode}');
    }
    final type = response.headers['content-type'] ?? 'text/html';
    if (!RegExp(r'text/html|xhtml', caseSensitive: false).hasMatch(type)) {
      throw const ReaderException('not_html');
    }
    if ((response.contentLength ?? 0) > _maxBytes) {
      throw const ReaderException('too_large');
    }
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) throw const ReaderException('too_large');
    }
    final latin = RegExp(
      r'charset=(iso-8859-1|latin-?1|windows-1252)',
      caseSensitive: false,
    ).hasMatch(type);
    return latin
        ? latin1.decode(bytes)
        : utf8.decode(bytes, allowMalformed: true);
  } on ReaderException {
    rethrow;
  } on TimeoutException {
    throw const ReaderException('timeout');
  } catch (_) {
    throw const ReaderException('offline');
  } finally {
    if (own) c.close();
  }
}

// Parts of a page that are never the article.
const _dropTags = {
  'script',
  'style',
  'noscript',
  'template',
  'svg',
  'iframe',
  'form',
  'button',
  'nav',
  'header',
  'footer',
  'aside',
  'input',
  'select',
  'textarea',
  'video',
  'audio',
  'canvas',
  'object',
  'embed',
  'dialog',
};
// A class or id token is noise when it starts or ends with one of these
// words ("site-nav", "breadcrumbs", "govuk-visually-hidden"), so wrappers
// such as "gem-print-columns-none" are kept.
const _noiseWords = {
  'nav',
  'navbar',
  'navigation',
  'menu',
  'breadcrumb',
  'breadcrumbs',
  'footer',
  'share',
  'sharing',
  'social',
  'related',
  'cookie',
  'cookies',
  'banner',
  'sidebar',
  'skip',
  'feedback',
  'subscribe',
  'newsletter',
  'pagination',
  'toolbar',
  'metadata',
  'tags',
  'comments',
  'popup',
  'modal',
  'search',
  'hidden',
  'inv',
  'sr',
  'contextual',
  'print',
  'header',
};
const _noiseTokens = {
  'govuk-related-items',
  'gem-c-share-links',
  'gem-c-print-link',
  'gem-c-single-page-notification-button',
  'gem-c-contextual-sidebar',
  'sr-only',
  'wb-inv',
  'visually-hidden',
  'skip-link',
};

bool _isNoise(String marker) {
  for (final token in marker.toLowerCase().split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    if (_noiseTokens.contains(token)) return true;
    final parts = token.split(RegExp(r'[-_]+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) continue;
    if (_noiseWords.contains(parts.first) || _noiseWords.contains(parts.last)) {
      return true;
    }
  }
  return false;
}

// Where articles usually are, most specific first.
const _containers = [
  '.govspeak',
  '[itemprop="articleBody"]',
  '.field--name-body',
  '.entry-content',
  '.post-content',
  'article',
  '[role="main"]',
  'main',
  '#content',
  '#main-content',
  '#main',
];

const _blockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'li',
  'blockquote',
  'table',
  'tr',
  'div',
  'section',
  'article',
  'main',
  'figure',
  'dl',
  'dt',
  'dd',
  'details',
  'summary',
  'pre',
  'hr',
  'figcaption',
  'address',
};

String _clean(String text) => text
    .replaceAll(RegExp(r'[ \s]+'), ' ')
    .replaceAllMapped(RegExp(r' ([,.;:!?)])'), (m) => m[1]!)
    .trim();

int _paragraphText(Element e) =>
    e.querySelectorAll('p, li').fold(0, (n, p) => n + _clean(p.text).length);

/// The readable part of a page. [title] (the article's own) is not
/// repeated. Throws `ReaderException('no_text')` when there is none.
ReaderPage extractArticle(String source, Uri pageUrl, {String? title}) {
  final doc = html.parse(source);
  final body = doc.body;
  if (body == null) throw const ReaderException('no_text');
  for (final e in body.querySelectorAll('*').toList()) {
    if (e.parent == null) continue;
    final marker = '${e.className} ${e.id}';
    if (_dropTags.contains(e.localName) ||
        e.attributes.containsKey('hidden') ||
        e.attributes['aria-hidden'] == 'true' ||
        e.attributes['role'] == 'navigation' ||
        e.attributes['role'] == 'banner' ||
        e.attributes['role'] == 'contentinfo' ||
        (e.localName != 'main' &&
            e.localName != 'article' &&
            _isNoise(marker) &&
            // A big wrapper with a stray class (USCIS: "feedback")
            // holds the article itself.
            _paragraphText(e) < 600)) {
      e.remove();
    }
  }
  Element root = body;
  for (final selector in _containers) {
    final found = body.querySelectorAll(selector);
    if (found.isEmpty) continue;
    found.sort((a, b) => _paragraphText(b).compareTo(_paragraphText(a)));
    if (_paragraphText(found.first) >= 200) {
      root = found.first;
      break;
    }
  }

  final blocks = <ReaderBlock>[];
  final skipTitle = title == null ? null : _clean(title).toLowerCase();
  final seenImages = <Uri>{};

  void add(ReaderBlock b) {
    if (blocks.length >= _maxBlocks) return;
    if (b.kind != ReaderBlockKind.image) {
      if (b.text.isEmpty) return;
      if (b.kind == ReaderBlockKind.heading &&
          b.text.toLowerCase() == skipTitle) {
        return;
      }
    }
    blocks.add(b);
  }

  Uri? imageOf(Element img) {
    final raw = img.attributes['src'] ?? img.attributes['data-src'];
    if (raw == null || raw.startsWith('data:')) return null;
    final width = int.tryParse(img.attributes['width'] ?? '');
    if (width != null && width < 120) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null) return null;
    final full = pageUrl.resolveUri(uri);
    if (full.scheme != 'https' || full.path.toLowerCase().endsWith('.svg')) {
      return null;
    }
    return full;
  }

  // Inline text and the pictures inside it.
  String inline(Node node, List<Uri> images) {
    if (node is Text) return node.text;
    if (node is! Element) return '';
    if (node.localName == 'br') return ' ';
    if (node.localName == 'img') {
      final src = imageOf(node);
      if (src != null) images.add(src);
      return '';
    }
    return node.nodes.map((n) => inline(n, images)).join();
  }

  void emitImages(List<Uri> images) {
    for (final src in images) {
      if (seenImages.add(src)) {
        add(ReaderBlock(ReaderBlockKind.image, '', image: src));
      }
    }
  }

  void walk(Element e, {int depth = 0, bool ordered = false}) {
    final buffer = <Node>[];
    void flush() {
      if (buffer.isEmpty) return;
      final images = <Uri>[];
      final text = _clean(buffer.map((n) => inline(n, images)).join());
      buffer.clear();
      add(ReaderBlock(ReaderBlockKind.paragraph, text));
      emitImages(images);
    }

    for (final node in e.nodes) {
      if (node is! Element) {
        if (node is Text) buffer.add(node);
        continue;
      }
      final tag = node.localName ?? '';
      if (!_blockTags.contains(tag) && tag != 'img') {
        buffer.add(node);
        continue;
      }
      flush();
      final images = <Uri>[];
      switch (tag) {
        case 'img':
          emitImages([?imageOf(node)]);
        case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
          final level = int.parse(tag.substring(1)).clamp(2, 4);
          add(
            ReaderBlock(
              ReaderBlockKind.heading,
              _clean(inline(node, images)),
              level: level,
            ),
          );
          emitImages(images);
        case 'p' || 'dt' || 'dd' || 'summary' || 'figcaption' || 'address':
          add(
            ReaderBlock(
              ReaderBlockKind.paragraph,
              _clean(inline(node, images)),
            ),
          );
          emitImages(images);
        case 'pre':
          add(ReaderBlock(ReaderBlockKind.paragraph, node.text.trim()));
        case 'blockquote':
          add(ReaderBlock(ReaderBlockKind.quote, _clean(inline(node, images))));
        case 'ul' || 'ol':
          walk(node, depth: depth + 1, ordered: tag == 'ol');
        case 'li':
          // The item's own text; lists inside it follow, one level deeper.
          final own = node.nodes
              .where(
                (n) => n is! Element || !{'ul', 'ol'}.contains(n.localName),
              )
              .map((n) => inline(n, images))
              .join();
          add(
            ReaderBlock(
              ordered ? ReaderBlockKind.numbered : ReaderBlockKind.bullet,
              _clean(own),
              level: depth.clamp(1, 3),
              number: node.parent == null
                  ? 0
                  : node.parent!.children
                            .where((c) => c.localName == 'li')
                            .toList()
                            .indexOf(node) +
                        1,
            ),
          );
          emitImages(images);
          for (final list in node.children.where(
            (c) => c.localName == 'ul' || c.localName == 'ol',
          )) {
            walk(list, depth: depth + 1, ordered: list.localName == 'ol');
          }
        case 'table':
          for (final row in node.querySelectorAll('tr')) {
            final cells = row.children
                .map((c) => _clean(c.text))
                .where((t) => t.isNotEmpty)
                .join(' · ');
            add(ReaderBlock(ReaderBlockKind.paragraph, cells));
          }
        case 'hr':
          break;
        default:
          walk(node, depth: depth, ordered: ordered);
      }
    }
    flush();
  }

  walk(root);
  final page = ReaderPage(blocks);
  if (page.words < 40) throw const ReaderException('no_text');
  return page;
}
