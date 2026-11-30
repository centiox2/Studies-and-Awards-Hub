import 'dart:async';
import 'dart:convert';

import 'package:client_tracker/services/news_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Shaped like a GOV.UK news page (the layout USCIS and WordPress pages
/// share in spirit): navigation, a header, the article, related links and a
/// footer.
const govUkPage = '''
<!DOCTYPE html><html><head><title>Student visa update - GOV.UK</title>
<script>var tracking = "never shown";</script><style>.x{}</style></head>
<body class="govuk-template__body">
<a href="#content" class="govuk-skip-link">Skip to main content</a>
<header class="govuk-header" role="banner"><nav>Home Menu Search</nav></header>
<div class="gem-c-cookie-banner"><p>We use some essential cookies to make this service work and would like to set more.</p></div>
<div class="govuk-width-container">
 <div class="gem-c-breadcrumbs"><ol><li>Home</li><li>Visas</li></ol></div>
 <main class="govuk-main-wrapper" id="content" role="main">
  <h1 class="gem-c-title">Student visa financial requirement to rise</h1>
  <div class="gem-c-metadata">From: Home Office. Published 29 October 2026</div>
  <div class="govuk-grid-row gem-print-columns-none"><div class="govuk-grid-column-two-thirds">
   <div class="gem-c-govspeak"><div class="govspeak">
    <p>The maintenance funds requirement for the Student route will increase from <strong>1&nbsp;July 2027</strong> , the Home Office announced today.</p>
    <p><img src="/media/student.jpg" alt="Students" width="960"><img src="/icon.svg" width="960"><img src="data:image/png;base64,AAAA"><img src="/pixel.gif" width="1"></p>
    <h2>What is changing</h2>
    <p>Students will need to show they hold more money<span class="govuk-visually-hidden"> (opens in new tab)</span> for living costs.</p>
    <ul><li>London: £1,529 a month
      <ul><li>for up to 9 months</li></ul></li>
     <li>Outside London: £1,171 a month</li></ul>
    <h3>Steps</h3>
    <ol><li>Check the new amount.</li><li>Hold the money for 28 days.</li></ol>
    <blockquote><p>We are making sure students are supported, said the minister.</p></blockquote>
    <table><tr><th>Area</th><th>Monthly</th></tr><tr><td>London</td><td>£1,529</td></tr></table>
    Loose text at the end of the article body.
   </div></div>
   <div class="gem-c-share-links"><p>Share this page on Facebook, X and LinkedIn with your friends and followers.</p></div>
  </div></div>
 </main>
 <aside class="govuk-related-items"><p>Related content: Student visa guidance and the sponsor register for universities.</p></aside>
</div>
<footer class="govuk-footer"><p>All content is available under the Open Government Licence v3.0, except where otherwise stated.</p></footer>
</body></html>''';

