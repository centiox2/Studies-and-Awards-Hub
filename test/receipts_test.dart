import 'dart:convert';
import 'dart:io';

import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/screens/revenue/receipt_preview.dart';
import 'package:client_tracker/screens/revenue/receipt_settings.dart';
import 'package:client_tracker/screens/revenue/revenue_screen.dart'
    show RevenueEntryRow;
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/receipts/amount_words.dart';
import 'package:client_tracker/services/receipts/receipt_details.dart';
import 'package:client_tracker/services/receipts/receipt_numbers.dart';
import 'package:client_tracker/services/receipts/receipt_pdf.dart';
import 'package:client_tracker/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// What the receipt buttons were asked to do.
class _Output extends ReceiptOutput {
  _Output(this.page);

  /// The preview picture (null: the device can't show one).
  final Uint8List? page;
  final done = <(String, String, Uint8List)>[];

  @override
  Future<Uint8List?> preview(Uint8List pdf) async => page;

  @override
  Future<({bool print, bool share})> abilities() async =>
      (print: true, share: true);

  @override
  Future<void> print(Uint8List pdf, String name) async =>
      done.add(('print', name, pdf));

  @override
  Future<void> share(Uint8List pdf, String fileName) async =>
      done.add(('share', fileName, pdf));

  @override
  Future<void> save(
    BuildContext context,
    Uint8List pdf,
    String fileName,
  ) async => done.add(('save', fileName, pdf));
}

/// The receipt_issue function: numbers in order, the same for a payment
/// asked again.
/// The receipt_issue function: numbers in order; the same for a payment
/// asked again with the same amount, a new one (replacing it) when the
/// amount changed; 'not_synced' when [serverAmounts] disagrees.
class _Server {
  final receipts = <int, Map<String, Object?>>{};
  final serverAmounts = <int, int>{};
  final asked = <Map<String, Object?>>[];
  var next = 121;
  var calls = 0;
  Object? refuse;

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    expect(name, 'receipt_issue');
    calls++;
    asked.add(p!);
    if (refuse case final e?) throw e;
    final id = p['p_revenue']! as int;
    final cents = p['p_amount_cents']! as int;
    if (serverAmounts[id] case final have? when have != cents) {
      throw CloudException('other', 'not_synced');
    }
    final old = receipts[id];
    if (old != null && old['amount_cents'] == cents) return old;
    return receipts[id] = {
      'no': next++,
      'revenue_id': id,
      'amount_cents': cents,
      'currency': p['p_currency'],
      'replaces': old?['no'],
      'issued_at': '2026-12-20T07:30:00Z',
      'issued_by_name': 'Grace Otieno',
    };
  }
}

final _entry = RevenueEntry(
  id: 77,
  date: DateTime(2026, 12, 20),
  amountCents: 1250050,
  note: 'UK12AB34CD · M-Pesa · Amina Hassan · Acc: Amina Hassan',
  createdAt: DateTime(2026, 12, 20, 10, 42),
  purpose: 'Application fee',
);

