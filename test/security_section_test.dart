// Settings › People › Security: what an admin sees about the accounts.
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/notification_kind.dart';
import 'package:client_tracker/screens/settings/security_section.dart';
import 'package:client_tracker/services/account_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'review_fonts.dart';

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadReviewFonts);

  final now = DateTime.now().toUtc();
  String ago(Duration d) => now.subtract(d).toIso8601String();
  final sample = <String, Object?>{
    'failed': [
      {
        'user_id': 3,
        'name': 'Tori Barasa',
        'times': 6,
        'at': ago(const Duration(days: 2)),
      },
    ],
    'locked': [
      {
        'user_id': 3,
        'name': 'Tori Barasa',
        'at': now.add(const Duration(minutes: 9)).toIso8601String(),
      },
    ],
    'devices': [
      {
        'user_id': 4,
        'name': 'Devon Kiprono',
        'device': 'Android phone',
        'at': ago(const Duration(days: 3)),
      },
    ],
    'temporary': [
      for (var i = 0; i < 8; i++) {'user_id': 10 + i, 'name': 'Ellis $i'},
    ],
    'unused': [
      {'user_id': 5, 'name': 'Jem Achieng', 'at': null},
    ],
    'admins': 2,
    'signed_in': 14,
  };

  Future<void> pump(
    WidgetTester tester,
    Future<SecurityOverview> Function() read, {
    Size size = const Size(900, 1300),
    bool dark = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [securityOverviewProvider.overrideWith((ref) => read())],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(
            dark ? Brightness.dark : Brightness.light,
            touch: size.width < 760,
          ),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: SecuritySection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('the server’s answer, and one with nothing in it', () {
    final s = SecurityOverview.fromJson(sample);
    expect(s.failed.single.times, 6);
    expect(s.devices.single.device, 'Android phone');
    expect(s.unused.single.at, isNull);
    expect(s.allWell, isFalse);
    expect(SecurityOverview.fromJson(const {}).allWell, isTrue);
  });

  test('a new device pops up', () {
    expect(NotificationKind.fromCode('new_device'), NotificationKind.newDevice);
    expect(popUpKinds, contains('new_device'));
  });

  testWidgets('what was found, in groups; a long one opens', (tester) async {
    await pump(tester, () async => SecurityOverview.fromJson(sample));
    expect(find.textContaining('6 times'), findsOneWidget);
    expect(find.text('Locked now'), findsOneWidget);
    expect(find.text('Ellis 7'), findsNothing);
    await tester.tap(find.text('Show all 8'));
    await tester.pumpAndSettle();
    expect(find.text('Ellis 7'), findsOneWidget);
    expect(key('security-well'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing to look at says so', (tester) async {
    await pump(
      tester,
      () async => const SecurityOverview(admins: 1, signedIn: 1),
    );
    expect(key('security-well'), findsOneWidget);
    expect(find.text('1 admin, signed in on 1 device in all.'), findsOneWidget);
  });

  testWidgets('it can be asked again after a problem', (tester) async {
    var tries = 0;
    await pump(tester, () async {
      if (tries++ == 0) throw Exception('no');
      return const SecurityOverview(admins: 1);
    });
    expect(key('security-again'), findsOneWidget);
    await tester.tap(key('security-again'));
    await tester.pumpAndSettle();
    expect(key('security-well'), findsOneWidget);
  });

  for (final (mode, size, dark) in [
    ('desktop', const Size(900, 1300), false),
    ('phone-dark', const Size(375, 1500), true),
  ]) {
    testWidgets('it fits: $mode', (tester) async {
      await pump(
        tester,
        () async => SecurityOverview.fromJson(sample),
        size: size,
        dark: dark,
      );
      expect(tester.takeException(), isNull);
      if (!reviewCapture) return;
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../tool/shots/review/$mode-security.png'),
      );
    });
  }
}
