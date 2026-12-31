import 'package:client_tracker/app.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/templates/fill_text.dart';
import 'package:client_tracker/screens/templates/message_client.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/message_templates.dart';
import 'package:client_tracker/services/students_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_fixtures.dart';
import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'inbox_fake.dart';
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

/// Message templates: filled in for a client, and in a chat.
void main() {
  setUpAll(loadShotFonts);

  Finder key(String k) => find.byKey(ValueKey(k));
  Finder field(String k) => find.descendant(
    of: key(k),
    matching: find.byType(EditableText),
    matchRoot: true,
  );

  late List<Map<String, Object?>> kept;
  late bool mayShare;
  late List<(String, Map<String, Object?>)> calls;
  String? refuse;

  Future<Object?> call(String name, [Map<String, Object?>? p]) async {
    calls.add((name, p ?? const {}));
    if (refuse case final why?) throw CloudException(why);
    if (name == 'message_template_save') {
      final id = p!['p_id'] ?? 50;
      kept = [
        for (final t in kept)
          if (t['id'] != id) t,
        {
          'id': id,
          'name': p['p_name'],
          'body': p['p_body'],
          'office': p['p_office'],
          'may_edit': true,
        },
      ];
    }
    if (name == 'message_template_delete') {
      kept = [
        for (final t in kept)
          if (t['id'] != p!['p_id']) t,
      ];
    }
    return {'may_share': mayShare, 'templates': kept};
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    refuse = null;
    mayShare = true;
    calls = [];
    Map<String, Object?> one(int id, String name, String body) => {
      'id': id,
      'name': name,
      'body': body,
      'office': id != 5,
      'may_edit': id == 5,
    };
    kept = [
      one(
        1,
        'Documents we still need',
        'Hello [first name],\n\nTo go on with your application we still '
            'need:\n[the documents]\n\nPlease send them by [day]. A clear '
            'photo or a PDF is fine.\n\nThank you,\n[my name]\nStudies and '
            'Awards',
      ),
      one(2, 'Fee reminder', 'Hello [first name], [amount] is due on [day].'),
      one(3, 'Visa approved', 'Hello [first name], your visa is approved.'),
      one(4, 'We have your documents', 'Thank you, [first name].'),
      one(5, 'My greeting', 'Good morning [first name]'),
    ];
  });

  StudentsData clients({String? phone, String? email}) {
    final j = sampleStudents(seesAll: true);
    return StudentsData.fromJson({
      ...j,
      'columns': [
        ...j['columns']! as List,
        {'name': 'Parent phone', 'type': 'phoneNumber'},
        {'name': 'Phone', 'type': 'phoneNumber'},
        {'name': 'Email', 'type': 'email'},
        {'name': 'Destination country', 'type': 'singleSelect'},
      ],
      'students': [
        {
          'id': 'recW',
          'n': 'WREN HALE',
          's': 'Ongoing',
          'd': 'Documentation',
          'c': 'Ellis',
          'u': 2,
          'f': 1,
          'x': {
            'Parent phone': '0700 000 009',
            'Phone': ?phone,
            'Email': ?email,
            'Destination country': 'Canada',
          },
        },
      ],
    });
  }

  group('Filling in', () {
    test('what’s known goes in, the rest stays', () {
      final data = clients();
      final fills = templateFills(
        s: data.students.single,
        data: data,
        me: 'Amina Wanjiku',
      );
      expect(fills, {
        'first name': 'Wren',
        'full name': 'WREN HALE',
        'country': 'Canada',
        'contact person': 'Ellis',
        'my name': 'Amina',
      });
      final made = fillTemplate('[First name] and [day], [my name]', fills);
      expect(made.text, 'Wren and [day], Amina');
      expect(made.filled, [(0, 4), (16, 21)]);
      expect(
        fillTemplate('[first name]', templateFills()).text,
        '[first name]',
      );
    });

    test('the tints follow what’s typed', () {
      final c = FillController()
        ..fill('Hi [first name], [day] at [time]', {'first name': 'Wren'});
      addTearDown(c.dispose);
      expect(c.text, 'Hi Wren, [day] at [time]');
      expect(c.blanks.map((m) => m[0]), ['[day]', '[time]']);
      c.selection = const TextSelection.collapsed(offset: 0);
      expect(c.toNextBlank(), isTrue);
      expect(c.selection.textInside(c.text), '[day]');
      c.toNextBlank();
      expect(c.selection.textInside(c.text), '[time]');
      c.toNextBlank();
      expect(c.selection.textInside(c.text), '[day]');
      c.selection = const TextSelection.collapsed(offset: 11);
      c.chooseBlankHere();
      expect(c.selection.textInside(c.text), '[day]');
    });

    test('finding goes by the name first, then the words', () {
      final all = MessageTemplates.fromJson({'templates': kept});
      expect(all.find('visa').map((t) => t.id), [3]);
      expect(all.find('documents').map((t) => t.id), [1, 4]);
      expect(all.find('due').map((t) => t.id), [2]);
      expect(all.find(''), hasLength(5));
    });

    test('links carry the whole message', () {
      const words = 'Fees & visa: 50% + tax?\nBye';
      final chat = whatsAppUri('254700000001', words);
      expect('$chat', startsWith('https://wa.me/254700000001?text='));
      expect('$chat', isNot(contains('+')));
      expect(chat.queryParameters['text'], words);
      expect('${whatsAppUri(null, '')}', 'https://wa.me/');
      final mail = emailUri('wren@example.com', 'Fee reminder', words);
      expect(mail.path, 'wren@example.com');
      expect(mail.queryParameters['body'], words.replaceAll('\n', '\r\n'));
    });

    test('never a parent’s number', () {
      final none = clients();
      expect(clientPhones(none, none.students.single), isEmpty);
      final has = clients(phone: '0700 000 001');
      expect(clientPhones(has, has.students.single), ['0700 000 001']);
    });
  });

  /// The window for a client, and what was opened from it.
  Future<List<String>> openFor(
    WidgetTester tester,
    StudentsData data, {
    Size size = const Size(1366, 768),
    double ratio = 1,
    double text = 1,
    Brightness brightness = Brightness.light,
  }) async {
    final opened = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (m) async {
        if (m.method == 'launch') opened.add('${(m.arguments as Map)['url']}');
        return true;
      },
    );
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWith(_Me.new),
          messageTemplatesServiceProvider.overrideWithValue(
            MessageTemplatesService(call),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: size.width < 800),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showMessageClient(
                  context,
                  student: data.students.single,
                  data: data,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return opened;
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.pumpAndSettle();
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  TextEditingController words(WidgetTester tester) =>
      tester.widget<TextField>(key('message-words')).controller!;

  group('A client', () {
    testWidgets('is written to once everything is filled in', (tester) async {
      final opened = await openFor(tester, clients(phone: '0700 000 001'));
      await tap(tester, 'template-2');
      expect(words(tester).text, 'Hello Wren, [amount] is due on [day].');
      expect(find.text('amount, day'), findsOne);
      await tap(tester, 'message-whatsapp');
      expect(opened, isEmpty);
      expect(find.text('Fill in the yellow parts first'), findsOne);
      final c = words(tester);
      expect(c.selection.textInside(c.text), '[amount]');
      await tester.enterText(
        key('message-words'),
        'Hello Wren, KSh 5,000 is due on Friday.',
      );
      await tester.pumpAndSettle();
      expect(key('message-blanks'), findsNothing);
      await tap(tester, 'message-whatsapp');
      final chat = Uri.parse(opened.single);
      expect(chat.path, '/254700000001');
      expect(
        chat.queryParameters['text'],
        'Hello Wren, KSh 5,000 is due on Friday.',
      );
    });

    testWidgets('without a number, or by email', (tester) async {
      final opened = await openFor(tester, clients(email: 'wren@example.com'));
      await tap(tester, 'template-3');
      expect(find.textContaining('No phone number'), findsOne);
      await tap(tester, 'message-whatsapp');
      expect(opened.single, startsWith('https://wa.me/?text='));
      await tap(tester, 'message-email');
      expect(opened.last, startsWith('mailto:wren@example.com?subject=Visa'));
    });

    testWidgets('what was written isn’t lost to another template', (
      tester,
    ) async {
      await openFor(tester, clients());
      await tap(tester, 'template-3');
      await tap(tester, 'template-4');
      expect(words(tester).text, 'Thank you, Wren.');
      await tester.enterText(key('message-words'), 'My own words');
      await tap(tester, 'template-3');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(words(tester).text, 'My own words');
      await tap(tester, 'template-3');
      await tap(tester, 'message-replace');
      expect(words(tester).text, startsWith('Hello Wren'));
    });
  });

  group('Templates', () {
    testWidgets('are made, changed and deleted', (tester) async {
      await openFor(tester, clients());
      // Only what they may change has a pencil.
      expect(key('template-edit-1'), findsNothing);
      await tap(tester, 'template-new');
      await tap(tester, 'template-save');
      expect(find.text('Give it a name.'), findsOne);
      expect(calls.where((c) => c.$1 == 'message_template_save'), isEmpty);
      await tester.enterText(field('template-name'), 'Interview');
      await tester.enterText(field('template-body'), 'Hello ');
      await tap(tester, 'template-put-first name');
      await tap(tester, 'template-office');
      await tap(tester, 'template-save');
      expect(calls.last.$2, {
        'p_id': null,
        'p_name': 'Interview',
        'p_body': 'Hello [first name]',
        'p_office': true,
      });
      expect(key('template-editor'), findsNothing);
      expect(key('template-50'), findsOne);

      refuse = 'too_many_templates';
      await tap(tester, 'template-edit-5');
      await tap(tester, 'template-save');
      expect(key('template-error'), findsOne);
      refuse = null;
      await tap(tester, 'template-delete');
      await tap(tester, 'template-delete-sure');
      expect(calls.last.$1, 'message_template_delete');
      expect(calls.last.$2, {'p_id': 5});
      expect(key('template-5'), findsNothing);
    });

    testWidgets('say why they can’t be read, and are read again', (
      tester,
    ) async {
      refuse = 'PGRST202';
      await openFor(tester, clients());
      expect(find.textContaining('online database update'), findsOne);
      refuse = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(key('template-1'), findsOne);
    });
  });

  group('In a chat', () {
    Future<void> pump(WidgetTester tester, Size size) async {
      final inbox = sampleInbox();
      final db = openWorkspaceTestDatabase();
      addTearDown(db.close);
      seedSampleData(db);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            currentUserProvider.overrideWith(_Me.new),
            adminSessionProvider.overrideWith(SignedInSession.new),
            navTabProvider.overrideWith(() => InitialTab(AppTab.inbox)),
            accountsEnabledProvider.overrideWithValue(true),
            reportViewProvider.overrideWithValue(sampleReportsStart()),
            dailyReportsProvider.overrideWithValue(
              DailyReportsService(sampleReportCalls),
            ),
            messageTemplatesServiceProvider.overrideWithValue(
              MessageTemplatesService(call),
            ),
            inboxServiceProvider.overrideWithValue(InboxService(inbox.call)),
          ],
          child: const ClientTrackerApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'inbox-chat-3');
    }

    TextEditingController box(WidgetTester tester) =>
        tester.widget<TextField>(key('comment-field')).controller!;

    testWidgets('a / lists them, and one goes in the box', (tester) async {
      await pump(tester, const Size(1440, 900));
      // Read only when they're wanted.
      expect(calls, isEmpty);
      await tester.enterText(key('comment-field'), 'and/or');
      await tester.pumpAndSettle();
      expect(key('slash-list'), findsNothing);
      await tester.enterText(key('comment-field'), '/doc');
      await tester.pumpAndSettle();
      expect(key('slash-1'), findsOne);
      expect(key('slash-4'), findsOne);
      expect(key('slash-3'), findsNothing);
      await tester.tap(key('slash-1'));
      await tester.pumpAndSettle();
      expect(key('slash-list'), findsNothing);
      final c = box(tester);
      expect(c.text, startsWith('Hello [first name],'));
      expect(c.text, contains('\nAmina\n'));
      expect(c.selection.textInside(c.text), '[first name]');
    });

    testWidgets('the button puts one after what’s written (pictures)', (
      tester,
    ) async {
      await pump(tester, const Size(1440, 900));
      await tester.enterText(key('comment-field'), 'For Wren: ');
      await tester.pumpAndSettle();
      await tap(tester, 'chat-template');
      await tap(tester, 'template-3');
      expect(
        box(tester).text,
        'For Wren: Hello [first name], your visa is approved.',
      );
      await tester.enterText(key('comment-field'), '/');
      await tester.pumpAndSettle();
      expect(key('slash-list'), findsOne);
      if (captureShots) {
        await expectLater(
          find.byType(ClientTrackerApp),
          matchesGoldenFile('../tool/shots/review/templates-slash.png'),
        );
      }
    });
  });

  for (final (name, size, text, ratio, brightness) in shotModes) {
    testWidgets('fits and pictures $name', (tester) async {
      await openFor(
        tester,
        clients(phone: '0700 000 001'),
        size: ratio == 1 ? size : size / ratio,
        ratio: ratio,
        text: text,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      Future<void> shot(String what) async {
        expect(tester.takeException(), isNull);
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/templates-$name-$what.png'),
        );
      }

      await shot('list');
      await tap(tester, 'template-1');
      await shot('message');
      if (key('message-others').evaluate().isNotEmpty) {
        await tap(tester, 'message-others');
      }
      await tap(tester, 'template-edit-5');
      await shot('editor');
    });
  }
}
