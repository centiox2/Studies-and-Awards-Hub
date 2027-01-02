import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/news/country_flag.dart';
import 'package:client_tracker/screens/news/news_highlights.dart';
import 'package:client_tracker/screens/news/news_pictures.dart';
import 'package:client_tracker/screens/news/news_reader_screen.dart';
import 'package:client_tracker/screens/news/news_screen.dart';
import 'package:client_tracker/screens/news/news_sources_screen.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/news_reader.dart';
import 'package:client_tracker/services/news_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/widgets/parts/parts.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'news_reader_test.dart' show govUkPage;
import 'test_helpers.dart';

/// A small PNG (a two-colour gradient), so pictures can be shown without
/// the network.
Uint8List testPng(int width, int height, Color from, Color to) {
  final raw = BytesBuilder();
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    for (var x = 0; x < width; x++) {
      final t = (x + y) / (width + height - 2);
      final c = Color.lerp(from, to, t)!;
      raw.add([
        (c.r * 255).round(),
        (c.g * 255).round(),
        (c.b * 255).round(),
        255,
      ]);
    }
  }
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  int crc(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c = table[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return c ^ 0xFFFFFFFF;
  }

  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, crc(body))).buffer.asUint8List());
  }

  chunk(
    'IHDR',
    (ByteData(13)
          ..setUint32(0, width)
          ..setUint32(4, height)
          ..setUint8(8, 8)
          ..setUint8(9, 6))
        .buffer
        .asUint8List(),
  );
  chunk('IDAT', ZLibCodec().encode(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

/// Pictures by link; any other link fails to load, like a broken one.
final testPictures = <String, Uint8List>{
  'https://www.gov.uk/media/student.jpg': testPng(
    96,
    50,
    const Color(0xFF1D4E89),
    const Color(0xFF4FB0C6),
  ),
  'https://www.canada.ca/media/penalties.jpg': testPng(
    96,
    50,
    const Color(0xFF8C1C13),
    const Color(0xFFE8A87C),
  ),
  'https://www.gov.uk/touch.png': testPng(
    24,
    24,
    const Color(0xFF0B0C0C),
    const Color(0xFF3A3A3A),
  ),
  'https://www.canada.ca/favicon.ico': testPng(
    24,
    24,
    const Color(0xFFD52B1E),
    const Color(0xFFFF6F61),
  ),
};

ImageProvider testImage(Uri url) =>
    MemoryImage(testPictures[url.toString()] ?? Uint8List.fromList([1, 2, 3]));

/// Lets the engine decode the pictures, then draws them.
Future<void> settlePictures(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();
  }
}

/// A stand-in for the online functions: keeps articles and bookmarks in
/// memory, filters like the server, and records every call.
class FakeNewsBackend {
  final calls = <(String, Map<String, Object?>)>[];
  final saved = <int>{};
  var articles = <Map<String, dynamic>>[];
  Object? failWith;
  var sources = <Map<String, dynamic>>[];

  static Map<String, dynamic> article(
    int id, {
    String? title,
    String country = 'uk',
    List<String> categories = const ['student_visas'],
    String? status,
    String? effective,
    bool featured = false,
    bool important = false,
    bool breaking = false,
    String day = '2026-11-20',
    String? image,
    String? logo,
    String kind = 'official',
    String source = 'UK Visas and Immigration (GOV.UK)',
  }) => {
    'id': id,
    'title': title ?? 'Article $id',
    'summary': 'Summary of article $id.',
    'url': 'https://www.gov.uk/government/news/article-$id',
    'published_at': '${day}T10:00:00Z',
    'source': source,
    'source_kind': kind,
    'source_id': 1,
    'language': 'en',
    'country': country,
    'categories': categories,
    'change_status': status,
    'effective_date': effective,
    'student_visa': categories.contains('student_visas'),
    'important': important,
    'featured': featured,
    'image_url': image,
    'source_logo': logo,
    // Only the fake reads this: the server works it out.
    '_breaking': breaking,
  };

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const {};
    calls.add((name, p));
    if (failWith != null) throw failWith!;
    switch (name) {
      case 'news_list':
        var rows = [
          for (final a in articles) {...a, 'saved': saved.contains(a['id'])},
        ];
        final q = (p['p_query'] as String?)?.toLowerCase();
        if (q != null) {
          rows = rows
              .where(
                (a) =>
                    '${a['title']} ${a['summary']}'.toLowerCase().contains(q),
              )
              .toList();
        }
        if (p['p_country'] != null) {
          rows = rows.where((a) => a['country'] == p['p_country']).toList();
        }
        if (p['p_kind'] != null) {
          rows = rows.where((a) => a['source_kind'] == p['p_kind']).toList();
        }
        if (p['p_category'] != null) {
          rows = rows
              .where((a) => (a['categories'] as List).contains(p['p_category']))
              .toList();
        }
        if (p['p_saved'] == true) {
          rows = rows.where((a) => a['saved'] == true).toList();
        }
        if (p['p_important'] == true) {
          rows = rows
              .where((a) => a['important'] == true || a['featured'] == true)
              .toList();
        }
        rows.sort(
          (a, b) => (b['published_at'] as String).compareTo(
            a['published_at'] as String,
          ),
        );
        if (p['p_before_id'] != null) {
          final i = rows.indexWhere((a) => a['id'] == p['p_before_id']);
          rows = rows.sublist(i + 1);
        }
        final limit = p['p_limit'] as int;
        return {
          'items': rows.take(limit).toList(),
          'more': rows.length > limit,
        };
      case 'news_highlights':
        String? why(Map<String, dynamic> a) => a['featured'] == true
            ? 'featured'
            : a['important'] == true
            ? 'important'
            : a['_breaking'] == true
            ? 'breaking'
            : null;
        const rank = {'featured': 0, 'important': 1, 'breaking': 2};
        return [
          for (final a in articles)
            if (why(a) != null)
              {...a, 'saved': saved.contains(a['id']), 'highlight': why(a)},
        ]..sort(
          (a, b) => rank[a['highlight']]!.compareTo(rank[b['highlight']]!),
        );
      case 'news_bookmark':
        final id = p['p_article'] as int;
        p['p_saved'] == true ? saved.add(id) : saved.remove(id);
        return p['p_saved'];
      case 'news_sources':
        return {'sources': sources, 'runs': <Object>[]};
      default:
        return null;
    }
  }
}