void main() {
  final pageUrl = Uri.parse('https://www.gov.uk/government/news/student-visa');

  test('the article only: no menus, cookies, sharing or footer', () {
    final page = extractArticle(
      govUkPage,
      pageUrl,
      title: 'Student visa financial requirement to rise',
    );
    final text = page.blocks.map((b) => b.toString()).join('\n');
    expect(
      page.blocks.first.text,
      startsWith('The maintenance funds requirement'),
    );
    // Spaces cleaned, the space before the comma dropped.
    expect(page.blocks.first.text, contains('1 July 2027, the Home Office'));
    for (final junk in [
      'tracking',
      'Skip to main',
      'Menu',
      'essential cookies',
      'Breadcrumb',
      'Share this page',
      'Related content',
      'Open Government Licence',
      'opens in new tab',
      'Published 29 October',
    ]) {
      expect(text, isNot(contains(junk)), reason: junk);
    }
    // The title is shown by the app already.
    expect(
      page.blocks.where((b) => b.text.startsWith('Student visa financial')),
      isEmpty,
    );
  });

  test('headings, lists, quotes, tables and pictures keep their shape', () {
    final b = extractArticle(govUkPage, pageUrl).blocks;
    ReaderBlock find(String start) =>
        b.firstWhere((x) => x.text.startsWith(start));
    expect(find('What is changing').kind, ReaderBlockKind.heading);
    expect(find('What is changing').level, 2);
    expect(find('Steps').level, 3);
    expect(find('London: £1,529').kind, ReaderBlockKind.bullet);
    expect(find('London: £1,529').text, 'London: £1,529 a month');
    expect(find('for up to 9 months').level, 2);
    expect(find('Outside London').level, 1);
    expect(find('Hold the money').kind, ReaderBlockKind.numbered);
    expect(find('Hold the money').number, 2);
    expect(find('We are making sure').kind, ReaderBlockKind.quote);
    expect(find('Area').text, 'Area · Monthly');
    expect(find('London · £1,529').kind, ReaderBlockKind.paragraph);
    expect(find('Loose text').kind, ReaderBlockKind.paragraph);
    // Only real https pictures: no SVG, data or tracking pixels.
    final images = b.where((x) => x.kind == ReaderBlockKind.image).toList();
    expect(images.map((x) => x.image.toString()), [
      'https://www.gov.uk/media/student.jpg',
    ]);
  });

  test('a wrapper with a stray class still holds the article', () {
    // USCIS wraps its whole page in class="feedback".
    final page = extractArticle(
      '<body><div class="feedback two-col" id="content"><main><article>'
      '${'<p>${'U.S. Citizenship and Immigration Services announced a change. ' * 4}</p>' * 3}'
      '</article></main></div></body>',
      Uri.parse('https://www.uscis.gov/newsroom/x'),
    );
    expect(page.blocks, hasLength(3));
  });

  test('pages without article text say so', () {
    expect(
      () => extractArticle(
        '<body><nav>Home</nav><p>Apply online.</p></body>',
        pageUrl,
      ),
      throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'no_text')),
    );
  });

  group('download', () {
    Future<String> get(
      Uri url,
      Future<http.Response> Function(http.Request) handler, {
      Duration timeout = const Duration(seconds: 5),
    }) => downloadNewsPage(url, client: MockClient(handler), timeout: timeout);

    Matcher fails(String code) =>
        throwsA(isA<ReaderException>().having((e) => e.code, 'code', code));

    test('only https pages, as HTML, of a sensible size', () async {
      var asked = 0;
      Future<http.Response> ok(http.Request r) async {
        asked++;
        expect(r.headers['User-Agent'], 'SAHubNewsReader/1.0');
        return http.Response.bytes(
          utf8.encode('<p>Für Studierende</p>'),
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      }

      expect(await get(pageUrl, ok), '<p>Für Studierende</p>');
      await expectLater(
        get(Uri.parse('http://www.gov.uk/x'), ok),
        fails('unsafe_link'),
      );
      await expectLater(
        get(Uri.parse('javascript:alert(1)'), ok),
        fails('unsafe_link'),
      );
      expect(asked, 1, reason: 'unsafe links are never requested');
      await expectLater(
        get(pageUrl, (_) async => http.Response('gone', 404)),
        fails('http_404'),
      );
      await expectLater(
        get(
          pageUrl,
          (_) async => http.Response(
            '%PDF',
            200,
            headers: {'content-type': 'application/pdf'},
          ),
        ),
        fails('not_html'),
      );
      await expectLater(
        get(
          pageUrl,
          (_) async => http.Response(
            'x' * (4 * 1024 * 1024 + 1),
            200,
            headers: {'content-type': 'text/html'},
          ),
        ),
        fails('too_large'),
      );
      await expectLater(
        get(
          pageUrl,
          (_) => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 50),
        ),
        fails('timeout'),
      );
      await expectLater(
        get(pageUrl, (_) async => throw http.ClientException('no network')),
        fails('offline'),
      );
      expect(const ReaderException('http_503').message, contains('503'));
    });

    test('Latin-1 pages are decoded as such', () async {
      final page = await get(
        pageUrl,
        (_) async => http.Response.bytes(
          latin1.encode('<p>Aufenthaltsgesetz für Studierende</p>'),
          200,
          headers: {'content-type': 'text/html; charset=ISO-8859-1'},
        ),
      );
      expect(page, contains('für'));
    });
  });
}
