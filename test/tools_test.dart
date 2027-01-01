// Tools: the costs of a course, the templates and the forms, and where the
// converter and the currencies went.
import 'dart:convert';

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/quick_search/quick_search_dialog.dart';
import 'package:client_tracker/screens/tools/cost_slip.dart';
import 'package:client_tracker/screens/tools/form_editor.dart';
import 'package:client_tracker/screens/tools/form_picture.dart';
import 'package:client_tracker/screens/tools/tools_screen.dart';
import 'package:client_tracker/screens/tools/tools_view.dart';
import 'package:client_tracker/services/client_files.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/cost_sheets.dart';
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/exchange_rates.dart' show Money;
import 'package:client_tracker/services/form_previews.dart';
import 'package:client_tracker/services/message_templates.dart';
import 'package:client_tracker/services/office_forms.dart';
import 'package:client_tracker/services/office_links.dart';
import 'package:client_tracker/services/profile_service.dart'
    show staffDirectoryProvider;
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cost_work.dart';
import 'package:client_tracker/state/mobile_navigation.dart';
import 'package:client_tracker/widgets/amount_field.dart';
import 'package:client_tracker/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 1,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.admin,
  );
}

/// What went out to a client.
class _Out extends ClientFiles {
  final sent = <(String, int)>[];
  int opened = 0;

  @override
  bool get shares => false;
  @override
  bool get copies => true;
  @override
  Future<bool> copyFile(String name, Uint8List bytes) async {
    sent.add((name, bytes.length));
    return true;
  }

  @override
  Future<bool> copyPicture(Uint8List png) async {
    sent.add(('picture', png.length));
    return true;
  }

  @override
  Future<bool> openWhatsApp() async {
    opened++;
    return true;
  }
}

/// The online part, in memory. (Made-up courses and prices.)
class _Office {
  bool heads = true;
  String? refuse;
  final calls = <(String, Map<String, Object?>)>[];

  List<Map<String, Object?>> sheets = [
    {
      'id': 1,
      'name': 'Diploma of baking',
      'place': 'Harbour College, Sydney',
      'client': '',
      'money': 'AUD',
      'office': true,
      'may_edit': true,
      'lines': [
        {
          'n': 'Registration',
          'to': 'Our office',
          'g': 'ours',
          'a': 2000,
          'c': 'KES',
        },
        {
          'n': 'English training',
          'to': 'Our office',
          'g': 'ours',
          'a': 3000,
          'c': 'KES',
          'off': true,
        },
        {
          'n': 'Tuition, one semester',
          'to': 'The college',
          'g': 'school',
          'a': 1000,
          'c': 'AUD',
          't': true,
        },
        {
          'n': 'Health cover',
          'to': 'The insurer',
          'g': 'school',
          'a': 400.5,
          'c': 'AUD',
        },
        {
          'n': 'Visa fee',
          'to': 'The embassy',
          'g': 'visa',
          'a': 50000,
          'c': 'KES',
        },
        {
          'n': 'Air ticket',
          'to': 'The airline',
          'g': 'living',
          'a': 60000,
          'c': 'KES',
        },
      ],
    },
    for (var i = 2; i < 12; i++)
      {
        'id': i,
        'name': 'Certificate $i in gardening',
        'place': 'Hill College, Perth',
        'client': '',
        'money': 'AUD',
        'office': true,
        'may_edit': true,
        'lines': [
          {'n': 'Tuition', 'g': 'school', 'a': 100 * i, 'c': 'AUD', 't': true},
        ],
      },
  ];
  Map<String, Object?> figures = {
    'rates': {'AUD': 100},
    'bank': {'living': 5000, 'travel': 500, 'cover': 200},
  };
  List<Map<String, Object?>> templates = [
    {
      'id': 1,
      'name': 'Documents we need',
      'body':
          'Hello [first name],\n\nPlease send:\n• Passport\n• Certificates'
          '\n\nThank you,\n[my name]',
      'topic': 'Documents',
      'office': true,
      'may_edit': true,
    },
    {
      'id': 2,
      'name': 'Visa approved',
      'body': 'Good news: your visa is approved.',
      'topic': 'Visa',
      'office': true,
      'may_edit': true,
    },
    {
      'id': 3,
      'name': 'My greeting',
      'body': 'Good morning',
      'topic': '',
      'office': false,
      'may_edit': true,
    },
  ];
  List<Map<String, Object?>> forms = [
    {
      'id': 1,
      'name': 'Client details form',
      'topic': 'New clients',
      'note': 'Filled in at the first meeting.',
      'link': null,
      'file_name': 'client-details.pdf',
      'size': 220000,
    },
    {
      'id': 2,
      'name': 'Visa questions',
      'topic': 'Visa',
      'note': '',
      'link': 'https://example.com/visa-questions',
      'file_name': null,
      'size': 0,
    },
  ];