void main() {
  test('a busy server says to try again, not "check your connection"', () {
    final busy = newsErrorMessage(CloudException('busy', 'lock not available'));
    expect(busy, contains('busy'));
    expect(busy, contains('Try again'));
    expect(busy, isNot(contains('connection')));
  });

  late AppDatabase db;
  late FakeNewsBackend backend;
  late List<Uri> opened;
  // Official pages the reader may load, by link (a ReaderException fails).
  late Map<String, Object> pages;
  late List<Uri> loads;

  Future<String> loadPage(Uri url) async {
    loads.add(url);
    final page = pages[url.toString()];
    if (page is ReaderException) throw page;
    if (page == null) throw const ReaderException('http_404');
    return page as String;
  }

  // Real fonts, so the review screenshots are readable.
  setUpAll(() async {
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable)
            .parent
            .parent
            .parent
            .parent
            .parent
            .path;
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytesSync(),
          ),
        ),
      );
    await icons.load();
  });

  setUp(() {
    db = openWorkspaceTestDatabase();
    backend = FakeNewsBackend();
    opened = [];
    pages = {};
    loads = [];
  });
  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester, {
    bool admin = false,
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          isAdminProvider.overrideWithValue(admin),
          newsServiceProvider.overrideWithValue(NewsService(backend.call)),
          newsImageProvider.overrideWithValue(testImage),
          newsPageLoaderProvider.overrideWithValue(loadPage),
          newsLinkOpenerProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return true;
          }),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const Scaffold(body: NewsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Map<String, Object?> lastList() =>
      backend.calls.lastWhere((c) => c.$1 == 'news_list').$2;

  test('articles read what the server sends; unknown topics are dropped', () {
    final a = NewsArticle.fromJson({
      ...FakeNewsBackend.article(
        1,
        status: 'in_effect',
        effective: '2027-07-01',
        categories: ['visa_fees', 'gossip'],
        country: 'new_zealand',
      ),
      'saved': true,
    });
    expect(a.status, ChangeStatus.inEffect);
    expect(a.effectiveDate, DateTime(2027, 7, 1));
    expect(a.categories, [NewsCategory.visaFees]);
    expect(a.country, NewsCountry.newZealand);
    expect(a.saved, isTrue);
    expect(a.safeLink, isTrue);
    expect(
      NewsArticle.fromJson({
        ...FakeNewsBackend.article(2),
        'url': 'javascript:alert(1)',
      }).safeLink,
      isFalse,
    );
    expect(
      newsErrorMessage('PostgrestException(not_allowed)'),
      contains('Ask an admin'),
    );
    expect(sourceErrorLabel('http_503'), 'Server error 503');
  });

  test('pictures and logos: only plain https links are used', () {
    NewsArticle read(Object? image, Object? logo) => NewsArticle.fromJson({
      ...FakeNewsBackend.article(1),
      'image_url': image,
      'source_logo': logo,
    });
    final a = read('https://www.gov.uk/a.jpg', 'https://www.gov.uk/l.png');
    expect(a.imageUrl, Uri.parse('https://www.gov.uk/a.jpg'));
    expect(a.sourceLogo, Uri.parse('https://www.gov.uk/l.png'));
    // Kept through the offline copy.
    expect(NewsArticle.fromJson(a.toJson()).imageUrl, a.imageUrl);
    for (final bad in [
      'http://www.gov.uk/a.jpg',
      'javascript:alert(1)',
      'data:image/png;base64,AAAA',
      'https:///nohost.png',
      '',
      42,
      null,
    ]) {
      expect(read(bad, bad).imageUrl, isNull, reason: '$bad');
      expect(read(bad, bad).sourceLogo, isNull, reason: '$bad');
    }
    expect(sourceInitials('UK Visas and Immigration (GOV.UK)'), 'UV');
    expect(sourceInitials('BAMF – Meldungen'), 'BM');
    expect(sourceInitials('IRCC news releases'), 'I');
    expect(sourceInitials(''), '?');
  });

  testWidgets('pictures show; the logo or initials stand in otherwise', (
    tester,
  ) async {
    backend.articles = [
      FakeNewsBackend.article(
        1,
        image: 'https://www.gov.uk/media/student.jpg',
        logo: 'https://www.gov.uk/touch.png',
        important: true,
      ),
      FakeNewsBackend.article(2, logo: 'https://www.gov.uk/touch.png'),
      FakeNewsBackend.article(3),
      FakeNewsBackend.article(
        4,
        image: 'https://www.gov.uk/broken.jpg',
        logo: 'https://www.gov.uk/touch.png',
      ),
    ];
    await pump(tester);
    await settlePictures(tester);
    Finder inRow(int id, Finder f) => find.descendant(
      of: find.byKey(ValueKey('news-article-$id')),
      matching: f,
    );

    // 1: its own picture, in the list and on the highlight card.
    expect(
      inRow(1, find.byKey(const ValueKey('news-picture-1'))),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('news-picture-1')), findsNWidgets(2));
    // 2: no picture, so the publisher's logo on a tile.
    expect(
      inRow(2, find.byKey(const ValueKey('news-picture-logo-2'))),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: inRow(2, find.byKey(const ValueKey('news-picture-logo-2'))),
        matching: find.byKey(
          const ValueKey('news-logo-https://www.gov.uk/touch.png'),
        ),
      ),
      findsOneWidget,
    );
    // 3: no picture and no logo: initials.
    expect(
      find.descendant(
        of: inRow(3, find.byKey(const ValueKey('news-picture-logo-3'))),
        matching: find.text('UV'),
      ),
      findsOneWidget,
    );
    // 4: a picture that fails to load falls back to the logo tile.
    expect(
      inRow(4, find.byKey(const ValueKey('news-picture-logo-4'))),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // The details show the picture large.
    await tester.tap(find.byKey(const ValueKey('news-article-1')));
    await tester.pumpAndSettle();
    await settlePictures(tester);
    final details = find.byKey(const ValueKey('news-details'));
    final picture = find.descendant(
      of: details,
      matching: find.byKey(const ValueKey('news-picture-1')),
    );
    expect(picture, findsOneWidget);
    expect(tester.getSize(picture).height, greaterThan(200));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    // No picture: no empty space for one in the details.
    await tester.tap(find.byKey(const ValueKey('news-article-3')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('news-details')),
        matching: find.byKey(const ValueKey('news-picture-logo-3')),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('latest news, with status, effective date and source', (
    tester,
  ) async {
    backend.articles = [
      FakeNewsBackend.article(
        1,
        title: 'Student visa financial requirement to rise',
        status: 'announced',
        effective: '2027-07-01',
        important: true,
      ),
      FakeNewsBackend.article(2, title: 'Older news', day: '2026-11-01'),
    ];
    await pump(tester);
    expect(find.byKey(const ValueKey('news-article-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('news-article-2')), findsOneWidget);
    // Newest first.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('news-article-1'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('news-article-2'))).dy,
      ),
    );
    expect(find.text('Announced'), findsWidgets);
    expect(find.textContaining('From 1 Jul 2027'), findsWidgets);
    // The important change is highlighted above the list.
    expect(find.byKey(const ValueKey('news-highlight-1')), findsOneWidget);
    expect(find.text('IMPORTANT & BREAKING'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('news-highlight-reason-important')),
      findsOneWidget,
    );
    // Its country's flag, in the list and on the card.
    expect(find.byKey(const ValueKey('news-flag-uk')), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('highlights: a slideshow of featured, important and breaking', (
    tester,
  ) async {
    backend.articles = [
      FakeNewsBackend.article(
        1,
        title: 'Australia adds onshore charge for student visa applicants',
        country: 'australia',
        kind: 'news',
        source: 'The PIE News',
        categories: ['student_visas', 'visa_fees'],
        breaking: true,
        day: '2026-11-30',
      ),
      FakeNewsBackend.article(
        2,
        title: 'Student visa financial requirement to rise',
        important: true,
        day: '2026-11-28',
      ),
      FakeNewsBackend.article(
        3,
        title: 'Agent quality framework',
        featured: true,
        country: 'canada',
        day: '2026-11-20',
      ),
      FakeNewsBackend.article(4, title: 'Not highlighted', day: '2026-11-29'),
    ];
    await pump(tester);
    Finder slide(int id) => find.byKey(ValueKey('news-highlight-$id'));
    Finder visible(int id) => find.descendant(
      of: find.byKey(const ValueKey('news-highlight-pages')),
      matching: slide(id),
    );
    String position() => tester
        .widget<Text>(find.byKey(const ValueKey('news-highlight-position')))
        .data!;

    // Featured first, then important, then breaking; one at a time.
    expect(position(), '1 of 3');
    expect(visible(3).hitTestable(), findsOneWidget);
    expect(slide(4), findsNothing);
    expect(
      find.byKey(const ValueKey('news-highlight-reason-featured')),
      findsOneWidget,
    );

    // The arrows step through, and wrap round.
    await tester.tap(find.byKey(const ValueKey('news-highlight-next')));
    await tester.pumpAndSettle();
    expect(position(), '2 of 3');
    expect(visible(2).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('news-highlight-prev')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-highlight-prev')));
    await tester.pumpAndSettle();
    expect(position(), '3 of 3');
    expect(visible(1).hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('news-highlight-reason-breaking')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('news-flag-australia')), findsWidgets);

    // A dot jumps straight to its story.
    await tester.tap(find.byKey(const ValueKey('news-highlight-dot-1')));
    await tester.pumpAndSettle();
    expect(position(), '2 of 3');

    // It moves on by itself...
    await tester.pump(highlightInterval);
    await tester.pumpAndSettle();
    expect(position(), '3 of 3');
    // ...but not while the pointer is over it.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(visible(1)));
    await tester.pump();
    await tester.pump(highlightInterval * 2);
    await tester.pumpAndSettle();
    expect(position(), '3 of 3');
    await mouse.moveTo(Offset.zero);
    await tester.pump(highlightInterval);
    await tester.pumpAndSettle();
    expect(position(), '1 of 3');
    await mouse.removePointer();

    // A swipe works too, and a tap opens the story.
    await tester.fling(visible(3), const Offset(-400, 0), 1500);
    await tester.pumpAndSettle();
    expect(position(), '2 of 3');
    await tester.tap(visible(2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-open')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('highlights stay still when the system asks for less motion', (
    tester,
  ) async {
    backend.articles = [
      FakeNewsBackend.article(1, important: true, day: '2026-11-29'),
      FakeNewsBackend.article(2, featured: true, day: '2026-11-28'),
    ];
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester);
    String position() => tester
        .widget<Text>(find.byKey(const ValueKey('news-highlight-position')))
        .data!;
    expect(position(), '1 of 2');
    await tester.pump(highlightInterval * 3);
    await tester.pumpAndSettle();
    expect(position(), '1 of 2');
    // The arrows still work.
    await tester.tap(find.byKey(const ValueKey('news-highlight-next')));
    await tester.pumpAndSettle();
    expect(position(), '2 of 2');
  });

  testWidgets('flags for every country, and no United States', (tester) async {
    expect(NewsCountry.of('usa'), isNull);
    expect(NewsCountry.values.map((c) => c.id), isNot(contains('usa')));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Wrap(
            key: const ValueKey('flag-sheet'),
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final c in NewsCountry.values) CountryFlag(c, height: 40),
            ],
          ),
        ),
      ),
    );
    for (final c in NewsCountry.values) {
      expect(find.byKey(ValueKey('news-flag-${c.id}')), findsOneWidget);
      expect(find.bySemanticsLabel('${c.label} flag'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    if (Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
      await expectLater(
        find.byKey(const ValueKey('flag-sheet')),
        matchesGoldenFile('../tool/shots/review/news-flags.png'),
      );
    }
  });

  testWidgets('search, country and topic go to the server', (tester) async {
    backend.articles = [
      FakeNewsBackend.article(
        1,
        title: 'Canada study permit cap',
        country: 'canada',
      ),
      FakeNewsBackend.article(
        2,
        title: 'UK fee rise',
        categories: ['visa_fees'],
      ),
    ];
    await pump(tester);

    await tester.enterText(find.byKey(const ValueKey('news-search')), 'permit');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(lastList()['p_query'], 'permit');
    expect(find.byKey(const ValueKey('news-article-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('news-article-2')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('news-search')), '');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('news-country')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-country-canada')));
    await tester.pumpAndSettle();
    expect(lastList()['p_country'], 'canada');
    expect(find.byKey(const ValueKey('news-article-2')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('news-country')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-country-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-category-visa_fees')));
    await tester.pumpAndSettle();
    expect(lastList()['p_country'], isNull);
    expect(lastList()['p_category'], 'visa_fees');
    expect(find.byKey(const ValueKey('news-article-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('news-article-1')), findsNothing);

    // Nothing matches: says so, rather than showing an empty box.
    await tester.enterText(find.byKey(const ValueKey('news-search')), 'zzz');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches'), findsOneWidget);
  });

  testWidgets('save an article, find it under Saved, unsave it', (
    tester,
  ) async {
    backend.articles = [
      FakeNewsBackend.article(1),
      FakeNewsBackend.article(2, day: '2026-11-10'),
    ];
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('news-save-2')));
    await tester.pumpAndSettle();
    expect(backend.saved, {2});
    final call = backend.calls.lastWhere((c) => c.$1 == 'news_bookmark').$2;
    expect(call, {'p_article': 2, 'p_saved': true});

    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(lastList()['p_saved'], isTrue);
    expect(find.byKey(const ValueKey('news-article-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('news-article-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('news-save-2')));
    await tester.pumpAndSettle();
    expect(backend.saved, isEmpty);
    expect(find.text('No saved articles'), findsOneWidget);
  });

  testWidgets('details: summary, source and the official link', (tester) async {
    backend.articles = [
      FakeNewsBackend.article(7, status: 'in_effect', effective: '2026-11-01'),
    ];
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('news-article-7')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-details')), findsOneWidget);
    expect(find.text('Summary of article 7.'), findsWidgets);
    expect(find.byKey(const ValueKey('news-effective')), findsOneWidget);
    expect(find.textContaining('official source’s wording'), findsOneWidget);
    // Read-only staff can't edit.
    expect(find.byKey(const ValueKey('news-edit')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('news-open')));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://www.gov.uk/government/news/article-7')]);

    await tester.tap(find.byKey(const ValueKey('news-details-save')));
    await tester.pumpAndSettle();
    expect(backend.saved, {7});
    expect(find.text('Saved'), findsWidgets);
  });

  testWidgets('taken off Saved by mistake: the open story saves it again', (
    tester,
  ) async {
    backend.articles = [FakeNewsBackend.article(7)];
    backend.saved.add(7);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('tab-Saved')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-article-7')));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('news-details-save'));
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(backend.saved, isEmpty);
    // It has left the list behind, and says so here.
    expect(
      find.descendant(of: save, matching: find.text('Save')),
      findsOneWidget,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(backend.saved, {7});
  });

  testWidgets('pages load as you go, continuing after the last article', (
    tester,
  ) async {
    // 35 articles, one a day: article 1 is the newest.
    backend.articles = [
      for (var i = 1; i <= 35; i++)
        {
          ...FakeNewsBackend.article(i),
          'published_at': DateTime.utc(
            2026,
            11,
            30,
          ).subtract(Duration(days: i)).toIso8601String(),
        },
    ];
    await pump(tester, size: const Size(1280, 4000));
    expect(lastList()['p_before_id'], isNull);
    expect(find.byKey(const ValueKey('news-article-30')), findsOneWidget);
    expect(find.byKey(const ValueKey('news-article-31')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('news-more')));
    await tester.pumpAndSettle();
    expect(lastList()['p_before_id'], 30);
    expect(find.byKey(const ValueKey('news-article-35')), findsOneWidget);
    expect(find.byKey(const ValueKey('news-more')), findsNothing);
  });

  test(
    'more news that comes after something else was looked for is left out',
    () async {
      final slow = Completer<void>();
      final backend = FakeNewsBackend()
        ..articles = [
          for (var i = 1; i <= 40; i++) FakeNewsBackend.article(i),
          FakeNewsBackend.article(41, title: 'Fees go up', country: 'canada'),
        ];
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          currentUserProvider.overrideWithBuild((_, _) => null),
          newsServiceProvider.overrideWithValue(
            NewsService((name, [p]) async {
              if (p?['p_before_id'] != null) await slow.future;
              return backend.call(name, p);
            }),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(newsFeedProvider, (_, _) {});
      await container.read(newsFeedProvider.future);
      final more = container.read(newsFeedProvider.notifier).loadMore();
      container
          .read(newsQueryProvider.notifier)
          .set(const NewsQuery(country: NewsCountry.canada));
      await container.read(newsFeedProvider.future);
      slow.complete();
      await more.catchError((_) {});
      await pumpEventQueue();
      expect(
        [for (final a in container.read(newsFeedProvider).value!.items) a.id],
        [41],
      );
    },
  );

  testWidgets('offline: the last news seen on this device, marked as such', (
    tester,
  ) async {
    backend.articles = [FakeNewsBackend.article(1, title: 'Kept for offline')];
    await pump(tester);
    expect(find.text('Kept for offline'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    backend.failWith = Exception('SocketException: offline');
    await pump(tester);
    expect(find.byKey(const ValueKey('news-offline')), findsOneWidget);
    expect(find.text('Kept for offline'), findsOneWidget);
  });

  testWidgets('without access: a clear message, no fake content', (
    tester,
  ) async {
    backend.failWith = Exception('not_allowed');
    await pump(tester);
    expect(find.text('News isn’t available right now'), findsOneWidget);
    expect(find.textContaining('Ask an admin'), findsOneWidget);
  });

  testWidgets('server without the News update: said at once, no retries', (
    tester,
  ) async {
    // What the app gets when the online functions don't exist (PGRST202).
    backend.failWith = CloudException('needs_update');
    await pump(tester);
    expect(find.textContaining('isn’t set up on the server yet'), findsOne);
    expect(find.textContaining('Check your connection'), findsNothing);
    // One call each; nothing is asked again in the background.
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(backend.calls.where((c) => c.$1 == 'news_list'), hasLength(1));
    expect(backend.calls.where((c) => c.$1 == 'news_highlights'), hasLength(1));
    // "Try again" shows a refresh arrow, not a plus.
    expect(
      find.descendant(
        of: find.widgetWithText(AppButton, 'Try again'),
        matching: find.byIcon(Icons.refresh),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(backend.calls.where((c) => c.$1 == 'news_list'), hasLength(2));
  });

  test('network failures are retried twice; server answers never', () {
    expect(newsRetry(0, Exception('socket')), const Duration(seconds: 2));
    expect(newsRetry(1, Exception('socket')), isNotNull);
    expect(newsRetry(2, Exception('socket')), isNull);
    expect(newsRetry(0, CloudException('needs_update')), isNull);
    expect(newsRetry(0, CloudException('not_allowed')), isNull);
  });

  testWidgets('news outlets: labelled, filterable, with a caution', (
    tester,
  ) async {
    backend.articles = [
      FakeNewsBackend.article(1, title: 'Official change'),
      FakeNewsBackend.article(
        2,
        title: 'Kenyan students weigh Canada after caps',
        kind: 'news',
        source: 'The PIE News',
        country: 'international',
        categories: ['student_visas', 'scholarships'],
      ),
    ];
    await pump(tester);
    Finder inRow(int id, Finder f) => find.descendant(
      of: find.byKey(ValueKey('news-article-$id')),
      matching: f,
    );
    expect(inRow(2, find.text('News')), findsOneWidget);
    expect(inRow(1, find.text('News')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('news-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-kind-news')).last);
    await tester.pumpAndSettle();
    expect(lastList()['p_kind'], 'news');
    expect(find.byKey(const ValueKey('news-article-1')), findsNothing);
    expect(find.byKey(const ValueKey('news-article-2')), findsOneWidget);

    // Kenya and International are countries to filter by too.
    await tester.tap(find.byKey(const ValueKey('news-country')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-country-kenya')), findsWidgets);
    await tester.tap(
      find.byKey(const ValueKey('news-country-international')).last,
    );
    await tester.pumpAndSettle();
    expect(lastList()['p_country'], 'international');
    expect(lastList()['p_kind'], 'news');

    await tester.tap(find.byKey(const ValueKey('news-article-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-outlet-note')), findsOneWidget);
    expect(find.text('Scholarships'), findsWidgets);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('news-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-kind-all')).last);
    await tester.pumpAndSettle();
    expect(lastList()['p_kind'], isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read the full article in the app', (tester) async {
    const link = 'https://www.gov.uk/government/news/article-1';
    backend.articles = [
      FakeNewsBackend.article(
        1,
        title: 'Student visa financial requirement to rise',
        status: 'announced',
        effective: '2027-07-01',
        image: 'https://www.gov.uk/media/student.jpg',
        logo: 'https://www.gov.uk/touch.png',
      ),
    ];
    pages[link] = govUkPage;
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('news-article-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-read')));
    await tester.pumpAndSettle();
    await settlePictures(tester);

    expect(find.byKey(const ValueKey('news-details')), findsNothing);
    expect(find.byKey(const ValueKey('news-reader-body')), findsOneWidget);
    expect(loads, [Uri.parse(link)]);
    expect(find.text('What is changing'), findsOneWidget);
    expect(find.text('London: £1,529 a month'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget, reason: 'numbered steps');
    expect(find.textContaining('We are making sure'), findsOneWidget);
    expect(find.textContaining('Share this page'), findsNothing);
    expect(find.textContaining('Open Government Licence'), findsNothing);
    expect(find.text('Effective 1 Jul 2027'), findsOneWidget);
    expect(find.textContaining('doesn’t keep a copy'), findsOneWidget);
    // The page repeats the story picture; it is shown once, at the top.
    expect(
      find.byKey(
        const ValueKey(
          'news-reader-image-https://www.gov.uk/media/student.jpg',
        ),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('news-picture-1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('news-reader-save')));
    await tester.pumpAndSettle();
    expect(backend.saved, {1});
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('news-reader-save')),
        matching: find.byIcon(Icons.bookmark),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('news-reader-open')));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse(link)]);

    // Back to the list, where it is saved too.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-reader')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('news-save-1')),
        matching: find.byIcon(Icons.bookmark),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader: a page that fails offers a retry and the site', (
    tester,
  ) async {
    const link = 'https://www.gov.uk/government/news/article-1';
    backend.articles = [FakeNewsBackend.article(1)];
    pages[link] = const ReaderException('http_503');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('news-article-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-read')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-reader-error')), findsOneWidget);
    expect(find.textContaining('error (503)'), findsOneWidget);

    // A page with no article text (a form, say) says so.
    pages[link] = '<body><form><p>Apply</p></form><p>Short.</p></body>';
    await tester.tap(find.byKey(const ValueKey('news-reader-retry')));
    await tester.pumpAndSettle();
    expect(loads, hasLength(2));
    expect(find.textContaining('no article text'), findsOneWidget);

    await tester.tap(find.text('Read on official site'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse(link)]);

    pages[link] = govUkPage;
    await tester.tap(find.byKey(const ValueKey('news-reader-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-reader-body')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only admins see Sources and Edit; edits go to the server', (
    tester,
  ) async {
    backend.articles = [FakeNewsBackend.article(3)];
    await pump(tester);
    expect(find.byKey(const ValueKey('news-sources')), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await pump(tester, admin: true);
    expect(find.byKey(const ValueKey('news-sources')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('news-article-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-edit-featured')));
    await tester.tap(
      find.byKey(const ValueKey('news-edit-category-work_rights')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-edit-save')));
    await tester.pumpAndSettle();
    final edit = backend.calls
        .lastWhere((c) => c.$1 == 'news_article_update')
        .$2;
    expect(edit['p_id'], 3);
    expect(edit['p_featured'], isTrue);
    expect(edit['p_categories'], ['student_visas', 'work_rights']);
    expect(edit['p_country'], 'uk');
    expect(edit['p_status'], 'none');
  });

  testWidgets('an effective date can be taken off an article', (tester) async {
    backend.articles = [FakeNewsBackend.article(3, effective: '2027-07-01')];
    await pump(tester, admin: true);
    await tester.tap(find.byKey(const ValueKey('news-article-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('news-edit')));
    await tester.pumpAndSettle();
    final clear = find.byKey(const ValueKey('news-edit-date-clear'));
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.text('No effective date'), findsOneWidget);
    expect(clear, findsNothing);
    await tester.tap(find.byKey(const ValueKey('news-edit-save')));
    await tester.pumpAndSettle();
    final edit = backend.calls
        .lastWhere((c) => c.$1 == 'news_article_update')
        .$2;
    expect(edit['p_effective_date'], '-infinity');
  });

  testWidgets('sources: health, checking, and switching on only when checked', (
    tester,
  ) async {
    backend.sources = [
      {
        'id': 1,
        'name': 'IRCC news releases',
        'country': 'canada',
        'url': 'https://api.io.canada.ca/feed',
        'language': 'en',
        'keywords': null,
        'enabled': true,
        'verified_at': '2026-11-30T08:00:00Z',
        'last_success_at': '2026-11-30T09:17:00Z',
        'last_error': null,
        'failures': 0,
        'articles': 12,
        'logo_url': 'https://www.canada.ca/favicon.ico',
      },
      {
        'id': 2,
        'name': 'New source',
        'country': 'australia',
        'url': 'https://example.gov.au/feed.xml',
        'language': 'en',
        'keywords': ['visa'],
        'enabled': false,
        'verified_at': null,
        'last_error': 'not_a_feed',
        'failures': 2,
        'articles': 0,
      },
    ];
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          newsServiceProvider.overrideWithValue(NewsService(backend.call)),
          newsImageProvider.overrideWithValue(testImage),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const NewsSourcesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await settlePictures(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('news-source-1')),
        matching: find.byKey(
          const ValueKey('news-logo-https://www.canada.ca/favicon.ico'),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('news-source-2')),
        matching: find.text('N'),
      ),
      findsOneWidget,
    );
    expect(find.text('Working'), findsOneWidget);
    expect(find.textContaining('Not an RSS or Atom feed'), findsOneWidget);
    expect(find.text('Not checked yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('news-failing')), findsOneWidget);
    final unchecked = tester.widget<Switch>(
      find.byKey(const ValueKey('news-enable-2')),
    );
    expect(unchecked.onChanged, isNull);

    await tester.tap(find.byKey(const ValueKey('news-check-2')));
    await tester.pumpAndSettle();
    expect(backend.calls.lastWhere((c) => c.$1 == 'news_collect_now').$2, {
      'p_source': 2,
    });
    await tester.tap(find.byKey(const ValueKey('news-collect-now')));
    await tester.pumpAndSettle();
    expect(backend.calls.lastWhere((c) => c.$1 == 'news_collect_now').$2, {
      'p_source': null,
    });

    await tester.tap(find.byKey(const ValueKey('news-enable-1')));
    await tester.pumpAndSettle();
    final off = backend.calls.lastWhere((c) => c.$1 == 'news_source_save').$2;
    expect(off['p_id'], 1);
    expect(off['p_enabled'], isFalse);
  });

  // Screens for review (UI_REVIEW_CAPTURE=1), plus a layout check at each
  // size: realistic items, no overflow.
  for (final (mode, size, dark, scale) in const [
    ('desktop', Size(1440, 1000), false, 1.0),
    ('dark', Size(1440, 1000), true, 1.0),
    ('phone-dark', Size(390, 844), true, 1.0),
    // The largest text on the smallest phone.
    ('max-text', Size(320, 680), false, 2.0),
  ]) {
    testWidgets('news at $mode has no layout errors', (tester) async {
      backend.articles = [
        FakeNewsBackend.article(
          1,
          title: 'Student visa financial requirement to rise from July 2027',
          status: 'announced',
          effective: '2027-07-01',
          categories: ['student_visas', 'financial_requirements'],
          important: true,
          featured: true,
          day: '2026-11-28',
          image: 'https://www.gov.uk/media/student.jpg',
          logo: 'https://www.gov.uk/touch.png',
        ),
        FakeNewsBackend.article(
          2,
          title: 'New penalties for unauthorised immigration representatives',
          country: 'canada',
          categories: ['immigration_policy'],
          status: 'in_effect',
          important: true,
          day: '2026-11-27',
          image: 'https://www.canada.ca/media/penalties.jpg',
          logo: 'https://www.canada.ca/favicon.ico',
        ),
        FakeNewsBackend.article(
          3,
          title: 'IRCC increases study permit application fee',
          country: 'canada',
          categories: ['visa_fees'],
          status: 'announced',
          important: true,
          day: '2026-11-25',
        ),
        FakeNewsBackend.article(
          4,
          title: 'Stamp 2 registration renewals now online',
          country: 'ireland',
          day: '2026-11-24',
          logo: 'https://www.gov.uk/touch.png',
        ),
        FakeNewsBackend.article(
          6,
          title: 'Chevening scholarships open for Kenyan graduates',
          country: 'uk',
          kind: 'news',
          source: 'The PIE News',
          categories: ['scholarships'],
          day: '2026-11-26',
        ),
        FakeNewsBackend.article(
          5,
          title: 'Neue Regeln für Studierende ab dem 1. März 2027',
          country: 'germany',
          status: 'proposed',
          day: '2026-11-20',
        ),
      ];
      backend.saved.add(4);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      // An overflow says where it is.
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('overflow')) {
          debugPrint(details.toString());
        }
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            isAdminProvider.overrideWithValue(true),
            newsServiceProvider.overrideWithValue(NewsService(backend.call)),
            newsImageProvider.overrideWithValue(testImage),
            newsPageLoaderProvider.overrideWithValue(loadPage),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
            home: const Scaffold(body: NewsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await settlePictures(tester);
      expect(tester.takeException(), isNull);
      if (Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-news.png'),
        );
      }
      // Made only once it comes near the screen.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('news-article-1')),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('news-page')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('news-article-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('news-article-1')));
      await tester.pumpAndSettle();
      await settlePictures(tester);
      expect(tester.takeException(), isNull);
      if (Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-news-details.png'),
        );
      }
      pages['https://www.gov.uk/government/news/article-1'] = govUkPage;
      await tester.ensureVisible(find.byKey(const ValueKey('news-read')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('news-read')));
      await tester.pumpAndSettle();
      await settlePictures(tester);
      // Very large text: the article starts below the first screen.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('news-reader-body')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.byKey(const ValueKey('news-reader-body')), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-news-reader.png'),
        );
      }
    });
  }
}
