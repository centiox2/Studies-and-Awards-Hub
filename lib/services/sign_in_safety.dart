import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/cloud_sync.dart';
import 'app_info.dart';
import 'cloud/cloud_api.dart';
import 'error_reporter.dart';

/// Safer sign-in (docs/safer-sign-in.md): an admin's own authenticator, and
/// the office's rules for signing in. The server decides everything; these
/// only ask and show.

Map<String, Object?> _map(Object? v) => Map<String, Object?>.from(v! as Map);

/// The signed-in person's authenticator.
class CodeState {
  const CodeState({
    this.on = false,
    this.since,
    this.recovery = 0,
    this.needed = false,
    this.admin = false,
  });

  factory CodeState.fromJson(Map<String, Object?> m) => CodeState(
    on: m['on'] == true,
    since: DateTime.tryParse('${m['since']}')?.toLocal(),
    recovery: m['recovery'] as int? ?? 0,
    needed: m['needed'] == true,
    admin: m['admin'] == true,
  );

  final bool on;
  final DateTime? since;

  /// Recovery codes not used yet.
  final int recovery;

  /// The office needs one of every admin.
  final bool needed;

  /// Only admins have one.
  final bool admin;
}

/// A device someone signs in on, as the admins see it.
class SignInDevice {
  const SignInDevice({
    required this.id,
    required this.userId,
    required this.person,
    required this.device,
    required this.state,
    this.firstSeen,
    this.lastSeen,
  });

  factory SignInDevice.fromJson(Map<String, Object?> m) => SignInDevice(
    id: m['id']! as int,
    userId: m['user_id']! as int,
    person: '${m['name'] ?? ''}',
    device: '${m['device'] ?? ''}',
    state: '${m['state']}',
    firstSeen: DateTime.tryParse('${m['first_seen']}')?.toLocal(),
    lastSeen: DateTime.tryParse('${m['last_seen']}')?.toLocal(),
  );

  final int id;
  final int userId;
  final String person;
  final String device;

  /// approved, waiting or refused.
  final String state;
  final DateTime? firstSeen;
  final DateTime? lastSeen;

  bool get waiting => state == 'waiting';
  bool get refused => state == 'refused';
}

/// The office's rules for signing in.
class SignInRules {
  const SignInRules({
    this.minVersion = '',
    this.adminsNeedCode = false,
    this.approveDevices = false,
    this.hoursFrom,
    this.hoursTo,
    this.hoursDays = const [1, 2, 3, 4, 5, 6],
    this.ownCode = false,
    this.admins = const [],
    this.devices = const [],
  });

  factory SignInRules.fromJson(Map<String, Object?> m) => SignInRules(
    minVersion: '${m['min_version'] ?? ''}',
    adminsNeedCode: m['admins_need_code'] == true,
    approveDevices: m['approve_devices'] == true,
    hoursFrom: m['hours_from'] as String?,
    hoursTo: m['hours_to'] as String?,
    hoursDays: [for (final d in m['hours_days'] as List? ?? const []) d as int],
    ownCode: m['own_code'] == true,
    admins: [
      for (final a in m['admins'] as List? ?? const [])
        (
          id: (a as Map)['id'] as int,
          name: '${a['name']}',
          code: a['code'] == true,
        ),
    ],
    devices: [
      for (final d in m['devices'] as List? ?? const [])
        SignInDevice.fromJson(_map(d)),
    ],
  );

  /// The oldest version that may be used ("4.0.0"); '' for any.
  final String minVersion;
  final bool adminsNeedCode;
  final bool approveDevices;

  /// "08:00", office time; null: staff may come in any time.
  final String? hoursFrom;
  final String? hoursTo;

  /// 1 Monday to 7 Sunday.
  final List<int> hoursDays;

  /// The admin looking has an authenticator themself: without one they
  /// can't ask it of others.
  final bool ownCode;
  final List<({int id, String name, bool code})> admins;
  final List<SignInDevice> devices;
}

class SignInSafety {
  const SignInSafety(this._sync);

  final CloudSyncController _sync;

  Future<CodeState> codeState() async =>
      CodeState.fromJson(_map(await _sync.callAsUser('code_state')));

