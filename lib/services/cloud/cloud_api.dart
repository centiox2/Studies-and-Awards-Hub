import '../../models/app_user.dart';

/// What the app needs from the online database. The real one talks to
/// Supabase ([SupabaseCloudApi]); tests use an in-memory fake.
abstract class CloudApi {
  /// Every synced table's rows, keyed by table name, read with a profile's
  /// [token]. Revenue comes back empty for profiles that may not see it.
  Future<Map<String, List<Map<String, Object?>>>> snapshot(String token);

  /// [snapshot], but only what changed. Nothing changed online since
  /// [mark] (the mark of this device's last download): `data` is null.
  /// Otherwise `data` has the tables of every group
  /// ([AppDatabase.syncGroups]) whose fingerprint isn't the one in [have]
  /// (what this device holds; empty for everything), and `groups` every
  /// group's fingerprint now. `empty`: there are no rows online at all.
  Future<SnapshotAnswer> snapshotChanged(
    String token,
    String? mark,
    Map<String, String> have,
  );

  /// The same, row by row: a table's rows are in blocks by their key, and
  /// only the blocks that aren't as in [have] come. [have] is what this
  /// device holds, as [RowsAnswer.tables] said it (`n` and `h` of each
  /// table; empty for everything).
  Future<RowsAnswer> snapshotRows(
    String token,
    String? mark,
    Map<String, Object?> have,
  );

  /// Applies one batch of local changes (needs an admin token):
  /// `{"deletes": {table: [keys]}, "upserts": {table: [rows]}}`.
  Future<void> push(String token, Map<String, Object?> payload);

  /// 'claimed' once an admin password exists online, else 'unclaimed'.
  Future<String> adminStatus();

  /// First admin sign-in anywhere: makes [password] the online password.
  /// Returns a token for pushing changes.
  Future<String> claim(String password);

  /// Checks [password]; returns a token for pushing changes.
  Future<String> login(String password);

  Future<void> setPassword(String token, String newPassword);

  /// Makes a one-time recovery code for a forgotten password (signed-in
  /// admins only). Only its hash is stored online; returns the code.
  Future<String> createRecoveryCode(String token);

  /// Whether a recovery code has been made (and not used yet).
  Future<bool> hasRecoveryCode(String token);

  /// Sets a new password with a recovery code; the code then stops
  /// working and every device must sign in again. Returns a token.
  Future<String> recover(String code, String newPassword);

  /// Which of the other profiles (admin_team, director, team) have a
  /// password: {"admin_team": true, ...}.
  Future<Map<String, bool>> profileStatus();

  /// When each profile's password last changed: {"director": "...", ...}.
  Future<Map<String, String>> profileVersions();

  /// Opens a profile with its password (any password for an open one).
  /// Returns the profile's token, for reading (and, for the admin team,
  /// sending changes).
  Future<String> profileLogin(String role, String password);

  /// The admin sets a profile's password; '' leaves it open.
  Future<void> setProfilePassword(String token, String role, String password);

  // ---- Personal accounts ------------------------------------------------

  /// 'empty' until the first account exists (a brand-new online database),
  /// then 'ready'.
  Future<String> usersStatus();

  /// A brand-new online database: creates the first account, an admin, and
  /// signs it in.
  Future<UserSignIn> userSetup(
    String username,
    String fullName,
    String password,
  );

  /// Signs in. Throws [CloudException] wrong_password (also for an unknown
  /// username), or why not yet: code_needed (again with [code]: of their
  /// authenticator app, or a recovery code), approval_needed (an admin has to
  /// let this device in), update_needed, outside_hours, device_refused.
  Future<UserSignIn> userLogin(
    String username,
    String password,
    bool remember, {
    String? code,
  });

  /// The signed-in user's latest details; also keeps the sign-in going
  /// (another 30 days, or a day without "Remember me"). Throws
  /// not_signed_in when it has ended, or one of [gateCodes].
  Future<AppUser> userSession(String token);

