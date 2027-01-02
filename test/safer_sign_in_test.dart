// Safer sign-in: the code after the password, a device waiting for an
// admin, the cover over the app, and the rules in Settings.
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/models/app_user.dart';
import 'package:client_tracker/models/user_role.dart';
import 'package:client_tracker/repositories/auth_repository.dart'
    show PreparedHash;
import 'package:client_tracker/screens/auth/authenticator_setup.dart';
import 'package:client_tracker/screens/auth/code_form.dart';
import 'package:client_tracker/screens/auth/confirm_password.dart';
import 'package:client_tracker/screens/auth/login_screen.dart';
import 'package:client_tracker/screens/auth/sign_in_gate_cover.dart';
import 'package:client_tracker/screens/settings/sign_in_rules_section.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/sign_in_safety.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:client_tracker/state/sign_in_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grid_fake.dart' show captureShots, loadShotFonts, shotModes;
import 'test_helpers.dart';

Finder key(String k) => find.byKey(ValueKey(k));

const _ellis = AppUser(
  id: 7,
  username: 'ellis',
  fullName: 'Ellis Barasa',
  role: UserRole.admin,
);

class _Person extends CurrentUserNotifier {
  @override
  AppUser? build() => _ellis;
}

/// The server: what it says to each sign-in, and what it was asked.
class _Online extends CloudSyncController {
  _Online([this.answers = const []]);

  /// A code to refuse with, or null to let in.
  final List<String?> answers;
  final codes = <String?>[];
  final asked = <(String, Map<String, Object?>?)>[];
  UserSignIn? letIn;
  var password = 'right';
  var rules = <String, Object?>{
    'min_version': '',
    'admins_need_code': false,
    'approve_devices': true,
    'hours_from': '07:30',
    'hours_to': '18:00',
    'hours_days': [1, 2, 3, 4, 5],
    'own_code': true,
    'admins': [
      {'id': 7, 'name': 'Ellis Barasa', 'code': true},
      {'id': 8, 'name': 'Jem Achieng', 'code': false},
    ],
    'devices': [
      {
        'id': 1,
        'user_id': 9,
        'name': 'Tori Kiprono',
        'device': 'Android phone',
        'state': 'waiting',
        'first_seen': '2027-01-02T07:10:00Z',
      },
      for (var i = 2; i < 10; i++)
        {
          'id': i,
          'user_id': 10 + i,
          'name': 'Devon $i',
          'device': 'Windows computer',
          'state': i == 2 ? 'refused' : 'approved',
          'last_seen': '2027-01-01T09:00:00Z',
        },
    ],
  };
  var mine = <String, Object?>{
    'on': true,
    'since': '2027-01-01T09:00:00Z',
    'recovery': 10,
    'needed': false,
    'admin': true,
  };

  @override
  CloudSyncState build() => const CloudSyncState(claimed: true);

  @override
  Future<void> start() async {}

  @override
  Future<String?> usersStatus() async => 'ready';

  @override
  Future<UserSignIn> checkSignIn(
    String username,
    String password, {
    required bool remember,
    String? code,
  }) async {
    codes.add(code);
    final no = answers[codes.length - 1];
    if (no != null) throw CloudException(no);
    return const UserSignIn('token', _ellis);
  }

  @override
  void completeSignIn(
    UserSignIn signIn,
    String password, {
    required bool remember,
    PreparedHash? prepared,
  }) => letIn = signIn;

  @override
  Future<void> passedGate() async =>
      ref.read(signInGateProvider.notifier).set(null);

  @override
  Future<Object?> callAsUser(String name, [Map<String, Object?>? params]) =>
      callAsUserOnce(name, params);

  @override
  Future<Object?> callAsUserOnce(
    String name, [
    Map<String, Object?>? params,
  ]) async {
    asked.add((name, params));
    return switch (name) {
      'code_state' => mine,
      'code_give' || 'user_confirm' =>
        params!.values.single == '123456' || params.values.single == password
            ? {'ok': true}
            : {'error': name == 'code_give' ? 'wrong_code' : 'wrong_password'},
      'code_setup_start' => {
        'secret': 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567',
        'name': 'ellis',
      },
      'code_setup_finish' =>
        params!['p_code'] == '123456'
            ? {
                'recovery': [
                  for (var i = 0; i < 10; i++) 'abcd-efgh-ijkl-mno$i',
                ],
              }
            : {'error': 'wrong_code'},
      'admin_sign_in_rules' => rules,
      'admin_sign_in_rules_save' => rules = {
        ...rules,
        ...params!['p_rules']! as Map<String, Object?>,
      },
      _ => null,
    };
  }
}