  /// The password again. Null when it's right, else a code.
  Future<String?> confirm(String password) async => _error(
    await _sync.callAsUserOnce('user_confirm', {'p_password': password}),
  );

  /// This week's code. Null when it's right, else a code.
  Future<String?> giveCode(String code) async =>
      _error(await _sync.callAsUserOnce('code_give', {'p_code': code}));

  /// A new secret for the authenticator app. Throws confirm_needed.
  Future<({String secret, String name})> startSetup() async {
    final m = _map(await _sync.callAsUserOnce('code_setup_start'));
    return (secret: m['secret']! as String, name: m['name']! as String);
  }

  /// Its first code: then it's on. The recovery codes, or what's wrong.
  Future<({List<String> recovery, String? error})> finishSetup(
    String code,
  ) async {
    final m = _map(
      await _sync.callAsUserOnce('code_setup_finish', {'p_code': code}),
    );
    return (recovery: _codes(m), error: m['error'] as String?);
  }

  Future<List<String>> newRecoveryCodes() async =>
      _codes(_map(await _sync.callAsUser('code_new_recovery')));

  Future<void> switchOff() => _sync.callAsUser('code_off');

  Future<void> resetFor(int user) =>
      _sync.callAsUser('admin_code_reset', {'p_user': user});

  Future<SignInRules> rules() async =>
      SignInRules.fromJson(_map(await _sync.callAsUser('admin_sign_in_rules')));

  /// Saves only what's in [change] (as the server calls it).
  Future<SignInRules> saveRules(Map<String, Object?> change) async =>
      SignInRules.fromJson(
        _map(
          await _sync.callAsUser('admin_sign_in_rules_save', {
            'p_rules': change,
          }),
        ),
      );

  Future<void> decide(int device, {required bool letIn}) =>
      _sync.callAsUser('admin_device_decide', {'p_id': device, 'p_in': letIn});

  static String? _error(Object? reply) =>
      reply is Map ? reply['error'] as String? : null;

  static List<String> _codes(Map<String, Object?> m) => [
    for (final c in m['recovery'] as List? ?? const []) '$c',
  ];

  /// What an authenticator app reads from the square.
  static String appLink(String secret, String username) => Uri(
    scheme: 'otpauth',
    host: 'totp',
    path: '/S&A Hub:$username',
    queryParameters: {
      'secret': secret,
      'issuer': 'S&A Hub',
      'algorithm': 'SHA1',
      'digits': '6',
      'period': '30',
    },
  ).toString().replaceAll('+', '%20');
}

final signInSafetyProvider = Provider<SignInSafety>(
  (ref) => SignInSafety(ref.read(cloudSyncProvider.notifier)),
);

final codeStateProvider = FutureProvider.autoDispose<CodeState>(
  (ref) => ref.read(signInSafetyProvider).codeState(),
  retry: (_, _) => null,
);

final signInRulesProvider = FutureProvider.autoDispose<SignInRules>(
  (ref) => ref.read(signInSafetyProvider).rules(),
  retry: (_, _) => null,
);

/// What's wrong, in words: for a code, the password again, and the rules.
String signInSafetyProblem(Object e) {
  ErrorReporter.shown('safer sign-in', e);
  final code = e is String
      ? e
      : e is CloudException
      ? e.code
      : null;
  return switch (code) {
    null => 'This needs the internet. Check the connection and try again.',
    'wrong_password' => 'That password isn’t right.',
    'wrong_code' =>
      'That code isn’t right. Each one works once, for half a minute.',
    'code_locked' => 'Too many wrong codes. Wait 15 minutes and try again.',
    'address_locked' =>
      'Too many wrong passwords from this network. Wait 15 minutes.',
    'confirm_needed' ||
    'not_confirmed' => 'Nothing was changed: it needs your password.',
    'need_own_code' => 'Set up your own authenticator first.',
    'version_too_new' =>
      'You use ${AppInfo.version} yourself: it can’t be newer than that.',
    'code_in_use' => 'The rules for signing in need it. Change those first.',
    'own_account' => 'That’s the one you’re using.',
    'needs_update' =>
      'The online database needs an update for this. Ask the admin to '
          'apply it.',
    'not_signed_in' => 'Your sign-in has ended. Sign out and in again.',
    _ => 'That didn’t work. Try again in a minute.',
  };
}