  List<Map<String, Object?>> links = [
    {
      'id': 1,
      'name': 'German visa portal',
      'topic': 'Germany',
      'note': 'Have the passport and the admission letter at hand.',
      'link': 'https://visa.example.com/apply?lang=en',
      'by': 'Ellis Ndegwa',
      'may_edit': false,
    },
    {
      'id': 2,
      'name': 'Book biometrics',
      'topic': 'Australia',
      'note': '',
      'link': 'https://www.example.org/biometrics',
      'by': 'Amina Wanjiku',
      'may_edit': true,
    },
    {
      'id': 3,
      'name': 'Check a visa',
      'topic': 'Australia',
      'note': 'With the grant number and the date of birth.',
      'link': 'https://check.example.net',
      'by': null,
      'may_edit': true,
    },
  ];

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const <String, Object?>{};
    calls.add((name, p));
    if (refuse case final why?) throw CloudException(why);
    var saved = 0;
    List<Map<String, Object?>> put(
      List<Map<String, Object?>> all,
      Map<String, Object?> one,
    ) {
      saved = (p['p_id'] as int?) ?? 90;
      return [
        for (final x in all)
          if (x['id'] != saved) x,
        {...one, 'id': saved, 'may_edit': true},
      ];
    }

    List<Map<String, Object?>> without(List<Map<String, Object?>> all) => [
      for (final x in all)
        if (x['id'] != p['p_id']) x,
    ];
    switch (name) {
      case 'cost_sheet_save':
        sheets = put(sheets, {
          'name': p['p_name'],
          'place': p['p_place'],
          'client': p['p_client'],
          'money': p['p_money'],
          'lines': jsonDecode(jsonEncode(p['p_lines'])),
          'office': p['p_office'],
          'extra': p['p_extra'],
        });
      case 'cost_sheet_delete':
        sheets = without(sheets);
      case 'cost_figures_save':
        figures = (p['p_figures']! as Map).cast();
      case 'message_template_save':
        templates = put(templates, {
          'name': p['p_name'],
          'body': p['p_body'],
          'topic': p['p_topic'],
          'office': p['p_office'],
        });
      case 'message_templates_add':
        for (final (i, t) in (p['p_templates']! as List).indexed) {
          templates = [
            ...templates,
            {
              ...(t as Map).cast(),
              'id': 100 + i,
              'office': p['p_office'],
              'may_edit': true,
            },
          ];
        }
      case 'message_template_delete':
        templates = without(templates);
      case 'office_form_save':
        forms = put(forms, {
          'name': p['p_name'],
          'topic': p['p_topic'],
          'note': p['p_note'],
          'link': p['p_link'],
          'file_name': p['p_file_name'],
          'size': 3,
          'updated_at': 'change ${calls.length}',
        });
      case 'office_link_save':
        links = put(links, {
          'name': p['p_name'],
          'topic': p['p_topic'],
          'note': p['p_note'],
          'link': p['p_link'],
          'by': 'Amina Wanjiku',
        });
      case 'office_link_delete':
        links = without(links);
      case 'office_form_delete':
        forms = without(forms);
      case 'office_form_get':
        return {
          'name': 'client-details.pdf',
          'mime': 'application/pdf',
          'data': base64Encode(utf8.encode('%PDF-1.4 made up')),
        };
    }
    return switch (name) {
      _ when name.startsWith('cost') => {
        'may_share': heads,
        'sheets': sheets,
        'figures': figures,
        'saved': saved,
      },
      _ when name.startsWith('office_link') => {'links': links},
      _ when name.startsWith('office_form') => {
        'may_edit': heads,
        'forms': forms,
      },
      _ => {'may_share': heads, 'templates': templates},
    };
  }
}

