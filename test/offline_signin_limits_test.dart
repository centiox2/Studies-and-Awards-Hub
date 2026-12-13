// Signing in without internet: a limit on wrong passwords, and no offline
// sign-in (or "Remember me") once the online database hasn't confirmed the
// account for a while.
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/models/app_user.dart';
import 'package:client_tracker/models/user_role.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const user = AppUser(
    id: 4,
    username: 'grace',
    fullName: 'Grace Otieno',
    role: UserRole.team,
  );
  const password = 'a long password';

  setUp(() => AuthRepository.iterationsForTests = 1000);
  tearDown(() => AuthRepository.iterationsForTests = null);

  late AppDatabase db;

  AuthRepository signedIn({bool remember = false}) {
    db = openInMemoryDatabase();
    addTearDown(db.close);
    final auth = AuthRepository(db);
    auth.saveSignIn(user, password, token: 'tok', remember: remember);
    return auth;
  }

  void confirmedAgo(Duration ago) => db.raw.execute(
    'UPDATE user_signins SET online_at = ? WHERE username = ?;',
    [DateTime.now().toUtc().subtract(ago).toIso8601String(), 'grace'],
  );

  test('five wrong passwords offline lock offline sign-in', () async {
    final auth = signedIn();
    for (var i = 0; i < AuthRepository.offlineTries; i++) {
      expect(await auth.verifyOfflineAsync('grace', 'wrong $i'), isNull);
    }
    expect(auth.offlineBlock('grace'), OfflineBlock.locked);
    // Even the right password waits.
    expect(await auth.verifyOfflineAsync('grace', password), isNull);
    expect(auth.verifyOffline('grace', password), isNull);
  });

  test('ten wrong passwords delete the offline check', () async {
    final auth = signedIn();
    for (var i = 0; i < AuthRepository.offlineMaxFails; i++) {
      // Each wait over, as if 15 minutes passed.
      db.raw.execute('UPDATE user_signins SET offline_locked_until = NULL;');
      expect(await auth.verifyOfflineAsync('grace', 'wrong $i'), isNull);
    }
    expect(auth.offlineBlock('grace'), OfflineBlock.needsInternet);
    final row = db.raw
        .select('SELECT password_hash, salt FROM user_signins;')
        .first;
    expect(row['password_hash'], isNull);
    expect(row['salt'], isNull);
    expect(await auth.verifyOfflineAsync('grace', password), isNull);
  });

  test('a right password clears the count', () async {
    final auth = signedIn();
    for (var i = 0; i < AuthRepository.offlineTries - 1; i++) {
      await auth.verifyOfflineAsync('grace', 'wrong $i');
    }
    expect((await auth.verifyOfflineAsync('grace', password))?.id, 4);
    await auth.verifyOfflineAsync('grace', 'wrong again');
    expect(auth.offlineBlock('grace'), isNull);
  });

  test('signing in online clears the count and the wait', () async {
    final auth = signedIn();
    for (var i = 0; i < AuthRepository.offlineTries; i++) {
      await auth.verifyOfflineAsync('grace', 'wrong $i');
    }
    expect(auth.offlineBlock('grace'), OfflineBlock.locked);
    auth.saveSignIn(user, password, token: 'tok2', remember: false);
    expect(auth.offlineBlock('grace'), isNull);
    expect((await auth.verifyOfflineAsync('grace', password))?.id, 4);
  });

  test('no offline sign-in 14 days after the last online check', () async {
    final auth = signedIn();
    confirmedAgo(const Duration(days: 13));
    expect((await auth.verifyOfflineAsync('grace', password))?.id, 4);
    confirmedAgo(const Duration(days: 15));
    expect(auth.offlineBlock('grace'), OfflineBlock.needsInternet);
    expect(await auth.verifyOfflineAsync('grace', password), isNull);
    // A stale device isn't a wrong password: nothing is counted.
    expect(
      db.raw
          .select('SELECT offline_fails FROM user_signins;')
          .first['offline_fails'],
      0,
    );
    // The online database confirming the account opens it again.
    auth.updateUser(user);
    expect(auth.offlineBlock('grace'), isNull);
  });

  test('"Remember me" asks again after 14 days without the online '
      'database', () {
    final auth = signedIn(remember: true);
    expect(auth.rememberedUser?.token, 'tok');
    confirmedAgo(const Duration(days: 15));
    expect(auth.rememberedUser, isNull);
    auth.updateUser(user);
    expect(auth.rememberedUser?.token, 'tok');
  });

  test('rows from before 3.19 fall back to when they were saved', () {
    final auth = signedIn();
    db.raw.execute(
      'UPDATE user_signins SET online_at = NULL, updated_at = ?;',
      [DateTime.now().subtract(const Duration(days: 30)).toIso8601String()],
    );
    expect(auth.offlineBlock('grace'), OfflineBlock.needsInternet);
    db.raw.execute('UPDATE user_signins SET updated_at = ?;', [
      DateTime.now().toIso8601String(),
    ]);
    expect(auth.offlineBlock('grace'), isNull);
  });

  test('someone who never signed in here is not blocked (nothing to '
      'check)', () {
    final auth = signedIn();
    expect(auth.offlineBlock('someone'), isNull);
  });
}
