import 'dart:io';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/news/news_screen.dart';
import 'package:client_tracker/screens/settings/news_ai_settings.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/news_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

Map<String, dynamic> story(
  String title,
  String impact, {
  String country = 'uk',
  String topic = 'visas',
  bool checked = true,
  String url = 'https://www.bbc.co.uk/news/articles/x',
}) => {
  'title': title,
  'summary': 'What happened with $title.',
  'why': 'How $title affects us.',
  'impact': impact,
  'country': country,
  'topic': topic,
  'url': url,
  'source': 'BBC News',
  'published_at': '2026-12-02',
  'date_checked': checked,
  'article_id': null,
};

/// The online functions the Today tab and News AI settings use.
class FakeTodayBackend {
  final calls = <(String, Map<String, Object?>)>[];
  var configured = true;
  var enabled = true;
  var status = 'ready';
  String? error;
  String? errorDetail;
  String provider = 'gemini';
  String today = '2026-12-02';
  Map<String, dynamic>? digest = {
    'date': '2026-12-02',
    'generated_at': '2026-12-02T03:41:00Z',
    'model': 'gemini-3.5-flash',
    'content': {
      'overview': 'UK fees rise while Canada opens more permits.',
      'items': [
        story('Canada adds permits', 'good', country: 'canada'),
        story('UK visa fee rises', 'bad', topic: 'costs', checked: false),
        story('Germany reviews blocked account', 'watch', country: 'germany'),
      ],
      'watch': ['The UK’s April fee change'],
      'checked': {'suggested': 5, 'kept': 3},
    },
  };
  Object? failResearch;
  var settings = <String, dynamic>{
    'enabled': false,
    'configured': false,
    'model': 'gemini-3.5-flash',
    'openrouter_model': 'perplexity/sonar',
  };
  Object? failConfigure;

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const {};
    calls.add((name, p));
    switch (name) {
      case 'news_list':
        return {'items': [], 'more': false};
      case 'news_highlights':
        return [];
      case 'news_today':
        return {
          'today': today,
          'configured': configured,
          'enabled': enabled,
          'status': status,
          'error': error,
          'error_detail': errorDetail,
          'provider': provider,
          'digest': digest,
          'days': digest == null ? [] : [digest!['date'], '2026-12-01'],
        };
      case 'news_ai_research_now':
        if (failResearch != null) throw failResearch!;
        status = 'running';
        return 'run-id';
      case 'news_ai_settings':
        return settings;
      case 'news_ai_configure':
        if (failConfigure != null) throw failConfigure!;
        final openRouter = p['p_provider'] == 'openrouter';
        final gemini =
            (settings['gemini_configured'] ?? settings['configured']) == true ||
            (!openRouter && p['p_key'] != null);
        final router =
            settings['openrouter_configured'] == true ||
            (openRouter && p['p_key'] != null);
        settings = {
          ...settings,
          'enabled': p['p_enabled'],
          'provider': p['p_provider'],
          'gemini_configured': gemini,
          'openrouter_configured': router,
          'configured': openRouter ? router : gemini,
          if (openRouter)
            'openrouter_model': p['p_model']
          else
            'model': p['p_model'],
        };
        return null;
    }
    throw StateError('unexpected $name');
  }
}