/// The top of a made-up page: a heading and lines of words.
final _page = () {
  const w = 640, h = 420;
  final rgba = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  void bar(int left, int top, int wide, int high, int shade) {
    for (var y = top; y < top + high; y++) {
      for (var x = left; x < left + wide; x++) {
        rgba.fillRange((y * w + x) * 4, (y * w + x) * 4 + 3, shade);
      }
    }
  }

  bar(60, 48, 260, 22, 40);
  for (var i = 0; i < 9; i++) {
    bar(60, 110 + i * 34, i % 3 == 2 ? 330 : 520, 8, 170);
  }
  return encodeJpeg(Pixels(w, h, rgba));
}();

void main() {
  setUpAll(loadShotFonts);

  late AppDatabase db;
  late _Office office;
  late _Out out;
  setUp(() {
    db = openWorkspaceTestDatabase();
    office = _Office();
    clientFilesNow = out = _Out();
  });
  tearDown(() {
    clientFilesNow = const ClientFiles();
    db.close();
  });

  Finder key(String k) => find.byKey(ValueKey(k));
  Finder box(String k) => find.descendant(
    of: key(k),
    matching: find.byType(EditableText),
    matchRoot: true,
  );

  Future<ProviderContainer> pump(
    WidgetTester tester,
    ToolsView view, {
    Size size = const Size(1440, 1400),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
    bool onlyTools = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    UiPrefs(db).set('tools.view', view.name);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        currentUserProvider.overrideWith(_Me.new),
        adminSessionProvider.overrideWith(SignedInSession.new),
        accountsEnabledProvider.overrideWithValue(true),
        if (onlyTools) ...[
          availableAppTabsProvider.overrideWithValue(const [AppTab.converter]),
          staffDirectoryProvider.overrideWith((ref) async => const []),
        ],
        costSheetsServiceProvider.overrideWithValue(
          CostSheetsService(office.call),
        ),
        officeFormsServiceProvider.overrideWithValue(
          OfficeFormsService(office.call),
        ),
        officeLinksServiceProvider.overrideWithValue(
          OfficeLinksService(office.call),
        ),
        formPreviewsProvider.overrideWithValue(
          FormPreviews(
            UiPrefs(db),
            (id) => OfficeFormsService(office.call).file(id),
            (_, _) async => _page,
          ),
        ),
        messageTemplatesServiceProvider.overrideWithValue(
          MessageTemplatesService(office.call),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: size.width / ratio < 800),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const Scaffold(body: ToolsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.pumpAndSettle();
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String k, String words) async {
    await tester.ensureVisible(box(k));
    await tester.pumpAndSettle();
    await tester.enterText(box(k), words);
    await tester.pumpAndSettle();
  }

  group('The maths', () {
    final baking = CostSheets.fromJson({'sheets': _Office().sheets}).all.first;

    test('only what’s ticked counts, in whole shillings', () {
      // 2,000 + 100,000 + 40,050 + 50,000 + 60,000.
      expect(baking.total(100), 252050);
      expect(baking.total(0), 112000);
      expect(baking.lines[3].shillings(99.99), 40046);
    });

    test('a line keeps everything it has', () {
      for (final l in baking.lines) {
        expect(CostLine.fromJson(jsonDecode(jsonEncode(l.toJson()))), l);
      }
      expect(CostLine.fromJson({'n': 'No amount'}), isNull);
      expect(
        CostLine.fromJson({'n': 'x', 'g': 'odd', 'a': 1})!.group,
        CostGroup.other,
      );
    });

    test('what the bank needs', () {
      const figures = CostFigures(living: 5000, travel: 500, cover: 200);
      var w = CostWork.open(baking).copyWith(years: 1.5);
      // A year's tuition is two semesters; the one paid needn't be there.
      expect(w.bank(figures, 100).total, 5000 + 500 + 300 + 2000 - 1000);
      // Not paid yet: all of it has to be.
      w = w.copyWith(
        sheet: baking.copyWith(
          lines: [
            for (final l in baking.lines) l.tuition ? l.copyWith(on: false) : l,
          ],
        ),
      );
      expect(w.bank(figures, 100).paid, 0);
      expect(w.bank(figures, 100).total, 7800);
      // Typed: it stays. The office's own are Australia's only.
      w = w.copyWith(
        typed: {'living': 1},
        sheet: w.sheet.copyWith(money: Money.gbp),
      );
      expect(w.bank(figures, 100).living, 1);
      expect(w.bank(figures, 100).travel, 0);
      expect(const BankNeeds(paid: 10).total, 0);
    });

    test('amounts get their commas as they’re typed', () {
      TextEditingValue put(String text, [int? at]) =>
          const AmountFormatter().formatEditUpdate(
            const TextEditingValue(text: 'old'),
            TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: at ?? text.length),
            ),
          );
      expect(put('1234567').text, '1,234,567');
      expect(put('007').text, '7');
      expect(put('.5').text, '0.5');
      expect(put('12.3456').text, '12.34');
      expect(put('KSh 1,20 0').text, '1,200');
      expect(put('1234567890').text, 'old');
      // The cursor stays after the 2.
      final mid = put('1234', 2);
      expect(mid.text.substring(0, mid.selection.end), '1,2');
      expect(amountOf('1,234.5'), 1234.5);
      expect(amountOf(''), isNull);
      expect(amountText(1482840), '1,482,840');
      expect(amountText(0, blank: true), '');
    });
  });

  group('Pasted templates', () {
    test('are parted by lines of dashes, or empty lines', () {
      final all = splitTemplates(
        'Documents needed\nPlease send your passport.\n\nThank you.\n---\n'
        'Hello,\nyour visa is ready.\n-----\n\n',
      );
      expect(all.map((t) => t.name), [
        'Documents needed',
        'Hello, your visa is ready.',
      ]);
      expect(all.first.body, 'Please send your passport.\n\nThank you.');
      expect(all.last.body, 'Hello,\nyour visa is ready.');
      expect(splitTemplates('One.\n\n\nTwo.').map((t) => t.body), [
        'One.',
        'Two.',
      ]);
      expect(splitTemplates('One.\n\nStill one.'), hasLength(1));
      expect(splitTemplates('  \n'), isEmpty);
    });
  });

  test('a form is read once for its picture, also when it has none', () async {
    const good = OfficeForm(id: 1, name: 'A', fileName: 'a.pdf', size: 9);
    const locked = OfficeForm(id: 2, name: 'B', fileName: 'b.pdf', size: 9);
    const broken = OfficeForm(id: 3, name: 'C', fileName: 'c.pdf', size: 9);
    final read = <int>[];
    // Each of these is the app opened anew.
    FormPreviews opened() => FormPreviews(
      UiPrefs(db),
      (id) async {
        read.add(id);
        return Uint8List(9);
      },
      (name, _) async => switch (name) {
        'a.pdf' => _page,
        'b.pdf' => null,
        _ => throw const FormatException(),
      },
    );
    Future<Uint8List?> get(FormPreviews p, OfficeForm f) =>
        p.get(f, wanted: () => true);

    var p = opened();
    expect(await get(p, good), _page);
    expect(await get(p, locked), isNull);
    expect(await get(p, broken), isNull);
    expect(await get(p, broken), isNull);
    expect(read, [1, 2, 3]);
    p = opened();
    expect(await get(p, good), _page);
    expect(await get(p, locked), isNull);
    // What went wrong may go right another day.
    expect(await get(p, broken), isNull);
    expect(read, [1, 2, 3, 3]);
    // Another file took its place, of the same name and size.
    var told = 0;
    p.forgotten.addListener(() => told++);
    p.forget(1);
    expect(told, 1);
    expect(p.knows(good), isFalse);
    expect(await get(p, good), _page);
    expect(read, [1, 2, 3, 3, 1]);
  });

  test('a form’s link', () {
    expect(formLink('example.com/form'), 'https://example.com/form');
    expect(formLink('http://example.com'), 'http://example.com');
    expect(formLink('javascript:alert(1)'), isNull);
    expect(formLink('file:///c:/form.pdf'), isNull);
    expect(formLink('two words.com'), isNull);
    expect(formLink(''), isNull);
  });

  group('Costs', () {
    testWidgets('are worked out for a client and sent', (tester) async {
      await pump(tester, ToolsView.costs);
      expect(find.text('KSh 252,050'), findsOne);
      await type(tester, 'cost-search', 'baking harbour');
      expect(key('cost-sheet-2'), findsNothing);
      await tap(tester, 'cost-sheet-1');
      String total() =>
          tester.widget<AnimatedValueText>(key('cost-total')).value;
      expect(total(), 'KSh 252,050');
      // The training is put on, the ticket taken off, the visa changed.
      await tap(tester, 'cost-on-1');
      await tap(tester, 'cost-on-5');
      await type(tester, 'cost-amount-4', '55000');
      expect(total(), 'KSh 200,050');
      await type(tester, 'cost-rate', '90');
      expect(total(), 'KSh 186,045');
      await type(tester, 'cost-client', 'Wren Hale');
      final slip = find.byType(CostSlip);
      Finder on(String words) =>
          find.descendant(of: slip, matching: find.text(words));
      expect(on('Cost estimate for Wren Hale'), findsOne);
      expect(on('English training'), findsOne);
      expect(on('Air ticket'), findsNothing);
      expect(on('KSh 186,045'), findsOne);
      expect(on('Needed in the bank'), findsNothing);
      await tap(tester, 'bank-too');
      expect(on('Needed in the bank'), findsOne);

      // The picture is drawn for real.
      await tester.ensureVisible(key('cost-send'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(key('cost-send'));
        for (var i = 0; i < 40 && out.sent.isEmpty; i++) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await tester.pumpAndSettle();
      expect(out.sent.single.$1, 'picture');
      expect(out.sent.single.$2, greaterThan(5000));
      expect(out.opened, 1);
    });

    testWidgets('kept for a client leave the course as it was', (tester) async {
      final container = await pump(tester, ToolsView.costs);
      await tap(tester, 'cost-sheet-1');
      await type(tester, 'cost-client', 'Wren Hale');
      await tap(tester, 'cost-keep');
      await tap(tester, 'cost-save-it');
      final (name, p) = office.calls.last;
      expect(name, 'cost_sheet_save');
      expect(p['p_id'], isNull);
      expect(p['p_office'], isFalse);
      expect(p['p_client'], 'Wren Hale');
      expect(container.read(costWorkProvider)!.changed, isFalse);
      await tap(tester, 'cost-back');
      expect(find.text('Your saved costs'), findsOne);
      expect(find.text('Diploma of baking'), findsOne);
      expect(find.text('Wren Hale'), findsOne);
    });

    testWidgets('the rate and the bank’s figures are kept with them', (
      tester,
    ) async {
      final container = await pump(tester, ToolsView.costs);
      container.read(costClientProvider.notifier).ask('Wren Hale');
      await tester.pumpAndSettle();
      expect(key('cost-for-client'), findsOne);
      await tap(tester, 'cost-sheet-1');
      expect(container.read(costWorkProvider)!.sheet.client, 'Wren Hale');
      await type(tester, 'cost-rate', '80');
      await type(tester, 'bank-living', '30000');
      await tap(tester, 'bank-too');
      await tap(tester, 'cost-keep');
      await tap(tester, 'cost-save-it');
      expect(office.calls.last.$2['p_extra'], {
        'rate': 80.0,
        'show': true,
        'bank': {'living': 30000.0},
      });
      // Nothing to lose now, and it opens again as it was left.
      await tap(tester, 'cost-back');
      expect(find.text('Leave without saving?'), findsNothing);
      expect(key('cost-for-client'), findsNothing);
      await tap(tester, 'cost-sheet-90');
      final w = container.read(costWorkProvider)!;
      expect((w.rate, w.bankToo, w.typed['living']), (80, true, 30000));
      // (Nor is there, so an update of the app isn't held back.)
      expect(w.changed, isFalse);
      await tap(tester, 'cost-back');
      expect(key('cost-list'), findsOne);
    });

    testWidgets('a course is changed for everyone, or deleted', (tester) async {
      await pump(tester, ToolsView.costs);
      await tap(tester, 'cost-sheet-1');
      await tap(tester, 'cost-add');
      await tap(tester, 'cost-line-done');
      expect(find.text('Write what it’s for.'), findsOne);
      await type(tester, 'cost-line-name', 'Medical');
      await type(tester, 'cost-line-amount', '7000');
      await tap(tester, 'cost-line-done');
      await tap(tester, 'cost-keep');
      expect(
        find.text('This takes the place of the one you opened.'),
        findsOne,
      );
      await tap(tester, 'cost-save-it');
      expect(office.calls.last.$2['p_id'], 1);
      expect((office.calls.last.$2['p_lines']! as List), hasLength(7));
      await tap(tester, 'cost-back');
      expect(find.text('KSh 259,050'), findsOne);
      await tap(tester, 'cost-delete-1');
      await tap(tester, 'cost-delete-sure');
      expect(key('cost-sheet-1'), findsNothing);
    });

    testWidgets('leaving asks first, and a mistake can be taken back', (
      tester,
    ) async {
      final container = await pump(tester, ToolsView.costs);
      await tap(tester, 'cost-sheet-1');
      await type(tester, 'cost-amount-0', '9');
      await tap(tester, 'cost-again');
      expect(container.read(costWorkProvider)!.changed, isFalse);
      expect(find.text('KSh 252,050'), findsWidgets);
      final first = container.read(costWorkProvider)!.ids.first;
      await type(tester, 'cost-amount-$first', '9');
      await tap(tester, 'cost-back');
      expect(find.text('Leave without saving?'), findsOne);
      await tap(tester, 'cost-leave-sure');
      expect(key('cost-list'), findsOne);
    });

    testWidgets('the office’s figures are changed', (tester) async {
      await pump(tester, ToolsView.costs);
      await tap(tester, 'cost-figures-open');
      await type(tester, 'figure-aud', '90');
      // On to the next box: what was typed stays.
      await tester.tap(box('figure-living'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(box('figure-aud')).controller.text,
        '90',
      );
      await tap(tester, 'figures-save');
      expect(office.figures['rates'], {'AUD': 90.0});
      expect(find.text('KSh 238,045'), findsOne);
    });

    testWidgets('are only used by the others', (tester) async {
      office.heads = false;
      await pump(tester, ToolsView.costs);
      expect(key('cost-figures-open'), findsNothing);
    });

    testWidgets('say why they can’t be read', (tester) async {
      office.refuse = 'needs_update';
      await pump(tester, ToolsView.costs);
      expect(find.textContaining('online database update'), findsOne);
      office.refuse = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(key('cost-sheet-1'), findsOne);
    });
  });

  group('Templates', () {
    testWidgets('are copied, found and put in groups', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (m) async {
          if (m.method == 'Clipboard.setData') {
            copied = (m.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      await pump(tester, ToolsView.templates);
      await tap(tester, 'template-copy-1');
      expect(copied, startsWith('Hello [first name],'));
      expect(copied, endsWith('Amina'));
      expect(find.textContaining('Fill in what’s in [brackets]'), findsOne);
      await tap(tester, 'topic-Visa');
      expect(key('template-card-1'), findsNothing);
      expect(key('template-card-2'), findsOne);
      await tap(tester, 'topic-all');
      await type(tester, 'tool-search', 'passport');
      expect(key('template-card-1'), findsOne);
      expect(key('template-card-2'), findsNothing);
    });

    testWidgets('several are pasted at once', (tester) async {
      await pump(tester, ToolsView.templates);
      await tap(tester, 'templates-paste');
      await type(tester, 'paste-words', 'First\nOne.\n---\nSecond\nTwo.');
      expect(find.text('Add 2 templates'), findsOne);
      await type(tester, 'topic-field', 'Visa');
      await tap(tester, 'paste-add');
      expect(office.calls.last.$1, 'message_templates_add');
      expect(office.calls.last.$2['p_office'], isTrue);
      expect(office.calls.last.$2['p_templates'], [
        {'name': 'First', 'body': 'One.', 'topic': 'Visa'},
        {'name': 'Second', 'body': 'Two.', 'topic': 'Visa'},
      ]);
      expect(key('template-card-101'), findsOne);
    });
  });

  group('Forms', () {
    testWidgets('go to a client', (tester) async {
      await pump(tester, ToolsView.forms);
      expect(find.text('example.com'), findsOne);
      await tap(tester, 'form-send-1');
      expect(out.sent.single.$1, 'client-details.pdf');
      expect(out.opened, 1);
      // Not read again to send it once more.
      int reads() =>
          office.calls.where((c) => c.$1 == 'office_form_get').length;
      final before = reads();
      await tap(tester, 'form-send-1');
      expect(reads(), before);
      // A new file of the same name took its place: that one goes.
      final was = pickFormFile;
      addTearDown(() => pickFormFile = was);
      pickFormFile = () async => ('client-details.pdf', Uint8List(3));
      await tap(tester, 'form-more-1');
      await tap(tester, 'form-change');
      await tap(tester, 'form-file');
      await tap(tester, 'form-save-it');
      final changed = reads();
      await tap(tester, 'form-send-1');
      expect(reads(), changed + 1);
    });

    testWidgets('are shown by their first page, or in a list', (tester) async {
      await pump(tester, ToolsView.forms);
      expect(find.byType(FormPicture), findsNWidgets(2));
      int reads() =>
          office.calls.where((c) => c.$1 == 'office_form_get').length;
      // Read once for its picture; the page online isn't read at all.
      expect(reads(), 1);
      await tap(tester, 'forms-look-list');
      expect(find.byType(FormPicture), findsNothing);
      await tap(tester, 'forms-look-preview');
      expect(find.byType(Image), findsOne);
      expect(reads(), 1, reason: 'the picture is kept');
    });

    testWidgets('are added as a file or a link', (tester) async {
      await pump(tester, ToolsView.forms);
      final was = pickFormFile;
      addTearDown(() => pickFormFile = was);
      await tap(tester, 'forms-new');
      await tap(tester, 'form-save-it');
      expect(find.text('Choose the file.'), findsOne);
      pickFormFile = () async => ('run.exe', Uint8List(3));
      await tap(tester, 'form-file');
      expect(find.textContaining('Programs and scripts'), findsOne);
      pickFormFile = () async => ('Leave_form.pdf', Uint8List(3));
      await tap(tester, 'form-file');
      expect(
        tester.widget<EditableText>(box('form-name')).controller.text,
        'Leave form',
      );
      await tap(tester, 'form-save-it');
      // (Then it's read for its picture.)
      final saved = office.calls.lastWhere((c) => c.$1 == 'office_form_save');
      expect(saved.$2['p_file_name'], 'Leave_form.pdf');
      expect(key('form-card-90'), findsOne);

      await tap(tester, 'forms-new');
      await tap(tester, 'form-is-link');
      await type(tester, 'form-link', 'example.com/new');
      await type(tester, 'form-name', 'New page');
      await tap(tester, 'form-save-it');
      expect(office.calls.last.$2['p_link'], 'https://example.com/new');
    });

    testWidgets('are only looked at and sent by the others', (tester) async {
      office.heads = false;
      await pump(tester, ToolsView.forms);
      expect(key('forms-new'), findsNothing);
      await tap(tester, 'form-more-1');
      expect(key('form-save'), findsOne);
      expect(key('form-remove'), findsNothing);
    });
  });

  test('what is a link', () {
    expect(officeLink(' example.com/visa '), 'https://example.com/visa');
    expect(officeLink('http://example.com'), 'http://example.com');
    expect(
      officeLink('https://example.com/?to=a@b'),
      'https://example.com/?to=a@b',
    );
    for (final bad in [
      '',
      'visa',
      'two words.com',
      'javascript:alert(1)',
      'ftp://example.com',
      'https://bank.example@elsewhere.example',
    ]) {
      expect(officeLink(bad), isNull, reason: bad);
    }
    const www = OfficeLink(id: 1, name: 'A', link: 'https://www.example.com/a');
    expect(www.site, 'example.com');
    expect(www.country, isNull);
  });

  group('Links', () {
    testWidgets('are opened, copied, found and put in groups', (tester) async {
      String? copied;
      final opened = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      const browser = MethodChannel('plugins.flutter.io/url_launcher');
      messenger.setMockMethodCallHandler(browser, (c) async {
        if (c.method == 'launch') opened.add('${(c.arguments as Map)['url']}');
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(browser, null));
      messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') {
          copied = (c.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await pump(tester, ToolsView.links);
      expect(find.text('visa.example.com'), findsOne);
      expect(find.text('Added by Ellis Ndegwa'), findsOne);
      await tap(tester, 'link-card-1');
      expect(opened, ['https://visa.example.com/apply?lang=en']);
      expect(copied, isNull);
      await tap(tester, 'link-copy-2');
      expect(copied, 'https://www.example.org/biometrics');

      await tap(tester, 'topic-Australia');
      expect(key('link-card-1'), findsNothing);
      expect(key('link-card-3'), findsOne);
      await tap(tester, 'topic-all');
      await type(tester, 'tool-search', 'admission');
      expect(key('link-card-1'), findsOne);
      expect(key('link-card-2'), findsNothing);
      await type(tester, 'tool-search', 'nothing like it');
      expect(find.text('Nothing found'), findsOne);
    });

    testWidgets('are added, changed and deleted', (tester) async {
      await pump(tester, ToolsView.links);
      await tap(tester, 'links-new');
      await tap(tester, 'link-save-it');
      expect(find.text('Give it a name.'), findsOne);
      expect(find.textContaining('Write the whole link'), findsOne);
      await type(tester, 'link-address', 'example.com/new');
      await type(tester, 'link-name', 'New page');
      // Countries nothing is kept for yet can be chosen too.
      expect(key('topic-put-Canada'), findsOne);
      await tap(tester, 'topic-put-Germany');
      office.refuse = 'link_there';
      await tap(tester, 'link-save-it');
      expect(find.text('That link is here already.'), findsOne);
      office.refuse = null;
      await tap(tester, 'link-save-it');
      expect(key('link-editor'), findsNothing);
      expect(office.calls.last.$2, {
        'p_id': null,
        'p_name': 'New page',
        'p_topic': 'Germany',
        'p_note': '',
        'p_link': 'https://example.com/new',
      });
      expect(key('link-card-90'), findsOne);

      // Someone else's is only used.
      await tap(tester, 'link-more-1');
      expect(key('link-send'), findsOne);
      expect(key('link-change'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tap(tester, 'link-more-90');
      await tap(tester, 'link-remove');
      await tap(tester, 'link-delete-sure');
      expect(key('link-card-90'), findsNothing);
    });

    testWidgets('are found by the quick search', (tester) async {
      await pump(tester, ToolsView.converter, onlyTools: true);
      showQuickSearch(tester.element(find.byType(ToolsScreen))).ignore();
      await tester.pumpAndSettle();
      await tester.enterText(key('quick-search-field'), 'germ');
      await tester.pumpAndSettle();
      Finder found(String words) => find.descendant(
        of: key('quick-search'),
        matching: find.text(words, findRichText: true),
      );
      expect(found('German visa portal'), findsOne);
      expect(found('visa.example.com · Germany'), findsOne);
      expect(found('Book biometrics'), findsNothing);
    });

    testWidgets('say why they can’t be read', (tester) async {
      office.refuse = 'needs_update';
      await pump(tester, ToolsView.links);
      expect(find.textContaining('online database update'), findsOne);
      expect(key('links-new'), findsNothing);
    });
  });

  for (final (name, size, text, ratio, brightness) in [
    ...shotModes,
    ('phone-large', const Size(375, 812), 1.6, 1.0, Brightness.light),
  ]) {
    testWidgets('fits and pictures $name', (tester) async {
      Future<void> shot(String what) async {
        expect(tester.takeException(), isNull, reason: what);
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/tools-$name-$what.png'),
        );
      }

      late ProviderContainer container;
      Future<void> open(ToolsView view) async {
        container = await pump(
          tester,
          view,
          size: size,
          ratio: ratio,
          text: text,
          brightness: brightness,
        );
      }

      await open(ToolsView.costs);
      await shot('courses');
      container.read(costWorkProvider.notifier)
        ..open(CostSheets.fromJson({'sheets': office.sheets}).all.first)
        ..client('Wren Hale')
        ..bankToo(true);
      await tester.pumpAndSettle();
      await shot('costs');
      await tester.ensureVisible(key('bank-too'));
      await tester.pumpAndSettle();
      await shot('bank');
      await tester.ensureVisible(key('cost-send'));
      await tester.pumpAndSettle();
      await shot('copy');
      await tap(tester, 'cost-add');
      await shot('add-cost');
      await tester.tapAt(Offset.zero);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open(ToolsView.templates);
      await shot('templates');
      await tap(tester, 'templates-paste');
      await type(tester, 'paste-words', 'First\nOne.\n---\nSecond\nTwo.');
      await shot('paste');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open(ToolsView.forms);
      // (Pictures are read outside the test's own time.)
      for (final e in find.byType(Image).evaluate().toList()) {
        await tester.runAsync(
          () => precacheImage((e.widget as Image).image, e),
        );
      }
      await tester.pumpAndSettle();
      await shot('forms');
      await tap(tester, 'forms-look-list');
      await shot('forms-list');
      await tap(tester, 'forms-new');
      await shot('add-form');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open(ToolsView.links);
      await shot('links');
      await tap(tester, 'links-new');
      await shot('add-link');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open(ToolsView.currencies);
      await shot('currencies');
    });
  }
}