class _Gate extends SignInGate {
  _Gate(this.why);
  final String why;
  @override
  String? build() => why;
}

void main() {
  setUpAll(loadShotFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(
    WidgetTester tester,
    Widget home,
    _Online online, {
    String? gate,
    Size size = const Size(375, 812),
    double text = 1,
    double ratio = 1,
    Brightness brightness = Brightness.light,
    bool scrolls = false,
  }) async {
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cloudSyncProvider.overrideWith(() => online),
          currentUserProvider.overrideWith(_Person.new),
          if (gate != null) signInGateProvider.overrideWith(() => _Gate(gate)),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(brightness, touch: size.width / ratio < 800),
          builder: gate == null
              ? null
              : (context, child) => SignInGateCover(child: child!),
          home: scrolls
              ? Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: home,
                      ),
                    ),
                  ),
                )
              : home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> signIn(WidgetTester tester) async {
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'ellis');
    await tester.enterText(fields.at(1), 'a long password');
    await tester.ensureVisible(key('login-submit'));
    await tester.tap(key('login-submit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('the code is asked for after the password; six digits send '
      'themselves', (tester) async {
    final online = _Online(['code_needed', 'wrong_code', null]);
    await pump(tester, const LoginScreen(), online);
    await signIn(tester);
    expect(find.byType(CodeForm), findsOneWidget);
    await tester.enterText(key('code-field'), '111111');
    await tester.pumpAndSettle();
    expect(find.textContaining('That code isn’t right'), findsOneWidget);
    await tester.enterText(key('code-field'), '123456');
    await tester.pumpAndSettle();
    expect(online.codes, [null, '111111', '123456']);
    expect(online.letIn, isNotNull);
  });

  testWidgets('a recovery code may have letters, and isn’t sent by itself', (
    tester,
  ) async {
    final online = _Online(['code_needed', null]);
    await pump(tester, const LoginScreen(), online);
    await signIn(tester);
    await tester.tap(key('code-recovery'));
    await tester.pumpAndSettle();
    await tester.enterText(key('code-field'), 'abcdef');
    await tester.pumpAndSettle();
    expect(online.codes, [null]);
    await tester.enterText(key('code-field'), 'abcd-efgh-ijkl-mnop');
    await tester.tap(key('code-send'));
    await tester.pumpAndSettle();
    expect(online.codes.last, 'abcd-efgh-ijkl-mnop');
  });

  testWidgets('a new device waits, and opens when an admin says yes', (
    tester,
  ) async {
    final online = _Online(['approval_needed', 'approval_needed', null]);
    await pump(tester, const LoginScreen(), online);
    await signIn(tester);
    expect(key('device-waiting'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(online.letIn, isNull);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(online.letIn, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('going back stops the waiting', (tester) async {
    final online = _Online(['approval_needed', null]);
    await pump(tester, const LoginScreen(), online);
    await signIn(tester);
    await tester.ensureVisible(key('device-waiting-back'));
    await tester.tap(key('device-waiting-back'));
    await tester.pump(const Duration(seconds: 1));
    expect(key('login-submit'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(online.codes.length, 1);
  });

  testWidgets('the cover: what is under it stays, and the code lifts it', (
    tester,
  ) async {
    const under = Scaffold(body: Center(child: Text('A page')));
    await pump(tester, under, _Online(), gate: 'code_needed');
    expect(find.text('A page'), findsNothing);
    expect(find.text('A page', skipOffstage: false), findsOneWidget);
    await tester.enterText(key('code-field'), '000000');
    await tester.pumpAndSettle();
    expect(key('sign-in-gate'), findsOneWidget);
    await tester.enterText(key('code-field'), '123456');
    await tester.pumpAndSettle();
    expect(key('sign-in-gate'), findsNothing);
    expect(find.text('A page'), findsOneWidget);
  });

  testWidgets('setting one up: the square, its first code, the codes to keep', (
    tester,
  ) async {
    await pump(tester, const SizedBox(), _Online(), gate: 'code_setup_needed');
    expect(find.byType(ScanSquare), findsOneWidget);
    expect(
      find.text('ABCD EFGH IJKL MNOP QRST UVWX YZ23 4567'),
      findsOneWidget,
    );
    await tester.ensureVisible(key('authenticator-scanned'));
    await tester.tap(key('authenticator-scanned'));
    await tester.pumpAndSettle();
    await tester.enterText(key('code-field'), '123456');
    await tester.pumpAndSettle();
    expect(find.text('abcd-efgh-ijkl-mno9'), findsOneWidget);
    // Not before they say the codes are kept.
    await tester.ensureVisible(key('recovery-done'));
    await tester.tap(key('recovery-done'));
    await tester.pumpAndSettle();
    expect(key('sign-in-gate'), findsOneWidget);
    await tester.tap(key('recovery-kept'));
    await tester.pumpAndSettle();
    await tester.tap(key('recovery-done'));
    await tester.pumpAndSettle();
    expect(key('sign-in-gate'), findsNothing);
  });

  testWidgets('the password again: wrong, then right', (tester) async {
    bool? said;
    await pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => said = await askPasswordAgain(context),
            child: const Text('Go'),
          ),
        ),
      ),
      _Online(),
    );
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    await tester.enterText(key('confirm-password-field'), 'wrong');
    await tester.tap(key('confirm-password-send'));
    await tester.pumpAndSettle();
    expect(find.text('That password isn’t right.'), findsOneWidget);
    await tester.enterText(key('confirm-password-field'), 'right');
    await tester.tap(key('confirm-password-send'));
    await tester.pumpAndSettle();
    expect(said, isTrue);
  });

  testWidgets('the rules: each change sends only itself', (tester) async {
    final online = _Online();
    await pump(
      tester,
      const SignInRulesSection(),
      online,
      size: const Size(900, 1800),
      scrolls: true,
    );
    Map<String, Object?> saved() =>
        online.asked
                .lastWhere((a) => a.$1 == 'admin_sign_in_rules_save')
                .$2!['p_rules']!
            as Map<String, Object?>;

    await tester.tap(
      find.descendant(of: key('rule-admins'), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(saved(), {'admins_need_code': true});
    await tester.tap(key('hours-day-6'));
    await tester.pumpAndSettle();
    expect(saved(), {
      'hours_days': [1, 2, 3, 4, 5, 6],
    });
    await tester.tap(
      find.descendant(of: key('rule-hours'), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(saved(), {'hours_from': null, 'hours_to': null});
    await tester.tap(key('device-in-1'));
    await tester.pumpAndSettle();
    expect(online.asked.where((a) => a.$1 == 'admin_device_decide').single.$2, {
      'p_id': 1,
      'p_in': true,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('without an authenticator of their own, an admin can’t ask it '
      'of others', (tester) async {
    final online = _Online();
    online.rules = {...online.rules, 'own_code': false};
    await pump(
      tester,
      const SignInRulesSection(),
      online,
      size: const Size(900, 1800),
      scrolls: true,
    );
    final tile = tester.widget<Switch>(
      find.descendant(of: key('rule-admins'), matching: find.byType(Switch)),
    );
    expect(tile.onChanged, isNull);
  });

  test('the link in the square', () {
    final link = Uri.parse(SignInSafety.appLink('ABC', 'ellis'));
    expect(link.scheme, 'otpauth');
    expect(link.queryParameters['secret'], 'ABC');
    expect(link.queryParameters['issuer'], 'S&A Hub');
    expect(link.toString(), isNot(contains('+')));
  });

  for (final (mode, size, text, ratio, brightness) in shotModes) {
    testWidgets('pictures: $mode', (tester) async {
      Future<void> shot(String name) async {
        expect(tester.takeException(), isNull);
        if (!captureShots) return;
        await expectLater(
          find.byType(MaterialApp).first,
          matchesGoldenFile('../tool/shots/review/$mode-$name.png'),
        );
      }

      Future<void> show(
        String name,
        Widget home, {
        String? gate,
        bool scrolls = false,
        _Online? online,
      }) async {
        await pump(
          tester,
          home,
          online ?? _Online(),
          gate: gate,
          size: size,
          text: text,
          ratio: ratio,
          brightness: brightness,
          scrolls: scrolls,
        );
        await shot(name);
        await tester.pumpWidget(const SizedBox());
      }

      const page = SizedBox();
      await show('gate-code', page, gate: 'code_needed');
      await show('gate-setup', page, gate: 'code_setup_needed');
      await show('gate-update', page, gate: 'update_needed');
      await show('gate-hours', page, gate: 'outside_hours');
      await show('sign-in-rules', const SignInRulesSection(), scrolls: true);
      await show('authenticator', const AuthenticatorPanel(), scrolls: true);
      await show(
        'authenticator-off',
        const AuthenticatorPanel(),
        scrolls: true,
        online: _Online()..mine = {'on': false, 'admin': true},
      );
    });
  }
}