void main() {
  late AppDatabase db;
  late FakeTodayBackend backend;
  late List<Uri> opened;

  // Real fonts, so the review screenshots are readable.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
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
    backend = FakeTodayBackend();
    opened = [];
  });
  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester, {
    bool admin = false,
    Widget home = const NewsScreen(),
    Size size = const Size(1280, 1600),
    double textScale = 1,
    bool dark = true,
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
          newsLinkOpenerProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return true;
          }),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: home is NewsScreen
                ? home
                : SingleChildScrollView(child: home),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openToday(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('news-view')),
        matching: find.text('Today'),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('the brief reads what the server sends; odd labels fall back', () {
    final t = NewsToday.fromJson({
      'today': '2026-12-02',
      'configured': true,
      'enabled': true,
      'status': 'ready',
      'digest': {
        'date': '2026-12-01',
        'content': {
          'overview': 'o',
          'items': [
            {
              ...story('a', 'surprising', topic: 'gossip', country: 'mars'),
              'url': 'http://insecure.example/a',
            },
          ],
        },
      },
      'days': ['2026-12-01'],
    });
    final item = t.digest!.items.single;
    expect(item.impact, NewsImpact.watch);
    expect(item.topic, NewsTopic.other);
    expect(item.country, isNull);
    expect(item.url, isNull, reason: 'only https links are opened');
    expect(t.isOld, isTrue);
    expect(t.digest!.watch, isEmpty);
  });

  testWidgets('Today: the brief, bad news first, with why it matters', (
    tester,
  ) async {
    await pump(tester);
    final tabs = find.byKey(const ValueKey('news-view'));
    expect(
      find.descendant(of: tabs, matching: find.text('Today')),
      findsOneWidget,
    );
    await openToday(tester);
    expect(backend.calls.any((c) => c.$1 == 'news_today'), isTrue);
    expect(
      find.text('UK fees rise while Canada opens more permits.'),
      findsOneWidget,
    );
    expect(find.text('1 could hurt us'), findsOneWidget);
    expect(find.text('1 could help us'), findsOneWidget);
    expect(find.text('1 worth watching'), findsOneWidget);
    final bad = tester.getTopLeft(find.byKey(const ValueKey('news-today-bad')));
    final good = tester.getTopLeft(
      find.byKey(const ValueKey('news-today-good')),
    );
    final watch = tester.getTopLeft(
      find.byKey(const ValueKey('news-today-watch')),
    );
    expect(bad.dy, lessThan(good.dy));
    expect(good.dy, lessThan(watch.dy));
    expect(
      find.textContaining('How UK visa fee rises affects us.'),
      findsOneWidget,
    );
    expect(find.textContaining('(date not confirmed)'), findsOneWidget);
    expect(find.text('The UK’s April fee change'), findsOneWidget);
    // Not an admin: no Research now.
    expect(find.byKey(const ValueKey('news-research-now')), findsNothing);
    // The filters belong to the list, not the brief.
    expect(find.byKey(const ValueKey('news-search')), findsNothing);

    await tester.tap(find.text('Canada adds permits'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://www.bbc.co.uk/news/articles/x')]);
  });

  testWidgets('not set up: says who can set it up, invents nothing', (
    tester,
  ) async {
    backend
      ..configured = false
      ..digest = null
      ..status = 'waiting';
    await pump(tester);
    await openToday(tester);
    expect(find.byKey(const ValueKey('news-today-setup')), findsOneWidget);
    expect(find.textContaining('An admin needs to add'), findsOneWidget);
    expect(find.byKey(const ValueKey('news-today-overview')), findsNothing);
  });

  testWidgets('an admin can research now and sees it running', (tester) async {
    await pump(tester, admin: true);
    await openToday(tester);
    await tester.tap(find.byKey(const ValueKey('news-research-now')));
    await tester.pump();
    await tester.pump();
    expect(backend.calls.any((c) => c.$1 == 'news_ai_research_now'), isTrue);
    expect(find.byKey(const ValueKey('news-today-running')), findsOneWidget);
    expect(find.text('Researching…'), findsOneWidget);
    // The last brief stays while the new one is prepared.
    expect(find.byKey(const ValueKey('news-today-overview')), findsOneWidget);
    // Stop the 5-second refresh before the test ends.
    backend.status = 'ready';
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('news-today-running')), findsNothing);
  });

  testWidgets('a refused research request is explained', (tester) async {
    backend.failResearch = CloudException('research_running');
    await pump(tester, admin: true);
    await openToday(tester);
    await tester.tap(find.byKey(const ValueKey('news-research-now')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Research is already running'), findsOneWidget);
  });

  testWidgets('an older brief and a failed run are both said plainly', (
    tester,
  ) async {
    backend
      ..today = '2026-12-03'
      ..status = 'failed'
      ..error = 'gemini_quota_exceeded';
    await pump(tester);
    await openToday(tester);
    expect(find.byKey(const ValueKey('news-today-failed')), findsOneWidget);
    expect(find.textContaining('no usage left'), findsOneWidget);
    expect(find.textContaining('The last brief is shown.'), findsOneWidget);
  });

  testWidgets('a refused key says why, and admins see Google’s words', (
    tester,
  ) async {
    backend
      ..status = 'failed'
      ..error = 'gemini_quota_exceeded'
      ..errorDetail = 'You exceeded your current quota.';
    await pump(tester, admin: true);
    await openToday(tester);
    expect(find.textContaining('Check the plan and billing'), findsOneWidget);
    expect(find.textContaining('Try again later'), findsNothing);
    expect(
      find.textContaining('Google said: “You exceeded your current quota.”'),
      findsOneWidget,
    );
  });

  testWidgets('a brief made without web search says so', (tester) async {
    (backend.digest!['content'] as Map)['search'] = false;
    await pump(tester, admin: true);
    await openToday(tester);
    expect(find.byKey(const ValueKey('news-today-no-search')), findsOneWidget);
    expect(find.textContaining('Turn on billing'), findsOneWidget);
  });

  testWidgets('OpenRouter failures and briefs name OpenRouter', (tester) async {
    backend
      ..provider = 'openrouter'
      ..status = 'failed'
      ..error = 'openrouter_rate_limited'
      ..errorDetail = 'Rate limit exceeded: free-models-per-day';
    backend.digest!['provider'] = 'openrouter';
    (backend.digest!['content'] as Map)
      ..['search'] = false
      ..['provider'] = 'openrouter';
    await pump(tester, admin: true);
    await openToday(tester);
    expect(find.textContaining('free models allow only'), findsOneWidget);
    expect(
      find.textContaining(
        'OpenRouter said: “Rate limit exceeded: free-models-per-day”',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('the OpenRouter model gave no'), findsOneWidget);
    expect(find.textContaining('Turn on billing'), findsNothing);
  });

  testWidgets('a failed OpenRouter run doesn’t relabel Gemini’s brief', (
    tester,
  ) async {
    backend
      ..provider = 'openrouter'
      ..status = 'failed'
      ..error = 'openrouter_model_not_chat';
    // The day's row names the failed run; the brief inside is Gemini's.
    backend.digest!['provider'] = 'openrouter';
    (backend.digest!['content'] as Map)['search'] = false;
    await pump(tester, admin: true);
    await openToday(tester);
    expect(find.textContaining('isn’t a chat model'), findsOneWidget);
    expect(find.textContaining('Google didn’t allow'), findsOneWidget);
    expect(find.textContaining('the OpenRouter model gave no'), findsNothing);
  });

  testWidgets('earlier briefs can be opened', (tester) async {
    await pump(tester);
    await openToday(tester);
    await tester.tap(find.byKey(const ValueKey('news-today-days')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tuesday 1 December').last);
    await tester.pumpAndSettle();
    expect(
      backend.calls.lastWhere((c) => c.$1 == 'news_today').$2['p_date'],
      '2026-12-01',
    );
  });

  testWidgets('Today fits a phone at large text', (tester) async {
    await pump(tester, size: const Size(320, 2400), textScale: 2);
    await openToday(tester);
    expect(find.byKey(const ValueKey('news-today-overview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list fits a phone at large text too', (tester) async {
    await pump(tester, size: const Size(320, 2400), textScale: 2);
    expect(tester.takeException(), isNull);
  });

  for (final (mode, size, dark) in const [
    ('desktop', Size(1440, 1400), false),
    ('phone-dark', Size(390, 1800), true),
  ]) {
    testWidgets('Today at $mode has no layout errors', (tester) async {
      backend.digest!['content'] = {
        'overview':
            'Example brief for review: one cost increase in the UK, one '
            'opening in Canada and a German rule to watch.',
        'items': [
          story(
            'Example: UK student visa fee to rise in April',
            'bad',
            topic: 'costs',
          ),
          story(
            'Example: Canada adds study permits for 2027',
            'good',
            country: 'canada',
          ),
          story(
            'Example: Germany reviews the blocked account amount',
            'watch',
            country: 'germany',
            topic: 'costs',
            checked: false,
          ),
        ],
        'watch': ['Example: the UK fee change in April'],
      };
      await pump(tester, admin: true, size: size, dark: dark);
      await openToday(tester);
      expect(tester.takeException(), isNull);
      if (Platform.environment['UI_REVIEW_CAPTURE'] == '1') {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-news-today.png'),
        );
      }
    });
  }

  testWidgets('settings: the key is saved to the server, never shown', (
    tester,
  ) async {
    await pump(tester, admin: true, home: const NewsAiSettings());
    expect(find.text('Key required'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('news-ai-key')),
      'AIza-test-key-not-real-0000000000',
    );
    await tester.tap(find.byKey(const ValueKey('news-ai-enabled')));
    await tester.tap(find.byKey(const ValueKey('news-ai-save')));
    await tester.pumpAndSettle();
    final saved = backend.calls.lastWhere((c) => c.$1 == 'news_ai_configure');
    expect(saved.$2['p_key'], 'AIza-test-key-not-real-0000000000');
    expect(saved.$2['p_enabled'], isTrue);
    expect(saved.$2['p_model'], 'gemini-3.5-flash');
    expect(find.text('News AI settings saved.'), findsOneWidget);
    expect(find.text('Key saved'), findsOneWidget);
    expect(find.byKey(const ValueKey('news-ai-key')), findsNothing);
    expect(find.text('AIza-test-key-not-real-0000000000'), findsNothing);
  });

  testWidgets('settings: errors from the server are explained', (tester) async {
    backend.failConfigure = CloudException('invalid_key');
    await pump(tester, admin: true, home: const NewsAiSettings());
    await tester.enterText(find.byKey(const ValueKey('news-ai-key')), 'short');
    await tester.tap(find.byKey(const ValueKey('news-ai-save')));
    await tester.pumpAndSettle();
    expect(
      find.text('Check the Gemini API key and try again.'),
      findsOneWidget,
    );
  });

  testWidgets('settings: OpenRouter has its own key and model', (tester) async {
    backend.settings = {
      'enabled': true,
      'provider': 'gemini',
      'configured': true,
      'gemini_configured': true,
      'openrouter_configured': false,
      'model': 'gemini-3.5-flash-lite',
      'openrouter_model': 'perplexity/sonar',
    };
    await pump(tester, admin: true, home: const NewsAiSettings());
    expect(find.text('Key saved'), findsOneWidget);
    await tester.tap(find.text('OpenRouter'));
    await tester.pumpAndSettle();
    expect(find.text('OpenRouter API key'), findsOneWidget);
    expect(find.text('Key required'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('news-ai-model-openrouter')),
      'perplexity/sonar:free',
    );
    await tester.enterText(
      find.byKey(const ValueKey('news-ai-key')),
      'sk-or-test-key-not-real-000000000',
    );
    await tester.tap(find.byKey(const ValueKey('news-ai-save')));
    await tester.pumpAndSettle();
    final saved = backend.calls.lastWhere((c) => c.$1 == 'news_ai_configure');
    expect(saved.$2['p_provider'], 'openrouter');
    expect(saved.$2['p_model'], 'perplexity/sonar:free');
    expect(saved.$2['p_key'], 'sk-or-test-key-not-real-000000000');
    expect(saved.$2['p_enabled'], isTrue);
    expect(find.text('News AI settings saved.'), findsOneWidget);
    expect(find.text('Key saved'), findsOneWidget);
    expect(find.text('sk-or-test-key-not-real-000000000'), findsNothing);
    // Gemini's key and model are kept.
    expect(backend.settings['gemini_configured'], isTrue);
    expect(backend.settings['model'], 'gemini-3.5-flash-lite');
    await tester.tap(find.text('Gemini'));
    await tester.pumpAndSettle();
    expect(find.text('Gemini API key'), findsOneWidget);
    expect(find.text('Key saved'), findsOneWidget);
  });
}
