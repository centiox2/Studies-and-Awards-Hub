import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/design/app_theme.dart';
import 'package:client_tracker/screens/dashboard/team_activity.dart';
import 'package:client_tracker/screens/people/jpeg_encoder.dart';
import 'package:client_tracker/screens/people/person_avatar.dart';
import 'package:client_tracker/screens/people/profile_photo.dart';
import 'package:client_tracker/screens/people/profile_sheet.dart';
import 'package:client_tracker/screens/people/welcome_checklist.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/profile_service.dart';
import 'package:client_tracker/services/team_activity_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// Staff profiles (work basics, a photo, an activity summary) and the
/// welcome checklist for new people.

final _now = DateTime.now();

/// A made-up face: soft colours and a round head, as a JPEG.
Uint8List _face({int size = 96, int hue = 0}) {
  final rgba = Uint8List(size * size * 4);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final dx = (x - size / 2) / size;
      final dy = (y - size * 0.42) / size;
      final head = dx * dx + dy * dy * 0.8 < 0.05;
      final body = y > size * 0.72 && (x - size / 2).abs() < size * 0.36;
      final i = (y * size + x) * 4;
      final (r, g, b) = head
          ? (214, 170, 140)
          : body
          ? ((40 + hue) % 256, 70, 120)
          : (200 - y ~/ 3, 215 - y ~/ 4, (230 + hue) % 256);
      rgba[i] = r;
      rgba[i + 1] = g;
      rgba[i + 2] = b;
      rgba[i + 3] = 255;
    }
  }
  return encodeJpeg(rgba, size, size, quality: 85);
}

/// The online database, standing in: records each call.
class _Cloud {
  final calls = <(String, Map<String, Object?>)>[];
  final photos = <int, (int, Uint8List)>{};
  var onboarding = <String, Object?>{
    'user_id': 7,
    'started': true,
    'dismissed': false,
    'profile': false,
    'notifications': true,
    'tour': false,
    'whos_who': false,
  };
  bool failProfile = false;
  bool noTasks = false;

  List<Map<String, Object?>> people = [
    {
      'id': 3,
      'full_name': 'Hana Achieng',
      'department_id': 1,
      'department': 'Australia',
      'head': true,
      'job_title': 'Head of Australia',
      'photo_version': 2,
    },
    {
      'id': 7,
      'full_name': 'Mary Wanjiru',
      'department_id': 1,
      'department': 'Australia',
      'head': false,
      'job_title': 'Admissions counsellor',
      'photo_version': null,
    },
    {
      'id': 9,
      'full_name': 'Otis Kamau',
      'department_id': 1,
      'department': 'Australia',
      'head': false,
      'job_title': 'Visa officer',
      'photo_version': 1,
    },
    {
      'id': 12,
      'full_name': 'Zawadi Njeri',
      'department_id': 2,
      'department': 'Canada',
      'head': false,
      'job_title': '',
      'photo_version': null,
    },
  ];

  Map<String, Object?> profile(int id) {
    final p = people.firstWhere((p) => p['id'] == id);
    return {
      ...p,
      'active': true,
      'phone': id == 3 ? '+254 712 345 678' : '',
      'work_email': id == 3 ? 'hana@studiesandawards.com' : '',
      'start_date': id == 3 ? '2021-02-01' : null,
      'last_active': _now.subtract(const Duration(hours: 3)).toIso8601String(),
      'can_edit': id == 7,
      'can_edit_start': false,
      'open_tasks': 2,
      'recent_tasks': [
        {
          'id': 41,
          'description': 'Send the offer letter to Jane',
          'status': 'in_progress',
          'due_date': null,
          'updated_at': _now
              .subtract(const Duration(hours: 2))
              .toIso8601String(),
        },
        {
          'id': 38,
          'description': 'Book the visa medical for Ben',
          'status': 'blocked',
          'updated_at': _now
              .subtract(const Duration(days: 1))
              .toIso8601String(),
        },
        {
          'id': 30,
          'description': 'Weekly report',
          'status': 'done',
          'updated_at': _now
              .subtract(const Duration(days: 3))
              .toIso8601String(),
        },
      ],
    };
  }

  int count(String name) => calls.where((c) => c.$1 == name).length;
  Map<String, Object?>? last(String name) =>
      calls.lastWhere((c) => c.$1 == name, orElse: () => ('', {})).$2;