/// A PDF's page size from its MediaBox.
List<double> _mediaBox(Uint8List pdf) {
  final text = latin1.decode(pdf);
  final m = RegExp(
    r'/MediaBox\s*\[\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)',
  ).firstMatch(text)!;
  return [for (var i = 1; i <= 4; i++) double.parse(m.group(i)!)];
}

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';
  Future<void> shot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../tool/shots/review/$name.png'),
  );
  setUpAll(() async {
    if (!capture) return;
    final inter = FontLoader('Inter');
    for (final weight in [400, 500, 600, 700]) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
    final root =
        Platform.environment['FLUTTER_ROOT'] ??
        File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await (FontLoader('MaterialIcons')..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '$root/bin/cache/artifacts/material_fonts/'
                'MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        ))
        .load();
  });

  group('amount in words', () {
    test('numbers', () {
      expect(numberInWords(0), 'Zero');
      expect(numberInWords(7), 'Seven');
      expect(numberInWords(15), 'Fifteen');
      expect(numberInWords(40), 'Forty');
      expect(numberInWords(99), 'Ninety-Nine');
      expect(numberInWords(100), 'One Hundred');
      expect(numberInWords(2005), 'Two Thousand Five');
      expect(numberInWords(12500), 'Twelve Thousand Five Hundred');
      expect(numberInWords(1000001), 'One Million One');
      expect(
        numberInWords(100000000),
        'One Hundred Million',
        reason: 'the largest amount allowed',
      );
      expect(
        numberInWords(2345678901),
        'Two Billion Three Hundred Forty-Five Million Six Hundred '
        'Seventy-Eight Thousand Nine Hundred One',
      );
    });

    test('amounts with the currency, cents and "Only"', () {
      expect(
        amountInWords(1250000, 'KSh'),
        'Twelve Thousand Five Hundred Kenya Shillings Only',
      );
      expect(
        amountInWords(1250050, 'KSh'),
        'Twelve Thousand Five Hundred Kenya Shillings and Fifty Cents Only',
      );
      expect(amountInWords(500, 'Ksh.'), 'Five Kenya Shillings Only');
      expect(amountInWords(500, 'KES'), 'Five Kenya Shillings Only');
    });

    test('one of the unit is singular', () {
      expect(amountInWords(100, 'KSh'), 'One Kenya Shilling Only');
      expect(amountInWords(101, 'KSh'), 'One Kenya Shilling and One Cent Only');
      expect(amountInWords(100, 'USD'), 'One US Dollar Only');
      expect(amountInWords(100, 'GBP'), 'One Pound Only');
      expect(amountInWords(100, '€'), 'One Euro Only');
    });

    test('cents alone, and nothing', () {
      expect(amountInWords(50, 'KSh'), 'Fifty Cents Only');
      expect(amountInWords(1, 'KSh'), 'One Cent Only');
      expect(amountInWords(0, 'KSh'), 'Zero Kenya Shillings Only');
    });

    test('each currency its own names', () {
      expect(
        amountInWords(250075, 'USD'),
        'Two Thousand Five Hundred US Dollars and Seventy-Five Cents Only',
      );
      expect(amountInWords(1201, '£'), 'Twelve Pounds and One Penny Only');
      expect(amountInWords(1250, 'GBP'), 'Twelve Pounds and Fifty Pence Only');
      expect(amountInWords(2050, 'EUR'), 'Twenty Euros and Fifty Cents Only');
      expect(
        amountInWords(300000, 'UGX'),
        'Three Thousand Uganda Shillings Only',
      );
    });

    test('a label it doesn\'t know is kept as it is', () {
      expect(amountInWords(100000, 'Sh'), 'One Thousand (Sh) Only');
      expect(
        amountInWords(100050, 'Birr'),
        'One Thousand and 50/100 (Birr) Only',
      );
      expect(amountInWords(5, 'Sh'), 'Zero and 05/100 (Sh) Only');
      expect(amountInWords(700, ''), 'Seven Only');
      expect(currencyNames('Sh'), isNull);
    });

    test('letters the receipt can print', () {
      expect(printableOnReceipt('Amina Hassan'), isTrue);
      expect(printableOnReceipt('Zoë Müller-Łukasz, “Ltd” – €5'), isTrue);
      expect(printableOnReceipt('Kimathi House\nNairobi'), isTrue);
      expect(printableOnReceipt('أمينة حسن'), isFalse);
      expect(printableOnReceipt('王芳'), isFalse);
      expect(printableOnReceipt('Amina 😀'), isFalse);
    });
  });

  group('receipt details', () {
    test('saved and read back; defaults until set; fields clipped', () {
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      final store = ReceiptDetailsStore(db);
      expect(store.read(), const ReceiptDetails());
      expect(store.read().displayName, Dt.companyName);

      final d = ReceiptDetails(
        name: 'Studies and Awards Ltd',
        address: 'Kimathi House, 3rd floor\nP.O. Box 123-00100, Nairobi',
        phone: '+254 700 000 000',
        email: 'info@example.com',
        taxPin: 'P051234567X',
        showLogo: false,
        paper: ReceiptPaper.a4,
        footer: 'x' * 500,
      );
      store.write(d);
      final back = store.read();
      expect(back.name, 'Studies and Awards Ltd');
      expect(back.paper, ReceiptPaper.a4);
      expect(back.showLogo, isFalse);
      expect(back.footer.length, ReceiptDetails.footerMax);
      expect(back.contactLines, [
        'Kimathi House, 3rd floor',
        'P.O. Box 123-00100, Nairobi',
        '+254 700 000 000  ·  info@example.com',
      ]);
      // Back to the defaults: nothing kept.
      store.write(const ReceiptDetails());
      expect(
        db.raw.select(
          "SELECT * FROM app_settings WHERE key = 'receipt_details'",
        ),
        isEmpty,
      );
      // Something unreadable gives the defaults, not a crash.
      db.raw.execute(
        "INSERT INTO app_settings (key, value) VALUES ('receipt_details', '{')",
      );
      expect(store.read(), const ReceiptDetails());
    });
  });

  group('receipt numbers', () {
    test('one number per payment and amount, asked once a session', () async {
      final server = _Server();
      final numbers = ReceiptNumbers(server.call);
      Future<IssuedReceipt> issue(int id, int cents, [String cur = 'KSh']) =>
          numbers.issue(id, amountCents: cents, currency: cur);
      final a = await issue(77, 1250050);
      expect(a.number, 121);
      expect(a.label, 'RCT-000121');
      expect(a.issuedBy, 'Grace Otieno');
      expect(a.amountCents, 1250050);
      expect(a.currency, 'KSh');
      expect(a.replaces, isNull);
      expect(server.asked.single, {
        'p_revenue': 77,
        'p_amount_cents': 1250050,
        'p_currency': 'KSh',
      });
      expect((await issue(77, 1250050, 'USD')).number, 121);
      expect(server.calls, 1, reason: 'kept for the session');
      expect((await issue(78, 100)).number, 122);
      // The amount was changed: a new number that replaces the first.
      final changed = await issue(77, 1300000);
      expect(changed.number, 123);
      expect(changed.replaces, 121);
      expect(receiptLabel(1234567), 'RCT-1234567');
      // And back to what it was: not the first one again, it was replaced.
      final back = await issue(77, 1250050);
      expect(back.number, 124);
      expect(back.replaces, 123);
      expect((await issue(78, 100)).number, 122, reason: 'others stay kept');
    });

    test('refusals in words', () async {
      Future<String> why(Object error) async {
        final server = _Server()..refuse = error;
        try {
          await ReceiptNumbers(server.call)
              .issue(5, amountCents: 100, currency: 'KSh');
        } on ReceiptRefused catch (e) {
          return e.message;
        }
        fail('not refused');
      }

      expect(
        await why(CloudException('other', 'unknown_payment')),
        contains('hasn’t reached the online database'),
      );
      expect(
        await why(CloudException('other', 'refund_no_receipt')),
        'Refunds don’t get receipts.',
      );
      expect(
        await why(CloudException('not_allowed', 'not_allowed')),
        contains('see all transactions'),
      );
      expect(
        await why(CloudException('needs_update')),
        contains('aren’t set up'),
      );
      expect(
        await why(CloudException('other', 'not_synced')),
        ReceiptNumbers.notSynced,
      );
      expect(
        await why(const SocketException('no route')),
        ReceiptNumbers.offline,
      );
      // Not an Exception at all (an answer of the wrong shape).
      expect(await why(StateError('odd')), contains('Try again'));
    });
  });

  group('receipt PDF', () {
    late ReceiptAssets assets;
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      assets = await ReceiptAssets.load();
    });

    ReceiptData data() => ReceiptData.fromEntry(
      _entry,
      number: 'RCT-000121',
      issuedAt: DateTime(2026, 12, 20, 10, 45),
      amountCents: _entry.amountCents,
      currency: 'KSh',
      payer: 'Amina Hassan',
      issuedBy: 'Grace Otieno',
    );

    test('reads the method and code from the note', () {
      final d = data();
      expect(d.method, 'M-Pesa');
      expect(d.code, 'UK12AB34CD');
      expect(d.amount, 'KSh 12,500.50');
      expect(
        d.words,
        'Twelve Thousand Five Hundred Kenya Shillings and Fifty Cents Only',
      );
      expect(d.fileName, 'Receipt RCT-000121 Amina Hassan.pdf');
      final typed = ReceiptData.fromEntry(
        RevenueEntry(
          id: 1,
          date: DateTime(2026),
          amountCents: 100,
          note: '',
          createdAt: DateTime(2026),
        ),
        number: 'RCT-000001',
        issuedAt: DateTime(2026),
        amountCents: 100,
        currency: 'KSh',
        payer: 'A/B: "C"',
      );
      expect(typed.method, '');
      expect(typed.code, '');
      expect(typed.fileName, 'Receipt RCT-000001 A B C.pdf');
    });

    test('one page, A5 or A4', () async {
      const details = ReceiptDetails(
        address: 'Kimathi House, 3rd floor\nP.O. Box 123-00100, Nairobi',
        phone: '+254 700 000 000',
        email: 'info@example.com',
        website: 'studiesandawards.example',
        taxPin: 'P051234567X',
      );
      final a5 = await receiptToPdf(data(), details, assets);
      expect(latin1.decode(a5.sublist(0, 5)), '%PDF-');
      expect(
        RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(a5)).length,
        1,
      );
      final box5 = _mediaBox(a5);
      expect(box5[2], closeTo(PdfA5.width, 0.5));
      expect(box5[3], closeTo(PdfA5.height, 0.5));
      final a4 = await receiptToPdf(
        data(),
        details.copyWith(paper: ReceiptPaper.a4),
        assets,
      );
      expect(_mediaBox(a4)[2], closeTo(PdfA5.height, 0.5), reason: 'A4 width');
      // Without the logo the file is smaller (no picture in it).
      final noLogo = await receiptToPdf(
        data(),
        details.copyWith(showLogo: false),
        assets,
      );
      expect(noLogo.length, lessThan(a5.length));
      if (capture) {
        File('tool/shots/review/receipt-a5.pdf').writeAsBytesSync(a5);
        File('tool/shots/review/receipt-a4.pdf').writeAsBytesSync(a4);
      }
    });

    test('very long texts stay on one page', () async {
      final long = ReceiptDetails(
        name: 'The Very Long Name of a Business ' * 3,
        address: [for (var i = 1; i <= 8; i++) 'Address line $i, ' * 4]
            .join('\n'),
        phone: '+254 700 000 000 / +254 711 111 111 / +254 722 222 222',
        email: 'accounts.department.long.address@example-company.co.ke',
        website: 'www.a-very-long-company-website-name.example.co.ke',
        taxPin: 'P051234567X',
        footer: 'A long closing line. ' * 12,
      );
      for (final paper in ReceiptPaper.values) {
        final pdf = await receiptToPdf(
          ReceiptData(
            number: 'RCT-000999',
            issuedAt: DateTime(2026, 12, 20),
            paidAt: DateTime(2026, 12, 20, 9),
            payer: 'Amina Wanjiru Hassan Mohammed Abdullahi ' * 4,
            amountCents: 9999999999,
            currency: 'KSh',
            purpose: 'Application fee for the September intake ' * 3,
            method: 'Bank',
            code: 'UK12AB34CD',
            issuedBy: 'Grace Wanjiku Otieno Achieng Mwangi Kamau ' * 2,
            replaces: 'RCT-000998',
          ),
          long.copyWith(paper: paper),
          assets,
        );
        expect(
          RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(pdf)).length,
          1,
          reason: paper.name,
        );
        if (capture) {
          File('tool/shots/review/receipt-long-${paper.name}.pdf')
              .writeAsBytesSync(pdf);
        }
      }
    });

    test('the logo is optional', () async {
      final bare = ReceiptAssets(
        regular: assets.regular,
        medium: assets.medium,
        bold: assets.bold,
      );
      final pdf = await receiptToPdf(data(), const ReceiptDetails(), bare);
      expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');
    });
  });

  group('receipt screens', () {
    Future<(_Output, _Server)> pump(
      WidgetTester tester, {
      Widget? home,
      RevenueEntry? entry,
      Size size = const Size(1280, 860),
      double ratio = 1,
      Brightness brightness = Brightness.light,
      double text = 1,
      _Server? server,
      List<Override> extra = const [],
    }) async {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      // The test machine can't draw PDF pages: the preview's fallback
      // shows (the page itself is checked from the saved PDF).
      final output = _Output(null);
      server ??= _Server();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            receiptNumbersProvider.overrideWithValue(
              ReceiptNumbers(server.call),
            ),
            receiptOutputProvider.overrideWithValue(output),
            ...extra,
          ],
          child: MaterialApp(
            theme: buildAppTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: Scaffold(
              body:
                  home ??
                  Builder(
                    builder: (context) => Center(
                      child: FilledButton(
                        key: const ValueKey('open'),
                        onPressed: () =>
                            showPaymentReceipt(context, entry ?? _entry),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
            ),
          ),
        ),
      );
      if (home == null) {
        await tester.tap(find.byKey(const ValueKey('open')));
      }
      // The PDF is made outside the test clock.
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }
      return (output, server);
    }

    testWidgets('numbered, previewed, then printed, shared and saved', (
      tester,
    ) async {
      final (output, server) = await pump(tester);
      expect(find.byKey(const ValueKey('receipt-preview')), findsOneWidget);
      expect(find.text('RCT-000121'), findsOneWidget);
      expect(server.calls, 1);
      // The payer read from the note, changeable for this receipt only.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('receipt-payer')))
            .controller!
            .text,
        'Amina Hassan',
      );
      expect(find.text('UK12AB34CD'), findsOneWidget);
      if (capture) await shot('receipt-preview-desktop');

      await tester.enterText(
        find.byKey(const ValueKey('receipt-payer')),
        'Hassan Family',
      );
      await tester.tap(find.byKey(const ValueKey('receipt-print')));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('receipt-share')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('receipt-save')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(output.done.map((d) => d.$1), ['print', 'share', 'save']);
      // What was typed is on the file, without waiting for the preview.
      expect(output.done.map((d) => d.$2).toSet(), {
        'Receipt RCT-000121 Hassan Family.pdf',
      });
      expect(latin1.decode(output.done.first.$3.sublist(0, 5)), '%PDF-');

      // The paper can be switched for this receipt.
      await tester.tap(find.byKey(const ValueKey('receipt-paper-a4')));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('receipt-save')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(_mediaBox(output.done.last.$3)[2], closeTo(PdfA5.height, 0.5));
      expect(server.calls, 1, reason: 'the number is fetched once');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a refusal says why and can be tried again', (tester) async {
      final server = _Server()
        ..refuse = CloudException('other', 'unknown_payment');
      await pump(tester, server: server);
      expect(find.byKey(const ValueKey('receipt-error')), findsOneWidget);
      expect(
        find.textContaining('reached the online database'),
        findsOneWidget,
      );
      server.refuse = null;
      await tester.tap(find.text('Try again'));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('RCT-000121'), findsOneWidget);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }
    }

    testWidgets('a changed amount gets a new number that replaces the old', (
      tester,
    ) async {
      final server = _Server()
        ..receipts[77] = {
          'no': 41,
          'revenue_id': 77,
          'amount_cents': 1000000,
          'currency': 'USD',
          'replaces': null,
          'issued_at': '2026-12-01T07:30:00Z',
          'issued_by_name': 'Joy Achieng',
        };
      await pump(tester, server: server);
      expect(find.text('RCT-000121'), findsOneWidget);
      expect(find.textContaining('Replaces RCT-000041'), findsOneWidget);
      // Printed in the currency the receipt was made in.
      expect(find.text('KSh 12,500.50'), findsOneWidget);
    });

    testWidgets('a receipt made earlier keeps its currency', (tester) async {
      final server = _Server()
        ..receipts[77] = {
          'no': 41,
          'revenue_id': 77,
          'amount_cents': 1250050,
          'currency': 'USD',
          'replaces': null,
          'issued_at': '2026-12-01T07:30:00Z',
          'issued_by_name': 'Joy Achieng',
        };
      await pump(tester, server: server);
      expect(find.text('RCT-000041'), findsOneWidget);
      expect(find.text('USD 12,500.50'), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-replaces')), findsNothing);
    });

    testWidgets('names the font can\'t print are warned about', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('receipt-unprintable')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('receipt-payer')),
        'أمينة حسن',
      );
      await tester.pump();
      expect(
        find.text(
          'Some letters in the payer’s name can’t be printed on the receipt. '
          'Write them in Latin letters (A–Z).',
        ),
        findsOneWidget,
      );
      await settle(tester);
    });

    testWidgets('fonts that failed to load are loaded again on retry', (
      tester,
    ) async {
      var tries = 0;
      final (output, _) = await pump(
        tester,
        extra: [
          receiptAssetsProvider.overrideWith((ref) {
            tries++;
            if (tries == 1) throw StateError('no fonts');
            return ReceiptAssets.load();
          }),
        ],
      );
      expect(find.byKey(const ValueKey('receipt-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt-save')), findsNothing);
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(tries, 2);
      expect(find.byKey(const ValueKey('receipt-error')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('receipt-save')));
      await settle(tester);
      expect(output.done.single.$1, 'save');
    });

    testWidgets('a payment not synced yet says so', (tester) async {
      final server = _Server()..serverAmounts[77] = 1000000;
      await pump(tester, server: server);
      expect(find.text(ReceiptNumbers.notSynced), findsOneWidget);
    });

    testWidgets('refunds get no receipt', (tester) async {
      final (output, server) = await pump(
        tester,
        entry: RevenueEntry(
          id: 9,
          date: DateTime(2026, 12, 20),
          amountCents: -50000,
          note: 'Refund',
          createdAt: DateTime(2026, 12, 20, 9),
        ),
      );
      expect(find.byKey(const ValueKey('receipt-preview')), findsNothing);
      expect(find.text('Refunds don’t get receipts.'), findsOneWidget);
      expect(server.calls, 0);
      expect(output.done, isEmpty);
    });

    testWidgets('the payment ⋯ menu has Receipt only when given', (
      tester,
    ) async {
      var opened = 0;
      await pump(
        tester,
        home: Material(
          child: Column(
            children: [
              RevenueEntryRow(
                index: 1,
                entry: _entry,
                currency: 'KSh',
                onEdit: null,
                onDelete: null,
                onReceipt: () => opened++,
              ),
              RevenueEntryRow(
                index: 2,
                entry: RevenueEntry(
                  id: 9,
                  date: DateTime(2026, 12, 20),
                  amountCents: -50000,
                  note: 'Refund',
                  createdAt: DateTime(2026, 12, 20, 9),
                ),
                currency: 'KSh',
                onEdit: null,
                onDelete: null,
              ),
            ],
          ),
        ),
      );
      expect(find.byKey(const ValueKey('revenue-more-9')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('revenue-more-77')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('revenue-receipt-77')));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('Settings › Receipts saves the details; a sample is free', (
      tester,
    ) async {
      final (output, server) = await pump(
        tester,
        size: const Size(900, 1100),
        home: const SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: ReceiptDetailsSection(),
        ),
      );
      expect(find.text('All saved'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('receipt-address')),
        'Kimathi House\nNairobi',
      );
      await tester.enterText(
        find.byKey(const ValueKey('receipt-pin')),
        'P051234567X',
      );
      await tester.tap(find.byKey(const ValueKey('receipt-default-a4')));
      await tester.pumpAndSettle();
      expect(find.text('Not saved yet'), findsOneWidget);
      if (capture) await shot('receipt-settings');
      await tester.tap(find.byKey(const ValueKey('receipt-details-save')));
      await tester.pumpAndSettle();
      expect(find.text('All saved'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ReceiptDetailsSection)),
      );
      final saved = container.read(receiptDetailsProvider);
      expect(saved.address, 'Kimathi House\nNairobi');
      expect(saved.taxPin, 'P051234567X');
      expect(saved.paper, ReceiptPaper.a4);

      await tester.ensureVisible(find.byKey(const ValueKey('receipt-sample')));
      await tester.tap(find.byKey(const ValueKey('receipt-sample')));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('Sample receipt'), findsOneWidget);
      expect(server.calls, 0, reason: 'no number used up');
      expect(output.done, isEmpty);
    });

    testWidgets('phone', (tester) async {
      await pump(tester, size: const Size(390, 844));
      expect(find.byKey(const ValueKey('phone-page')), findsOneWidget);
      if (capture) await shot('receipt-preview-phone');
      await tester.dragUntilVisible(
        find.byKey(const ValueKey('receipt-save')),
        find.byType(ListView),
        const Offset(0, -300),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Samsung tablet portrait, dark, bigger text', (tester) async {
      await pump(
        tester,
        size: const Size(720, 1152),
        brightness: Brightness.dark,
        text: 1.15,
      );
      if (capture) await shot('tablet-portrait-dark-receipt-preview');
      expect(tester.takeException(), isNull);
    });

    testWidgets('high-resolution screen', (tester) async {
      await pump(tester, size: const Size(1500, 1000), ratio: 2);
      if (capture) await shot('hi-res-receipt-preview');
      expect(tester.takeException(), isNull);
    });
  });
}

/// A5 and A4 in PDF points.
abstract final class PdfA5 {
  static const width = 419.53;
  static const height = 595.28;
}
