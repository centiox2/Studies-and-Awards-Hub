// A bug sweep of roles (Settings › Users): every button in the Roles
// list, a role's editor, a new role, deleting one, the Edit user dialog
// and its Role menu is pressed (in a fresh app each time) against the
// pretend online database the account tests use, and what happens is
// kept: errors, overflowing layouts and a screenshot of each result.
//
//   UI_SWEEP=1 flutter test test/sweep/roles_sweep_test.dart \
//     --update-goldens [--plain-name <surface>]
//
// Screenshots go to tool/shots/sweep/<surface>/, a summary of each press
// to tool/shots/sweep/<surface>.txt. Not part of the normal test run.
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test/flutter_test.dart' as tw show testWidgets;
import 'package:shared_preferences/shared_preferences.dart';

import '../cloud_sync_test.dart' show FakeCloud;
import '../test_helpers.dart';

final _on = Platform.environment['UI_SWEEP'] == '1';

/// What a press did.
class _Result {
  _Result(this.label);
  final String label;
  final errors = <String>[];
  String? note;
}

void main() {
  if (!_on) return;

  setUpAll(() async {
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

  /// A few frames, letting the pretend database answer in between.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The app now on screen (one at a time).
  ProviderContainer? live;

  /// Takes the app off the screen and stops its timers.
  Future<void> closeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    live?.dispose();
    live = null;
    await tester.pump(const Duration(minutes: 11));
  }

  /// The app signed in as the admin, on Settings › People: Joy has the
  /// Operations manager role, Collins has none.
  Future<FakeCloud> pumpApp(
    WidgetTester tester, {
    required Size size,
    bool dark = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      'themeMode': (dark ? ThemeMode.dark : ThemeMode.light).index,
    });
    AuthRepository.iterationsForTests = 10;
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final cloud = FakeCloud();
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    cloud.addUser('collins', 'x-pass-123', name: 'Collins');
    cloud.addUser('joy', 'x-pass-123', name: 'Joy Wanjiku');
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cloudApiFactoryProvider.overrideWithValue(() => cloud),
        accountsEnabledProvider.overrideWithValue(true),
      ],
    );
    live = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('login-username')),
      'admin',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('login-password')),
        matching: find.byType(TextField),
      ),
      'admin-pass-1',
    );
    await tester.tap(find.byKey(const ValueKey('login-submit')));
    await settle(tester);
    await cloud.callFunction('admin_set_user_role', {
      'p_token': cloud.userTokens.keys.first,
      'p_user_id': 3,
      'p_role_id': 1,
    });
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('settings-cat-people')).hitTestable().first,
    );
    await settle(tester);
    return cloud;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
    await settle(tester);
    await tester.tap(f.first);
    await settle(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  /// A name for a pressable thing: its key, tooltip or words.
  String labelOf(Element e) {
    String? key;
    String? tip;
    e.visitAncestorElements((a) {
      final k = a.widget.key;
      if (key == null && k is ValueKey<String>) key = k.value;
      if (tip == null && a.widget is Tooltip) {
        tip = (a.widget as Tooltip).message;
      }
      return key == null;
    });
    final own = e.widget.key;
    if (own is ValueKey<String>) key = own.value;
    final words = <String>[];
    void texts(Element x) {
      final w = x.widget;
      if (w is Text && (w.data ?? '').trim().isNotEmpty) words.add(w.data!);
      if (w is RichText) words.add(w.text.toPlainText());
      if (w is Icon && w.icon != null) {
        words.add('icon:${w.icon!.codePoint.toRadixString(16)}');
      }
      if (words.length < 3) x.visitChildElements(texts);
    }

    texts(e);
    final label = [
      ?key,
      ?tip,
      if (words.isNotEmpty) words.take(2).join(' | '),
    ].join(' · ');
    return label.isEmpty ? e.widget.runtimeType.toString() : label;
  }

  /// Every pressable thing on screen now, in a fixed order.
  List<Element> pressables(WidgetTester tester) {
    final out = <Element>[];
    final seen = <RenderObject>{};
    final places = <String>{};
    for (final e
        in find
            .byWidgetPredicate(
              (w) =>
                  (w is InkResponse && (w.onTap != null)) ||
                  (w is GestureDetector && w.onTap != null),
            )
            .hitTestable()
            .evaluate()) {
      final r = e.renderObject;
      if (r == null || !seen.add(r) || r is! RenderBox || !r.hasSize) continue;
      final c = r.localToGlobal(r.size.center(Offset.zero));
      if (!places.add('${c.dx.round()},${c.dy.round()}')) continue;
      final l = labelOf(e);
      // The app around Settings isn't what's being swept.
      if (l.startsWith('strip-') ||
          l.startsWith('sidebar-') ||
          l.startsWith('account-menu') ||
          l.startsWith('settings-cat-')) {
        continue;
      }
      out.add(e);
    }
    return out;
  }

  String fileName(String s) => s
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '')
      .toLowerCase();

  /// Presses every pressable thing that [open] leads to, each in a fresh
  /// app, and keeps what happened.
  Future<void> sweep(
    WidgetTester tester,
    String surface, {
    required Future<void> Function(WidgetTester) open,
    Size size = const Size(1440, 900),
    bool dark = false,
    int max = 90,
  }) async {
    final results = <_Result>[];
    final errors = <String>[];
    final before = FlutterError.onError;
    FlutterError.onError = (d) =>
        errors.add(d.exceptionAsString().split('\n').take(3).join(' '));
    addTearDown(() => FlutterError.onError = before);
    final dir = Directory('tool/shots/sweep/$surface')
      ..createSync(recursive: true);

    await pumpApp(tester, size: size, dark: dark);
    await open(tester);
    final start = pressables(tester);
    final labels = [for (final e in start) labelOf(e)];
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../tool/shots/sweep/$surface/000-start.png'),
    );
    final setupErrors = [...errors];
    errors.clear();
    await closeApp(tester);

    final limit = int.tryParse(Platform.environment['SWEEP_MAX'] ?? '') ?? max;
    final count = labels.length < limit ? labels.length : limit;
    for (var i = 0; i < count; i++) {
      final r = _Result(labels[i]);
      results.add(r);
      await pumpApp(tester, size: size, dark: dark);
      try {
        await open(tester);
        final now = pressables(tester);
        if (i >= now.length) {
          r.note = 'not there on a fresh open';
          continue;
        }
        final e = now[i];
        final box = e.renderObject! as RenderBox;
        final at = box.localToGlobal(box.size.center(Offset.zero));
        await tester.tapAt(at);
        await settle(tester);
        final after = pressables(tester).length;
        r.note = 'pressables ${now.length} → $after';
      } catch (x) {
        r.errors.add('THREW: ${x.toString().split('\n').first}');
      }
      final ex = tester.takeException();
      if (ex != null) {
        r.errors.add('EXCEPTION: ${ex.toString().split('\n').first}');
      }
      r.errors.addAll(errors);
      errors.clear();
      try {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            '../../tool/shots/sweep/$surface/'
            '${(i + 1).toString().padLeft(3, '0')}-'
            '${fileName(r.label).substring(0, fileName(r.label).length.clamp(0, 50))}.png',
          ),
        );
      } catch (_) {}
      // Close whatever opened (dialogs, menus, panels), for the next.
      await closeApp(tester);
    }

    final report = StringBuffer()
      ..writeln('$surface: ${labels.length} pressable, $count pressed')
      ..writeln(
        setupErrors.isEmpty ? '' : 'OPENING: ${setupErrors.join(' / ')}',
      );
    for (final (i, r) in results.indexed) {
      report.writeln(
        '${(i + 1).toString().padLeft(3, '0')} ${r.label}  [${r.note ?? ''}]'
        '${r.errors.isEmpty ? '' : '\n      !! ${r.errors.toSet().join('\n      !! ')}'}',
      );
    }
    File('${dir.path}.txt').writeAsStringSync(report.toString());
    FlutterError.onError = before;
    tester.view.reset();
  }

  void testWidgets(String name, WidgetTesterCallback body) =>
      tw.testWidgets(name, body, timeout: const Timeout(Duration(minutes: 45)));

  Future<void> roles(WidgetTester t) => tapKey(t, 'manage-roles');
  Future<void> editor(WidgetTester t) async {
    await roles(t);
    await tapText(t, 'Operations manager');
  }

  Future<void> newRole(WidgetTester t) async {
    await roles(t);
    await tapKey(t, 'new-role');
  }

  Future<void> deleteRole(WidgetTester t) async {
    await roles(t);
    await tapKey(t, 'delete-role-1');
  }

  Future<void> editUser(WidgetTester t, String who) async {
    await tapKey(t, 'user-menu-$who');
    await tapText(t, 'Edit');
  }

  Future<void> roleMenu(WidgetTester t) async {
    await editUser(t, 'collins');
    await tapKey(t, 'user-role');
  }

  const phone = Size(390, 844);
  for (final (name, open, size, dark)
      in <(String, Future<void> Function(WidgetTester), Size, bool)>[
        ('roles-list', roles, const Size(1440, 900), false),
        ('roles-editor', editor, const Size(1440, 900), false),
        ('roles-new', newRole, const Size(1440, 900), false),
        ('roles-delete', deleteRole, const Size(1440, 900), false),
        (
          'roles-user-edit',
          (t) => editUser(t, 'collins'),
          const Size(1440, 900),
          false,
        ),
        (
          'roles-user-has-role',
          (t) => editUser(t, 'joy'),
          const Size(1440, 900),
          false,
        ),
        ('roles-user-menu', roleMenu, const Size(1440, 900), false),
        ('roles-phone-list', roles, phone, false),
        ('roles-phone-editor', editor, phone, false),
        ('roles-phone-menu', roleMenu, phone, false),
        ('roles-dark-list', roles, const Size(1440, 900), true),
        ('roles-dark-menu', roleMenu, const Size(1440, 900), true),
      ]) {
    testWidgets('[$name]', (t) async {
      await sweep(t, name, open: open, size: size, dark: dark, max: 60);
    });
  }
}