  Future<Object?> call(String name, [Map<String, Object?>? params]) async {
    final p = params ?? const {};
    calls.add((name, p));
    switch (name) {
      case 'staff_directory':
        return people;
      case 'staff_profile':
        if (failProfile) throw CloudException('needs_update');
        final got = profile(p['p_user']! as int);
        return noTasks
            ? {...got, 'open_tasks': null, 'recent_tasks': null}
            : got;
      case 'staff_profile_save':
        final id = p['p_user']! as int;
        final i = people.indexWhere((x) => x['id'] == id);
        people[i] = {...people[i], 'job_title': p['p_job_title']};
        return {
          ...profile(id),
          'phone': p['p_phone'],
          'work_email': p['p_work_email'],
        };
      case 'staff_photo':
        final got = photos[p['p_user']! as int];
        if (got == null) return null;
        return {'version': got.$1, 'photo': base64Encode(got.$2)};
      case 'staff_photo_set':
        final id = p['p_user']! as int;
        final data = p['p_photo'] as String?;
        if (data == null) {
          photos.remove(id);
          return {'version': null};
        }
        final v = (photos[id]?.$1 ?? 0) + 1;
        photos[id] = (v, base64Decode(data));
        return {'version': v};
      case 'onboarding_status':
        return onboarding;
      case 'onboarding_mark':
        final step = p['p_step'];
        onboarding = {
          ...onboarding,
          if (step == 'dismiss') 'dismissed': true,
          if (step == 'start') 'started': true,
          if (step is String && step != 'dismiss' && step != 'start')
            step: true,
        };
        return onboarding;
      case 'admin_onboarding_progress':
        return [
          {...onboarding, 'user_id': 7},
          {'user_id': 3, 'started': false},
          {
            'user_id': 9,
            'started': true,
            'profile': true,
            'notifications': true,
            'tour': true,
            'whos_who': true,
          },
        ];
    }
    throw CloudException('PGRST202');
  }
}

class _Mary extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 7,
    username: 'mary',
    fullName: 'Mary Wanjiru',
    role: UserRole.team,
    departmentId: 1,
  );
}

class _TeamSession extends AdminSessionNotifier {
  @override
  UserRole? build() => UserRole.team;
}