  Future<void> userLogout(String token);

  /// The user's own new password (needs the current one).
  Future<void> userChangePassword(String token, String current, String next);

  /// Admin only: every account.
  Future<List<AppUser>> adminListUsers(String token);

  /// Admin only: creates (no id; [password] is the temporary one) or
  /// changes an account.
  Future<AppUser> adminSaveUser(
    String token,
    Map<String, Object?> user, {
    String? password,
  });

  /// Admin only: a temporary password for a user who forgot theirs.
  Future<void> adminResetPassword(String token, int userId, String password);

  /// Calls one of the online database's functions with [params] and
  /// returns its JSON result (daily reports use this; they are read and
  /// written online only). Throws [CloudException] on a refusal.
  Future<Object?> callFunction(String name, Map<String, Object?> params);

  /// Calls the server function [name] (an edge function, e.g. google-drive)
  /// with [body]. JSON comes back as a map; a file as bytes. Throws
  /// [CloudException] with the function's refusal code.
  Future<Object?> callEdge(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  });

  /// A signal each time any device changes the data (no data in it: the
  /// latest is then read with [snapshot]).
  Stream<CloudChange> changes();

  /// Whether the live connection is up (true) or down (false).
  Stream<bool> connection();

  void dispose();
}

/// A good sign-in that has to do something first (docs/safer-sign-in.md):
/// give the week's code, set up an authenticator, update the app, or wait
/// for the office's hours. Changes waiting to be sent wait with it.
const gateCodes = {
  'code_needed',
  'code_setup_needed',
  'update_needed',
  'outside_hours',
};

/// A successful sign-in: the token the app reads (and writes) with, and
/// who signed in.
class UserSignIn {
  const UserSignIn(this.token, this.user);

  final String token;
  final AppUser user;
}

/// One row changed online.
class CloudChange {
  const CloudChange({
    required this.table,
    required this.deleted,
    required this.row,
  });

  /// The Inbox's bell: nothing to download, only its chats to read again.
  static const inbox = 'inbox_ping';

  /// The bell rang: [row] says by its number for what.
  CloudChange.bell(Map<String, dynamic> row)
    : this(table: inbox, deleted: false, row: Map<String, Object?>.from(row));

  /// The bell's second row: someone began or stopped writing (else there's
  /// a new message, or a chat changed).
  bool get typing => table == inbox && '${row['id']}' == '2';

  final String table;
  final bool deleted;

  /// The new row, or (for a delete) at least its primary key.
  final Map<String, Object?> row;
}

/// A refusal from the online database, with a short [code]:
/// wrong_password, not_signed_in, already_claimed, unclaimed,
/// wrong_recovery_code, password_too_short, locked, deactivated,
/// bad_username, username_taken, last_admin, own_account, same_password,
/// needs_update (the online database or this app is out of date), busy
/// (another job had what was needed; try again in a moment), the
/// report and Airtable codes listed in `SupabaseCloudApi`, or other.
class CloudException implements Exception {
  CloudException(this.code, [this.detail]);

  final String code;
  final String? detail;

  @override
  String toString() => detail == null ? code : '$code: $detail';
}

/// What [CloudApi.snapshotChanged] answers.
typedef SnapshotAnswer = ({
  Map<String, List<Map<String, Object?>>>? data,
  String? mark,
  Map<String, String> groups,
  bool empty,
});

/// What [CloudApi.snapshotRows] answers. `unchanged`: nothing did, since
/// the mark sent. Otherwise `tables` has each table that isn't as the device
/// holds it: `n`, how many blocks its rows are in (a row's block is its key
/// modulo `n`; a text key's is 0); `h`, the print of every block that has
/// rows; and `rows`, those of the blocks whose print is new to the device.
typedef RowsAnswer = ({
  bool unchanged,
  String? mark,
  bool empty,
  Map<String, Map<String, Object?>> tables,
});