void main() {
  final capture = Platform.environment['UI_REVIEW_CAPTURE'] == '1';

  setUpAll(() async {
    if (!capture) return;
    final geist = FontLoader('Geist');
    for (final weight in [400, 500, 600, 700]) {
      geist.addFont(rootBundle.load('assets/fonts/Geist-$weight.ttf'));
    }
    await geist.load();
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

  group('the parts', () {
    test('initials', () {
      expect(personInitials('Mary Wanjiru'), 'MW');
      expect(personInitials('  admin '), 'A');
      expect(personInitials('Hana Achieng Otieno'), 'HO');
      expect(personInitials(''), '?');
    });

    test('a profile and the checklist read from the server', () {
      final p = StaffProfile.fromJson(_Cloud().profile(3));
      expect(p.roleLine, 'Head of Australia · Australia');
      expect(p.startDate, DateTime(2021, 2, 1));
      expect(p.openTasks, 2);
      expect(p.recentTasks!.map((t) => t.statusLabel), [
        'In progress',
        'Blocked',
        'Done',
      ]);
      final noTasks = StaffProfile.fromJson({
        ..._Cloud().profile(3),
        'open_tasks': null,
        'recent_tasks': null,
      });
      expect(noTasks.recentTasks, isNull);

      final o = OnboardingStatus.fromJson({
        'user_id': 7,
        'started': true,
        'profile': true,
        'tour': true,
      });
      expect(o.label, '2 of 4 done');
      expect(o.showsItself, isTrue);
      expect(o.withStep(OnboardingStep.whosWho).done, 3);
      final all = OnboardingStatus.fromJson({
        'user_id': 7,
        'started': true,
        for (final s in OnboardingStep.values) s.code: true,
      });
      expect(all.label, 'All done');
      expect(all.showsItself, isFalse);
      expect(
        OnboardingStatus.fromJson({
          'user_id': 7,
          'started': true,
          'dismissed': true,
        }).showsItself,
        isFalse,
      );
    });

    test('phone and email checks match the server', () {
      for (final ok in [
        '',
        '+254 712 345 678',
        '0712 345678',
        '(020) 123-4567',
      ]) {
        expect(phoneProblem(ok), isNull, reason: ok);
      }
      for (final bad in [
        '12345',
        'call me',
        '07-12-ab',
        '+254 712 345 678 999 999 9',
      ]) {
        expect(phoneProblem(bad), isNotNull, reason: bad);
      }
      for (final ok in ['', 'mary@example.com', 'a.b+c@x.co.ke']) {
        expect(emailProblem(ok), isNull, reason: ok);
      }
      for (final bad in ['mary', 'mary@', '@x.com', 'a b@x.com', 'mary@x.c']) {
        expect(emailProblem(bad), isNotNull, reason: bad);
      }
    });

    test('last active', () {
      final now = DateTime(2026, 12, 21, 15);
      expect(lastActiveText(null, now: now), 'Not yet');
      expect(
        lastActiveText(now.subtract(const Duration(minutes: 2)), now: now),
        'Just now',
      );
      expect(
        lastActiveText(now.subtract(const Duration(minutes: 20)), now: now),
        '20 minutes ago',
      );
      expect(
        lastActiveText(now.subtract(const Duration(hours: 3)), now: now),
        '3 hours ago',
      );
      expect(lastActiveText(DateTime(2026, 12, 20, 9), now: now), 'Yesterday');
      expect(lastActiveText(DateTime(2026, 11, 3, 9), now: now), '3 Nov');
      expect(lastActiveText(DateTime(2025, 11, 3, 9), now: now), '3 Nov 2025');
    });
  });

  group('photos', () {
    testWidgets('the JPEG encoder writes pictures that read back', (
      tester,
    ) async {
      // 20 × 12: not a multiple of 8, so the edges are filled in.
      const w = 20, h = 12;
      final rgba = Uint8List(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        final x = i % w;
        rgba[i * 4] = x < 10 ? 220 : 20;
        rgba[i * 4 + 1] = 120;
        rgba[i * 4 + 2] = x < 10 ? 30 : 200;
        rgba[i * 4 + 3] = 255;
      }
      final jpeg = encodeJpeg(rgba, w, h, quality: 90);
      expect(jpeg.sublist(0, 3), [0xff, 0xd8, 0xff]);
      expect(jpeg.sublist(jpeg.length - 2), [0xff, 0xd9]);
      final pixels = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(jpeg);
        final image = (await codec.getNextFrame()).image;
        expect((image.width, image.height), (w, h));
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return data!.buffer.asUint8List();
      });
      int at(int x, int y, int c) => pixels![(y * w + x) * 4 + c];
      // Colours come back close (JPEG is lossy).
      expect((at(3, 5, 0) - 220).abs(), lessThan(24));
      expect((at(3, 5, 2) - 30).abs(), lessThan(24));
      expect((at(16, 5, 0) - 20).abs(), lessThan(24));
      expect((at(16, 5, 2) - 200).abs(), lessThan(24));
    });

    testWidgets('a picture is cut square and made small', (tester) async {
      final result = await tester.runAsync(() async {
        // A busy 900 × 600 PNG (noise compresses badly).
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final rnd = math.Random(4);
        for (var i = 0; i < 1500; i++) {
          canvas.drawCircle(
            Offset(rnd.nextDouble() * 900, rnd.nextDouble() * 600),
            4 + rnd.nextDouble() * 30,
            Paint()..color = Color(0xFF000000 | rnd.nextInt(0xFFFFFF)),
          );
        }
        final image = await recorder.endRecording().toImage(900, 600);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final jpeg = await squareProfilePhoto(png!.buffer.asUint8List());
        final codec = await ui.instantiateImageCodec(jpeg);
        final back = (await codec.getNextFrame()).image;
        return (jpeg, back.width, back.height);
      });
      final (jpeg, w, h) = result!;
      expect((w, h), (profilePhotoSize, profilePhotoSize));
      expect(jpeg.length, lessThanOrEqualTo(profilePhotoMaxBytes));
      expect(jpeg.sublist(0, 3), [0xff, 0xd8, 0xff]);
    });

    testWidgets('a small picture stays its size; a non-picture is refused', (
      tester,
    ) async {
      final small = await tester.runAsync(() async {
        final jpeg = await squareProfilePhoto(_face(size: 80));
        final codec = await ui.instantiateImageCodec(jpeg);
        return (await codec.getNextFrame()).image.width;
      });
      expect(small, 80);
      final refused = await tester.runAsync(() async {
        try {
          await squareProfilePhoto(Uint8List.fromList(utf8.encode('hello')));
          return null;
        } on ProfilePhotoException catch (e) {
          return e.message;
        }
      });
      expect(refused, contains('isn’t a picture'));
    });
  });

  group('on screen', () {
    late AppDatabase db;
    late _Cloud cloud;
    setUp(() {
      db = openWorkspaceTestDatabase();
      cloud = _Cloud();
      resetWelcomeShown();
      debugPick = null;
    });
    tearDown(() {
      db.close();
      debugPick = null;
    });

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Widget Function(BuildContext context, WidgetRef ref) home, {
      Size size = const Size(1400, 1000),
      double pixelRatio = 1,
      Brightness brightness = Brightness.light,
      double text = 1,
      bool admin = false,
      List<TeamEvent>? activity,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = pixelRatio;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(
            admin ? SignedInSession.new : _TeamSession.new,
          ),
          accountsEnabledProvider.overrideWithValue(true),
          currentUserProvider.overrideWith(_Mary.new),
          profileServiceProvider.overrideWithValue(ProfileService(cloud.call)),
          inboxServiceProvider.overrideWithValue(
            InboxService(
              (name, [p]) async => name == 'inbox_direct' ? 44 : null,
            ),
          ),
          if (activity != null)
            teamActivityProvider.overrideWith(
              (ref, back) async => TeamDay(DateUtils.dateOnly(_now), activity),
            ),
          currencyProvider.overrideWithValue('KSh'),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            darkTheme: buildAppTheme(Brightness.dark),
            themeMode: brightness == Brightness.dark
                ? ThemeMode.dark
                : ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(text)),
              child: child!,
            ),
            home: Scaffold(body: Consumer(builder: (c, r, _) => home(c, r))),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    Widget opener(String label, void Function() onTap) => Center(
      child: FilledButton(onPressed: onTap, child: Text(label)),
    );

    testWidgets('an avatar shows initials, or the photo read once and kept', (
      tester,
    ) async {
      cloud.photos[3] = (2, _face());
      await pump(
        tester,
        (context, ref) => const Row(
          children: [
            PersonAvatar(userId: 7),
            PersonAvatar(userId: 3),
            PersonAvatar(userId: 3, size: 48),
          ],
        ),
      );
      expect(find.text('MW'), findsOneWidget);
      expect(find.text('HA'), findsNothing, reason: 'her photo instead');
      expect(cloud.count('staff_photo'), 1, reason: 'one read for both');
      expect(cloud.count('staff_directory'), 1);
      final box = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(PersonAvatarFace).at(1),
              matching: find.byType(Container),
            )
            .first,
      );
      expect((box.decoration! as BoxDecoration).image, isNotNull);
      // Kept on this device: another start doesn't read it again.
      expect(UiPrefs(db).get(PhotoCache.key(3)), startsWith('2:'));
      final cache = PhotoCache(UiPrefs(db));
      expect(cache.read(3, 2), isNotNull);
      expect(cache.read(3, 3), isNull, reason: 'a newer photo is read');
    });

    testWidgets('a profile shows work details, last active and the tasks '
        'you may see', (tester) async {
      await pump(
        tester,
        (context, ref) => opener(
          'open',
          () => showPersonProfile(
            context,
            ref,
            3,
            away: const Text('Away until Mon 5 Jan'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(cloud.last('staff_profile'), {'p_user': 3});
      final dialog = find.byKey(const ValueKey('person-profile'));
      expect(dialog, findsOneWidget);
      expect(find.text('Hana Achieng'), findsOneWidget);
      expect(find.text('Head of Australia · Australia'), findsOneWidget);
      expect(find.text('Head of department'), findsOneWidget);
      expect(find.text('+254 712 345 678'), findsOneWidget);
      expect(find.text('hana@studiesandawards.com'), findsOneWidget);
      expect(find.text('1 February 2021'), findsOneWidget);
      // ("Yesterday" before three in the morning.)
      expect(
        find.text(
          lastActiveText(_now.subtract(const Duration(hours: 3)), now: _now),
        ),
        findsOneWidget,
      );
      expect(find.text('2 open tasks'), findsOneWidget);
      expect(find.text('Send the offer letter to Jane'), findsOneWidget);
      expect(find.text('Blocked'), findsOneWidget);
      expect(find.text('Away until Mon 5 Jan'), findsOneWidget);
      // Not hers to edit.
      expect(find.byKey(const ValueKey('person-profile-edit')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('person-profile-close')));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
    });

    testWidgets('from someone’s profile to the chat with them', (tester) async {
      final container = await pump(
        tester,
        (context, ref) =>
            opener('open', () => showPersonProfile(context, ref, 3)),
      );
      container
        ..listen(chatRequestProvider, (_, _) {})
        ..listen(navTabProvider, (_, _) {});
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person-profile-message')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('person-profile')), findsNothing);
      expect(container.read(chatRequestProvider)?.chat, 44);
      expect(container.read(navTabProvider), AppTab.inbox);
    });

    testWidgets('without Daily reports, no activity; a failure says so', (
      tester,
    ) async {
      cloud.noTasks = true;
      await pump(
        tester,
        (context, ref) =>
            opener('open', () => showPersonProfile(context, ref, 9)),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Otis Kamau'), findsOneWidget);
      expect(find.text('Activity'), findsNothing);
      expect(find.byKey(const ValueKey('person-profile-open')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('person-profile-close')));
      await tester.pumpAndSettle();

      cloud.failProfile = true;
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('person-profile-error')),
        findsOneWidget,
      );
      expect(find.textContaining('online database update'), findsOneWidget);
      cloud.failProfile = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Otis Kamau'), findsOneWidget);
    });

    testWidgets('your own profile: edit it, checked before saving', (
      tester,
    ) async {
      await pump(
        tester,
        (context, ref) =>
            opener('open', () => showPersonProfile(context, ref, 7)),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('you-tag')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('person-profile-edit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('profile-editor')), findsOneWidget);
      expect(find.text('Set by an admin'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('profile-phone')),
        'call me',
      );
      await tester.enterText(
        find.byKey(const ValueKey('profile-email')),
        'mary@',
      );
      await tester.tap(find.byKey(const ValueKey('profile-save')));
      await tester.pumpAndSettle();
      expect(cloud.count('staff_profile_save'), 0);
      expect(find.textContaining('Use digits'), findsOneWidget);
      expect(find.textContaining('email address'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('profile-phone')),
        ' +254 700 111 222 ',
      );
      await tester.enterText(
        find.byKey(const ValueKey('profile-email')),
        'mary@studiesandawards.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('profile-title')),
        'Senior counsellor',
      );
      await tester.tap(find.byKey(const ValueKey('profile-save')));
      await tester.pumpAndSettle();
      expect(cloud.last('staff_profile_save'), {
        'p_user': 7,
        'p_job_title': 'Senior counsellor',
        'p_phone': '+254 700 111 222',
        'p_work_email': 'mary@studiesandawards.com',
        'p_start_date': null,
      });
      expect(find.byKey(const ValueKey('profile-editor')), findsNothing);
      // The profile and team list are read again.
      expect(find.text('Senior counsellor · Australia'), findsOneWidget);
    });

    testWidgets('a chosen photo is made small and sent', (tester) async {
      final picture = _face(size: 400, hue: 60);
      debugPick = () async => picture;
      await pump(
        tester,
        (context, ref) => opener(
          'edit',
          () => showEditProfile(
            context,
            ref,
            StaffProfile.fromJson(cloud.profile(7)),
          ),
        ),
      );
      await tester.tap(find.text('edit'));
      await tester.pumpAndSettle();
      expect(find.text('Add a photo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('profile-photo-choose')));
      // Decoding and drawing the picture runs outside the test's clock.
      for (var i = 0; i < 50 && cloud.count('staff_photo_set') == 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final sent = cloud.last('staff_photo_set')!;
      expect(sent['p_user'], 7);
      final bytes = base64Decode(sent['p_photo']! as String);
      expect(bytes.length, lessThanOrEqualTo(profilePhotoMaxBytes));
      expect(bytes.sublist(0, 3), [0xff, 0xd8, 0xff]);
      expect(find.text('Change photo'), findsOneWidget);
      expect(UiPrefs(db).get(PhotoCache.key(7)), startsWith('1:'));
      // And removed again.
      await tester.tap(find.byKey(const ValueKey('profile-photo-remove')));
      await tester.pumpAndSettle();
      expect(cloud.last('staff_photo_set'), {'p_user': 7, 'p_photo': null});
      expect(find.text('Add a photo'), findsOneWidget);
    });

    testWidgets('the welcome checklist: steps tick, Finish later puts it '
        'away', (tester) async {
      await pump(
        tester,
        (context, ref) => opener('open', () => maybeShowWelcome(context, ref)),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('welcome-checklist')), findsOneWidget);
      expect(find.text('Welcome, Mary!'), findsOneWidget);
      expect(find.text('1 of 4 done'), findsOneWidget);
      // The tour: seen once closed.
      await tester.tap(find.byKey(const ValueKey('welcome-step-tour')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tour')), findsOneWidget);
      expect(find.text('Welcome to S&A Hub'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tour-skip')));
      await tester.pumpAndSettle();
      expect(cloud.last('onboarding_mark'), {'p_step': 'tour'});
      expect(find.text('2 of 4 done'), findsOneWidget);
      // Who's who: her head and team.
      await tester.tap(find.byKey(const ValueKey('welcome-step-whos_who')));
      await tester.pumpAndSettle();
      expect(find.text('Who’s who in Australia'), findsOneWidget);
      expect(find.byKey(const ValueKey('whos-who-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('whos-who-9')), findsOneWidget);
      expect(find.byKey(const ValueKey('whos-who-12')), findsNothing);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      expect(find.text('3 of 4 done'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('welcome-later')));
      await tester.pumpAndSettle();
      expect(cloud.last('onboarding_mark'), {'p_step': 'dismiss'});
      expect(find.byKey(const ValueKey('welcome-checklist')), findsNothing);
    });

    testWidgets('it opens by itself once, and not once put away or done', (
      tester,
    ) async {
      await pump(
        tester,
        (context, ref) => opener('start', () => maybeShowWelcome(context, ref)),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('welcome-checklist')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('welcome-close')));
      await tester.pumpAndSettle();
      // Not again in this run of the app.
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('welcome-checklist')), findsNothing);
      expect(cloud.onboarding['dismissed'], false, reason: 'only closed');

      // Put away: not by itself, even after a restart.
      resetWelcomeShown();
      cloud.onboarding = {...cloud.onboarding, 'dismissed': true};
      final c2 = ProviderScope.containerOf(tester.element(find.text('start')));
      c2.invalidate(onboardingProvider);
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('welcome-checklist')), findsNothing);

      // Never had it (an existing account): not by itself either.
      resetWelcomeShown();
      cloud.onboarding = {'user_id': 7, 'started': false};
      c2.invalidate(onboardingProvider);
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('welcome-checklist')), findsNothing);
    });

    testWidgets('opened from Settings by someone who never had it: it '
        'starts', (tester) async {
      cloud.onboarding = {'user_id': 7, 'started': false};
      await pump(tester, (context, ref) => const MyProfileCard());
      expect(find.byKey(const ValueKey('my-profile-card')), findsOneWidget);
      expect(find.text('Mary Wanjiru'), findsOneWidget);
      expect(find.text('Admissions counsellor · Australia'), findsOneWidget);
      expect(find.text('Welcome checklist'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('my-profile-welcome')));
      await tester.pumpAndSettle();
      expect(cloud.last('onboarding_mark'), {'p_step': 'start'});
      await tester.tap(find.byKey(const ValueKey('welcome-close')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Welcome checklist · '), findsOneWidget);
      // Edit profile opens the editor.
      await tester.tap(find.byKey(const ValueKey('my-profile-edit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('profile-editor')), findsOneWidget);
    });

    testWidgets('admins see each person’s progress', (tester) async {
      await pump(
        tester,
        admin: true,
        (context, ref) => const Column(
          children: [
            OnboardingProgressChip(7),
            OnboardingProgressChip(3),
            OnboardingProgressChip(9),
          ],
        ),
      );
      expect(find.text('1 of 4 done'), findsOneWidget);
      expect(find.text('All done'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-chip-3')), findsNothing);
    });

    testWidgets('not admins: nothing is asked or shown', (tester) async {
      await pump(tester, (context, ref) => const OnboardingProgressChip(7));
      expect(find.byKey(const ValueKey('onboarding-chip-7')), findsNothing);
      expect(cloud.count('admin_onboarding_progress'), 0);
    });

    testWidgets('Team activity: tap a person for their profile', (
      tester,
    ) async {
      final today = DateUtils.dateOnly(_now);
      await pump(
        tester,
        activity: [
          TeamEvent(
            at: today.add(const Duration(hours: 10)),
            who: 'Otis Kamau',
            kind: TeamEventKind.taskDone,
            title: 'Annual report',
          ),
          TeamEvent(
            at: today.add(const Duration(hours: 9)),
            who: 'Airtable',
            kind: TeamEventKind.appStatus,
            title: 'Amy Kamau',
            detail: 'Visa Granted',
          ),
        ],
        (context, ref) =>
            const SingleChildScrollView(child: TeamActivityPanel()),
      );
      expect(find.text('Otis Kamau finished “Annual report”'), findsOneWidget);
      // Otis is in the team list; Airtable isn't.
      expect(find.byKey(const ValueKey('person-avatar-9')), findsOneWidget);
      expect(find.byType(PersonAvatar), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('person-avatar-9')));
      await tester.pumpAndSettle();
      expect(cloud.last('staff_profile'), {'p_user': 9});
      expect(find.byKey(const ValueKey('person-profile')), findsOneWidget);
    });

    // UI_REVIEW_CAPTURE=1: pictures of a profile, the editor, the welcome
    // checklist, who's who, the Settings card and Team activity.
    for (final (mode, size, ratio, scale, brightness) in [
      ('desktop', const Size(1440, 1000), 1.0, 1.0, Brightness.light),
      ('hi-res', const Size(3000, 2000), 2.0, 1.0, Brightness.light),
      (
        'tablet-portrait-dark',
        const Size(720, 1152),
        1.0,
        1.15,
        Brightness.dark,
      ),
      ('phone', const Size(390, 844), 1.0, 1.0, Brightness.light),
    ]) {
      testWidgets('pictures at $mode', skip: !capture, (tester) async {
        Future<void> shot(String name) => expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../tool/shots/review/$mode-people-$name.png'),
        );
        cloud.photos[3] = (2, _face(hue: 0));
        cloud.photos[9] = (1, _face(hue: 90));
        final today = DateUtils.dateOnly(_now);
        late BuildContext ctx;
        late WidgetRef wref;
        await pump(
          tester,
          size: size,
          pixelRatio: ratio,
          brightness: brightness,
          text: scale,
          activity: [
            TeamEvent(
              at: today.add(const Duration(hours: 11, minutes: 5)),
              who: 'Hana Achieng',
              kind: TeamEventKind.taskApproved,
              title: 'Offer letter for Jane Client',
            ),
            TeamEvent(
              at: today.add(const Duration(hours: 10)),
              who: 'Otis Kamau',
              kind: TeamEventKind.taskDone,
              title: 'Annual report',
            ),
            TeamEvent(
              at: today.add(const Duration(hours: 9, minutes: 40)),
              who: 'Mary Wanjiru',
              kind: TeamEventKind.taskSubmitted,
              title: 'Visa documents for Ben',
            ),
            TeamEvent(
              at: today.add(const Duration(hours: 9)),
              who: 'Airtable',
              kind: TeamEventKind.appStatus,
              title: 'Amy Kamau',
              detail: 'Visa Granted',
            ),
          ],
          (context, ref) {
            ctx = context;
            wref = ref;
            return const SingleChildScrollView(
              padding: EdgeInsets.all(24),
              child: Column(
                children: [
                  MyProfileCard(),
                  SizedBox(height: 16),
                  TeamActivityPanel(),
                ],
              ),
            );
          },
        );
        // Photos are decoded outside the test's clock.
        Future<void> settle() async {
          for (var i = 0; i < 3; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)),
            );
            await tester.pumpAndSettle();
          }
        }

        await settle();
        await shot('settings-card-activity');
        showPersonProfile(ctx, wref, 3);
        await settle();
        await shot('profile');
        Navigator.of(ctx).pop();
        await tester.pumpAndSettle();
        showEditProfile(ctx, wref, StaffProfile.fromJson(cloud.profile(7)));
        await settle();
        await shot('editor');
        Navigator.of(ctx).pop();
        await tester.pumpAndSettle();
        showWelcomeChecklist(ctx, wref);
        await settle();
        await shot('welcome');
        showWhosWho(ctx, wref);
        await settle();
        await shot('whos-who');
      });
    }
  });
}
