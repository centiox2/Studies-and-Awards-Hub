import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_fake.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:excel/excel.dart';
import 'package:client_tracker/app.dart';
import 'package:client_tracker/models/account_role.dart';
import 'package:client_tracker/services/daily_report_export.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_visibility.dart';
import 'package:client_tracker/services/desktop_alerts.dart';
import 'package:client_tracker/services/phone_alerts.dart';
import 'package:client_tracker/services/push_setup.dart';
import 'package:client_tracker/services/ai_summary_service.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/screens/daily_reports/report_ui.dart'
    show dueTimeText;
import 'package:client_tracker/database/database.dart';
import 'package:client_tracker/repositories/application_repository.dart';
import 'package:client_tracker/repositories/auth_repository.dart';
import 'package:client_tracker/repositories/client_count_repository.dart';
import 'package:client_tracker/repositories/revenue_repository.dart';
import 'package:client_tracker/repositories/staff_repository.dart';
import 'package:client_tracker/repositories/time_off_repository.dart';
import 'package:client_tracker/repositories/week_repository.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/cloud/supabase_cloud_api.dart';
import 'package:client_tracker/services/cloud/sync_engine.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:client_tracker/state/cloud_sync.dart';

import 'print_fonts_files.dart';
import 'rows_fake.dart';
import 'test_helpers.dart';

import 'package:client_tracker/models/dates.dart';

/// An in-memory stand-in for the Supabase functions (same rules: anyone
/// reads, a token is needed to write, the first password claims).
class FakeCloud implements CloudApi {
  final tables = <String, Map<String, Map<String, Object?>>>{
    for (final t in AppDatabase.syncedTables.keys) t: {},
  };
  String? password;
  final tokens = <String>{};
  bool offline = false;

  /// What every push is answered with (the server in trouble); null: works.
  CloudException? failPushes;
  final _changes = StreamController<CloudChange>.broadcast();
  final _connection = StreamController<bool>.broadcast();

  /// Every change applied, as live updates other devices would receive.
  final emitted = <CloudChange>[];

  /// What team_activity answers with.
  final teamEvents = <Map<String, Object?>>[];

  void _online() {
    // What a lost connection looks like to the app.
    if (offline) throw const SocketException('offline');
  }

  String? recoveryCode;

  /// Passwords of the other profiles (missing = open).
  final profilePasswords = <String, String>{};
  final teamTokens = <String>{};

  @override
  Future<Map<String, bool>> profileStatus() async {
    _online();
    return {
      for (final r in ['admin_team', 'director', 'team'])
        r: profilePasswords.containsKey(r),
    };
  }

  /// Bumped whenever a profile's password changes.
  final profileVersionNumbers = <String, int>{};

  @override
  Future<Map<String, String>> profileVersions() async {
    _online();
    return {
      for (final r in ['admin_team', 'director', 'team'])
        r: 'v${profileVersionNumbers[r] ?? 0}',
    };
  }

  @override
  Future<String> profileLogin(String role, String p) async {
    _online();
    final want = profilePasswords[role];
    if (want != null && want != p) throw CloudException('wrong_password');
    if (role != 'admin_team') {
      final t = '$role-${viewTokens.length}';
      viewTokens[t] = role;
      return t;
    }
    final t = 'team-${teamTokens.length}';
    teamTokens.add(t);
    return t;
  }

  @override
  Future<void> setProfilePassword(String token, String role, String p) async {
    _online();
    if (!tokens.contains(token)) throw CloudException('not_signed_in');
    if (p.isEmpty) {
      profilePasswords.remove(role);
    } else {
      profilePasswords[role] = p;
    }
    profileVersionNumbers[role] = (profileVersionNumbers[role] ?? 0) + 1;
    if (role == 'admin_team') teamTokens.clear();
  }

  @override
  Future<String> createRecoveryCode(String token) async {
    _online();
    if (!tokens.contains(token)) throw CloudException('not_signed_in');
    return recoveryCode = 'ABCD-EFGH-JKLM-NPQR';
  }

  @override
  Future<bool> hasRecoveryCode(String token) async {
    _online();
    if (!tokens.contains(token)) throw CloudException('not_signed_in');
    return recoveryCode != null;
  }

  @override
  Future<String> recover(String code, String newPassword) async {
    _online();
    final given = code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    if (recoveryCode == null || given != recoveryCode!.replaceAll('-', '')) {
      throw CloudException('wrong_recovery_code');
    }
    password = newPassword;
    recoveryCode = null;
    tokens.clear();
    final t = 'token-${DateTime.now().microsecondsSinceEpoch}';
    tokens.add(t);
    return t;
  }

  /// Tokens of the view-only profiles: token -> role.
  final viewTokens = <String, String>{};

  /// What each read was made as, newest last.
  final reads = <String>[];

  /// Runs while a read is on its way (to test edits made meanwhile).
  void Function()? duringRead;

  /// Runs while a push is on its way (to test edits made meanwhile).
  void Function()? duringPush;

  /// When set, the online "last changed" mark (sync_ping's): a device
  /// sending the same mark gets "nothing new" instead of the rows.
  String? markNow;

  /// The groups each download left out (held unchanged on the device).
  final skippedGroups = <List<String>>[];

  /// An online database from before sync_read_rows.
  bool older = false;

  /// How many rows each download by the row brought, newest last.
  final rowsSent = <int>[];

  @override
  Future<RowsAnswer> snapshotRows(
    String token,
    String? mark,
    Map<String, Object?> have,
  ) async {
    _online();
    if (older) throw CloudException('needs_update');
    if (markNow != null && mark == markNow) {
      calls.add('unchanged');
      return (
        unchanged: true,
        mark: markNow,
        empty: false,
        tables: const <String, Map<String, Object?>>{},
      );
    }
    final all = await snapshot(token);
    final changed = (jsonDecode(
      jsonEncode(changedRows(all, AppDatabase.syncedTables, have)),
    ) as Map).cast<String, Map<String, Object?>>();
    rowsSent.add(
      changed.values.fold(0, (n, t) => n + (t['rows']! as List).length),
    );
    return (
      unchanged: false,
      mark: markNow,
      empty: all.values.every((rows) => rows.isEmpty),
      tables: changed,
    );
  }

  @override
  Future<SnapshotAnswer> snapshotChanged(
    String token,
    String? mark,
    Map<String, String> have,
  ) async {
    if (markNow != null && mark == markNow) {
      _online();
      calls.add('unchanged');
      return (data: null, mark: markNow, groups: have, empty: false);
    }
    final all = await snapshot(token);
    final groups = {
      for (final MapEntry(:key, :value) in AppDatabase.syncGroups.entries)
        key: jsonEncode({for (final t in value) t: all[t] ?? []}).hashCode
            .toString(),
    };
    final skipped = [
      for (final g in groups.keys)
        if (have[g] == groups[g]) g,
    ];
    skippedGroups.add(skipped);
    return (
      data: {
        for (final MapEntry(:key, :value) in AppDatabase.syncGroups.entries)
          if (!skipped.contains(key))
            for (final t in value)
              if (all.containsKey(t)) t: all[t]!,
      },
      mark: markNow,
      groups: groups,
      empty: all.values.every((rows) => rows.isEmpty),
    );
  }

  @override
  Future<Map<String, List<Map<String, Object?>>>> snapshot(String token) async {
    _online();
    calls.add('snapshot');
    duringRead?.call();
    final role = tokens.contains(token)
        ? 'admin'
        : teamTokens.contains(token)
        ? 'admin_team'
        : viewTokens[token] ?? _userRole(token);
    if (role == null) throw CloudException('not_signed_in');
    reads.add(role);
    final money = role == 'admin' || role == 'director';
    return {
      for (final MapEntry(:key, :value) in tables.entries)
        key: money || !key.startsWith('revenue')
            ? [for (final r in value.values) Map.of(r)]
            : [],
    };
  }

  /// Rows the online database refuses (a bad row, a rule it breaks).
  bool Function(String table, Map<String, Object?> row)? refuseRow;
  int pushes = 0;

  @override
  Future<void> push(String token, Map<String, Object?> payload) async {
    _online();
    pushes++;
    if (failPushes case final e?) throw e;
    final during = duringPush;
    duringPush = null;
    during?.call();
    final userRole = _userRole(token);
    final team = teamTokens.contains(token) || userRole == 'admin_team';
    if (!tokens.contains(token) && !team && userRole != 'admin') {
      throw CloudException('not_signed_in');
    }
    final deletes = (payload['deletes'] as Map? ?? {}).cast<String, List>();
    final upserts = (payload['upserts'] as Map? ?? {}).cast<String, List>();
    if (refuseRow case final refuse?) {
      for (final MapEntry(key: t, value: rows) in upserts.entries) {
        if (rows.any((r) => refuse(t, (r as Map).cast<String, Object?>()))) {
          throw CloudException('bad_request');
        }
      }
    }
    if (team &&
        [
          'revenue_entries',
          'revenue_changes',
        ].any((t) => (deletes[t] ?? upserts[t] ?? const []).isNotEmpty)) {
      throw CloudException('not_allowed');
    }
    for (final MapEntry(key: t, value: keys) in deletes.entries) {
      final pk = AppDatabase.syncedTables[t]!;
      for (final k in keys) {
        tables[t]!.remove('$k');
        final c = CloudChange(table: t, deleted: true, row: {pk: k});
        emitted.add(c);
        _changes.add(c);
      }
    }
    for (final t in AppDatabase.syncedTables.keys) {
      final pk = AppDatabase.syncedTables[t]!;
      for (final row in upserts[t] ?? const []) {
        final r = Map<String, Object?>.from(row as Map);
        tables[t]!['${r[pk]}'] = r;
        final c = CloudChange(table: t, deleted: false, row: r);
        emitted.add(c);
        _changes.add(c);
      }
    }
  }

  @override
  Future<String> adminStatus() async {
    _online();
    return password == null ? 'unclaimed' : 'claimed';
  }

  @override
  Future<String> claim(String p) async {
    _online();
    if (password != null) throw CloudException('already_claimed');
    password = p;
    return _token();
  }

  @override
  Future<String> login(String p) async {
    _online();
    if (p != password) throw CloudException('wrong_password');
    return _token();
  }

  String _token() {
    final t = 'token-${tokens.length}';
    tokens.add(t);
    return t;
  }

  @override
  Future<void> setPassword(String token, String p) async {
    if (!tokens.contains(token)) throw CloudException('not_signed_in');
    password = p;
  }

  // ---- Personal accounts (same rules as the database functions) --------

  final users = <int, AppUser>{};
  final userPasswords = <int, String>{};
  final failed = <int, int>{};

  /// Signed-in tokens: token -> user id.
  final userTokens = <String, int>{};
  final logins = <String>[];

  AppUser addUser(
    String username,
    String password, {
    UserRole role = UserRole.team,
    String? name,
    bool mustChange = false,
    bool active = true,
    int? departmentId,
    ReportAccess reportAccess = ReportAccess.employee,
  }) {
    final id = users.length + 1;
    final user = AppUser(
      id: id,
      username: username,
      fullName: name ?? username,
      role: role,
      mustChange: mustChange,
      active: active,
      departmentId: departmentId,
      reportAccess: reportAccess,
    );
    users[id] = user;
    userPasswords[id] = password;
    return user;
  }

  /// [u] in department [dept], with [access].
  AppUser _withDept(AppUser u, int? dept, ReportAccess access) => AppUser(
    id: u.id,
    username: u.username,
    fullName: u.fullName,
    role: u.role,
    staffId: u.staffId,
    active: u.active,
    mustChange: u.mustChange,
    departmentId: dept,
    reportAccess: access,
    pages: u.pages,
  );

  String? _userRole(String token) {
    final id = userTokens[token];
    final user = id == null ? null : users[id];
    return user == null || !user.active ? null : user.role.serverName;
  }

  int _tokenUser(String token) {
    final id = userTokens[token];
    if (id == null || !(users[id]?.active ?? false)) {
      throw CloudException('not_signed_in');
    }
    return id;
  }

  UserSignIn _newSignIn(int id) {
    final t = 'user-$id-${userTokens.length}';
    userTokens[t] = id;
    return UserSignIn(t, users[id]!);
  }

  void _signOutEverywhere(int id, {String? except}) =>
      userTokens.removeWhere((t, u) => u == id && t != except);

  /// Named roles, as the server keeps them (three to start with).
  final roles = <int, AccountRole>{
    1: const AccountRole(
      id: 1,
      name: 'Operations manager',
      base: UserRole.team,
      reportAccess: ReportAccess.manager,
      cards: {'department'},
    ),
    2: const AccountRole(
      id: 2,
      name: 'Department head',
      base: UserRole.team,
      reportAccess: ReportAccess.head,
      cards: {'department'},
    ),
    3: const AccountRole(
      id: 3,
      name: 'Data entry',
      base: UserRole.adminTeam,
      pages: {
        'home',
        'dailyReports',
        'todo',
        'week',
        'applications',
        'students',
      },
    ),
  };

  Map<String, Object?> _roleJson(AccountRole r) => {
    ...r.toJson(),
    'members': users.values.where((u) => u.roleId == r.id).length,
  };

  /// As private.apply_role: the role's settings for [ids].
  void _applyRole(String token, AccountRole r, Iterable<int> ids) {
    final me = userTokens[token];
    if (ids.contains(me) && r.base != UserRole.admin) {
      throw CloudException('own_account');
    }
    for (final id in ids) {
      final u = users[id]!;
      users[id] = AppUser.fromJson({
        ...u.toJson(),
        'role': r.base.serverName,
        'report_access': r.reportAccess.code,
        'pages': r.pages?.toList(),
        'cards': r.cards.toList(),
        'blocked': r.blocked.toList(),
        'role_id': r.id,
      });
      if (u.role != r.base) _signOutEverywhere(id);
    }
  }

  void _needAdmin(String token) {
    if (_userRole(token) != 'admin' && !tokens.contains(token)) {
      throw CloudException('not_signed_in');
    }
  }

  @override
  Future<String> usersStatus() async {
    _online();
    calls.add('users_status');
    return users.isEmpty ? 'empty' : 'ready';
  }

  @override
  Future<UserSignIn> userSetup(String username, String name, String p) async {
    _online();
    if (users.isNotEmpty) throw CloudException('already_claimed');
    if (p.length < 8) throw CloudException('password_too_short');
    final u = addUser(username, p, role: UserRole.admin, name: name);
    return _newSignIn(u.id);
  }

  /// The next sign-in fails with this code (once).
  String? failNextLogin;

  /// When set, sign-ins wait for it (a slow connection).
  Completer<void>? loginGate;

  @override
  Future<UserSignIn> userLogin(
    String username,
    String p,
    bool remember, {
    String? code,
  }) async {
    _online();
    if (loginGate case final gate? when !gate.isCompleted) await gate.future;
    if (failNextLogin case final code?) {
      failNextLogin = null;
      throw CloudException(code);
    }
    logins.add(username);
    final user = users.values.where((u) => u.username == username).firstOrNull;
    if (user == null) throw CloudException('wrong_password');
    if ((failed[user.id] ?? 0) >= 5) throw CloudException('locked');
    if (userPasswords[user.id] != p) {
      failed[user.id] = (failed[user.id] ?? 0) + 1;
      throw CloudException(failed[user.id]! >= 5 ? 'locked' : 'wrong_password');
    }
    if (!user.active) throw CloudException('deactivated');
    failed[user.id] = 0;
    users[user.id] = user.copyWith(lastSignIn: DateTime.now());
    return _newSignIn(user.id);
  }

  @override
  Future<AppUser> userSession(String token) async {
    _online();
    calls.add('user_session');
    // A new copy each time, as from the real server.
    return AppUser.fromJson(users[_tokenUser(token)]!.toJson());
  }

  @override
  Future<void> userLogout(String token) async {
    _online();
    userTokens.remove(token);
  }

  @override
  Future<void> userChangePassword(String token, String cur, String n) async {
    _online();
    final id = _tokenUser(token);
    if (n.length < 8) throw CloudException('password_too_short');
    if (userPasswords[id] != cur) throw CloudException('wrong_password');
    if (n == cur) throw CloudException('same_password');
    userPasswords[id] = n;
    final u = users[id]!;
    users[id] = AppUser(
      id: id,
      username: u.username,
      fullName: u.fullName,
      role: u.role,
      staffId: u.staffId,
      active: u.active,
    );
    _signOutEverywhere(id, except: token);
  }

  @override
  Future<List<AppUser>> adminListUsers(String token) async {
    _online();
    _needAdmin(token);
    return users.values.toList();
  }

  @override
  Future<AppUser> adminSaveUser(
    String token,
    Map<String, Object?> user, {
    String? password,
  }) async {
    _online();
    _needAdmin(token);
    final username = user['username'] as String;
    final id = user['id'] as int?;
    if (!AppUser.usernamePattern.hasMatch(username)) {
      throw CloudException('bad_username');
    }
    if (users.values.any((u) => u.username == username && u.id != id)) {
      throw CloudException('username_taken');
    }
    final role = UserRole.fromServerName(user['role'] as String);
    if (id == null) {
      if ((password ?? '').length < 8) {
        throw CloudException('password_too_short');
      }
      return addUser(
        username,
        password!,
        role: role,
        name: user['full_name'] as String,
        mustChange: true,
      );
    }
    final before = users[id]!;
    final active = user['active'] as bool? ?? true;
    if (userTokens[token] == id && (!active || role != UserRole.admin)) {
      throw CloudException('own_account');
    }
    users[id] = AppUser(
      id: id,
      username: username,
      fullName: user['full_name'] as String,
      role: role,
      staffId: user['staff_id'] as int?,
      active: active,
      mustChange: before.mustChange,
      departmentId: user['department_id'] as int?,
      reportAccess: ReportAccess.fromCode(user['report_access'] as String?),
      pages: before.pages,
      cards: before.cards,
      roleId: before.roleId,
    );
    if (before.role != role || (before.active && !active)) {
      _signOutEverywhere(id);
    }
    return users[id]!;
  }

  @override
  Future<void> adminResetPassword(String token, int id, String p) async {
    _online();
    _needAdmin(token);
    if (p.length < 8) throw CloudException('password_too_short');
    userPasswords[id] = p;
    failed[id] = 0;
    final u = users[id]!;
    users[id] = AppUser(
      id: id,
      username: u.username,
      fullName: u.fullName,
      role: u.role,
      staffId: u.staffId,
      active: u.active,
      mustChange: true,
    );
    _signOutEverywhere(id);
  }

  // ---- Daily reports (same rules as the database functions) -------------

  DateTime reportsToday = DateTime(2026, 11, 9);
  final departments = <Map<String, Object?>>[
    {
      'id': 1,
      'name': 'Admissions & Applications',
      'outputs': [
        {'key': 'applications_submitted', 'label': 'Applications submitted'},
        {'key': 'coes_issued', 'label': 'COEs issued'},
      ],
      'active': true,
      'position': 1,
    },
    {
      'id': 2,
      'name': 'Visa Processing & Documentation',
      'outputs': [
        {'key': 'visa_lodgements', 'label': 'Visa lodgements'},
      ],
      'active': true,
      'position': 2,
    },
  ];
  final reports = <int, Map<String, Object?>>{};
  final reportChanges = <Map<String, Object?>>[];
  final calls = <String>[];
  final notifications = <Map<String, Object?>>[];

  /// People off today in the Tracker (private.off_today online).
  final offToday = <int>{};

  /// Phones registered for instant notifications (token → account), and
  /// whether sending works.
  final pushDevices = <String, int>{};
  bool pushReady = false;
  int _nextReport = 100;
  int _tick = 0;

  /// A moment on [reportsToday]; each call a minute later, so orderings by
  /// time are stable.
  String _now() => DateTime.utc(
    reportsToday.year,
    reportsToday.month,
    reportsToday.day,
    8,
  ).add(Duration(minutes: _tick++)).toIso8601String();

  String _scope(int uid) {
    final u = users[uid]!;
    if (u.role == UserRole.admin ||
        u.role == UserRole.director ||
        u.reportAccess == ReportAccess.manager) {
      return 'all';
    }
    if (u.reportAccess == ReportAccess.head && u.departmentId != null) {
      return 'department';
    }
    return 'own';
  }

  bool _canSee(int uid, int owner, int? dept) => switch (_scope(uid)) {
    'all' => true,
    'department' => owner == uid || dept == users[uid]!.departmentId,
    _ => owner == uid,
  };

  bool _canSeeTask(int uid, Map<String, Object?> r) =>
      r['user_id'] == uid ||
      r['assigned_by'] == uid ||
      _canSee(uid, r['user_id'] as int, r['department_id'] as int?);

  bool _canReview(int uid, Map<String, Object?> r) {
    if (r['user_id'] == uid) return false;
    if (r['assigned_by'] == uid) return true;
    return switch (_scope(uid)) {
      'all' => true,
      'department' => r['department_id'] == users[uid]!.departmentId,
      _ => false,
    };
  }

  String _day(DateTime d) => dateKey(d);

  final comments = <Map<String, Object?>>[];

  /// Files attached to tasks (their contents base64, as sent).
  final files = <Map<String, Object?>>[];
  var _nextFile = 1;

  /// An older database with no files yet: the functions aren't there.
  bool noFiles = false;

  /// Personal to-do items per person (as the server's todo_items), and
  /// each department's shared list.
  final todos = <int, Map<int, Map<String, Object?>>>{};
  final teamTodos = <int, Map<int, Map<String, Object?>>>{};

  void _notify(Object? user, String kind, int? rid, int? actor, String body) {
    if (user == null || user == actor) return;
    notifications.add({
      'id': notifications.length + 1,
      'user_id': user,
      'kind': kind,
      'report_id': rid,
      'actor_id': actor,
      'body': body,
      'created_at': _now(),
      'read': false,
    });
  }

  void _comment(int rid, int uid, String kind, String body) => comments.add({
    'id': comments.length + 1,
    'report_id': rid,
    'user_id': uid,
    'user_name': users[uid]!.fullName,
    'kind': kind,
    'body': body,
    'created_at': _now(),
  });

  /// Who reviews a task, as the server works it out: whoever gave it,
  /// else the head of the department.
  int? _reviewerFor(int owner, int? assigned) {
    if (assigned != null && assigned != owner) return assigned;
    final dept = users[owner]?.departmentId;
    if (dept == null) return null;
    for (final u in users.values) {
      if (u.active &&
          u.id != owner &&
          u.departmentId == dept &&
          u.reportAccess == ReportAccess.head) {
        return u.id;
      }
    }
    return null;
  }

  Map<String, Object?> _reportJson(Map<String, Object?> r) => {
    ...r,
    'reviewer_id': _reviewerFor(r['user_id']! as int, r['assigned_by'] as int?),
    'reviewer_name':
        users[_reviewerFor(r['user_id']! as int, r['assigned_by'] as int?)]
            ?.fullName,
    'user_name': users[r['user_id']]!.fullName,
    'assigned_by_name': users[r['assigned_by']]?.fullName,
    'reviewed_by_name': users[r['reviewed_by']]?.fullName,
    'comment_count': comments
        .where((c) => c['report_id'] == r['id'] && c['kind'] == 'comment')
        .length,
    'file_count': files.where((f) => f['report_id'] == r['id']).length,
    'last_review_note': comments
        .where(
          (c) =>
              c['report_id'] == r['id'] &&
              (c['kind'] == 'returned' || c['kind'] == 'approved'),
        )
        .lastOrNull?['body'],
    'department_name': departments
        .where((d) => d['id'] == r['department_id'])
        .firstOrNull?['name'],
  };

  /// A due time as the server keeps it ("09:30:00"): what was sent, or
  /// [before]'s when none was.
  /// report_checklist and report_save's checklist, made safe as online.
  List<Object?> _cleanChecklist(Object? items) => [
    for (final (n, i) in ((items as List?) ?? const []).indexed)
      if (n < 50 && i is Map && '${i['text'] ?? ''}'.trim().isNotEmpty)
        {
          'id': '${i['id'] ?? 'x$n'}',
          'text': '${i['text']}'.trim(),
          'done': i['done'] == true,
        },
  ];

  /// How often report_checklist was called; each report_reorder's ids.
  int checklistCalls = 0;
  final reorders = <List<int>>[];

  /// What report_week_summary answers, and the week it was asked for.
  List<Map<String, Object?>> weekSummary = [];
  String? weekSummaryFrom;

  String? _dueTime(Map<String, Object?> r, Map<String, Object?>? before) {
    if (!r.containsKey('due_time')) return before?['due_time'] as String?;
    final s = r['due_time'] as String?;
    if (s == null || s.isEmpty) return null;
    return s.length == 5 ? '$s:00' : s;
  }

  bool _isOpen(Map<String, Object?> r) =>
      r['status'] != 'done' || r['review'] == 'returned';

  bool _between(Object? day, String from, String to) =>
      day is String && day.compareTo(from) >= 0 && day.compareTo(to) <= 0;

  /// Server functions (google-drive): what tests set, else a refusal.
  Future<Object?> Function(String name, Map<String, Object?> body)? onEdge;

  @override
  Future<Object?> callEdge(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    _online();
    calls.add('$name:${body['action']}');
    final handler = onEdge;
    if (handler == null) throw CloudException('drive_not_connected');
    return handler(name, body);
  }

  @override
  Future<Object?> callFunction(String name, Map<String, Object?> p) async {
    _online();
    calls.add(name);
    final uid = _tokenUser(p['p_token'] as String);
    final me = users[uid]!;
    final today = reportsToday;
    final t = _day(today);
    List<Map<String, Object?>> visible() => [
      for (final r in reports.values)
        if (_canSeeTask(uid, r)) r,
    ];
    Future<Object?> again(String fn, [Map<String, Object?> more = const {}]) =>
        callFunction(fn, {'p_token': p['p_token'], ...more});
    final teamId = me.departmentId;
    List<Map<String, Object?>> rows(Map<int, Map<String, Object?>> m) => [
      for (final id in (m.keys.toList()..sort()))
        if (m[id]!['deleted'] != true)
          {
            ...m[id]!,
            if (m[id]!['sent_id'] != null &&
                reports[m[id]!['sent_id']] != null) ...{
              'report_review': reports[m[id]!['sent_id']]!['review'],
              'report_status': reports[m[id]!['sent_id']]!['status'],
            },
          }..remove('deleted'),
    ];
    void upsert(Map<int, Map<String, Object?>> into, Map<String, Object?> i) {
      final id = (i['id'] as num).toInt();
      final old = into[id];
      final at = i['changed_at'] as String;
      if (old != null && at.compareTo(old['changed_at'] as String) < 0) {
        return;
      }
      into[id] = {
        ...i,
        'sent_id': i['sent_id'] ?? old?['sent_id'],
        if (i['team'] == true) 'changed_by_name': me.fullName,
      };
    }

    switch (name) {
      case 'ai_summary_access':
        return me.role == UserRole.admin;
      case 'todo_sync':
        final mine = todos.putIfAbsent(uid, () => {});
        final shared = teamId == null
            ? null
            : teamTodos.putIfAbsent(teamId, () => {});
        for (final i in (p['p_items'] as List? ?? const []).cast<Map>()) {
          final item = i.cast<String, Object?>();
          if (item['team'] == true) {
            // As on the server: only for the team the change was made for.
            if (shared != null && item['dept'] == teamId) upsert(shared, item);
          } else {
            upsert(mine, item);
          }
        }
        // Sent and finished in Daily reports: ticked here too.
        for (final t in mine.values) {
          final r = reports[t['sent_id']];
          final x = (t['extra'] as Map?)?.cast<String, Object?>() ?? {};
          if (t['done'] != true &&
              r != null &&
              r['status'] == 'done' &&
              x['auto_ticked'] != true) {
            t['done'] = true;
            t['done_at'] = DateTime.now().toUtc().toIso8601String();
            t['extra'] = {...x, 'auto_ticked': true};
            t['changed_at'] = DateTime.now().toUtc().toIso8601String();
          }
        }
        return {
          'items': rows(mine),
          'team': shared == null
              ? null
              : {
                  'id': teamId,
                  'name': departments.firstWhere(
                    (d) => d['id'] == teamId,
                  )['name'],
                  'items': [
                    for (final r in rows(shared)) {...r, 'dept': teamId},
                  ],
                },
        };
      case 'todo_people':
        return [
          for (final u in users.values)
            if (u.id != uid && u.active)
              {'id': u.id, 'name': u.fullName, 'department': null},
        ];
      case 'todo_give':
        final to = (p['p_user'] as num).toInt();
        final item = (p['p_item'] as Map).cast<String, Object?>();
        final id = DateTime.now().microsecondsSinceEpoch;
        todos.putIfAbsent(to, () => {})[id] = {
          'id': id,
          'title': item['title'],
          'done': false,
          'changed_at': DateTime.now().toUtc().toIso8601String(),
          'extra': {
            for (final e in item.entries)
              if (e.key != 'title') e.key: e.value,
            'from': {'id': uid, 'name': me.fullName},
            'new': true,
          },
        };
        return null;
      case 'report_start':
        // As the server: everything the page opens with, in one call.
        return {
          'meta': await again('reports_meta'),
          'badge': await again('report_badge'),
          'tasks': await again('report_list', {
            'p_filter': {'user_id': uid, 'open_only': true},
          }),
          'submissions': await again('report_list', {
            'p_filter': {
              'user_id': uid,
              'reviews': ['submitted', 'approved'],
              'from': _day(today.subtract(const Duration(days: 60))),
            },
          }),
        };
      case 'reports_meta':
        final scope = _scope(uid);
        return {
          'today': t,
          'now': '${t}T09:00:00',
          'me': {...me.toJson(), 'scope': scope, 'can_assign': scope != 'own'},
          'departments': departments,
          'people': [
            for (final u in users.values)
              if (scope != 'own' || u.id == uid)
                {
                  'id': u.id,
                  'full_name': u.fullName,
                  'department_id': u.departmentId,
                  'active': u.active,
                },
          ],
          'heads': [
            for (final u in users.values)
              if (u.active &&
                  u.departmentId != null &&
                  u.reportAccess == ReportAccess.head)
                {'id': u.id, 'department_id': u.departmentId},
          ],
          'mentionable': [
            for (final u in users.values)
              if (u.active && u.id != uid)
                {'id': u.id, 'full_name': u.fullName, 'username': u.username},
          ],
        };
      case 'push_register':
        pushDevices[p['p_fcm_token']! as String] = uid;
        return {'ready': pushReady};
      case 'push_unregister':
        pushDevices.remove(p['p_fcm_token']);
        return null;
      case 'report_badge':
        return {
          'unread': notifications
              .where((n) => n['user_id'] == uid && n['read'] != true)
              .length,
          'to_review': reports.values
              .where((r) => r['review'] == 'submitted' && _canReview(uid, r))
              .length,
          'submitted_today': reports.values.any(
            (r) => r['user_id'] == uid && r['report_date'] == t,
          ),
          'needs_report': me.departmentId != null,
        };
      case 'report_notifications':
        return [
          for (final n in notifications.reversed)
            if (n['user_id'] == uid)
              {
                ...n,
                'actor_name': users[n['actor_id']]?.fullName,
                'task': reports[n['report_id']]?['description'],
                'urgency': reports[n['report_id']]?['urgency'],
                'report':
                    reports[n['report_id']] == null ||
                        !_canSeeTask(uid, reports[n['report_id']]!)
                    ? null
                    : _reportJson(reports[n['report_id']]!),
              },
        ];
      case 'report_notifications_read':
        final ids = (p['p_ids'] as List?)?.cast<int>();
        for (final n in notifications) {
          if (n['user_id'] == uid && (ids == null || ids.contains(n['id']))) {
            n['read'] = true;
          }
        }
        return null;
      case 'report_list':
        final f = (p['p_filter'] as Map).cast<String, Object?>();
        final search = (f['search'] as String?)?.trim().toLowerCase();
        final searchId = search == null
            ? null
            : int.tryParse(search.replaceFirst('#', ''));
        final rows = visible().where((r) {
          final d = r['report_date'] as String?;
          bool on(String key, bool Function(String) test) =>
              f[key] == null || (d != null && test(f[key] as String));
          return on('from', (v) => d!.compareTo(v) >= 0) &&
              on('to', (v) => d!.compareTo(v) <= 0) &&
              (f['user_id'] == null || r['user_id'] == f['user_id']) &&
              (f['department_id'] == null ||
                  r['department_id'] == f['department_id']) &&
              (f['statuses'] == null ||
                  (f['statuses'] as List).contains(r['status'])) &&
              (f['reviews'] == null ||
                  (f['reviews'] as List).contains(r['review'])) &&
              (f['urgency'] == null || r['urgency'] == f['urgency']) &&
              (f['open_only'] != true || _isOpen(r)) &&
              (f['overdue_only'] != true ||
                  (r['status'] != 'done' &&
                      r['due_date'] != null &&
                      (r['due_date'] as String).compareTo(t) < 0)) &&
              (f['assigned_by_me'] != true || r['assigned_by'] == uid) &&
              (f['to_review'] != true ||
                  (r['review'] == 'submitted' && _canReview(uid, r))) &&
              (f['reviewed_by_me'] != true || r['reviewed_by'] == uid) &&
              (search == null ||
                  r['id'] == searchId ||
                  [
                    r['description'],
                    r['details'],
                    r['reference'],
                    r['blocker'],
                    users[r['user_id']]?.fullName,
                    users[r['assigned_by']]?.fullName,
                    departments.firstWhere(
                      (x) => x['id'] == r['department_id'],
                    )['name'],
                  ].join(' ').toLowerCase().contains(search));
        }).toList();
        String when(Map<String, Object?> r) =>
            (r['submitted_at'] ?? r['updated_at']) as String;
        rows.sort((a, b) {
          final c = when(b).compareTo(when(a));
          return c != 0 ? c : (b['id'] as int).compareTo(a['id'] as int);
        });
        final limit = f['limit'] as int?;
        final after = rows.skip(f['offset'] as int? ?? 0);
        return [
          for (final r in limit == null ? after : after.take(limit))
            _reportJson(r),
        ];
      case 'report_summary':
        final from = p['p_from'] as String;
        final to = p['p_to'] as String;
        final deptFilter = p['p_department'] as int?;
        final userFilter = p['p_user'] as int?;
        bool scoped(Map<String, Object?> r) =>
            (deptFilter == null || r['department_id'] == deptFilter) &&
            (userFilter == null || r['user_id'] == userFilter);
        final inView = visible().where(scoped).toList();
        final inRange = inView
            .where((r) => _between(r['report_date'], from, to))
            .toList();
        final status = <String, int>{};
        for (final r in inView) {
          if (r['status'] != 'done' || _between(r['report_date'], from, to)) {
            status['${r['status']}'] = (status['${r['status']}'] ?? 0) + 1;
          }
        }
        final review = <String, int>{};
        for (final r in inRange) {
          review['${r['review']}'] = (review['${r['review']}'] ?? 0) + 1;
        }
        final scope = _scope(uid);
        return {
          'from': from,
          'to': to,
          'today': t,
          'working_days': 1,
          'status': status,
          'review': review,
          'departments': [
            for (final d in departments)
              if ((deptFilter == null || d['id'] == deptFilter) &&
                  (scope == 'all' || d['id'] == me.departmentId))
                () {
                  final all = inView.where(
                    (r) => r['department_id'] == d['id'],
                  );
                  final rs = inRange.where(
                    (r) => r['department_id'] == d['id'],
                  );
                  final outputs = <String, int>{};
                  for (final r in rs) {
                    (r['outputs'] as Map).forEach(
                      (k, v) =>
                          outputs['$k'] = (outputs['$k'] ?? 0) + (v as int),
                    );
                  }
                  return {
                    'id': d['id'],
                    'name': d['name'],
                    'activities': rs.length,
                    'completed': rs
                        .where((r) => r['review'] == 'approved')
                        .length,
                    'open': all.where((r) => r['status'] != 'done').length,
                    'blocked': all
                        .where((r) => r['status'] == 'blocked')
                        .length,
                    'awaiting': all
                        .where((r) => r['review'] == 'submitted')
                        .length,
                    'people': rs.map((r) => r['user_id']).toSet().length,
                    'outputs': outputs,
                  };
                }(),
          ],
          'compliance': [
            for (final u in users.values)
              if (u.active &&
                  u.departmentId != null &&
                  (userFilter == null || u.id == userFilter) &&
                  (deptFilter == null || u.departmentId == deptFilter) &&
                  (scope == 'all' ||
                      u.id == uid ||
                      (scope == 'department' &&
                          u.departmentId == me.departmentId)))
                {
                  'id': u.id,
                  'full_name': u.fullName,
                  'department_id': u.departmentId,
                  'department_name': departments.firstWhere(
                    (d) => d['id'] == u.departmentId,
                  )['name'],
                  'days_submitted': reports.values
                      .where(
                        (r) =>
                            r['user_id'] == u.id &&
                            _between(r['report_date'], from, to),
                      )
                      .map((r) => r['report_date'])
                      .toSet()
                      .length,
                  'entries': reports.values
                      .where(
                        (r) =>
                            r['user_id'] == u.id &&
                            _between(r['report_date'], from, to),
                      )
                      .length,
                  'open': reports.values
                      .where(
                        (r) => r['user_id'] == u.id && r['status'] != 'done',
                      )
                      .length,
                  'submitted_today': reports.values.any(
                    (r) => r['user_id'] == u.id && r['report_date'] == t,
                  ),
                  'off_today': offToday.contains(u.id),
                  'reminded_today': notifications.any(
                    (n) => n['dedupe'] == 'nudge:${u.id}:$t',
                  ),
                },
          ],
          'overdue': [
            for (final r in inView)
              if (r['status'] != 'done' &&
                  r['due_date'] != null &&
                  (r['due_date'] as String).compareTo(t) < 0)
                _reportJson(r),
          ],
          'attention': [
            for (final r in inView)
              if (r['status'] == 'blocked' ||
                  r['review'] == 'returned' ||
                  (r['urgency'] == 'urgent' && r['status'] != 'done'))
                _reportJson(r),
          ],
        };
      case 'report_save':
        final r = (p['p_report'] as Map).cast<String, Object?>();
        final id = r['id'] as int?;
        // As on the server: a new task sent again under the same name
        // (a retry after a lost answer) is not made twice.
        final op = r['op'] as String?;
        if (id == null && op != null) {
          final made = reports.values
              .where((x) => x['client_op'] == '$uid:$op')
              .firstOrNull;
          if (made != null) return _reportJson(made);
        }
        final before = id == null ? null : reports[id];
        if (id != null && before == null) {
          throw CloudException('unknown_report');
        }
        var status = r['status'] as String? ?? 'to_do';
        if (![
          'to_do',
          'in_progress',
          'blocked',
          'waiting',
          'done',
        ].contains(status)) {
          throw CloudException('bad_status');
        }
        if (status == 'waiting' && '${r['blocker'] ?? ''}'.trim().isEmpty) {
          throw CloudException('waiting_required');
        }
        final urgency = r['urgency'] as String? ?? 'normal';
        if (!['low', 'normal', 'high', 'urgent'].contains(urgency)) {
          throw CloudException('bad_urgency');
        }
        if ('${r['description'] ?? ''}'.trim().isEmpty) {
          throw CloudException('description_required');
        }
        final repeat = r.containsKey('repeat')
            ? r['repeat'] as String?
            : before?['repeat'] as String?;
        if (repeat != null && !['weekly', 'monthly'].contains(repeat)) {
          throw CloudException('bad_repeat');
        }
        var submit = r['submit'] == true;
        if (submit) status = 'done';
        final forId = r['user_id'] as int?;
        int owner;
        int? assigned;
        int? dept;
        if (before != null) {
          // A head (their department) or a manager may change work they
          // oversee.
          final oversees = _canReview(uid, before);
          if (before['user_id'] != uid &&
              before['assigned_by'] != uid &&
              me.role != UserRole.admin &&
              !oversees) {
            throw CloudException('not_allowed');
          }
          // Sent for review (or approved): nobody changes it, whoever
          // gave it and an admin too; its owner takes it back first.
          if (['submitted', 'approved'].contains(before['review'])) {
            throw CloudException('already_submitted');
          }
          // Given to you by someone else: what they set stays theirs (an
          // admin too).
          if (before['user_id'] == uid &&
              before['assigned_by'] != null &&
              before['assigned_by'] != uid &&
              ('${r['description']}'.trim() != before['description'] ||
                  '${r['details'] ?? ''}'.trim() != before['details'] ||
                  r['due_date'] != before['due_date'] ||
                  _dueTime(r, before) != _dueTime(before, null) ||
                  urgency != before['urgency'] ||
                  repeat != before['repeat'])) {
            throw CloudException('set_by_assigner');
          }
          // Whoever gave it sees the status; the doer sets it.
          if (before['assigned_by'] == uid &&
              before['user_id'] != uid &&
              (submit || status != before['status'])) {
            throw CloudException('status_by_doer');
          }
          owner = before['user_id'] as int;
          assigned = before['assigned_by'] as int?;
          dept = before['department_id'] as int?;
          if (forId != null &&
              forId != owner &&
              (assigned == uid || me.role == UserRole.admin || oversees)) {
            final o = users[forId];
            if (o == null || !o.active) throw CloudException('unknown_user');
            if (assigned != uid &&
                me.role != UserRole.admin &&
                !_canSee(uid, o.id, o.departmentId)) {
              throw CloudException('not_allowed');
            }
            owner = o.id;
            dept = o.departmentId;
            assigned ??= uid;
          }
        } else if (forId != null && forId != uid) {
          if (_scope(uid) == 'own') throw CloudException('not_allowed');
          final o = users[forId];
          if (o == null || !o.active) throw CloudException('unknown_user');
          owner = o.id;
          dept = o.departmentId;
          assigned = uid;
          submit = false;
          if (status == 'done') status = 'to_do';
        } else {
          owner = uid;
          dept = me.departmentId;
        }
        if (status == 'blocked' && '${r['blocker'] ?? ''}'.trim().isEmpty) {
          throw CloudException('blocker_required');
        }
        var reviewState = (before?['review'] as String?) ?? 'none';
        var reportDate = before?['report_date'];
        var submittedAt = before?['submitted_at'];
        final now = _now();
        if (submit && owner != uid) throw CloudException('not_allowed');
        // As the server: nobody to review it (no one gave it, no head in
        // the department), so it isn't sent: it's simply done, for today.
        final alone = _reviewerFor(owner, assigned) == null;
        if (submit && alone) {
          submit = false;
          status = 'done';
        }
        if (status == 'done' &&
            alone &&
            !submit &&
            (before == null || before['status'] != 'done')) {
          reportDate = t;
          submittedAt = now;
        }
        if (submit) {
          reviewState = 'submitted';
          // Saved offline and sent later: the day it was done (a week
          // back at most).
          final doneOn = r['done_on'] as String?;
          reportDate =
              doneOn != null &&
                  doneOn.compareTo(t) <= 0 &&
                  doneOn.compareTo(
                        _day(today.subtract(const Duration(days: 7))),
                      ) >=
                      0
              ? doneOn
              : t;
          // As the server: the real time it was sent (taking it back is
          // allowed for two hours from then).
          submittedAt = DateTime.now().toUtc().toIso8601String();
        } else if (status != 'done' && reviewState == 'approved') {
          reviewState = 'none';
        } else if (status != 'done' &&
            before?['status'] == 'done' &&
            reviewState == 'none') {
          // Done alone, then reopened: not in a report any more.
          reportDate = null;
          submittedAt = null;
        }
        final keys = [
          if (dept != null)
            for (final o
                in departments.firstWhere((d) => d['id'] == dept)['outputs']!
                    as List)
              (o as Map)['key'],
          // An edit keeps keys the report already had.
          ...((before?['outputs'] as Map?) ?? const {}).keys,
        ];
        final saved = <String, Object?>{
          ...?before,
          'id': id ?? _nextReport++,
          'user_id': owner,
          'assigned_by': assigned,
          'department_id': dept,
          'report_date': reportDate,
          'description': '${r['description']}'.trim(),
          'details': '${r['details'] ?? ''}'.trim(),
          'reference': '${r['reference'] ?? ''}'.trim(),
          'outputs': {
            for (final e in ((r['outputs'] as Map?) ?? {}).entries)
              if (keys.contains(e.key) && (e.value as int) > 0) e.key: e.value,
          },
          'status': status,
          'blocker': status == 'blocked' || status == 'waiting'
              ? '${r['blocker']}'.trim()
              : '',
          'checklist': r.containsKey('checklist')
              ? _cleanChecklist(r['checklist'])
              : before?['checklist'] ?? <Object?>[],
          'urgency': urgency,
          'due_date': r['due_date'],
          'due_time': r['due_date'] == null ? null : _dueTime(r, before),
          // Given to someone else: new to them until they open it.
          'opened_at': before == null
              ? (owner == uid ? now : null)
              : (owner != before['user_id'] && owner != uid
                    ? null
                    : before.containsKey('opened_at')
                    ? before['opened_at']
                    : before['created_at'] ?? now),
          'pinned_by': before?['pinned_by'] ?? <int>[],
          'review': reviewState,
          'submitted_at': submittedAt,
          'created_at': before?['created_at'] ?? now,
          'updated_at': now,
          if (before == null && op != null) 'client_op': '$uid:$op',
          'repeat': repeat,
        };
        final sid = saved['id'] as int;
        reports[sid] = saved;
        // As on the server: a repeating task done adds the next one, due
        // on the next date after today, and the repeat moves to it.
        if (repeat != null &&
            status == 'done' &&
            (before == null || before['status'] != 'done')) {
          final from = saved['due_date'] == null
              ? today
              : DateTime.parse(saved['due_date'] as String);
          var n = 0;
          DateTime next;
          do {
            n++;
            next = repeat == 'weekly'
                ? DateTime(from.year, from.month, from.day + 7 * n)
                : DateTime(from.year, from.month + n, from.day);
          } while (!next.isAfter(today));
          final nid = _nextReport++;
          reports[nid] = {
            ...saved,
            'id': nid,
            'status': 'to_do',
            'review': 'none',
            'report_date': null,
            'submitted_at': null,
            'outputs': <String, Object?>{},
            'blocker': '',
            'due_date': _day(next),
            'created_at': now,
            'client_op': null,
            'repeat': repeat,
          };
          saved['repeat'] = null;
        }
        reportChanges.add({
          'report_id': sid,
          'action': before == null
              ? 'created'
              : submit
              ? 'submitted'
              : 'edited',
          'changed_by': me.fullName,
          'changed_at': now,
        });
        final title = saved['description'] as String;
        if (before == null) {
          if (assigned != null) _notify(owner, 'assigned', sid, uid, title);
        } else if (owner != before['user_id']) {
          _notify(owner, 'assigned', sid, uid, title);
          _notify(before['user_id'], 'reassigned', sid, uid, title);
        } else if (owner != uid &&
            (urgency != before['urgency'] ||
                saved['due_date'] != before['due_date'] ||
                title != before['description'])) {
          // Someone else changed your task: you're told.
          _notify(owner, 'assigned', sid, uid, 'Updated: $title');
        }
        if (status == 'blocked' && before?['status'] != 'blocked') {
          _notify(assigned, 'blocked', sid, uid, saved['blocker'] as String);
        }
        if (submit) {
          _comment(sid, uid, 'submitted', '${r['note'] ?? ''}'.trim());
          _notify(assigned, 'submitted', sid, uid, title);
        }
        // "@username" newly in the details: they're told.
        final details = '${saved['details'] ?? ''}';
        final had = '${before?['details'] ?? ''}'.toLowerCase();
        final mentioned = <int>{};
        for (final m in RegExp(
          r'@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])',
        ).allMatches(details)) {
          final u = users.values
              .where((u) => u.active && u.username == m.group(1)!.toLowerCase())
              .firstOrNull;
          if (u == null || u.id == uid || mentioned.contains(u.id)) continue;
          if (RegExp('@${RegExp.escape(u.username)}([^a-z0-9._-]|\$)')
              .hasMatch(had)) {
            continue;
          }
          mentioned.add(u.id);
          if (_canSeeTask(u.id, saved)) {
            final short = details.length > 280
                ? details.substring(0, 280)
                : details;
            _notify(u.id, 'mention', sid, uid, 'Details: $short');
          }
        }
        return _reportJson(saved);
      case 'report_withdraw':
        final id = p['p_report'] as int;
        final r = reports[id];
        if (r == null) throw CloudException('unknown_report');
        if (r['user_id'] != uid) throw CloudException('not_allowed');
        if (r['review'] != 'submitted') throw CloudException('not_submitted');
        final lastReview = comments
            .where(
              (c) =>
                  c['report_id'] == id &&
                  ['approved', 'returned'].contains(c['kind']),
            )
            .lastOrNull;
        final now = _now();
        r
          ..['review'] = lastReview?['kind'] == 'returned' ? 'returned' : 'none'
          ..['status'] = 'in_progress'
          ..['report_date'] = null
          ..['submitted_at'] = null
          ..['updated_at'] = now;
        final sub = comments
            .where((c) => c['report_id'] == id && c['kind'] == 'submitted')
            .lastOrNull;
        if (sub != null) comments.remove(sub);
        notifications.removeWhere(
          (n) =>
              n['report_id'] == id &&
              n['kind'] == 'submitted' &&
              n['read'] != true,
        );
        reportChanges.add({
          'report_id': id,
          'action': 'withdrawn',
          'changed_by': me.fullName,
          'changed_at': now,
        });
        return _reportJson(r);
      case 'report_review':
        final id = p['p_report'] as int;
        final r = reports[id];
        if (r == null) throw CloudException('unknown_report');
        if (!_canReview(uid, r)) throw CloudException('not_allowed');
        final decision = p['p_decision'] as String;
        if (!['approved', 'returned'].contains(decision)) {
          throw CloudException('bad_decision');
        }
        if (r['review'] != 'submitted' &&
            !(r['reviewed_by'] == uid &&
                ['approved', 'returned'].contains(r['review']))) {
          throw CloudException('not_submitted');
        }
        final note = '${p['p_comment'] ?? ''}'.trim();
        if (decision == 'returned' && note.isEmpty) {
          throw CloudException('comment_required');
        }
        final now = _now();
        r
          ..['review'] = decision
          ..['status'] = decision == 'returned' ? 'in_progress' : 'done'
          ..['report_date'] = decision == 'returned'
              ? null
              : (r['report_date'] ?? '2026-11-09')
          ..['reviewed_by'] = uid
          ..['reviewed_at'] = now
          ..['updated_at'] = now;
        _comment(id, uid, decision, note);
        reportChanges.add({
          'report_id': id,
          'action': decision,
          'changed_by': me.fullName,
          'changed_at': now,
        });
        _notify(
          r['user_id'],
          decision,
          id,
          uid,
          note.isEmpty ? r['description'] as String : note,
        );
        return _reportJson(r);
      case 'report_remind':
        if (_scope(uid) == 'own') throw CloudException('not_allowed');
        var n = 0;
        for (final id in (p['p_users'] as List).cast<int>()) {
          final u = users[id];
          if (u == null ||
              !u.active ||
              id == uid ||
              u.departmentId == null ||
              !_canSee(uid, id, u.departmentId) ||
              offToday.contains(id) ||
              reports.values.any(
                (r) => r['user_id'] == id && r['report_date'] == t,
              ) ||
              notifications.any((x) => x['dedupe'] == 'nudge:$id:$t')) {
            continue;
          }
          _notify(
            id,
            'reminder',
            null,
            uid,
            '${me.fullName.split(' ').first} reminded you to send today’s '
                'report.',
          );
          notifications.last['dedupe'] = 'nudge:$id:$t';
          n++;
        }
        return n;
      case 'report_files' ||
              'report_file_add' ||
              'report_file_get' ||
              'report_file_delete'
          when noFiles:
        throw CloudException('needs_update');
      case 'report_files':
        return [
          for (final f in files)
            if (f['report_id'] == p['p_report']) {...f}..remove('data'),
        ];
      case 'report_file_add':
        final data = base64Decode(p['p_data'] as String);
        if (data.length > 10 * 1024 * 1024) {
          throw CloudException('file_too_big');
        }
        final f = <String, Object?>{
          'id': _nextFile++,
          'report_id': p['p_report'],
          'user_id': uid,
          'user_name': me.fullName,
          'name': p['p_name'],
          'mime': p['p_mime'],
          'size': data.length,
          'created_at': _now(),
          'data': p['p_data'],
        };
        files.add(f);
        return {...f}..remove('data');
      case 'report_file_get':
        return files.firstWhere((f) => f['id'] == p['p_file']);
      case 'report_file_delete':
        final f = files.where((f) => f['id'] == p['p_file']).firstOrNull;
        if (f == null) return null;
        if (f['user_id'] != uid && me.role != UserRole.admin) {
          throw CloudException('not_allowed');
        }
        files.remove(f);
        return null;
      case 'report_open':
        final r = reports[p['p_report'] as int];
        if (r != null && r['user_id'] == uid && r['opened_at'] == null) {
          r['opened_at'] = _now();
        }
        return null;
      case 'report_checklist':
        final r = reports[p['p_report'] as int];
        if (r == null) throw CloudException('unknown_report');
        if (r['review'] == 'submitted' || r['review'] == 'approved') {
          throw CloudException('already_submitted');
        }
        r['checklist'] = _cleanChecklist(p['p_items']);
        checklistCalls++;
        return _reportJson(r);
      case 'report_snooze':
        final r = reports[p['p_report'] as int];
        if (r == null || r['user_id'] != uid) {
          throw CloudException('not_allowed');
        }
        r['snoozed_until'] = p['p_until'];
        return _reportJson(r);
      case 'report_reorder':
        reorders.add([for (final v in p['p_ids'] as List) v as int]);
        for (final (i, v) in (p['p_ids'] as List).indexed) {
          final r = reports[v as int];
          if (r != null && r['user_id'] == uid) r['board_rank'] = i + 1;
        }
        return null;
      case 'report_week_summary':
        weekSummaryFrom = p['p_from'] as String?;
        return weekSummary;
      case 'report_pin':
        final r = reports[p['p_report'] as int];
        if (r == null) throw CloudException('not_allowed');
        final pins = [
          for (final v in (r['pinned_by'] as List?) ?? const [])
            if (v != uid) v as int,
        ];
        r['pinned_by'] = [...pins, if (p['p_on'] == true) uid];
        return _reportJson(r);
      case 'report_delete':
        final id = p['p_report'] as int;
        final r = reports[id];
        if (r == null) return null;
        // Not while it waits for review, by anyone; your own not once
        // approved either.
        if (r['review'] == 'submitted' ||
            !(r['assigned_by'] == uid ||
                me.role == UserRole.admin ||
                (r['user_id'] == uid &&
                    r['assigned_by'] == null &&
                    !['submitted', 'approved'].contains(r['review'])))) {
          throw CloudException('not_allowed');
        }
        reports.remove(id);
        reportChanges.add({
          'report_id': id,
          'action': 'deleted',
          'changed_by': me.fullName,
          'changed_at': _now(),
        });
        return null;
      case 'task_chat':
      case 'task_chat_send':
        final rid = p['p_report'] as int;
        final r = reports[rid];
        final canSee = r != null && _canSeeTask(uid, r);
        if (name == 'task_chat_send') {
          if (!canSee) throw CloudException('not_allowed');
          final body = (p['p_body'] as String).trim();
          _comment(rid, uid, 'comment', body);
          final told = {r['user_id'], r['assigned_by'], r['reviewed_by']};
          for (final who in told) {
            _notify(who, 'comment', rid, uid, body);
          }
          // "@username": anyone else named who can see the task.
          for (final m in RegExp(
            r'@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])',
          ).allMatches(body)) {
            final u = users.values
                .where(
                  (u) => u.active && u.username == m.group(1)!.toLowerCase(),
                )
                .firstOrNull;
            if (u != null && !told.contains(u.id) && _canSeeTask(u.id, r)) {
              _notify(u.id, 'mention', rid, uid, body);
              told.add(u.id);
            }
          }
        }
        if (!canSee) throw CloudException('not_allowed');
        return chatReply([
          for (final c in comments)
            if (c['report_id'] == rid) c,
        ]);
      case 'admin_list_roles':
        _needAdmin(p['p_token'] as String);
        return [
          for (final r
              in roles.values.toList()..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              ))
            _roleJson(r),
        ];
      case 'admin_save_role':
        _needAdmin(p['p_token'] as String);
        final given = Map<String, Object?>.from(p['p_role'] as Map);
        final name = (given['name'] as String? ?? '').trim();
        if (name.isEmpty || name.length > 40) {
          throw CloudException('bad_role_name');
        }
        final id = given['id'] as int?;
        if (roles.values.any(
          (r) => r.id != id && r.name.toLowerCase() == name.toLowerCase(),
        )) {
          throw CloudException('role_name_taken');
        }
        final rid = id ?? (roles.keys.fold(0, max) + 1);
        final role = AccountRole.fromJson({
          ...given,
          'id': rid,
          'name': name,
          // Admins keep every action; left out, a role keeps its own.
          'blocked': given['base_role'] == 'admin'
              ? const <String>[]
              : given['blocked'] ?? roles[id]?.blocked.toList() ?? const [],
        });
        roles[rid] = role;
        if (id != null) {
          _applyRole(p['p_token'] as String, role, [
            for (final u in users.values)
              if (u.roleId == id) u.id,
          ]);
        }
        return _roleJson(role);
      case 'admin_delete_role':
        _needAdmin(p['p_token'] as String);
        final id = p['p_role_id'] as int;
        roles.remove(id);
        for (final u in [...users.values]) {
          if (u.roleId == id) {
            users[u.id] = AppUser.fromJson({...u.toJson(), 'role_id': null});
          }
        }
        return null;
      case 'admin_set_user_role':
        _needAdmin(p['p_token'] as String);
        final who = users[p['p_user_id'] as int];
        if (who == null) throw CloudException('unknown_user');
        final rid = p['p_role_id'] as int?;
        if (rid == null) {
          users[who.id] = AppUser.fromJson({...who.toJson(), 'role_id': null});
        } else {
          final role = roles[rid];
          if (role == null) throw CloudException('unknown_role');
          _applyRole(p['p_token'] as String, role, [who.id]);
        }
        return users[who.id]!.toJson();
      case 'admin_set_user_transactions':
        _needAdmin(p['p_token'] as String);
        final who = users[p['p_user_id'] as int];
        if (who == null) throw CloudException('unknown_user');
        final next = AppUser.fromJson({
          ...who.toJson(),
          'sees_transactions': p['p_on'] == true,
        });
        users[who.id] = next;
        return next.toJson();
      case 'admin_set_user_actions':
        _needAdmin(p['p_token'] as String);
        final who = users[p['p_user_id'] as int];
        if (who == null) throw CloudException('unknown_user');
        final next = AppUser.fromJson({
          ...who.toJson(),
          'blocked': who.role == UserRole.admin
              ? const <String>[]
              : [
                  for (final c in (p['p_blocked'] as List? ?? const []))
                    if (ActionRight.fromCode('$c') != null) c,
                ],
        });
        users[who.id] = next;
        return next.toJson();
      case 'admin_set_user_cards':
        _needAdmin(p['p_token'] as String);
        final who = users[p['p_user_id'] as int];
        if (who == null) throw CloudException('unknown_user');
        final next = AppUser.fromJson({
          ...who.toJson(),
          'cards': [
            for (final c in (p['p_cards'] as List? ?? const []))
              if (const {'myDay', 'department'}.contains(c)) c,
          ],
        });
        users[who.id] = next;
        return next.toJson();
      case 'admin_delete_user':
        _needAdmin(p['p_token'] as String);
        final id = p['p_user_id'] as int;
        if (id == uid) throw CloudException('own_account');
        if (!users.containsKey(id)) throw CloudException('unknown_user');
        final n = reports.values.where((r) => r['user_id'] == id).length;
        if (n > 0 && p['p_with_reports'] != true) {
          throw CloudException('has_reports', 'has_reports:$n');
        }
        reports.removeWhere((_, r) => r['user_id'] == id);
        users.remove(id);
        userTokens.removeWhere((_, u) => u == id);
        return null;
      case 'admin_save_department':
        _needAdmin(p['p_token'] as String);
        final d = (p['p_department'] as Map).cast<String, Object?>();
        if (departments.any(
          (x) =>
              '${x['name']}'.toLowerCase() == '${d['name']}'.toLowerCase() &&
              x['id'] != d['id'],
        )) {
          throw CloudException('name_taken');
        }
        final saved = {
          'id': d['id'] ?? departments.length + 1,
          'name': d['name'],
          'outputs': d['outputs'],
          'active': d['active'] ?? true,
          'position': departments.length + 1,
        };
        departments
          ..removeWhere((x) => x['id'] == saved['id'])
          ..add(saved);
        return saved;
      case 'admin_delete_department':
        _needAdmin(p['p_token'] as String);
        final id = p['p_id'] as int;
        if (!departments.any((d) => d['id'] == id)) {
          throw CloudException('unknown_department');
        }
        if (reports.values.any((r) => r['department_id'] == id)) {
          throw CloudException('department_in_use');
        }
        for (final u in users.values.toList()) {
          if (u.departmentId == id) {
            users[u.id] = _withDept(
              u,
              null,
              u.reportAccess == ReportAccess.head
                  ? ReportAccess.employee
                  : u.reportAccess,
            );
          }
        }
        departments.removeWhere((d) => d['id'] == id);
        return null;
      case 'admin_set_department_members':
        _needAdmin(p['p_token'] as String);
        final dept = p['p_department'] as int;
        if (!departments.any((d) => d['id'] == dept)) {
          throw CloudException('unknown_department');
        }
        final members = [
          for (final m in p['p_members'] as List)
            (m as Map).cast<String, Object?>(),
        ];
        final ids = {for (final m in members) m['id'] as int};
        final heads = {
          for (final m in members)
            if (m['head'] == true) m['id'] as int,
        };
        for (final u in users.values.toList()) {
          if (u.departmentId == dept && !ids.contains(u.id)) {
            users[u.id] = _withDept(
              u,
              null,
              u.reportAccess == ReportAccess.head
                  ? ReportAccess.employee
                  : u.reportAccess,
            );
          } else if (ids.contains(u.id)) {
            users[u.id] = _withDept(
              u,
              dept,
              u.reportAccess == ReportAccess.manager
                  ? ReportAccess.manager
                  : heads.contains(u.id)
                  ? ReportAccess.head
                  : u.reportAccess == ReportAccess.head
                  ? ReportAccess.employee
                  : u.reportAccess,
            );
          }
        }
        return null;
      case 'admin_order_departments':
        _needAdmin(p['p_token'] as String);
        final order = [for (final i in p['p_ids'] as List) i as int];
        for (final d in departments) {
          final i = order.indexOf(d['id'] as int);
          d['position'] = i < 0 ? order.length + (d['position'] as int) : i + 1;
        }
        departments.sort(
          (a, b) => (a['position'] as int).compareTo(b['position'] as int),
        );
        return null;
      case 'team_activity':
        return {'day': p['p_day'], 'events': teamEvents};
    }
    throw CloudException('needs_update');
  }

  @override
  Stream<CloudChange> changes() => _changes.stream;

  @override
  Stream<bool> connection() => _connection.stream;

  @override
  void dispose() {}
}

void main() {
  late AppDatabase admin;
  late AppDatabase boss;
  late FakeCloud cloud;

  setUp(() {
    // These go by the board; the week has tests of its own.
    SharedPreferences.setMockInitialValues({});
    AuthRepository.iterationsForTests = 10;
    admin = openWorkspaceTestDatabase();
    boss = openWorkspaceTestDatabase();
    cloud = FakeCloud();
  });
  tearDown(() {
    admin.close();
    boss.close();
  });

  int staffId(AppDatabase db, String name) =>
      db.raw.select('SELECT id FROM staff WHERE name = ?;', [name]).first['id']!
          as int;

  test('local edits are queued for upload automatically', () {
    final engine = SyncEngine(admin, cloud);
    admin.raw.execute('DELETE FROM sync_outbox;');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    expect(engine.pending, greaterThan(0));
    final before = engine.pending;
    ClientCountRepository(admin).saveCount(
      dayId: WeekRepository(admin).getDays(week.id).first.id,
      staffId: staffId(admin, 'Ellis'),
      newClients: 2,
      existingClients: 1,
    );
    expect(engine.pending, greaterThan(before));
  });

  test(
    'the first admin device seeds the cloud; the boss downloads it',
    () async {
      final token = await cloud.claim('pass1234');
      final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
      final monday = WeekRepository(admin).getDays(week.id).first;
      ClientCountRepository(admin).saveCount(
        dayId: monday.id,
        staffId: staffId(admin, 'Ellis'),
        newClients: 4,
        existingClients: 3,
      );
      final a = SyncEngine(admin, cloud);
      await a.pull(token: token, readToken: token);
      expect(a.connected, isTrue);
      expect(a.pending, 0);
      expect(cloud.tables['staff'], hasLength(14));
      expect(cloud.tables['weeks'], hasLength(1));

      // The boss's fresh device: its starter data is replaced by the cloud's.
      StaffRepository(boss).rename(staffId(boss, 'Ellis'), 'Not Ellis');
      final b = SyncEngine(boss, cloud);
      expect(
        await b.pull(readToken: await cloud.profileLogin('director', '')),
        isTrue,
      );
      expect(b.pending, 0, reason: 'nothing from the boss device goes up');
      final ellis = staffId(boss, 'Ellis');
      final day = WeekRepository(boss).getDays(week.id).first;
      expect(
        ClientCountRepository(boss).countValues(day.id, ellis).newClients,
        4,
      );
    },
  );

  test('downloads only when something changed online', () async {
    final token = await cloud.claim('pass1234');
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token); // seeds the cloud
    final read = await cloud.profileLogin('director', '');
    final b = SyncEngine(boss, cloud);
    cloud.markNow = 'm1';
    expect(await b.pull(readToken: read), isTrue);
    cloud.calls.clear();

    // Nothing changed online: a quick check, no rows.
    expect(await b.pull(readToken: read), isFalse);
    expect(cloud.calls, ['unchanged']);

    // Changed online (a new mark): the rows come down again.
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 19));
    await a.pull(token: token, readToken: token);
    cloud.markNow = 'm2';
    cloud.calls.clear();
    expect(await b.pull(readToken: read), isTrue);
    expect(cloud.calls, contains('snapshot'));
    expect(WeekRepository(boss).getDays(week.id), isNotEmpty);

    // A restored backup forgets the mark: the next download is full.
    boss.restoreFromJson(boss.exportToJson());
    expect(
      boss.raw.select("SELECT 1 FROM sync_state WHERE k = 'read_mark';"),
      isEmpty,
    );
  });

  group('by the row:', () {
    late String token, read;
    late SyncEngine a, b;

    /// The boss's device has what is online, row for row.
    void same() {
      for (final MapEntry(key: t, value: pk)
          in AppDatabase.syncedTables.entries) {
        final here = {
          for (final r in boss.raw.select('SELECT * FROM $t;'))
            '${r[pk]}': {for (final k in r.keys) k: r[k]},
        };
        expect(here, cloud.tables[t], reason: t);
      }
    }

    var mark = 0;
    Future<bool> pull() {
      cloud.markNow = 'm${++mark}';
      return b.pull(readToken: read);
    }

    setUp(() async {
      token = await cloud.claim('pass1234');
      WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
      ApplicationRepository(admin).importCsv(
        File('test/fixtures/applications_sample.csv').readAsStringSync(),
      );
      a = SyncEngine(admin, cloud);
      b = SyncEngine(boss, cloud);
      await a.pull(token: token, readToken: token); // seeds the cloud
      read = await cloud.profileLogin('director', '');
      expect(await pull(), isTrue);
      same();
    });

    test('only the rows that changed come', () async {
      final all = cloud.rowsSent.last;
      admin.raw.execute(
        "UPDATE applications SET status = 'Offer letter' WHERE id = "
        '(SELECT MIN(id) FROM applications);',
      );
      await a.pull(token: token, readToken: token);
      expect(await pull(), isTrue);
      expect(cloud.rowsSent.last, inExclusiveRange(0, all ~/ 4));
      same();

      final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 19));
      await a.pull(token: token, readToken: token);
      expect(await pull(), isTrue);
      same();

      WeekRepository(admin).deleteWeek(week.id);
      await a.pull(token: token, readToken: token);
      expect(await pull(), isTrue);
      same();
      expect(b.pending, 0, reason: 'nothing of it goes up');

      // A new mark, and nothing behind it: nothing is redrawn for it.
      expect(await pull(), isFalse);
      expect(cloud.rowsSent.last, 0);
    });

    test('the whole download writes nothing that is the same', () async {
      final all = cloud.rowsSent.last;
      boss.raw.execute("DELETE FROM sync_state WHERE k = 'read_full_at';");
      expect(await pull(), isFalse);
      expect(cloud.rowsSent.last, all);
      // And puts right what went wrong here.
      boss.applyingRemote(() {
        boss.raw.execute("UPDATE applications SET status = 'odd';");
        boss.raw.execute('DELETE FROM application_changes;');
      });
      boss.raw.execute("DELETE FROM sync_state WHERE k = 'read_full_at';");
      expect(await pull(), isTrue);
      same();
    });

    test('two that trade places come in all the same', () async {
      final staff = cloud.tables['staff']!.values.take(2).toList();
      final apps = cloud.tables['applications']!.values.take(2).toList();
      for (final (rows, name) in [(staff, 'name'), (apps, 'app_key')]) {
        final was = rows.first[name];
        rows.first[name] = rows.last[name];
        rows.last[name] = was;
      }
      expect(await pull(), isTrue);
      same();
      // In the middle of a whole download too.
      final was = apps.first['app_key'];
      apps.first['app_key'] = apps.last['app_key'];
      apps.last['app_key'] = was;
      boss.raw.execute("DELETE FROM sync_state WHERE k = 'read_full_at';");
      expect(await pull(), isTrue);
      same();
    });

    test('an edit undone by someone else is undone here', () async {
      final day = WeekRepository(admin).getAllWeeks().single;
      final first = WeekRepository(admin).getDays(day.id).first.id;
      final who = staffId(admin, 'Devon');
      TimeOffRepository(admin).setDay(dayId: first, staffId: who, off: true);
      await a.flush(token);
      expect(cloud.tables['staff_day_off'], hasLength(1));
      // (Before this device has looked again.)
      cloud.tables['staff_day_off']!.clear();
      await a.pull(token: token, readToken: token);
      expect(TimeOffRepository(admin).offStaffIds(first), isEmpty);
    });

    test('an online database that loses it is asked the other way', () async {
      cloud.older = true;
      admin.raw.execute("UPDATE applications SET status = 'On hold';");
      await a.pull(token: token, readToken: token);
      final again = SyncEngine(boss, cloud);
      cloud.markNow = 'older';
      expect(await again.pull(readToken: read), isTrue);
      same();
      expect(cloud.skippedGroups.last, isEmpty);
      // And back: what the other way left behind isn't believed.
      cloud.older = false;
      admin.raw.execute("UPDATE applications SET status = 'Stopped';");
      await a.pull(token: token, readToken: token);
      b = SyncEngine(boss, cloud);
      expect(await pull(), isTrue);
      same();
    });
  });

  test('an older online database: only the groups that changed', () async {
    cloud.older = true;
    final token = await cloud.claim('pass1234');
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    ApplicationRepository(admin).importCsv(
      File('test/fixtures/applications_sample.csv').readAsStringSync(),
    );
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token); // seeds the cloud
    final apps = ApplicationRepository(admin).all().length;
    expect(apps, greaterThan(0));
    final read = await cloud.profileLogin('director', '');
    final b = SyncEngine(boss, cloud);
    cloud.markNow = 'm1';
    expect(await b.pull(readToken: read), isTrue);
    expect(cloud.skippedGroups.last, isEmpty, reason: 'first: everything');
    expect(ApplicationRepository(boss).all(), hasLength(apps));

    // The tracker changes online: only its tables come down; the
    // applications (and their history) stay as they are here.
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 19));
    await a.pull(token: token, readToken: token);
    cloud.markNow = 'm2';
    expect(await b.pull(readToken: read), isTrue);
    expect(cloud.skippedGroups.last, contains('applications'));
    expect(cloud.skippedGroups.last, isNot(contains('tracker')));
    expect(WeekRepository(boss).getDays(week.id), isNotEmpty);
    expect(ApplicationRepository(boss).all(), hasLength(apps));

    // An application changes online: now the applications come, not the
    // tracker.
    admin.raw.execute(
      "UPDATE applications SET status = 'Offer letter' WHERE id = "
      '(SELECT MIN(id) FROM applications);',
    );
    await a.pull(token: token, readToken: token);
    cloud.markNow = 'm3';
    expect(await b.pull(readToken: read), isTrue);
    expect(cloud.skippedGroups.last, contains('tracker'));
    expect(cloud.skippedGroups.last, isNot(contains('applications')));
    expect(
      boss.raw
          .select('SELECT status FROM applications ORDER BY id LIMIT 1;')
          .first['status'],
      'Offer letter',
    );

    // A restored backup forgets what's held: the next download is whole.
    boss.restoreFromJson(boss.exportToJson());
    expect(
      boss.raw.select("SELECT 1 FROM sync_state WHERE k = 'read_groups';"),
      isEmpty,
    );
    // (A view-only device has nothing to send: the restore's notes go.)
    boss.raw.execute('DELETE FROM sync_outbox;');
    cloud.markNow = 'm4';
    expect(await b.pull(readToken: read), isFalse, reason: 'all as it was');
    expect(cloud.skippedGroups.last, isEmpty);
    expect(ApplicationRepository(boss).all(), hasLength(apps));

    // Quick "nothing new" checks don't put off the safety net: once the
    // last whole download is old enough, everything comes again.
    expect(await b.pull(readToken: read), isFalse);
    expect(cloud.calls.last, 'unchanged');
    final old = DateTime.now().subtract(
      SyncEngine.fullEvery + const Duration(minutes: 1),
    );
    boss.raw.execute("UPDATE sync_state SET v = ? WHERE k = 'read_full_at';", [
      old.toIso8601String(),
    ]);
    expect(await b.pull(readToken: read), isFalse, reason: 'all as it was');
    expect(cloud.skippedGroups.last, isEmpty);
  });

  test('live: admin edits reach the boss, deletes too, without echo', () async {
    final token = await cloud.claim('pass1234');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    final b = SyncEngine(boss, cloud);
    final read = await cloud.profileLogin('director', '');
    await b.pull(readToken: read);

    final day = WeekRepository(admin).getDays(week.id)[2];
    ClientCountRepository(admin).saveCount(
      dayId: day.id,
      staffId: staffId(admin, 'Devon'),
      newClients: 6,
      existingClients: 0,
    );
    await a.flush(token);
    await b.pull(readToken: read);
    expect(
      ClientCountRepository(boss)
          .countValues(day.id, staffId(boss, 'Devon'))
          .newClients,
      6,
    );
    expect(b.pending, 0, reason: 'applying cloud changes queues nothing');

    WeekRepository(admin).deleteWeek(week.id);
    await a.flush(token);
    await b.pull(readToken: read);
    expect(WeekRepository(boss).getAllWeeks(), isEmpty);
  });

  test(
    'a connected device respects a workspace cleared on the cloud',
    () async {
      final token = await cloud.claim('pass1234');
      WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
      final engine = SyncEngine(admin, cloud);
      await engine.pull(token: token, readToken: token);
      expect(engine.connected, isTrue);
      for (final rows in cloud.tables.values) {
        rows.clear();
      }

      expect(await engine.pull(token: token, readToken: token), isTrue);
      expect(StaffRepository(admin).getAll(), isEmpty);
      expect(WeekRepository(admin).getAllWeeks(), isEmpty);
      expect(engine.pending, 0);
      expect(cloud.tables.values.every((rows) => rows.isEmpty), isTrue);
      // An accidental reset online stays recoverable on every device.
      final copy = engine.recovery;
      expect(copy, isNotNull);
      expect(copy!.json, contains('2026-10-12'));
    },
  );

  test('unsent local edits are never overwritten by cloud data', () async {
    final token = await cloud.claim('pass1234');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    final day = WeekRepository(admin).getDays(week.id).first;
    final ellis = staffId(admin, 'Ellis');
    final counts = ClientCountRepository(admin);
    counts.saveCount(
      dayId: day.id,
      staffId: ellis,
      newClients: 12,
      existingClients: 0,
    );
    // Offline: the change waits (a pull without the edit token keeps it),
    // then goes up.
    expect(await a.pull(readToken: token), isFalse);
    expect(counts.countValues(day.id, ellis).newClients, 12);
    cloud.offline = true;
    await expectLater(a.flush(token), throwsException);
    expect(a.pending, greaterThan(0));
    cloud.offline = false;
    await a.flush(token);
    expect(a.pending, 0);
    final up = cloud.tables['client_counts']!.values.firstWhere(
      (r) => r['day_id'] == day.id && r['staff_id'] == ellis,
    );
    expect(up['new_clients'], 12);
  });

  test('a restored backup is sent online as a whole', () async {
    final token = await cloud.claim('pass1234');
    final a = SyncEngine(admin, cloud);
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    await a.pull(token: token, readToken: token);
    final other = openWorkspaceTestDatabase();
    addTearDown(other.close);
    WeekRepository(other).createWeekFor(DateTime(2026, 9, 7));
    WeekRepository(other).createWeekFor(DateTime(2026, 9, 14));
    admin.restoreFromJson(other.exportToJson());
    await a.flush(token);
    expect(cloud.tables['weeks'], hasLength(2));
    expect(
      cloud.tables['weeks']!.values.map((w) => w['start_date']),
      containsAll(['2026-09-07', '2026-09-14']),
    );
  });

  test('one refused change is set aside; the rest still go up', () async {
    final token = await cloud.claim('pass1234');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    final days = WeekRepository(admin).getDays(week.id);
    final counts = ClientCountRepository(admin);
    cloud.refuseRow = (t, r) => t == 'client_counts' && r['new_clients'] == 99;
    counts.saveCount(
      dayId: days[0].id,
      staffId: staffId(admin, 'Ellis'),
      newClients: 99,
      existingClients: 0,
    );
    counts.saveCount(
      dayId: days[1].id,
      staffId: staffId(admin, 'Devon'),
      newClients: 5,
      existingClients: 0,
    );
    await a.flush(token);
    expect(a.pending, 0, reason: 'the queue is no longer stuck');
    expect(
      cloud.tables['client_counts']!.values.where((r) => r['new_clients'] == 5),
      hasLength(1),
    );
    expect(a.heldBack, hasLength(1));
    expect(a.heldBack.single.table, 'client_counts');
    expect(a.heldBack.single.reason, 'bad_request');

    // Later changes are not held up.
    counts.saveCount(
      dayId: days[2].id,
      staffId: staffId(admin, 'Devon'),
      newClients: 3,
      existingClients: 0,
    );
    final before = cloud.pushes;
    await a.flush(token);
    expect(cloud.pushes, before + 1);
    expect(a.pending, 0);

    // Fixed online: sent again from the copy kept here.
    cloud.refuseRow = null;
    a.retryHeldBack();
    expect(a.heldBack, isEmpty);
    await a.flush(token);
    expect(
      cloud.tables['client_counts']!.values.where(
        (r) => r['new_clients'] == 99,
      ),
      hasLength(1),
    );
  });

  test('a lost sign-in keeps the whole queue waiting', () async {
    final token = await cloud.claim('pass1234');
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    WeekRepository(admin).createWeekFor(DateTime(2026, 11, 2));
    final waiting = a.pending;
    await expectLater(a.flush('not-a-token'), throwsA(isA<CloudException>()));
    expect(a.pending, waiting);
    expect(a.heldBack, isEmpty);
  });

  test('server refusal codes are read exactly', () {
    expect(SupabaseCloudApi.codeOf('not_allowed'), 'not_allowed');
    expect(SupabaseCloudApi.codeOf('has_reports:3'), 'has_reports');
    expect(SupabaseCloudApi.codeOf('update_required'), 'needs_update');
    for (final code in ['bad_card', 'person_left', 'comment_too_long']) {
      expect(SupabaseCloudApi.codeOf(code), code);
    }
    // What stops a new field in a table that is in Airtable too.
    for (final code in [
      'airtable_schema_denied',
      'airtable_field_refused',
      'no_choices',
      'link_not_in_airtable',
    ]) {
      expect(SupabaseCloudApi.codeOf(code), code);
    }
    // A database error that only mentions a code word is not that code.
    expect(
      SupabaseCloudApi.codeOf('could not obtain lock: table is locked'),
      'other',
    );
    expect(
      SupabaseCloudApi.codeOf('relation not_signed_in_x does not exist'),
      'other',
    );
  });

  test('a database busy with another job reads as busy', () {
    expect(
      SupabaseCloudApi.errorCode('55P03', 'could not obtain lock on row'),
      'busy',
    );
    expect(SupabaseCloudApi.errorCode('40P01', 'deadlock detected'), 'busy');
    expect(SupabaseCloudApi.errorCode('PGRST202', 'not found'), 'needs_update');
    expect(SupabaseCloudApi.errorCode('P0001', 'not_allowed'), 'not_allowed');
    expect(SupabaseCloudApi.errorCode('XX000', 'something else'), 'other');
    // The server in trouble, not a refusal: edits wait and are sent again.
    for (final code in ['503', '522', '429', 'PGRST003', '57P03']) {
      expect(SupabaseCloudApi.errorCode(code, '<html>'), 'busy', reason: code);
    }
    expect(SupabaseCloudApi.errorCode('400', 'no'), 'other');
  });

  test('a change the online database was too slow for stays waiting', () async {
    final token = await cloud.claim('pass1234');
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final waiting = a.pending;
    cloud.failPushes = CloudException('slow');
    await expectLater(a.flush(token), throwsA(isA<CloudException>()));
    expect(a.pending, waiting);
    expect(a.heldBack, isEmpty);
    cloud.failPushes = null;
    await a.flush(token);
    expect(a.pending, 0);
  });

  test('a fresh copy from an empty cloud changes nothing', () async {
    final token = await cloud.claim('pass1234');
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    expect(await a.resetFromCloud(token), isFalse);
    expect(WeekRepository(admin).getAllWeeks(), hasLength(1));
    expect(a.recovery, isNull);
  });

  test('a fresh copy keeps unsent changes as a recovery copy', () async {
    final token = await cloud.claim('pass1234');
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    WeekRepository(admin).createWeekFor(DateTime(2026, 11, 2));
    expect(a.pending, greaterThan(0));

    expect(await a.resetFromCloud(token), isTrue);
    expect(WeekRepository(admin).getAllWeeks().map((w) => w.startDate.month), [
      10,
    ]);
    final copy = a.recovery;
    expect(copy, isNotNull);
    expect(copy!.json, contains('2026-11-02'));
    a.clearRecovery();
    expect(a.recovery, isNull);
  });

  test('a fresh copy that fails to download changes nothing', () async {
    final token = await cloud.claim('pass1234');
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    WeekRepository(admin).createWeekFor(DateTime(2026, 11, 2));
    final waiting = a.pending;
    cloud.offline = true;
    await expectLater(a.resetFromCloud(token), throwsException);
    expect(a.pending, waiting);
    expect(WeekRepository(admin).getAllWeeks(), hasLength(2));
  });

  test('sends that overlap run one after the other', () async {
    final token = await cloud.claim('pass1234');
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    WeekRepository(admin).createWeekFor(DateTime(2026, 11, 2));
    await Future.wait([
      a.flush(token),
      a.flush(token),
      a.pull(token: token, readToken: token),
    ]);
    expect(a.pending, 0);
    expect(cloud.tables['weeks'], hasLength(1));
  });

  // -------------------------------------------------------- sign-in flow ---

  Future<ProviderContainer> pumpApp(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cloudApiFactoryProvider.overrideWithValue(() => cloud),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('first admin sign-in claims the online password', (tester) async {
    final container = await pumpApp(tester, admin);
    expect(container.read(cloudSyncProvider).phase, SyncPhase.live);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Create the admin password'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'secret-1');
    await tester.enterText(fields.at(1), 'secret-1');
    await tester.tap(find.text('Create password and sign in'));
    await tester.pumpAndSettle();
    expect(cloud.password, 'secret-1');
    expect(container.read(cloudSyncProvider).adminLinked, isTrue);
    // The staff list went up.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(cloud.tables['staff'], isNotEmpty);
    container.dispose(); // stops sync's timers, as closing the app would
  });

  testWidgets('no admin password is made here while one may exist online', (
    tester,
  ) async {
    // Set on another device; this one couldn't check at start-up, so it
    // offers to create one.
    cloud.password = 'secret-1';
    cloud.offline = true;
    final container = await pumpApp(tester, boss);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Create the admin password'), findsOneWidget);
    Future<void> create(String password) async {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), password);
      await tester.enterText(fields.at(1), password);
      await tester.tap(find.text('Create password and sign in'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    // Still offline: it can't tell, so it doesn't.
    await create('guess-123');
    expect(find.textContaining('to check for an admin password'), findsOne);
    expect(container.read(adminSessionProvider), isNull);
    expect(AuthRepository(boss).hasAdminPassword, isFalse);

    // Back online: the one that exists wins; a new one opens nothing, and
    // it asks for the existing one instead.
    cloud.offline = false;
    await create('guess-123');
    expect(find.text('Create the admin password'), findsNothing);
    expect(find.text('Admin sign in'), findsOneWidget);
    expect(container.read(adminSessionProvider), isNull);
    expect(AuthRepository(boss).hasAdminPassword, isFalse);
    expect(cloud.password, 'secret-1');
    container.dispose();
  });

  testWidgets('an ended admin sign-in leaves the open profile signed in', (
    tester,
  ) async {
    final token = await cloud.claim('pass1234');
    WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    await SyncEngine(admin, cloud).pull(token: token, readToken: token);
    // This device sends with the admin's sign-in, and reads as Director.
    final auth = AuthRepository(boss);
    await SyncEngine(boss, cloud).pull(token: token, readToken: token);
    auth.setProfileToken('cloud_admin_token', token);
    final container = await pumpApp(tester, boss);
    await tester.tap(find.byKey(const ValueKey('profile-director')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final director = auth.profileToken('cloud_director_token');
    expect(director, isNotNull);

    // The admin's sign-in ends online, with a change waiting to go up.
    cloud.tokens.remove(token);
    WeekRepository(boss).createWeekFor(DateTime(2026, 10, 19));
    await tester.runAsync(
      () => container.read(cloudSyncProvider.notifier).syncNow(),
    );
    await tester.pumpAndSettle();
    expect(auth.profileToken('cloud_admin_token'), isNull);
    expect(auth.profileToken('cloud_director_token'), director);
    expect(container.read(cloudSyncProvider).adminLinked, isFalse);
    container.dispose();
  });

  testWidgets('a forgotten password is reset with the recovery code', (
    tester,
  ) async {
    cloud.password = 'old-secret';
    cloud.tokens.add('t1');
    cloud.recoveryCode = 'ABCD-EFGH-JKLM-NPQR';
    final container = await pumpApp(tester, boss);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('forgot-password')));
    await tester.pumpAndSettle();

    // A wrong code is refused.
    await tester.enterText(
      find.byKey(const ValueKey('recovery-code-field')),
      'WRONG-CODE',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recovery-new-password')),
      'new-secret',
    );
    await tester.enterText(
      find.byKey(const ValueKey('recovery-new-password2')),
      'new-secret',
    );
    await tester.tap(find.text('Set password'));
    await tester.pumpAndSettle();
    expect(find.textContaining('isn’t right'), findsOneWidget);
    expect(cloud.password, 'old-secret');

    // The right code (dashes or not) sets it, everywhere.
    await tester.enterText(
      find.byKey(const ValueKey('recovery-code-field')),
      'abcd efgh jklm npqr',
    );
    await tester.tap(find.text('Set password'));
    await tester.pumpAndSettle();
    expect(cloud.password, 'new-secret');
    expect(cloud.recoveryCode, isNull); // one use only
    expect(cloud.tokens, isNot(contains('t1'))); // other devices signed out
    expect(container.read(adminSessionProvider), UserRole.admin);
    expect(AuthRepository(boss).verifyAdmin('new-secret'), isTrue);
    container.dispose();
  });

  testWidgets('a new device signs in with the online password', (tester) async {
    cloud.password = 'secret-1';
    final container = await pumpApp(tester, boss);
    expect(container.read(cloudSyncProvider).claimed, isTrue);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    // No "create a password" on this device: it signs in instead.
    expect(find.text('Create the admin password'), findsNothing);
    expect(find.text('Admin sign in'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'wrong');
    await tester.tap(find.text('Sign in to workspace'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong password. Try again.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'secret-1');
    await tester.tap(find.text('Sign in to workspace'));
    await tester.pumpAndSettle();
    expect(container.read(adminSessionProvider), UserRole.admin);
    // Remembered locally, so it also works offline next time.
    expect(AuthRepository(boss).verifyAdmin('secret-1'), isTrue);
    container.dispose();
  });

  testWidgets('a profile password set on another device is asked for here', (
    tester,
  ) async {
    cloud.profilePasswords['director'] = 'director-pass';
    final container = await pumpApp(tester, boss);
    expect(AuthRepository(boss).isLocked(UserRole.director), isTrue);
    await tester.tap(find.byKey(const ValueKey('profile-director')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('profile-password')),
      'director-pass',
    );
    await tester.tap(find.byKey(const ValueKey('profile-open')));
    await tester.pumpAndSettle();
    expect(container.read(adminSessionProvider), UserRole.director);
    // Remembered here, so it opens offline next time.
    expect(
      AuthRepository(boss).verifyProfile(UserRole.director, 'director-pass'),
      true,
    );
    container.dispose();
  });

  testWidgets('the admin team’s device can send their changes', (tester) async {
    final container = await pumpApp(tester, boss);
    await tester.tap(find.byKey(const ValueKey('profile-adminTeam')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(container.read(adminSessionProvider), UserRole.adminTeam);
    expect(cloud.teamTokens, hasLength(1));
    expect(container.read(cloudSyncProvider).adminLinked, isTrue);
    container.dispose();
  });

  testWidgets('kept signed in, until the admin changes the password', (
    tester,
  ) async {
    cloud.profilePasswords['director'] = 'director-pass';
    final auth = AuthRepository(boss);
    auth.setProfilePassword(UserRole.director, 'director-pass');
    auth.rememberProfile(UserRole.director, version: 'v0');
    auth.setProfileToken(
      'cloud_director_token',
      await cloud.profileLogin('director', 'director-pass'),
    );
    var container = await pumpApp(tester, boss);
    expect(container.read(adminSessionProvider), UserRole.director);
    container.dispose();

    // Changed on the admin's device: this one asks again.
    cloud.profileVersionNumbers['director'] = 1;
    await tester.pumpWidget(const SizedBox());
    container = await pumpApp(tester, boss);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(container.read(adminSessionProvider), isNull);
    expect(find.text('Who’s using the app?'), findsOneWidget);
    expect(find.textContaining('password was changed'), findsOneWidget);
    container.dispose();
  });

  test(
    'reading needs a sign-in; revenue only for admin and director',
    () async {
      final token = await cloud.claim('pass1234');
      RevenueRepository(admin).add(DateTime(2026, 10, 12), 300000);
      final a = SyncEngine(admin, cloud);
      await a.pull(token: token, readToken: token);
      expect(cloud.tables['revenue_entries'], hasLength(1));

      // A Team device keeps no revenue, even one it had before.
      RevenueRepository(boss).add(DateTime(2026, 10, 1), 100);
      final b = SyncEngine(boss, cloud);
      await b.pull(readToken: await cloud.profileLogin('team', ''));
      expect(
        RevenueRepository(boss).entriesFor(DateTime(2026, 10, 1)),
        isEmpty,
      );
      expect(
        RevenueRepository(boss).entriesFor(DateTime(2026, 10, 12)),
        isEmpty,
      );
      expect(cloud.tables['staff'], isNotEmpty);

      // The director's does.
      await b.pull(readToken: await cloud.profileLogin('director', ''));
      expect(
        RevenueRepository(boss).entriesFor(DateTime(2026, 10, 12)),
        hasLength(1),
      );

      // No sign-in, no data.
      await expectLater(
        b.pull(readToken: 'made-up'),
        throwsA(isA<CloudException>()),
      );
    },
  );

  test('a number typed while downloading is not overwritten', () async {
    final token = await cloud.claim('pass1234');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    final day = WeekRepository(admin).getDays(week.id).first;
    final ellis = staffId(admin, 'Ellis');
    cloud.duringRead = () => ClientCountRepository(admin).saveCount(
      dayId: day.id,
      staffId: ellis,
      newClients: 9,
      existingClients: 0,
    );
    expect(await a.pull(token: token, readToken: token), isFalse);
    cloud.duringRead = null;
    expect(
      ClientCountRepository(admin).countValues(day.id, ellis).newClients,
      9,
    );
    expect(a.pending, greaterThan(0)); // still to go up
    await a.pull(token: token, readToken: token);
    expect(a.pending, 0);
    expect(
      ClientCountRepository(admin).countValues(day.id, ellis).newClients,
      9,
    );
  });

  test('a number typed while changes go up is not overwritten', () async {
    final token = await cloud.claim('pass1234');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    final a = SyncEngine(admin, cloud);
    await a.pull(token: token, readToken: token);
    final days = WeekRepository(admin).getDays(week.id);
    final ellis = staffId(admin, 'Ellis');
    // One number waiting to go up…
    ClientCountRepository(admin).saveCount(
      dayId: days[0].id,
      staffId: ellis,
      newClients: 3,
      existingClients: 0,
    );
    // …and another typed while it's on its way.
    cloud.duringPush = () => ClientCountRepository(admin).saveCount(
      dayId: days[1].id,
      staffId: ellis,
      newClients: 7,
      existingClients: 0,
    );
    expect(await a.pull(token: token, readToken: token), isFalse);
    expect(
      ClientCountRepository(admin).countValues(days[1].id, ellis).newClients,
      7,
    );
    expect(a.pending, greaterThan(0), reason: 'still to go up');
    await a.pull(token: token, readToken: token);
    expect(a.pending, 0);
    expect(
      ClientCountRepository(admin).countValues(days[1].id, ellis).newClients,
      7,
    );
    expect(
      ClientCountRepository(admin).countValues(days[0].id, ellis).newClients,
      3,
    );
  });

  testWidgets('changes from another device arrive while the app is open', (
    tester,
  ) async {
    final token = await cloud.claim('pass1234');
    final week = WeekRepository(admin).createWeekFor(DateTime(2026, 10, 12));
    await SyncEngine(admin, cloud).pull(token: token, readToken: token);
    final container = await pumpApp(tester, boss);
    await tester.tap(find.byKey(const ValueKey('profile-director')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(cloud.reads.last, 'director');
    final before = cloud.reads.length;

    // The admin enters a number on their device.
    final day = WeekRepository(admin).getDays(week.id)[1];
    ClientCountRepository(admin).saveCount(
      dayId: day.id,
      staffId: staffId(admin, 'Devon'),
      newClients: 5,
      existingClients: 1,
    );
    await tester.runAsync(() => SyncEngine(admin, cloud).flush(token));
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(cloud.reads.length, greaterThan(before));
    expect(
      ClientCountRepository(boss)
          .countValues(day.id, staffId(boss, 'Devon'))
          .newClients,
      5,
    );
    container.dispose();
  });

  testWidgets('kept signed in from an older version: asked once more', (
    tester,
  ) async {
    cloud.profilePasswords['director'] = 'director-pass';
    final auth = AuthRepository(boss);
    auth.setProfilePassword(UserRole.director, 'director-pass');
    auth.rememberProfile(UserRole.director, version: 'v0');
    final container = await pumpApp(tester, boss); // no saved sign-in
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(container.read(adminSessionProvider), isNull);
    expect(
      find.textContaining('sign in to Director once more'),
      findsOneWidget,
    );
    container.dispose();
  });

  // ------------------------------------------------- personal accounts ---

  Future<ProviderContainer> pumpAccounts(
    WidgetTester tester,
    AppDatabase db, {
    Size size = const Size(1600, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cloudApiFactoryProvider.overrideWithValue(() => cloud),
        accountsEnabledProvider.overrideWithValue(true),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  Future<void> signIn(
    WidgetTester tester,
    String username,
    String password, {
    bool remember = false,
    bool stay = false,
  }) async {
    await tester.enterText(
      find.byKey(const ValueKey('login-username')),
      username,
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('login-password')),
        matching: find.byType(TextField),
      ),
      password,
    );
    if (remember) {
      await tester.tap(find.byKey(const ValueKey('login-remember')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('login-submit')));
    await tester.pumpAndSettle();
    await settle(tester);
    // The app opens on Home. Most of these tests are about the pages, so
    // staff go on to their tasks (unless [stay]).
    final shell = find.byType(HomeShell);
    if (stay || shell.evaluate().isEmpty) return;
    final container = ProviderScope.containerOf(tester.element(shell));
    if (container.read(currentUserProvider)?.role != UserRole.team) return;
    if (container.read(navTabProvider) != AppTab.start) return;
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(TextField),
  );

  testWidgets('accounts: sign in with username and password', (tester) async {
    cloud.addUser('mary.wanjiku', 'mary-pass-1', name: 'Mary Wanjiku');
    final container = await pumpAccounts(tester, boss);
    expect(find.text('Sign in'), findsWidgets);
    expect(find.text('Remember me'), findsOneWidget);

    await signIn(tester, 'mary.wanjiku', 'wrong-pass');
    expect(find.text('Username or password is incorrect.'), findsOneWidget);
    expect(container.read(currentUserProvider), isNull);

    // Typed in capitals: usernames are lower case.
    await signIn(tester, 'Mary.Wanjiku', 'mary-pass-1');
    final user = container.read(currentUserProvider);
    expect(user?.fullName, 'Mary Wanjiku');
    expect(container.read(sessionProvider), UserRole.team);
    expect(cloud.reads.last, 'team');
    // Not remembered: nothing kept to open straight in next time.
    expect(AuthRepository(boss).rememberedUser, isNull);
    expect(find.textContaining('Mary Wanjiku'), findsWidgets);
    container.dispose();
  });

  testWidgets('accounts: Remember me opens straight in next time', (
    tester,
  ) async {
    cloud.addUser('devon', 'devon-pass-12', role: UserRole.adminTeam);
    var container = await pumpAccounts(tester, boss);
    await signIn(tester, 'devon', 'devon-pass-12', remember: true);
    expect(container.read(sessionProvider), UserRole.adminTeam);
    expect(AuthRepository(boss).rememberedUser?.user.username, 'devon');
    container.dispose();

    // The app opened again: no sign-in screen, and the session checked.
    await tester.pumpWidget(const SizedBox());
    final loginsBefore = cloud.logins.length;
    container = await pumpAccounts(tester, boss);
    await settle(tester);
    expect(container.read(currentUserProvider)?.username, 'devon');
    expect(cloud.logins.length, loginsBefore, reason: 'no password asked');
    expect(container.read(cloudSyncProvider).adminLinked, isTrue);

    // Signing out forgets it, online too.
    final tokensBefore = cloud.userTokens.length;
    await tester.tap(find.byKey(const ValueKey('account-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('sign-out')));
    await settle(tester);
    expect(container.read(currentUserProvider), isNull);
    expect(AuthRepository(boss).rememberedUser, isNull);
    expect(cloud.userTokens.length, tokensBefore - 1);
    expect(find.byKey(const ValueKey('login-username')), findsOneWidget);
    container.dispose();
  });

  test(
    'AI summary checks a remembered account before the shell starts sync',
    () async {
      cloud.addUser('summary-admin', 'test-password', role: UserRole.admin);
      final signIn = await cloud.userLogin(
        'summary-admin',
        'test-password',
        true,
      );
      AuthRepository(boss).saveSignIn(
        signIn.user,
        'test-password',
        token: signIn.token,
        remember: true,
      );
      final reopened = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(boss),
          accountsEnabledProvider.overrideWithValue(true),
          cloudApiFactoryProvider.overrideWithValue(() => cloud),
        ],
      );
      addTearDown(reopened.dispose);
      final access = reopened.listen(aiSummaryAccessProvider, (_, _) {});
      expect(await reopened.read(aiSummaryAccessProvider.future), isTrue);
      expect(access.read().value, isTrue);
      expect(cloud.calls, contains('ai_summary_access'));
    },
  );

  testWidgets('accounts: a temporary password must be replaced first', (
    tester,
  ) async {
    cloud.addUser('ellis', 'temp-1234', mustChange: true, name: 'Ellis');
    final container = await pumpAccounts(tester, boss);
    await signIn(tester, 'ellis', 'temp-1234');
    expect(container.read(currentUserProvider), isNull);
    expect(find.text('Welcome, Ellis'), findsOneWidget);

    // Too short, then the same as the temporary one: refused.
    await tester.enterText(field('new-password'), 'short');
    await tester.enterText(field('new-password-again'), 'short');
    await tester.tap(find.byKey(const ValueKey('new-password-save')));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await tester.enterText(field('new-password'), 'temp-1234');
    await tester.enterText(field('new-password-again'), 'temp-1234');
    await tester.tap(find.byKey(const ValueKey('new-password-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('different from the temporary'), findsOneWidget);

    await tester.enterText(field('new-password'), 'ellis-own-pass');
    await tester.enterText(field('new-password-again'), 'ellis-own-pass');
    await tester.tap(find.byKey(const ValueKey('new-password-save')));
    await settle(tester);
    expect(container.read(currentUserProvider)?.username, 'ellis');
    expect(cloud.userPasswords[1], 'ellis-own-pass');
    expect(cloud.users[1]!.mustChange, isFalse);
    container.dispose();
  });

  testWidgets('accounts: locked, switched off, and the first admin', (
    tester,
  ) async {
    // A brand-new online database asks for the first admin account.
    var container = await pumpAccounts(tester, boss);
    expect(find.text('Create the first admin account'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('setup-name')),
      'Blair Korir',
    );
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('setup-username')))
          .controller!
          .text,
      'blair.korir',
    );
    await tester.enterText(field('setup-password'), 'admin-pass-1');
    await tester.enterText(field('setup-confirm'), 'admin-pass-1');
    await tester.tap(find.byKey(const ValueKey('setup-submit')));
    await settle(tester);
    expect(container.read(sessionProvider), UserRole.admin);
    expect(cloud.users.values.single.username, 'blair.korir');
    container.dispose();

    cloud.addUser('casey', 'casey-pass', active: false);
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin);
    await signIn(tester, 'casey', 'casey-pass');
    expect(find.textContaining('switched off'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await signIn(tester, 'blair.korir', 'nope-nope');
    }
    expect(find.textContaining('Too many wrong passwords'), findsOneWidget);
    expect(container.read(currentUserProvider), isNull);
    container.dispose();
  });

  testWidgets('accounts: no internet — wrong passwords lock, then need '
      'internet', (tester) async {
    cloud.addUser('gray', 'gray-pw1', role: UserRole.adminTeam);
    var container = await pumpAccounts(tester, boss);
    await signIn(tester, 'gray', 'gray-pw1');
    container.dispose();

    cloud.offline = true;
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss);
    for (var i = 0; i < AuthRepository.offlineTries; i++) {
      await signIn(tester, 'gray', 'wrong-pass-$i');
    }
    // The right password waits too.
    await signIn(tester, 'gray', 'gray-pw1');
    expect(find.textContaining('Try again in 15 minutes'), findsOneWidget);
    expect(container.read(currentUserProvider), isNull);

    // Ten wrong in all: this device needs internet for gray.
    boss.raw.execute('UPDATE user_signins SET offline_locked_until = NULL;');
    for (var i = 0; i < AuthRepository.offlineTries; i++) {
      await signIn(tester, 'gray', 'wrong-again-$i');
    }
    boss.raw.execute('UPDATE user_signins SET offline_locked_until = NULL;');
    await signIn(tester, 'gray', 'gray-pw1');
    expect(
      find.textContaining('needs internet to sign you in'),
      findsOneWidget,
    );
    expect(container.read(currentUserProvider), isNull);

    // Online again: signing in works and the offline check is back.
    cloud.offline = false;
    await signIn(tester, 'gray', 'gray-pw1');
    expect(container.read(currentUserProvider)?.username, 'gray');
    expect(container.read(authRepositoryProvider).offlineBlock('gray'), isNull);
    container.dispose();
  });

  testWidgets('accounts: no internet — only a device signed in before', (
    tester,
  ) async {
    cloud.addUser('gray', 'gray-pw1', role: UserRole.adminTeam);
    var container = await pumpAccounts(tester, boss);
    await signIn(tester, 'gray', 'gray-pw1');
    container.dispose();

    cloud.offline = true;
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss);
    await signIn(tester, 'someone.new', 'whatever-1');
    expect(find.textContaining('No internet connection'), findsOneWidget);
    await signIn(tester, 'gray', 'wrong-pass-1');
    expect(find.text('Username or password is incorrect.'), findsOneWidget);
    await signIn(tester, 'gray', 'gray-pw1');
    expect(container.read(currentUserProvider)?.username, 'gray');

    // Back online: signed in online by itself, and changes can go up.
    cloud.offline = false;
    final logins = cloud.logins.length;
    await tester.runAsync(
      () => container.read(cloudSyncProvider.notifier).syncNow(),
    );
    await tester.pumpAndSettle();
    expect(cloud.logins.length, logins + 1);
    expect(container.read(cloudSyncProvider).adminLinked, isTrue);
    container.dispose();
  });

  testWidgets('accounts: an ended sign-in goes back to the sign-in screen', (
    tester,
  ) async {
    cloud.addUser('indigo', 'indigo-pw1', role: UserRole.director);
    final container = await pumpAccounts(tester, boss);
    await signIn(tester, 'indigo', 'indigo-pw1', remember: true);
    expect(container.read(sessionProvider), UserRole.director);

    // The admin resets the password elsewhere.
    cloud.userTokens.clear();
    await tester.runAsync(
      () => container.read(cloudSyncProvider.notifier).checkSession(),
    );
    await tester.pumpAndSettle();
    expect(container.read(currentUserProvider), isNull);
    expect(find.byKey(const ValueKey('signin-notice')), findsOneWidget);
    expect(AuthRepository(boss).rememberedUser, isNull);
    container.dispose();
  });

  testWidgets('accounts: the admin adds a user and resets a password', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 2400),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);
    expect(find.text('Users'), findsWidgets);
    expect(find.text('Profiles'), findsNothing);
    expect(find.byKey(const ValueKey('user-admin')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('add-user')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('user-name')),
      'Alex Achieng',
    );
    await tester.pump();
    final temp = tester
        .widget<TextField>(find.byKey(const ValueKey('user-password')))
        .controller!
        .text;
    expect(temp.length, greaterThanOrEqualTo(8));
    await tester.tap(find.byKey(const ValueKey('user-save')));
    await settle(tester);
    final created = cloud.users.values.firstWhere(
      (u) => u.fullName == 'Alex Achieng',
    );
    expect(created.username, 'alex.achieng');
    expect(created.mustChange, isTrue);
    expect(cloud.userPasswords[created.id], temp);
    expect(find.textContaining('Temporary password: $temp'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Forgot it: a new temporary password.
    await tester.tap(find.byKey(const ValueKey('user-menu-alex.achieng')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-reset')));
    await settle(tester);
    expect(cloud.userPasswords[created.id], isNot(temp));
    expect(find.text('Password reset'), findsOneWidget);
    container.dispose();
  });

  testWidgets('accounts: the admin gives someone the Department card', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final jem = cloud.addUser('jem', 'jem-pass-1', name: 'Jem');
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 2400),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('user-menu-jem')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    // Everyone has My day now: it isn't offered.
    expect(find.byKey(const ValueKey('card-myDay')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('card-department')));
    await tester.tap(find.byKey(const ValueKey('card-department')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('user-save')));
    await settle(tester);
    expect(cloud.users[jem.id]!.cards, {'department'});
    expect(find.textContaining('Department card'), findsOneWidget);
    container.dispose();
  });

  Future<ProviderContainer> openUsers(WidgetTester tester) async {
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 2400),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);
    return container;
  }

  Future<void> editUser(WidgetTester tester, String username) async {
    await tester.tap(find.byKey(ValueKey('user-menu-$username')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
  }

  testWidgets('roles: giving someone a role gives them all it sets', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final jem = cloud.addUser('jem', 'jem-pass-1', name: 'Jem');
    final container = await openUsers(tester);
    await editUser(tester, 'jem');
    await tester.tap(find.byKey(const ValueKey('user-role')));
    await tester.pumpAndSettle();
    // The named roles, then the access levels.
    for (final name in [
      'Data entry',
      'Department head',
      'Operations manager',
      'Admin',
      'Admin team',
      'Director',
    ]) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    await tester.tap(find.text('Operations manager').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('user-role-note'))).data,
      contains('Operations manager'),
    );
    // Its card is ticked for you.
    final card = tester.widget<FilterChip>(
      find.byKey(const ValueKey('card-department')),
    );
    expect(card.selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('user-save')));
    await settle(tester);
    final saved = cloud.users[jem.id]!;
    expect(saved.roleId, 1);
    expect(saved.role, UserRole.team);
    expect(saved.reportAccess, ReportAccess.manager);
    expect(saved.cards, {'department'});
    // The list says the role by name.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('user-jem')),
        matching: find.textContaining('Operations manager'),
      ),
      findsOneWidget,
    );
    container.dispose();
  });

  testWidgets('roles: a setting changed by hand makes it their own', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final jem = cloud.addUser('jem', 'jem-pass-1', name: 'Jem');
    cloud.users[jem.id] = AppUser.fromJson({
      ...cloud.users[jem.id]!.toJson(),
      'report_access': 'manager',
      'cards': ['department'],
      'role_id': 1,
    });
    final container = await openUsers(tester);
    await editUser(tester, 'jem');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('user-role-note'))).data,
      contains('Operations manager'),
    );
    await tester.ensureVisible(find.byKey(const ValueKey('page-news')));
    await tester.tap(find.byKey(const ValueKey('page-news')));
    await tester.pump();
    // No longer the role's settings: the level shows instead.
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('user-role-note'))).data,
      isNot(contains('Operations manager')),
    );
    await tester.tap(find.byKey(const ValueKey('user-save')));
    await settle(tester);
    final saved = cloud.users[jem.id]!;
    expect(saved.roleId, isNull);
    expect(saved.pages, isNot(contains('news')));
    expect(saved.reportAccess, ReportAccess.manager);
    container.dispose();
  });

  testWidgets('roles: "See all transactions" is saved with a role too', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final jem = cloud.addUser('jem', 'jem-pass-1', name: 'Jem');
    cloud.users[jem.id] = AppUser.fromJson({
      ...cloud.users[jem.id]!.toJson(),
      'report_access': 'manager',
      'cards': ['department'],
      'role_id': 1,
    });
    final container = await openUsers(tester);
    await editUser(tester, 'jem');
    await tester.ensureVisible(find.byKey(const ValueKey('user-transactions')));
    await tester.tap(find.byKey(const ValueKey('user-transactions')));
    await tester.pump();
    // Not one of the role's settings: it keeps the role.
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('user-role-note'))).data,
      contains('Operations manager'),
    );
    await tester.tap(find.byKey(const ValueKey('user-save')));
    await settle(tester);
    final saved = cloud.users[jem.id]!;
    expect(saved.roleId, 1);
    expect(saved.seesTransactions, isTrue);
    expect(find.byKey(const ValueKey('user-save')), findsNothing);
    container.dispose();
  });

  testWidgets('accounts: the admin resets others\' passwords, not their own', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    cloud.addUser('jem', 'jem-pass-1', name: 'Jem');
    final container = await openUsers(tester);
    await tester.tap(find.byKey(const ValueKey('user-menu-admin')));
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Reset password'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('user-menu-jem')));
    await tester.pumpAndSettle();
    expect(find.text('Reset password'), findsOneWidget);
    container.dispose();
  });

  testWidgets('roles: make one, change it (and its people), delete it', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final jem = cloud.addUser('jem', 'jem-pass-1', name: 'Jem');
    final container = await openUsers(tester);
    await tester.tap(find.byKey(const ValueKey('manage-roles')));
    await tester.pumpAndSettle();
    expect(find.text('Operations manager'), findsOneWidget);

    // A new role.
    await tester.tap(find.byKey(const ValueKey('new-role')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('role-save')));
    await tester.pump();
    expect(find.text('Give the role a name.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('role-name')),
      'data ENTRY',
    );
    await tester.tap(find.byKey(const ValueKey('role-save')));
    await tester.pump();
    expect(find.text('There’s already a role called that.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('role-name')),
      'Front desk',
    );
    await tester.tap(find.byKey(const ValueKey('role-base')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Admin team').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('role-page-news')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('role-save')));
    await settle(tester);
    final made = cloud.roles.values.firstWhere((r) => r.name == 'Front desk');
    expect(made.base, UserRole.adminTeam);
    expect(made.pages, isNot(contains('news')));
    expect(made.pages, contains('week'));
    expect(find.text('Front desk'), findsOneWidget);

    // Jem has it; changing the role changes her, after asking.
    cloud.users[jem.id] = AppUser.fromJson({
      ...cloud.users[jem.id]!.toJson(),
      'role': 'admin_team',
      'pages': made.pages!.toList(),
      'role_id': made.id,
    });
    await tester.tap(find.byKey(const ValueKey('roles-done')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('manage-roles')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(ValueKey('role-${made.id}')),
        matching: find.textContaining('1 person'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Front desk'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('role-base')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('role-save')));
    await tester.pumpAndSettle();
    expect(find.text('Change 1 person too?'), findsOneWidget);
    expect(find.textContaining('signed out'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-role-change')));
    await settle(tester);
    expect(cloud.users[jem.id]!.role, UserRole.team);
    expect(cloud.users[jem.id]!.roleId, made.id);

    // Deleting it: Jem keeps what it gave her.
    await tester.tap(find.byKey(ValueKey('delete-role-${made.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('They keep'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-role')));
    await settle(tester);
    expect(cloud.roles.containsKey(made.id), isFalse);
    expect(find.text('Front desk'), findsNothing);
    expect(cloud.users[jem.id]!.roleId, isNull);
    expect(cloud.users[jem.id]!.role, UserRole.team);
    container.dispose();
  });

  testWidgets('users: first passwords for everyone not signed in yet, '
      'filters, and a head needs a department', (tester) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final jem = cloud.addUser('jem', 'unknown-1', name: 'Jem');
    final ivo = cloud.addUser('ivo', 'unknown-2', name: 'Ivo');
    final tori = cloud.addUser('tori', 'unknown-3', name: 'Tori');
    cloud.addUser('old', 'old-pass-1', name: 'Old Hand', active: false);
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 2400),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);

    // Three have never signed in (the admin has; a switched-off account
    // isn't counted).
    expect(find.text('3 people haven’t signed in yet.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('users-filter-waiting')));
    await tester.pump();
    expect(find.byKey(const ValueKey('user-jem')), findsOneWidget);
    expect(find.byKey(const ValueKey('user-admin')), findsNothing);
    expect(find.byKey(const ValueKey('user-old')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('users-filter-off')));
    await tester.pump();
    expect(find.byKey(const ValueKey('user-old')), findsOneWidget);
    expect(find.byKey(const ValueKey('user-jem')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('users-filter-all')));
    await tester.pump();

    // Passwords for two of them at once, shown together.
    await tester.tap(find.byKey(const ValueKey('users-setup')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('setup-${tori.id}')));
    await tester.pump();
    expect(find.text('Make 2 passwords'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('setup-confirm')));
    await settle(tester);
    final shown = tester
        .widget<SelectableText>(find.byKey(const ValueKey('setup-credentials')))
        .data!;
    for (final u in [jem, ivo]) {
      final password = cloud.userPasswords[u.id]!;
      expect(password, isNot(startsWith('unknown')));
      expect(shown, contains('${u.fullName}: ${u.username} / $password'));
    }
    expect(cloud.userPasswords[tori.id], 'unknown-3');
    expect(shown, isNot(contains('Tori')));
    await tester.tap(find.byKey(const ValueKey('setup-done')));
    await tester.pumpAndSettle();

    // Tapping someone opens them; Head without a department is refused.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('user-ivo')),
        matching: find.text('Ivo'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit Ivo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('user-access')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(ReportAccess.head.label).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('user-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Choose the department they head'), findsOne);
    expect(cloud.users[ivo.id]!.reportAccess, ReportAccess.employee);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('settings: search finds a setting and opens it; a phone gets '
      'a menu with a way back', (tester) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 2400),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    // Grouped parts, always beside the page.
    for (final id in [
      'you',
      'appearance',
      'people',
      'business',
      'connections',
      'data',
      'updates',
      'help',
    ]) {
      expect(find.byKey(ValueKey('settings-cat-$id')), findsOneWidget);
    }
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'currency',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('settings-result-business')), findsOne);
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'zzqx',
    );
    await tester.pump();
    expect(find.text('Nothing found'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'encryption',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('settings-result-backup-password')),
    );
    await settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('settings-heading'))).data,
      'Data',
    );
    expect(find.text('Backup encryption'), findsOneWidget);
    // Opens there next time too.
    expect(container.read(uiPrefProvider).get('settings.category'), 'data');

    // A phone: the menu, a part, and back.
    tester.view.physicalSize = const Size(390, 844);
    await settle(tester);
    expect(find.byKey(const ValueKey('settings-cat-people')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-heading')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('settings-heading'))).data,
      'People',
    );
    expect(find.byKey(const ValueKey('add-user')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await settle(tester);
    expect(find.byKey(const ValueKey('settings-cat-help')), findsOneWidget);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('accounts: the sign-in screen fits a phone', (tester) async {
    cloud.addUser('harper', 'harper-pass-1', role: UserRole.adminTeam);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(360, 740),
    );
    expect(find.byKey(const ValueKey('login-remember')), findsOneWidget);
    await signIn(tester, 'harper', 'harper-pass-1', remember: true);
    expect(container.read(currentUserProvider)?.username, 'harper');
    container.dispose();
  });

  test('usernames are suggested from names', () {
    expect(AppUser.suggestUsername('Mary Wanjiku'), 'mary.wanjiku');
    expect(AppUser.suggestUsername('  Director/Logan '), 'director.logan');
    expect(AppUser.suggestUsername('Morgan Example'), 'morgan.example');
    expect(AppUser.suggestUsername('Jo'), 'jo1');
    expect(AppUser.suggestUsername('Ellis', taken: ['ellis']), 'ellis2');
    expect(AppUser.suggestUsername('Zoë O’Neil'), 'zoe.oneil');
    for (final n in ['Mary Wanjiku', 'Director/Logan', 'Jo', 'Zoë O’Neil']) {
      expect(
        AppUser.usernamePattern.hasMatch(AppUser.suggestUsername(n)),
        true,
      );
    }
  });

  // ------------------------------------------------------- daily reports ---

  Map<String, Object?> seedReport(
    int id,
    int userId,
    int? dept, {
    String status = 'done',
    String review = 'submitted',
    String? date = '2026-11-09',
    String? due,
    String urgency = 'normal',
    int? assignedBy,
    Map<String, int> outputs = const {},
    String description = 'Work done',
  }) => cloud.reports[id] = {
    'id': id,
    'user_id': userId,
    'assigned_by': assignedBy,
    'department_id': dept,
    'report_date': status == 'done' ? date : null,
    'description': description,
    'details': '',
    'reference': '',
    'outputs': outputs,
    'status': status,
    'blocker': status == 'blocked' ? 'Clinic closed' : '',
    'urgency': urgency,
    'due_date': due,
    'review': status == 'done' ? review : 'none',
    'submitted_at': status == 'done' ? '${date}T07:00:00Z' : null,
    'created_at': '2026-11-09T07:00:00Z',
    // Seen already, as everything there was when opened_at came in.
    'opened_at': '2026-11-09T07:00:00Z',
    'updated_at': '2026-11-09T07:00:00Z',
  };

  /// Picks [item] from the menu under the chip [chip] in New task.
  Future<void> choose(WidgetTester tester, String chip, String item) async {
    await tester.tap(find.byKey(ValueKey(chip)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(item)).last);
    await tester.pumpAndSettle();
  }

  /// Whether the chip [chip] in New task reads [text].
  bool chipSays(String chip, String text) => find
      .descendant(of: find.byKey(ValueKey(chip)), matching: find.text(text))
      .evaluate()
      .isNotEmpty;

  /// Lets the task panel save what was typed (it saves once typing stops).
  Future<void> autosaved(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
  }

  /// A task's title (rich text, with its urgency after it).
  Finder taskTitle(String text) =>
      find.textContaining(text, findRichText: true);

  /// The Daily reports tab whose label starts with [label].
  Finder reportsTab(String label) => find.descendant(
    of: find.byKey(const ValueKey('section-tabs')),
    matching: find.byWidgetPredicate(
      (w) => w is Text && (w.data ?? '').startsWith(label),
    ),
  );

  Future<void> openReportsTab(WidgetTester tester, String label) async {
    // On a phone the tabs scroll sideways.
    await tester.ensureVisible(reportsTab(label));
    await tester.pumpAndSettle();
    await tester.tap(reportsTab(label));
    await settle(tester);
  }

  /// [f] inside a board's column: toDo, review or approved.
  Finder inColumn(String column, Finder f) =>
      find.descendant(of: find.byKey(ValueKey('board-$column')), matching: f);

  /// Picks [item] (send, take-back, approve, return, open) from task
  /// [id]'s ⋯ menu on a board.
  Future<void> cardMenu(WidgetTester tester, int id, String item) async {
    await tester.ensureVisible(find.byKey(ValueKey('board-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('board-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('board-$item-$id')));
    await tester.pumpAndSettle();
  }

  /// Types [value] into a count stepper.
  Future<void> enterCount(WidgetTester tester, String key, String value) =>
      tester.enterText(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(TextField),
        ),
        value,
      );

  testWidgets('daily reports: an employee adds activity done and plans', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'amina', 'amina-pass-1', stay: true);
    await settle(tester);
    expect(container.read(navTabProvider), AppTab.start);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    // Everything the page opens with comes in one call.
    expect(cloud.calls.where((c) => c == 'report_start'), hasLength(1));
    expect(find.byKey(const ValueKey('my-today')), findsOneWidget);
    expect(
      inColumn('toDo', find.text('Nothing to do. Add one with New task.')),
      findsOneWidget,
    );
    // Employees: their own board only.
    expect(reportsTab('My week'), findsOneWidget);
    expect(reportsTab('Team'), findsNothing);
    expect(reportsTab('Sent for review'), findsNothing);
    expect(reportsTab('To review'), findsNothing);

    // Work already done, from the full form: sent for review, dated today.
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'New task'), findsOneWidget);
    expect(chipSays('new-status', 'To do'), isTrue);
    await choose(tester, 'new-status', 'task-mode-done');
    // Dated today and sent to the head of the department.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-done-note')),
        matching: find.textContaining('Mon 9 Nov'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('sent to Hana to review'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Lodged visa applications',
    );
    await enterCount(tester, 'output-visa_lodgements', '3');
    await choose(tester, 'new-urgency', 'urgency-high');
    expect(find.text('Send for review'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    final done = cloud.reports.values.single;
    expect(done['outputs'], {'visa_lodgements': 3});
    expect(done['user_id'], 1);
    expect(done['status'], 'done');
    expect(done['review'], 'submitted');
    expect(done['report_date'], '2026-11-09');
    expect(done['urgency'], 'high');
    expect(
      inColumn('review', taskTitle('Lodged visa applications')),
      findsOneWidget,
    );

    // Plan tasks: To do to start with, then Save and add another.
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    expect(chipSays('new-status', 'To do'), isTrue);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Call the embassy',
    );
    // The urgency used last is remembered.
    expect(chipSays('new-urgency', 'High'), isTrue);
    await choose(tester, 'new-urgency', 'urgency-normal');
    // Tomorrow's tile; the button says where it goes.
    await tester.tap(find.byKey(const ValueKey('due-2026-11-10')));
    await tester.pump();
    expect(find.text('Add to tomorrow'), findsOneWidget);
    // Create another: it stays open for the next one.
    await tester.tap(find.byKey(const ValueKey('report-save-another')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('added-list')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Chase medical results',
    );
    await tester.tap(find.byKey(const ValueKey('report-save-another')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    final call = cloud.reports.values.firstWhere(
      (r) => r['description'] == 'Call the embassy',
    );
    expect(call['status'], 'to_do');
    expect(call['due_date'], '2026-11-10');
    expect(call['report_date'], isNull);
    final chase = cloud.reports.values.firstWhere(
      (r) => r['description'] == 'Chase medical results',
    );
    expect(chase['status'], 'to_do');
    expect(
      inColumn('toDo', taskTitle('Chase medical results')),
      findsOneWidget,
    );

    // No add box any more: New task in the bar over the board.
    expect(find.byKey(const ValueKey('quick-task')), findsNothing);
    expect(find.textContaining('What are you working on'), findsNothing);
    expect(find.byKey(const ValueKey('my-board-bar')), findsOneWidget);

    // The card's menu marks it blocked, asking why first; it stays in
    // To do.
    final callId = call['id'] as int;
    final callCard = find.byKey(ValueKey('board-card-$callId'));
    Future<void> status(String code) async {
      await tester.ensureVisible(find.byKey(ValueKey('board-menu-$callId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('board-menu-$callId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('board-status-$callId-$code')));
      await tester.pumpAndSettle();
    }

    expect(inColumn('toDo', callCard), findsOneWidget);
    // No Start (Doing) any more: there's no Doing column.
    await tester.tap(find.byKey(ValueKey('board-menu-$callId')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('board-status-$callId-in_progress')),
      findsNothing,
    );
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await status('blocked');
    await tester.tap(find.byKey(const ValueKey('block-save')));
    await tester.pump();
    expect(find.textContaining('Say what is blocking it'), findsOneWidget);
    expect(cloud.reports[callId]!['status'], 'to_do');
    await tester.enterText(
      find.byKey(const ValueKey('block-reason')),
      'Waiting for the embassy to open',
    );
    await tester.tap(find.byKey(const ValueKey('block-save')));
    await settle(tester);
    expect(cloud.reports[callId]!['status'], 'blocked');
    expect(
      cloud.reports[callId]!['blocker'],
      'Waiting for the embassy to open',
    );
    // Still in To do, marked in red with why.
    expect(inColumn('toDo', callCard), findsOneWidget);
    expect(find.byKey(ValueKey('board-blocked-$callId')), findsOneWidget);
    expect(find.text('Waiting for the embassy to open'), findsOneWidget);

    // Mark done: the department records counts, so it asks what was done.
    await cardMenu(tester, callId, 'send');
    await tester.enterText(
      find.byKey(const ValueKey('submit-details')),
      'Booked the interview for Monday',
    );
    await enterCount(tester, 'submit-output-visa_lodgements', '1');
    await tester.enterText(
      find.byKey(const ValueKey('submit-note')),
      'Please check the date',
    );
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await settle(tester);
    final sent = cloud.reports[callId]!;
    expect(sent['review'], 'submitted');
    expect(sent['status'], 'done');
    expect(sent['report_date'], '2026-11-09');
    expect(sent['details'], 'Booked the interview for Monday');
    expect(cloud.comments.last, containsPair('body', 'Please check the date'));

    // Both are now In review, with when they were sent.
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('board-count-review')),
              matching: find.bySubtype<Text>(),
            ),
          )
          .data,
      '2',
    );
    expect(inColumn('review', taskTitle('Call the embassy')), findsOneWidget);
    expect(inColumn('review', find.textContaining('Sent ')), findsNWidgets(2));
    container.dispose();
  });

  testWidgets('daily reports: assign, notify, submit, return, resubmit, '
      'approve', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    cloud.addUser('otieno', 'otieno-pass-1', name: 'Otieno', departmentId: 1);
    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);

    // Grace assigns a task to two people at once, urgent, due tomorrow.
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('assign-task-top')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'Assign a task'), findsOneWidget);
    // People are chosen from a menu, one at a time. A department head can
    // assign to anyone.
    await tester.tap(find.byKey(const ValueKey('assign-person')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assign-3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('assign-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assigned-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('assign-person')));
    await tester.pumpAndSettle();
    // Who's chosen already isn't offered again.
    expect(find.byKey(const ValueKey('assign-1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('assign-3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assigned-3')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Audit January files',
    );
    await choose(tester, 'new-urgency', 'urgency-urgent');
    await tester.tap(find.byKey(const ValueKey('due-2026-11-10')));
    await tester.pump();
    expect(find.text('Assign to 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    expect(cloud.reports, hasLength(2));
    final task = cloud.reports.values.firstWhere((r) => r['user_id'] == 1);
    final id = task['id'] as int;
    expect(task['assigned_by'], 2);
    expect(task['status'], 'to_do');
    expect(task['urgency'], 'urgent');
    expect(task['due_date'], '2026-11-10');
    expect(
      cloud.notifications.where((n) => n['kind'] == 'assigned'),
      hasLength(2),
    );
    container.dispose();

    // Zawadi: a notification, and the task on her list, from Grace.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin, size: const Size(1600, 2600));
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-bell')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('report-bell')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('notifications-list')),
        matching: find.text('Grace assigned you a task'),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Mark read'), findsOneWidget);
    // Read only once she says so.
    expect(
      cloud.notifications.any((n) => n['user_id'] == 1 && n['read'] != true),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('notifications-read-all')));
    await settle(tester);
    expect(find.byTooltip('Mark read'), findsNothing);
    expect(
      cloud.notifications.every((n) => n['user_id'] != 1 || n['read'] == true),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('notifications-close')));
    await settle(tester);
    // On her board, from Grace.
    expect(
      find.descendant(
        of: find.byKey(ValueKey('board-card-$id')),
        matching: find.text('Grace'),
      ),
      findsOneWidget,
    );

    // She submits it; it goes to Grace.
    await cardMenu(tester, id, 'send');
    expect(find.textContaining('to Grace to review'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('submit-note')),
      'Checked 40 files',
    );
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await settle(tester);
    expect(cloud.reports[id]!['review'], 'submitted');
    // Waiting for review: In review, where she can only take it back.
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(
      inColumn('review', taskTitle('Audit January files')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('board-menu-$id')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('board-send-$id')), findsNothing);
    expect(find.byKey(ValueKey('board-take-back-$id')), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    container.dispose();

    // Grace: the Team board shows it under Needs review, with what was
    // done; returning needs a comment.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss, size: const Size(1600, 2600));
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    expect(reportsTab('1 to review'), findsOneWidget);
    expect(reportsTab('To review'), findsNothing);
    await openReportsTab(tester, 'Team');
    expect(
      inColumn('review', taskTitle('Audit January files')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('board-whose-$id')),
        matching: find.textContaining('Zawadi'),
      ),
      findsOneWidget,
    );
    expect(cloud.comments.map((c) => c['body']), contains('Checked 40 files'));
    await tester.tap(find.byKey(ValueKey('return-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-confirm')));
    await tester.pumpAndSettle();
    expect(
      find.text('Add a comment so they know what to fix.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('review-comment')),
      'Include the February ones too',
    );
    await tester.tap(find.byKey(const ValueKey('review-confirm')));
    await settle(tester);
    expect(cloud.reports[id]!['review'], 'returned');
    expect(cloud.reports[id]!['status'], 'in_progress');
    container.dispose();

    // Zawadi: returned, with the comment; she resubmits.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin, size: const Size(1600, 2600));
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    expect(inColumn('toDo', find.text('Returned')), findsOneWidget);
    expect(
      find.textContaining('Include the February ones too', findRichText: true),
      findsWidgets,
    );
    await cardMenu(tester, id, 'send');
    // The dialog repeats what to fix. An assigned task keeps its title and
    // what was asked for; what was changed goes in the note.
    expect(
      find.text('Returned: Include the February ones too'),
      findsOneWidget,
    );
    expect(find.widgetWithText(AlertDialog, 'Send again'), findsWidgets);
    expect(find.byKey(const ValueKey('submit-title')), findsNothing);
    expect(find.byKey(const ValueKey('submit-details')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('submit-note')),
      'Checked 40 files and the February ones',
    );
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await settle(tester);
    expect(cloud.reports[id]!['review'], 'submitted');
    expect(
      cloud.comments.map((c) => c['body']),
      contains('Checked 40 files and the February ones'),
    );
    container.dispose();

    // Grace approves it from the task itself (one tap); the timeline shows
    // it all.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss, size: const Size(1600, 2600));
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    // The title opens it (the buttons below it act at once).
    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('board-card-$id')),
        matching: taskTitle('Audit January files'),
      ),
    );
    await settle(tester);
    expect(find.byKey(const ValueKey('task-id')), findsOneWidget);
    expect(
      find.textContaining('Include the February ones too', findRichText: true),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('approve-report')));
    await settle(tester);
    expect(cloud.reports[id]!['review'], 'approved');
    expect(
      [
        for (final c in reportChangesFor(cloud, id))
          if (c != 'created' && c != 'edited') c,
      ],
      ['submitted', 'returned', 'submitted', 'approved'],
    );
    expect(
      cloud.notifications.where((n) => n['user_id'] == 1).map((n) => n['kind']),
      containsAll(['assigned', 'returned', 'approved']),
    );
    container.dispose();
  });

  testWidgets('phone: swipe a card right to approve, left to return', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(60, 1, 2, description: 'Lodged visas');
    seedReport(61, 1, 2, description: 'Sent offer letters');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(390, 1400),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    // "Team" on a phone.
    await openReportsTab(tester, 'Team');
    final first = find.byKey(const ValueKey('board-card-60'));
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    await tester.drag(first, const Offset(300, 0));
    await settle(tester);
    expect(cloud.reports[60]!['review'], 'approved');

    // Left: returning still asks why.
    final second = find.byKey(const ValueKey('board-card-61'));
    await tester.ensureVisible(second);
    await tester.pumpAndSettle();
    await tester.drag(second, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(cloud.reports[61]!['review'], 'submitted');
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: search by words, a name or #id', (tester) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    cloud.addUser('otieno', 'otieno-pass-1', name: 'Otieno', departmentId: 1);
    cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
    );
    seedReport(10, 1, 2, description: 'Visa lodgement for Zoë');
    seedReport(11, 2, 1, description: 'Offer letters sent');
    seedReport(12, 2, 1, status: 'to_do', description: 'Phone the bank');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    Future<void> search(String text) async {
      if (find.byKey(const ValueKey('task-search')).evaluate().isEmpty) {
        await tester.tap(find.byKey(const ValueKey('search-open')));
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.byKey(const ValueKey('task-search')), text);
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
    }

    await search('#11');
    expect(find.text('1 task matching “#11”'), findsOneWidget);
    expect(taskTitle('Offer letters sent'), findsOneWidget);
    await search('otieno');
    expect(find.text('2 tasks matching “otieno”'), findsOneWidget);
    await search('visa');
    expect(taskTitle('Visa lodgement for Zoë'), findsOneWidget);
    await search('nothing like this');
    expect(find.textContaining('Nothing matches'), findsOneWidget);
    // Without internet it says so, and can be tried again.
    cloud.offline = true;
    await search('otieno');
    expect(find.byKey(const ValueKey('search-failed')), findsOneWidget);
    expect(find.textContaining('Nothing matches'), findsNothing);
    cloud.offline = false;
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('search-failed')),
        matching: find.text('Try again'),
      ),
    );
    await settle(tester);
    expect(find.text('2 tasks matching “otieno”'), findsOneWidget);
    container.dispose();
  });

  testWidgets('daily reports: the team view, the head’s department', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    cloud.addUser('otieno', 'otieno-pass-1', name: 'Otieno', departmentId: 1);
    cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
    );
    seedReport(
      10,
      1,
      2,
      status: 'blocked',
      due: '2026-11-08',
      description: 'Waiting on clinic',
    );
    seedReport(
      11,
      3,
      1,
      outputs: {'applications_submitted': 4},
      description: 'Submitted applications',
    );

    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    // No department of her own: straight to the team board.
    expect(find.byKey(const ValueKey('team-board')), findsOneWidget);
    // The blocked one, red note.
    expect(taskTitle('Waiting on clinic'), findsOneWidget);
    expect(
      find.textContaining('Clinic closed', findRichText: true),
      findsOneWidget,
    );
    // The figures are on a page of their own.
    expect(find.text('Who has reported'), findsNothing);
    await openReportsTab(tester, 'Insights');
    expect(find.text('Who has reported'), findsOneWidget);
    expect(find.byKey(const ValueKey('team-board')), findsNothing);
    expect(find.textContaining('Applications submitted: 4'), findsWidgets);
    Finder stat(String key, String value) => find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.text(value),
    );
    expect(stat('stat-total', '1'), findsOneWidget);
    expect(stat('stat-overdue', '1'), findsOneWidget);

    // A department's totals: its work on the board, and the figures
    // follow.
    await tester.tap(find.text('Admissions & Applications').last);
    await settle(tester);
    expect(find.byKey(const ValueKey('team-board')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-department')),
        matching: find.text('Admissions & Applications'),
      ),
      findsOneWidget,
    );
    await openReportsTab(tester, 'Insights');
    expect(stat('stat-overdue', '0'), findsOneWidget);
    container.dispose();

    // The Visa head sees Visa only.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin, size: const Size(1600, 2600));
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    expect(taskTitle('Submitted applications'), findsNothing);
    expect(taskTitle('Waiting on clinic'), findsWidgets);
    await openReportsTab(tester, 'Insights');
    expect(find.text('Visa Processing & Documentation'), findsWidgets);
    expect(find.text('Admissions & Applications'), findsNothing);
    container.dispose();
  });

  testWidgets('departments: the admin makes their own and puts people in '
      'them', (tester) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final zawadi = cloud.addUser(
      'zawadi',
      'zawadi-pass1',
      name: 'Zawadi',
      departmentId: 2,
    );
    final otieno = cloud.addUser('otieno', 'otieno-pass-1', name: 'Otieno');
    final ruth = cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
    );
    // Something recorded under department 2: it can't be deleted.
    seedReport(70, zawadi.id, 2, description: 'Lodged visas');
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 3000),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);
    Finder inCard(int id, Finder f) => find.descendant(
      of: find.byKey(ValueKey('department-$id')),
      matching: f,
    );
    // Each department shows who is in it; the rest are listed apart.
    expect(inCard(2, find.textContaining('Zawadi')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('departments-unplaced')),
        matching: find.textContaining('Otieno'),
      ),
      findsOneWidget,
    );

    // A new department, then straight on to who is in it.
    await tester.tap(find.byKey(const ValueKey('add-department')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('department-name')),
      'Customer Care',
    );
    await tester.enterText(
      find.byKey(const ValueKey('department-outputs')),
      'Calls made\nComplaints resolved\n\nCalls made',
    );
    await tester.tap(find.byKey(const ValueKey('department-save')));
    await settle(tester);
    final care = cloud.departments.firstWhere(
      (d) => d['name'] == 'Customer Care',
    );
    final careId = care['id'] as int;
    expect(care['outputs'], [
      {'key': 'calls_made', 'label': 'Calls made'},
      {'key': 'complaints_resolved', 'label': 'Complaints resolved'},
    ]);
    expect(find.byKey(const ValueKey('members-save')), findsOneWidget);
    // Zawadi moves over and heads it; Otieno joins; a manager can't be
    // made head (they see every department already).
    await tester.tap(find.byKey(ValueKey('member-${zawadi.id}')));
    await tester.pump();
    expect(find.textContaining('moves here from'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('member-head-${zawadi.id}')));
    await tester.tap(find.byKey(ValueKey('member-${otieno.id}')));
    await tester.tap(find.byKey(ValueKey('member-${ruth.id}')));
    await tester.pump();
    expect(
      tester
          .widget<FilterChip>(find.byKey(ValueKey('member-head-${ruth.id}')))
          .onSelected,
      isNull,
    );
    await tester.tap(find.byKey(ValueKey('member-${ruth.id}')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('members-save')));
    await settle(tester);
    expect(cloud.users[zawadi.id]!.departmentId, careId);
    expect(cloud.users[zawadi.id]!.reportAccess, ReportAccess.head);
    expect(cloud.users[otieno.id]!.departmentId, careId);
    expect(cloud.users[ruth.id]!.departmentId, isNull);
    expect(inCard(careId, find.textContaining('Head')), findsWidgets);
    expect(inCard(2, find.textContaining('Zawadi')), findsNothing);

    // From the list of those not in one: Ruth, two taps.
    await tester.tap(find.byKey(ValueKey('unplaced-${ruth.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('unplaced-${ruth.id}-1')).last);
    await settle(tester);
    expect(cloud.users[ruth.id]!.departmentId, 1);
    expect(cloud.users[ruth.id]!.reportAccess, ReportAccess.manager);
    expect(find.byKey(ValueKey('unplaced-${ruth.id}')), findsNothing);

    // Moved up: one place earlier.
    final before = cloud.departments.indexWhere((d) => d['id'] == careId);
    await tester.tap(find.byKey(ValueKey('department-menu-$careId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move up').last);
    await settle(tester);
    final sorted = [...cloud.departments]
      ..sort((x, y) => (x['position'] as int).compareTo(y['position'] as int));
    expect(sorted.indexWhere((d) => d['id'] == careId), before - 1);

    // Delete: one never used goes (Ruth is left without a department);
    // one with history is offered to be switched off.
    await tester.tap(find.byKey(const ValueKey('department-menu-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('department-delete-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('department-delete-confirm')));
    await settle(tester);
    expect(cloud.departments.any((d) => d['id'] == 1), isFalse);
    expect(cloud.users[ruth.id]!.departmentId, isNull);
    await tester.tap(find.byKey(const ValueKey('department-menu-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('department-delete-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('department-delete-confirm')));
    await settle(tester);
    expect(find.byKey(const ValueKey('department-switch-off')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('department-switch-off')));
    await settle(tester);
    expect(cloud.departments.firstWhere((d) => d['id'] == 2)['active'], false);

    // Users offers the same departments.
    await tester.ensureVisible(find.byKey(const ValueKey('add-user')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-user')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('user-department')), findsOneWidget);
    expect(find.byKey(const ValueKey('user-access')), findsOneWidget);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('departments: a switched-off head keeps their place', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    final mary = cloud.addUser(
      'mary',
      'mary-pass-12',
      name: 'Mary',
      departmentId: 2,
      reportAccess: ReportAccess.head,
      active: false,
    );
    final tom = cloud.addUser('tom', 'tom-pass-123', name: 'Tom');
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 3000),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);
    // Tom joins Mary's department from the list of those not in one.
    await tester.tap(find.byKey(ValueKey('unplaced-${tom.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('unplaced-${tom.id}-2')).last);
    await settle(tester);
    expect(cloud.users[tom.id]!.departmentId, 2);
    expect(cloud.users[mary.id]!.departmentId, 2);
    expect(cloud.users[mary.id]!.reportAccess, ReportAccess.head);

    // Saved from the members list too.
    await tester.tap(find.byKey(const ValueKey('department-people-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('members-save')));
    await settle(tester);
    expect(cloud.users[mary.id]!.departmentId, 2);
    expect(cloud.users[mary.id]!.reportAccess, ReportAccess.head);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  test('operations report exports: Excel sheets and a real PDF', () async {
    final summary = ReportSummary.fromJson({
      'from': '2026-11-03',
      'to': '2026-11-09',
      'today': '2026-11-09',
      'working_days': 5,
      'status': {'done': 1, 'blocked': 1},
      'review': {'approved': 1},
      'departments': [
        {
          'id': 1,
          'name': 'Admissions & Applications',
          'activities': 2,
          'completed': 1,
          'open': 1,
          'blocked': 1,
          'awaiting': 0,
          'people': 1,
          'outputs': {'applications_submitted': 4},
        },
      ],
      'compliance': [
        {
          'id': 1,
          'full_name': 'Otieno',
          'department_name': 'Admissions & Applications',
          'days_submitted': 3,
          'entries': 4,
          'submitted_today': true,
          'last_date': '2026-11-09',
        },
      ],
      'overdue': [],
      'attention': [],
    });
    final entry = ActivityReport.fromJson({
      'id': 1,
      'user_id': 1,
      'user_name': 'Otieno',
      'department_id': 1,
      'department_name': 'Admissions & Applications',
      'report_date': '2026-11-09',
      'description': 'Submitted applications — Zoë’s file',
      'outputs': {'applications_submitted': 4},
      'status': 'done',
      'review': 'approved',
      'urgency': 'high',
      'submitted_at': '2026-11-09T09:00:00Z',
    });
    final report = OperationsReport(
      title: 'Weekly Performance Report',
      periodLabel: '3 Nov 2026 – 9 Nov 2026',
      filtersLabel: 'All departments · Everyone',
      generatedBy: 'Ruth',
      generatedAt: DateTime(2026, 11, 9, 17),
      summary: summary,
      entries: [entry],
      departments: [
        Department.fromJson({
          'id': 1,
          'name': 'Admissions & Applications',
          'outputs': [
            {
              'key': 'applications_submitted',
              'label': 'Applications submitted',
            },
          ],
        }),
      ],
    );
    expect(report.outputsText(1, entry.outputs), 'Applications submitted 4');
    expect(
      report.fileStem,
      'weekly_performance_report_2026-11-03_to_2026-11-09',
    );

    final xlsx = Excel.decodeBytes(operationsReportToExcel(report));
    expect(
      xlsx.tables.keys,
      containsAll(['Summary', 'Departments', 'Entries', 'Compliance']),
    );
    final entries = xlsx.tables['Entries']!;
    expect(entries.rows[1][0]?.value.toString(), '#1');
    expect(entries.rows[1][2]?.value.toString(), 'Otieno');

    final pdf = await operationsReportToPdf(report, fonts: filePrintFonts());
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(pdf.length, greaterThan(2000));
  });

  testWidgets('to-do: a personal list on every device, sent to Daily '
      'reports when wanted', (tester) async {
    final aminaId = cloud
        .addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2)
        .id;
    // Someone to review it: the head of the department.
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    expect(find.text('Nothing on your list'), findsOneWidget);

    // Enter adds; a pasted list adds a line each.
    final input = find.byKey(const ValueKey('todo-input'));
    await tester.enterText(input, 'Call the embassy');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.enterText(input, '- Print COE letters\n- Book interview\n');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('0 of 3 done today'), findsOneWidget);
    // Saved with the account, not only here.
    expect(cloud.todos[aminaId]!.values, hasLength(3));
    expect(
      find.textContaining(
        RegExp('same on all your devices', caseSensitive: false),
      ),
      findsOneWidget,
    );

    final ids = container.read(todoListProvider).map((t) => t.id).toList();
    await tester.tap(find.byKey(ValueKey('todo-tick-${ids[0]}')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('1 of 3 done today'), findsOneWidget);
    expect(find.text('Done 1'), findsOneWidget);

    // Delete with Undo.
    await tester.tap(find.byKey(ValueKey('todo-menu-${ids[2]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('Book interview'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('report-undo')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Book interview'), findsOneWidget);
    expect(cloud.todos[aminaId]![ids[2]]!['deleted'], isNot(true));
    container.dispose();

    // Another device (nothing kept on it): the same list.
    await tester.pumpWidget(const SizedBox());
    SharedPreferences.setMockInitialValues({});
    container = await pumpAccounts(tester, boss, size: const Size(390, 860));
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    expect(find.text('1 of 3 done today'), findsOneWidget);
    expect(find.text('Call the embassy'), findsOneWidget);

    // Looked at again with nothing new: nothing is drawn again.
    await container.read(todoListProvider.notifier).refresh();
    final was = container.read(todoListProvider);
    await container.read(todoListProvider.notifier).refresh();
    expect(container.read(todoListProvider), same(was));

    // Send to Daily reports: done ones are submitted, the rest listed.
    container.read(todoListProvider.notifier).edit([
      container.read(todoListProvider).singleWhere((t) => t.id == ids[1]).key,
    ], (t) => t.copyWith(due: DateTime(2026, 11, 16, 17, 30), dueTime: true));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('todo-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('todo-send-${ids[1]}')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-send-confirm')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final call = cloud.reports.values.singleWhere(
      (r) => r['description'] == 'Call the embassy',
    );
    expect(call['review'], 'submitted');
    final print = cloud.reports.values.singleWhere(
      (r) => r['description'] == 'Print COE letters',
    );
    expect(print['status'], 'to_do');
    // Its time goes with its day.
    expect(print['due_date'], '2026-11-16');
    expect(print['due_time'], '17:30:00');
    expect(
      cloud.reports.values.where((r) => r['description'] == 'Book interview'),
      isEmpty,
    );
    expect(find.byKey(ValueKey('todo-sent-${ids[0]}')), findsOneWidget);
    expect(find.byKey(ValueKey('todo-sent-${ids[1]}')), findsOneWidget);
    expect(cloud.todos[aminaId]![ids[0]]!['sent_id'], call['id']);
    // Only the unsent one is left to send.
    await tester.tap(find.byKey(const ValueKey('todo-send')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('todo-send-${ids[2]}')), findsOneWidget);
    expect(find.byKey(ValueKey('todo-send-${ids[0]}')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('phone-page-back')));
    await tester.pumpAndSettle();

    // Clear done, with Undo.
    await tester.ensureVisible(find.byKey(const ValueKey('todo-clear-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-clear-done')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Call the embassy'), findsNothing);
    // Cleared, not deleted: it stays in History.
    expect(
      (cloud.todos[aminaId]![ids[0]]!['extra'] as Map)['archived'],
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('app-toast-close')));
    await settle(tester);
    // Phones choose it from the line over the list.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('todo-view')),
        matching: find.byIcon(Icons.expand_more),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('todo-history')));
    await settle(tester);
    expect(find.text('Call the embassy'), findsOneWidget);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: a bad saved item is skipped, and a team change stays '
      'with its team', (tester) async {
    todoClock = () => DateTime(2026, 11, 18, 10);
    addTearDown(() => todoClock = DateTime.now);
    final amina = cloud.addUser(
      'amina',
      'amina-pass-1',
      name: 'Amina',
      departmentId: 2,
    );
    const old = '2026-01-01T00:00:00.000Z';
    cloud.todos[amina.id] = {
      1: {
        'id': 1,
        'title': 'Good one',
        'done': false,
        'changed_at': old,
        // Wrong types from an old or damaged copy: dropped, not fatal.
        'extra': {'steps': 'oops', 'pos': 'x', 'starred': 'yes', 'notes': 5},
      },
      2: {'id': 'two', 'title': 'No real id', 'changed_at': old},
    };
    cloud.teamTodos[2] = {
      10: {
        'id': 10,
        'title': 'Restock paper',
        'done': false,
        'changed_at': old,
        'extra': {},
        'team': true,
      },
    };
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1100),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    final list = container.read(todoListProvider.notifier);
    List<TodoItem> items() => container.read(todoListProvider);
    expect(items().map((t) => t.title), containsAll(['Good one']));
    expect(items().where((t) => t.title == 'No real id'), isEmpty);
    final good = items().singleWhere((t) => t.title == 'Good one');
    expect(good.steps, isEmpty);
    expect(good.starred, isFalse);
    final paper = items().singleWhere((t) => t.team);
    expect(paper.dept, 2);

    // Ticked offline, then Amina moves to another team before it is sent:
    // the tick never lands on the new team's list (or the old one).
    cloud.offline = true;
    list.toggle(paper.key);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    cloud.users[amina.id] = AppUser(
      id: amina.id,
      username: amina.username,
      fullName: amina.fullName,
      role: amina.role,
      departmentId: 1,
      reportAccess: amina.reportAccess,
    );
    cloud.teamTodos[1] = {};
    cloud.offline = false;
    await tester.runAsync(list.refresh);
    await settle(tester);
    expect(cloud.teamTodos[2]![10]!['done'], isFalse);
    expect(cloud.teamTodos[1], isEmpty);
    expect(items().where((t) => t.team), isEmpty);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: earlier, overdue, repeats, stars, the team list and '
      'History', (tester) async {
    // Wednesday 18 November, 10:00.
    todoClock = () => DateTime(2026, 11, 18, 10);
    addTearDown(() => todoClock = DateTime.now);
    final aminaId = cloud
        .addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2)
        .id;
    const old = '2026-01-01T00:00:00.000Z';
    cloud.todos[aminaId] = {
      1: {
        'id': 1,
        'title': 'Old task',
        'done': false,
        'changed_at': old,
        'extra': {'day': '2026-11-16'},
      },
      2: {
        'id': 2,
        'title': 'Late visa',
        'done': false,
        'changed_at': old,
        'extra': {'due': '2026-11-17'},
      },
      3: {
        'id': 3,
        'title': 'Check email',
        'done': false,
        'changed_at': old,
        'extra': {'repeat': 'weekdays'},
      },
      4: {
        'id': 4,
        'title': 'Plan trip',
        'done': false,
        'changed_at': old,
        'extra': {'later': true},
      },
    };
    cloud.teamTodos[2] = {
      10: {
        'id': 10,
        'title': 'Restock paper',
        'done': false,
        'changed_at': old,
        'extra': {},
        'team': true,
      },
    };
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1100),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    List<TodoItem> items() => container.read(todoListProvider);
    TodoItem item(int id, {bool team = false}) =>
        items().singleWhere((t) => t.id == id && t.team == team);

    expect(find.text('Unfinished from earlier 1'), findsOneWidget);
    expect(find.text('Overdue 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('todo-due-2')), findsOneWidget);
    expect(find.text('Today 1'), findsOneWidget);
    expect(
      find.text('Team list · Visa Processing & Documentation 1'),
      findsOneWidget,
    );
    // Later is folded away until asked for.
    expect(find.text('Plan trip'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('todo-later-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Plan trip'), findsOneWidget);

    // Bring the unfinished one to today.
    await tester.tap(find.byKey(const ValueKey('todo-carry-today')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-earlier')), findsNothing);
    expect(item(1).planned, DateTime(2026, 11, 18));
    expect(find.text('Today 2'), findsOneWidget);

    // A star keeps it at the top and is saved.
    await tester.tap(find.byKey(const ValueKey('todo-star-1')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect((cloud.todos[aminaId]![1]!['extra'] as Map)['starred'], isTrue);

    // Ticking a weekday item puts the next one on tomorrow, once.
    await tester.tap(find.byKey(const ValueKey('todo-tick-3')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final next = items().singleWhere(
      (t) => t.title == 'Check email' && !t.done,
    );
    expect(next.planned, DateTime(2026, 11, 19));
    expect(next.repeat, TodoRepeat.weekdays);
    expect(
      cloud.todos[aminaId]!.values.where((t) => t['title'] == 'Check email'),
      hasLength(2),
    );
    expect(find.text('1 of 3 done today'), findsOneWidget);
    // Untick and tick again: no second copy.
    await tester.tap(find.byKey(const ValueKey('todo-tick-3')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-tick-3')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(items().where((t) => t.title == 'Check email'), hasLength(2));

    // The team list: ticked for everyone, with who did it.
    await tester.tap(find.byKey(const ValueKey('todo-tick-10')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(cloud.teamTodos[2]![10]!['done'], isTrue);
    expect((cloud.teamTodos[2]![10]!['extra'] as Map)['done_by'], 'Amina');
    expect(find.text('Done by Amina'), findsOneWidget);
    // #team in the box adds to it.
    await tester.enterText(
      find.byKey(const ValueKey('todo-input')),
      '#team Order toner',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('todo-understood')), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(
      cloud.teamTodos[2]!.values.map((t) => t['title']),
      contains('Order toner'),
    );
    expect(
      cloud.todos[aminaId]!.values.map((t) => t['title']),
      isNot(contains('Order toner')),
    );

    // Typed words: a deadline with a time.
    await tester.enterText(
      find.byKey(const ValueKey('todo-input')),
      'Call the embassy by friday 3pm',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final call = items().singleWhere((t) => t.title == 'Call the embassy');
    expect(call.due, DateTime(2026, 11, 20, 15));
    expect(find.text('Due Fri 20 Nov 15:00'), findsOneWidget);

    // History: what got done, by day.
    await tester.tap(find.byKey(const ValueKey('todo-history')));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('todo-history-2026-11-18')),
      findsOneWidget,
    );
    expect(
      find.text('2 done this week · 2 in the last two weeks'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: what is not finished moves to the next day as '
      'yesterday’s unfinished', (tester) async {
    // Tuesday 17 November, 9:00.
    var now = DateTime(2026, 11, 17, 9);
    todoClock = () => now;
    addTearDown(() => todoClock = DateTime.now);
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    final input = find.byKey(const ValueKey('todo-input'));
    for (final line in ['Call the embassy', 'Print COE letters']) {
      await tester.enterText(input, line);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final ids = {
      for (final t in container.read(todoListProvider)) t.title: t.id,
    };
    await tester.tap(
      find.byKey(ValueKey('todo-tick-${ids['Print COE letters']}')),
    );
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Today 1'), findsOneWidget);

    // The next morning: the unfinished one waits at the top.
    now = DateTime(2026, 11, 18, 8);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.text('Yesterday’s unfinished 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('todo-today')), findsNothing);
    expect(find.text('Yesterday'), findsOneWidget);
    // The one finished yesterday is not carried over.
    expect(
      container
          .read(todoListProvider)
          .singleWhere((t) => t.title == 'Print COE letters')
          .done,
      isTrue,
    );
    // Opening it doesn't move it; bringing it to today does.
    await tester.tap(find.text('Call the embassy'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-edit-save')));
    await settle(tester);
    expect(find.text('Yesterday’s unfinished 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('todo-carry-today')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-earlier')), findsNothing);
    expect(find.text('Today 1'), findsOneWidget);
    // And it stays on today after the next sync.
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.text('Today 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: choices show under the box before adding', (
    tester,
  ) async {
    // Wednesday 18 November, 9:00.
    todoClock = () => DateTime(2026, 11, 18, 9);
    addTearDown(() => todoClock = DateTime.now);
    final aminaId = cloud
        .addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2)
        .id;
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    TodoItem item(String title) =>
        container.read(todoListProvider).singleWhere((t) => t.title == title);
    final input = find.byKey(const ValueKey('todo-input'));
    final options = find.byKey(const ValueKey('todo-options'));

    // Hidden until the box is used.
    expect(options, findsNothing);
    await tester.tap(input);
    await tester.pump();
    expect(options, findsOneWidget);

    // Choose, then type: the choices go with it.
    await tester.tap(find.byKey(const ValueKey('todo-opt-tomorrow')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-opt-star')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-opt-repeat')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-opt-repeat-weekly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-opt-notes')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('todo-opt-notes-field')),
      'Ask about the CAS',
    );
    await tester.pump();
    expect(options, findsOneWidget);
    await tester.enterText(input, 'Call the embassy');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final call = item('Call the embassy');
    expect(call.planned, DateTime(2026, 11, 19));
    expect(call.starred, isTrue);
    expect(call.repeat, TodoRepeat.weekly);
    expect(call.notes, 'Ask about the CAS');
    expect(
      (cloud.todos[aminaId]![call.id]!['extra'] as Map)['notes'],
      'Ask about the CAS',
    );
    // Cleared for the next one.
    expect(find.byKey(const ValueKey('todo-opt-clear')), findsNothing);
    expect(find.byKey(const ValueKey('todo-opt-notes-field')), findsNothing);

    // Words typed win over a choice.
    await tester.tap(find.byKey(const ValueKey('todo-opt-later')));
    await tester.pump();
    await tester.enterText(input, 'Print letters friday');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(item('Print letters').planned, DateTime(2026, 11, 20));
    expect(item('Print letters').later, isFalse);

    // More… opens the whole form for a new one; Add puts it on the list.
    await tester.enterText(input, 'Book interview');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-opt-more')));
    await tester.pumpAndSettle();
    expect(find.text('New to-do'), findsOneWidget);
    expect(find.byKey(const ValueKey('todo-edit-delete')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('todo-step-input')));
    await tester.enterText(
      find.byKey(const ValueKey('todo-step-input')),
      'Bring the passport',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-edit-save')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final booked = item('Book interview');
    expect(booked.steps.single.title, 'Bring the passport');
    expect(booked.planned, DateTime(2026, 11, 18));
    expect(find.text('Book interview'), findsOneWidget);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: select many, give to a colleague, a gift shows as '
      'new', (tester) async {
    final aminaId = cloud
        .addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2)
        .id;
    final zawadiId = cloud
        .addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2)
        .id;
    const old = '2026-01-01T00:00:00.000Z';
    cloud.todos[aminaId] = {
      1: {
        'id': 1,
        'title': 'Scan passports',
        'done': false,
        'changed_at': old,
        'extra': {},
      },
      2: {
        'id': 2,
        'title': 'File receipts',
        'done': false,
        'changed_at': old,
        'extra': {},
      },
      3: {
        'id': 3,
        'title': 'Email Otieno',
        'done': false,
        'changed_at': old,
        'extra': {'notes': 'About the COE'},
      },
      4: {
        'id': 4,
        'title': 'Check the CAS',
        'done': false,
        'changed_at': old,
        'extra': {
          'from': {'id': zawadiId, 'name': 'Zawadi'},
          'new': true,
        },
      },
    };
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    // A colleague's gift shows as a count before the page is opened.
    expect(find.byKey(const ValueKey('todo-new-count')), findsWidgets);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-new-4')), findsOneWidget);
    expect(find.text('From Zawadi'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-new-4')), findsNothing);
    expect(find.byKey(const ValueKey('todo-new-count')), findsNothing);
    expect((cloud.todos[aminaId]![4]!['extra'] as Map)['new'], isNot(true));

    // Select two and tick them together.
    await tester.tap(find.byKey(const ValueKey('todo-page-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select items'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-select-1')));
    await tester.tap(find.byKey(const ValueKey('todo-select-2')));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('todo-bulk-done')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(cloud.todos[aminaId]![1]!['done'], isTrue);
    expect(cloud.todos[aminaId]![2]!['done'], isTrue);
    expect(cloud.todos[aminaId]![3]!['done'], isFalse);
    // Then delete two at once, with Undo.
    expect(find.byKey(const ValueKey('todo-select-bar')), findsNothing);
    await tester.longPress(find.text('Scan passports'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-select-2')));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('todo-bulk-delete')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Scan passports'), findsNothing);
    expect(cloud.todos[aminaId]![1]!['deleted'], isTrue);
    await tester.tap(find.byKey(const ValueKey('report-undo')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Scan passports'), findsOneWidget);
    expect(cloud.todos[aminaId]![1]!['deleted'], isNot(true));

    // Give one to Zawadi: it lands on her list, from Amina, with the notes.
    await tester.tap(find.byKey(const ValueKey('todo-menu-3')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Give to a colleague'));
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('todo-person-$zawadiId')));
    await settle(tester);
    final gift = cloud.todos[zawadiId]!.values.single;
    expect(gift['title'], 'Email Otieno');
    final extra = gift['extra'] as Map;
    expect(extra['notes'], 'About the COE');
    expect(extra['new'], isTrue);
    expect((extra['from'] as Map)['name'], 'Amina');
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: quick add from any page, the end-of-day reminder and '
      'ticked by itself when its task is done', (tester) async {
    // Monday 16 November, 16:00.
    var now = DateTime(2026, 11, 16, 16);
    todoClock = () => now;
    addTearDown(() => todoClock = DateTime.now);
    final aminaId = cloud
        .addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2)
        .id;
    const old = '2026-01-01T00:00:00.000Z';
    seedReport(77, aminaId, 2, status: 'to_do', description: 'Book interview');
    cloud.todos[aminaId] = {
      1: {
        'id': 1,
        'title': 'Book interview',
        'done': false,
        'changed_at': old,
        'sent_id': 77,
        'extra': {},
      },
    };
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1400, 1000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);

    // T on any page: a to-do, with its words understood.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('quick-todo-input')),
      'Print COE letters tomorrow',
    );
    await tester.pump();
    expect(find.text('Tomorrow'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-todo-add')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final added = container
        .read(todoListProvider)
        .singleWhere((t) => t.title == 'Print COE letters');
    expect(added.planned, DateTime(2026, 11, 17));
    expect(
      cloud.todos[aminaId]!.values.map((t) => t['title']),
      contains('Print COE letters'),
    );
    // And the button in the top bar.
    await tester.tap(find.byKey(const ValueKey('quick-todo')).first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('quick-todo-input')),
      'Water the plants',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(
      container.read(todoListProvider).map((t) => t.title),
      contains('Water the plants'),
    );
    await tester.tap(find.byKey(const ValueKey('quick-todo-open')));
    await settle(tester);
    expect(container.read(navTabProvider), AppTab.todo);
    expect(find.byKey(const ValueKey('todo-sent-1')), findsOneWidget);
    expect(find.text('#77 · On your task list'), findsOneWidget);

    // Finished in Daily reports: ticked here too.
    cloud.reports[77]!['status'] = 'done';
    cloud.reports[77]!['review'] = 'submitted';
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    final booked = container
        .read(todoListProvider)
        .singleWhere((t) => t.id == 1);
    expect(booked.done, isTrue);
    expect(booked.autoTicked, isTrue);
    expect(find.text('#77 · Awaiting review'), findsOneWidget);

    // Done but not sent; at 16:30 the reminder offers to send it.
    final plants = container
        .read(todoListProvider)
        .singleWhere((t) => t.title == 'Water the plants');
    await tester.tap(find.byKey(ValueKey('todo-tick-${plants.id}')));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-reminder')), findsNothing);
    now = DateTime(2026, 11, 16, 16, 31);
    await tester.pump(const Duration(seconds: 61));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-reminder')), findsOneWidget);
    expect(
      find.text('You finished 1 thing today. Send it to My week?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Review'));
    await settle(tester);
    expect(find.byKey(ValueKey('todo-send-${plants.id}')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    // Only once a day.
    ScaffoldMessenger.of(
      tester.element(find.byKey(const ValueKey('todo-input'))),
    ).clearSnackBars();
    await tester.pump(const Duration(seconds: 61));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-reminder')), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('to-do: details open beside the list on a wide screen, and a '
      'reminder comes at a to-do’s time', (tester) async {
    // Monday 16 November, 14:58.
    var now = DateTime(2026, 11, 16, 14, 58);
    todoClock = () => now;
    addTearDown(() => todoClock = DateTime.now);
    final aminaId = cloud
        .addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2)
        .id;
    const old = '2026-01-01T00:00:00.000Z';
    cloud.todos[aminaId] = {
      1: {
        'id': 1,
        'title': 'Call the embassy',
        'done': false,
        'changed_at': old,
        'extra': {'day': '2026-11-16', 'due': '2026-11-16T15:00'},
      },
      2: {
        'id': 2,
        'title': 'Print letters',
        'done': false,
        'changed_at': old,
        'extra': {'day': '2026-11-16'},
      },
    };
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    container.read(appActionsProvider).selectTab(AppTab.todo);
    await settle(tester);

    // Nothing open: what has a time today.
    expect(find.byKey(const ValueKey('todo-pane-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('todo-pane-timed-1')), findsOneWidget);

    Finder title(String key, String text) => find.descendant(
      of: find.byKey(ValueKey('row-$key')),
      matching: find.text(text),
    );
    await tester.tap(title('p2', 'Print letters'));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-pane')), findsOneWidget);
    expect(find.byKey(const ValueKey('todo-pane-saved')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('todo-edit-field')),
      'Print COE letters',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('todo-pane-saved')), findsNothing);

    // Another one opened: the change is saved first.
    await tester.tap(title('p1', 'Call the embassy'));
    await settle(tester);
    expect(
      container.read(todoListProvider).singleWhere((t) => t.id == 2).title,
      'Print COE letters',
    );
    expect(
      find.text('You’ll get a reminder at 15:00 while S&A Hub is open.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('todo-pane-close')));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-pane-empty')), findsOneWidget);

    // 15:00: the reminder, and Open shows it.
    expect(find.byKey(const ValueKey('todo-reminder')), findsNothing);
    now = DateTime(2026, 11, 16, 15, 0, 30);
    await tester.pump(const Duration(seconds: 61));
    await settle(tester);
    expect(find.text('It’s time: Call the embassy'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-pane')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('todo-edit-field')))
          .controller!
          .text,
      'Call the embassy',
    );

    // Only once.
    ScaffoldMessenger.of(
      tester.element(find.byKey(const ValueKey('todo-input'))),
    ).clearSnackBars();
    now = DateTime(2026, 11, 16, 15, 2);
    await tester.pump(const Duration(seconds: 61));
    await settle(tester);
    expect(find.byKey(const ValueKey('todo-reminder')), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: Review updates by itself when work is '
      'submitted', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    expect(taskTitle('Lodged six visas'), findsNothing);

    // Zawadi submits on her own device; Grace touches nothing.
    seedReport(40, 1, 2, description: 'Lodged six visas');
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(inColumn('review', taskTitle('Lodged six visas')), findsOneWidget);
    expect(find.byKey(const ValueKey('approve-40')), findsOneWidget);
    expect(reportsTab('1 to review'), findsOneWidget);
    container.dispose();
  });

  testWidgets('daily reports: your own returned task can be renamed when '
      'resubmitted', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    final r = seedReport(41, 1, 2, description: 'Lodged visas');
    r['review'] = 'returned';
    r['status'] = 'in_progress';
    r['report_date'] = null;
    r['details'] = 'Six lodged';
    // Someone to review it: the head of the department.
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    expect(inColumn('toDo', find.text('Returned')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-menu-41')));
    await tester.pumpAndSettle();
    expect(find.text('Send again for review'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-send-41')));
    await tester.pumpAndSettle();
    final title = find.byKey(const ValueKey('submit-title'));
    expect(tester.widget<TextField>(title).controller!.text, 'Lodged visas');
    await tester.enterText(title, 'Lodged visas for the Nairobi intake');
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await settle(tester);
    expect(cloud.reports[41]!['review'], 'submitted');
    expect(
      cloud.reports[41]!['description'],
      'Lodged visas for the Nairobi intake',
    );
    expect(cloud.reports[41]!['details'], 'Six lodged');
    container.dispose();
  });

  testWidgets('signing in loads each thing once', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    cloud.calls.clear();
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    // The session check after the app opens, a few seconds on.
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    int n(String name) => cloud.calls.where((c) => c == name).length;
    expect(n('users_status'), 1, reason: cloud.calls.join(', '));
    expect(n('snapshot'), 1, reason: cloud.calls.join(', '));
    // Just signed in: no need to check the sign-in again.
    expect(n('user_session'), 0, reason: cloud.calls.join(', '));
    expect(n('user_session_touch'), 1, reason: cloud.calls.join(', '));
    expect(n('report_start'), 1, reason: cloud.calls.join(', '));
    // The fake's report_start reads the badge inside it (one call online).
    expect(n('report_badge') - n('report_start'), lessThanOrEqualTo(1));
    expect(n('todo_sync'), lessThanOrEqualTo(1));

    // The same person's record, read again: nothing reloads.
    cloud.calls.clear();
    await tester.runAsync(() async {
      final sync = container.read(cloudSyncProvider.notifier);
      final user = container.read(currentUserProvider)!;
      container
          .read(currentUserProvider.notifier)
          .update(AppUser.fromJson(user.toJson()));
      await sync.syncNow();
    });
    await settle(tester);
    expect(n('report_start'), 0, reason: cloud.calls.join(', '));
    expect(n('report_badge'), 0, reason: cloud.calls.join(', '));
    expect(n('snapshot'), 1, reason: cloud.calls.join(', '));
    container.dispose();
  });

  testWidgets('Android: a phone kept signed in registers for instant '
      'notifications; while sending is not set up yet, the 15-minute check '
      'stays on', (tester) async {
    PhoneAlerts.enabled = true;
    PushSetup.configuredForTests = true;
    final pushCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PushSetup.channel, (call) async {
          pushCalls.add(call.method);
          return 'fcm-token-of-this-phone-0001';
        });
    addTearDown(() {
      PhoneAlerts.enabled = false;
      PhoneAlerts.pushReady = false;
      PushSetup.configuredForTests = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PushSetup.channel, null);
    });
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(420, 900),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1', remember: true);
    await settle(tester);
    final zawadi = container.read(currentUserProvider)!.id;
    expect(pushCalls, contains('token'));
    expect(cloud.pushDevices, {'fcm-token-of-this-phone-0001': zawadi});
    expect(PhoneAlerts.pushReady, isFalse);

    // Sending works now: the next sign-in or setting change says so.
    cloud.pushReady = true;
    container.read(phoneAlertsProvider.notifier).apply();
    for (var i = 0; i < 5; i++) {
      await settle(tester);
    }
    expect(PhoneAlerts.pushReady, isTrue);

    // Notifications off on this phone: it leaves the list.
    UiPrefs(container.read(databaseProvider)).set(desktopAlertsPref, 'off');
    container.read(phoneAlertsProvider.notifier).apply();
    for (var i = 0; i < 5; i++) {
      await settle(tester);
    }
    expect(cloud.pushDevices, isEmpty);
    expect(PhoneAlerts.pushReady, isFalse);
    container.dispose();
  });

  testWidgets('Windows: the badge is still checked with the window hidden, '
      'so notifications come on time', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    int n() => cloud.calls.where((c) => c == 'report_badge').length;
    Future<int> hiddenFor(Duration time) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(container.read(appVisibleProvider), isFalse);
      final before = n();
      await tester.pump(time);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      final checks = n() - before;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      return checks;
    }

    // Elsewhere: not while hidden (it catches up when the window is back).
    expect(await hiddenFor(const Duration(minutes: 4)), 0);
    // Windows: every other minute.
    ReportBadgeNotifier.checkWhileHidden = true;
    addTearDown(() => ReportBadgeNotifier.checkWhileHidden = false);
    expect(await hiddenFor(const Duration(minutes: 4)), 2);
    // With the live connection up it's told: only now and then.
    cloud._connection.add(true);
    await settle(tester);
    expect(await hiddenFor(const Duration(minutes: 9)), 0);
    expect(await hiddenFor(const Duration(minutes: 11)), 1);
    // And when it rings.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    final before = n();
    cloud._changes.add(CloudChange.bell({'id': 1}));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(n() - before, 1);
    // The connection lost: it asks every other minute again.
    cloud._connection.add(false);
    await tester.pump();
    await tester.pump(const Duration(minutes: 4));
    expect(n() - before, 3);
    // Back: what was missed is asked for at once.
    cloud._connection.add(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(n() - before, 4);
    container.dispose();
  });

  testWidgets('hidden: what changed online is downloaded when the window is '
      'shown, or a quarter of an hour later', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    final container = await pumpAccounts(tester, boss);
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    cloud._connection.add(true);
    await settle(tester);
    // (Each download first asks whether there are accounts.)
    int n() => cloud.calls.where((c) => c == 'users_status').length;
    Future<void> changed() async {
      cloud._changes.add(
        const CloudChange(table: 'sync_ping', deleted: false, row: {}),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }

    void hide() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    }

    final atFirst = n();
    await changed();
    expect(n(), atFirst + 1, reason: 'seen: at once');

    hide();
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await changed();
    }
    expect(n(), atFirst + 1, reason: 'hidden: not for each');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(n(), atFirst + 2, reason: 'shown: once, at once');

    hide();
    await tester.pump();
    await changed();
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(minutes: 1));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(n(), atFirst + 3, reason: 'hidden for long: once');
    container.dispose();
  });

  testWidgets('daily reports: the side panel on wide screens', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(
      50,
      1,
      2,
      status: 'to_do',
      due: '2026-11-08',
      description: 'Overdue checklist',
    );
    seedReport(
      51,
      1,
      2,
      status: 'in_progress',
      due: '2026-11-09',
      description: 'Call the embassy',
    );
    seedReport(
      52,
      1,
      2,
      status: 'to_do',
      due: '2026-11-25',
      description: 'Plan the December fair',
    );
    seedReport(53, 1, 2, description: 'Lodged visas');
    final returned = seedReport(54, 1, 2, description: 'Fix the student file');
    returned['review'] = 'returned';
    returned['status'] = 'in_progress';
    returned['report_date'] = null;
    cloud.notifications.add({
      'id': 95,
      'user_id': 1,
      'kind': 'comment',
      'report_id': 51,
      'actor_id': 2,
      'body': 'Ring before noon',
      'created_at': '2026-11-09T08:00:00Z',
      'read': false,
    });
    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    Finder inPanel(String key, Finder f) =>
        find.descendant(of: find.byKey(ValueKey(key)), matching: f);

    expect(find.byKey(const ValueKey('side-panel')), findsOneWidget);
    // Needs you: what came back. Not a reviewer, so nothing to review.
    expect(find.byKey(const ValueKey('panel-returned-54')), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-to-review')), findsNothing);
    // Coming up: overdue and due today; not what's weeks away.
    expect(inPanel('panel-coming-up', find.text('Overdue')), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-due-50')), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-due-51')), findsOneWidget);
    expect(find.byKey(const ValueKey('panel-due-52')), findsNothing);
    // This week: the one sent this week.
    expect(inPanel('week-sent', find.text('1')), findsOneWidget);
    // Notifications aren't repeated here: they're under the bell, which
    // says how many are new.
    expect(find.byKey(const ValueKey('panel-notifications')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-bell')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    // A returned task opens its details.
    await tester.tap(find.byKey(const ValueKey('panel-returned-54')));
    await settle(tester);
    expect(
      inPanel('task-detail', find.text('Fix the student file')),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);

    // A notification from the bell is read and opens its task.
    await tester.tap(find.byKey(const ValueKey('report-bell')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('notification-95')));
    await settle(tester);
    expect(cloud.notifications.last['read'], isTrue);
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-bell')),
        matching: find.text('1'),
      ),
      findsNothing,
    );
    // A new one arrives: one request for the pop-up.
    cloud.notifications.add({
      'id': 96,
      'user_id': 1,
      'kind': 'comment',
      'report_id': 51,
      'actor_id': 2,
      'body': 'And the visa office',
      'created_at': '2026-11-09T09:00:00Z',
      'read': false,
    });
    final before = cloud.calls.where((c) => c == 'report_notifications').length;
    await tester.runAsync(
      () => container.read(reportBadgeProvider.notifier).refresh(),
    );
    await settle(tester);
    expect(
      cloud.calls.where((c) => c == 'report_notifications').length - before,
      1,
    );
    expect(find.byKey(const ValueKey('notification-snack')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('report-bell')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    container.dispose();

    // Grace: work waiting for her review, one tap to the Team board.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss, size: const Size(1600, 1400));
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'My week');
    expect(
      inPanel('panel-to-review', find.text('1 task waiting for your review')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('panel-to-review')));
    await settle(tester);
    expect(inColumn('review', taskTitle('Lodged visas')), findsOneWidget);
    // The Team board takes the full width: no panel beside it.
    expect(find.byKey(const ValueKey('side-panel')), findsNothing);
    await openReportsTab(tester, 'My week');

    // Narrower: no room, so no panel.
    tester.view.physicalSize = const Size(1100, 1400);
    await settle(tester);
    expect(find.byKey(const ValueKey('side-panel')), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: My board', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    seedReport(
      50,
      1,
      2,
      status: 'to_do',
      due: '2026-11-08',
      urgency: 'urgent',
      description: 'Overdue checklist',
    );
    seedReport(
      51,
      1,
      2,
      status: 'in_progress',
      description: 'Call the embassy',
    );
    seedReport(52, 1, 2, status: 'blocked', description: 'Book the medicals');
    // Sent a moment ago and unopened: it can still be taken back.
    seedReport(
      53,
      1,
      2,
      description: 'Lodged visas',
    )['submitted_at'] = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 10))
        .toIso8601String();
    seedReport(56, 1, 2, review: 'approved', description: 'Sent the offers');
    seedReport(
      57,
      1,
      2,
      review: 'approved',
      date: '2026-10-20',
      description: 'An old approval',
    );
    final returned = seedReport(54, 1, 2, description: 'Fix the student file');
    returned['review'] = 'returned';
    returned['status'] = 'in_progress';
    returned['report_date'] = null;
    // Someone to review it: the head of the department.
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    Finder card(int id) => find.byKey(ValueKey('board-card-$id'));
    Finder inColumn(String name, Finder f) =>
        find.descendant(of: find.byKey(ValueKey('board-$name')), matching: f);
    String count(String name) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(ValueKey('board-count-$name')),
            matching: find.bySubtype<Text>(),
          ),
        )
        .data!;

    // Three columns, with the side panel beside them on a wide screen.
    expect(find.byKey(const ValueKey('task-board')), findsOneWidget);
    expect(find.byKey(const ValueKey('side-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-blocked')), findsNothing);
    // Everything still open is in To do: started, blocked and returned.
    expect(find.byKey(const ValueKey('board-doing')), findsNothing);
    for (final id in [50, 54, 51, 52]) {
      expect(inColumn('toDo', card(id)), findsOneWidget);
    }
    expect(inColumn('review', card(53)), findsOneWidget);
    expect(inColumn('approved', card(56)), findsOneWidget);
    // Approved: the last 7 days only.
    expect(card(57), findsNothing);
    expect(count('toDo'), '4');
    expect(count('approved'), '1');
    // Returned work first, then blocked and overdue, then the rest.
    double top(int id) => tester.getTopLeft(card(id)).dy;
    expect(top(54), lessThan(top(52)));
    expect(top(52), lessThan(top(51)));
    expect(inColumn('toDo', find.text('Returned')), findsOneWidget);
    expect(
      find.descendant(of: card(50), matching: find.text('Overdue, Sun 8 Nov')),
      findsOneWidget,
    );
    // Blocked: marked in red, with why.
    expect(find.byKey(const ValueKey('board-blocked-52')), findsOneWidget);
    expect(
      find.descendant(of: card(52), matching: find.text('Clinic closed')),
      findsOneWidget,
    );
    // Urgency only when it's High or Urgent, as a word.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board-urgency-50')),
        matching: find.text('Urgent'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('board-urgency-51')), findsNothing);
    // Nothing on a card repeats the column.
    expect(find.byKey(const ValueKey('board-status-51')), findsNothing);

    // The card's menu marks it blocked; it stays in To do.
    Future<void> pick(int id, String code) async {
      await tester.tap(find.byKey(ValueKey('board-menu-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('board-status-$id-$code')));
      await tester.pumpAndSettle();
    }

    // Blocked asks why first.
    await pick(51, 'blocked');
    await tester.enterText(
      find.byKey(const ValueKey('block-reason')),
      'Embassy closed today',
    );
    await tester.tap(find.byKey(const ValueKey('block-save')));
    await settle(tester);
    expect(cloud.reports[51]!['status'], 'blocked');
    expect(cloud.reports[51]!['blocker'], 'Embassy closed today');
    expect(inColumn('toDo', card(51)), findsOneWidget);

    Future<void> drag(Finder from, String to) async {
      // A long press picks it up on touch screens (tests run as Android).
      final g = await tester.startGesture(tester.getCenter(from));
      await tester.pump(const Duration(milliseconds: 600));
      await g.moveBy(const Offset(10, 0));
      await tester.pump();
      await g.moveTo(tester.getCenter(find.byKey(ValueKey('board-$to'))));
      await tester.pump();
      await g.up();
      await settle(tester);
    }

    // Dragged from In review back to To do: taken back.
    await drag(card(53), 'toDo');
    expect(cloud.reports[53]!['review'], isNot('submitted'));
    expect(inColumn('toDo', card(53)), findsOneWidget);
    expect(inColumn('review', card(53)), findsNothing);
    // Dragged onto In review: sent (its counts asked for first).
    await drag(card(50), 'review');
    expect(find.byKey(const ValueKey('submit-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await settle(tester);
    expect(cloud.reports[50]!['review'], 'submitted');
    expect(inColumn('review', card(50)), findsOneWidget);
    // Approved work stays put.
    await drag(card(56), 'toDo');
    expect(inColumn('approved', card(56)), findsOneWidget);

    // The card's menu: returned work offers to be sent again; work in
    // review, to be taken back; approved work, only to open it.
    await tester.tap(find.byKey(const ValueKey('board-menu-54')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-send-54')), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-menu-50')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-take-back-50')), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('board-menu-56')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-menu-56')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-open-56')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-send-56')), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // A card opens its task.
    await tester.tap(card(51));
    await settle(tester);
    expect(find.byKey(const ValueKey('task-detail')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);

    // No signal bars on the cards.
    expect(find.byTooltip('Normal urgency'), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: the Team board', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser('otieno', 'otieno-pass-1', name: 'Otieno', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(60, 1, 2, status: 'in_progress', description: 'Call the bank');
    seedReport(
      61,
      2,
      2,
      status: 'to_do',
      due: '2026-11-06',
      description: 'Late checklist',
    );
    seedReport(62, 2, 2, status: 'blocked', description: 'Book medicals');
    seedReport(63, 1, 2, description: 'Lodged visas');
    seedReport(64, 2, 2, description: 'Sent offers');
    seedReport(65, 1, 2, description: 'Scanned passports');
    seedReport(66, 1, 2, review: 'approved', description: 'Old approval');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2000),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    Finder card(int id) => find.byKey(ValueKey('board-card-$id'));
    // The same three columns as My board (blocked work in To do); each
    // card says whose it is.
    for (final (col, id) in [
      ('toDo', 60),
      ('toDo', 61),
      ('toDo', 62),
      ('review', 63),
      ('approved', 66),
    ]) {
      expect(inColumn(col, card(id)), findsOneWidget, reason: '$id');
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board-whose-62')),
        matching: find.textContaining('Otieno'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('board-blocked-62')), findsOneWidget);
    expect(inColumn('toDo', find.text('Clinic closed')), findsOneWidget);
    // Nobody else's work is changed here: only work to review moves.
    expect(find.byKey(const ValueKey('submit-60')), findsNothing);
    expect(find.byKey(const ValueKey('board-status-60')), findsNothing);

    Future<void> drag(int id, String to) async {
      final g = await tester.startGesture(tester.getCenter(card(id)));
      await tester.pump(const Duration(milliseconds: 600));
      await g.moveBy(const Offset(10, 0));
      await tester.pump();
      await g.moveTo(tester.getCenter(find.byKey(ValueKey('board-$to'))));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
    }

    // Dropped on Approved: approved.
    await drag(63, 'approved');
    await settle(tester);
    expect(cloud.reports[63]!['review'], 'approved');
    expect(inColumn('approved', card(63)), findsOneWidget);
    // Dropped back on To do: returned, after asking what to change.
    await drag(64, 'toDo');
    expect(find.byKey(const ValueKey('review-comment')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('review-comment')),
      'Attach the letters',
    );
    await tester.tap(find.byKey(const ValueKey('review-confirm')));
    await settle(tester);
    expect(cloud.reports[64]!['review'], 'returned');
    expect(inColumn('toDo', card(64)), findsOneWidget);
    expect(
      find.descendant(of: card(64), matching: find.text('Returned')),
      findsOneWidget,
    );
    // Open work doesn't move.
    await drag(60, 'approved');
    expect(inColumn('toDo', card(60)), findsOneWidget);
    await drag(61, 'review');
    expect(inColumn('toDo', card(61)), findsOneWidget);
    expect(cloud.reports[61]!['status'], 'to_do');

    // Approve all: asks first, then approves what's left to review.
    seedReport(67, 2, 2, description: 'Printed COEs');
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(find.byKey(const ValueKey('approve-all')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approve-all')));
    await tester.pumpAndSettle();
    expect(find.text('Approve 2 tasks?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approve-all-confirm')));
    await settle(tester);
    expect(cloud.reports[65]!['review'], 'approved');
    expect(cloud.reports[67]!['review'], 'approved');
    expect(
      inColumn('review', find.text('Nothing waiting for review.')),
      findsOneWidget,
    );

    // Filters: blocked work only; overdue work only; one person's work.
    await tester.tap(find.byKey(const ValueKey('filter-blocked')));
    await settle(tester);
    expect(card(62), findsOneWidget);
    expect(card(60), findsNothing);
    expect(card(61), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filter-blocked')));
    await settle(tester);
    expect(card(60), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filter-overdue')));
    await settle(tester);
    expect(card(61), findsOneWidget);
    expect(card(60), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filter-overdue')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('report-person')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zawadi').last);
    await settle(tester);
    expect(card(60), findsOneWidget);
    expect(card(61), findsNothing);
    // Kept while going to My board and back; cleared in one tap.
    await openReportsTab(tester, 'My week');
    await openReportsTab(tester, 'Team');
    expect(card(61), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filters-clear')));
    await settle(tester);
    expect(card(61), findsOneWidget);
    expect(find.byKey(const ValueKey('filters-clear')), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: long columns, folded on a phone, who has '
      'reported at the top', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
      departmentId: 1,
    );
    for (var i = 0; i < 20; i++) {
      seedReport(100 + i, 1, 2, status: 'to_do', description: 'Task $i');
    }
    seedReport(130, 1, 2, review: 'approved', description: 'Approved one');
    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    // A long column shows the first 15, then the rest on request.
    int cards(String col) => inColumn(
      col,
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('board-card-'),
      ),
    ).evaluate().length;
    expect(cards('toDo'), 15);
    await tester.tap(find.byKey(const ValueKey('board-more-toDo')));
    await settle(tester);
    expect(cards('toDo'), 20);
    expect(find.byKey(const ValueKey('board-more-toDo')), findsNothing);
    container.dispose();

    // A phone: Approved is folded to its heading until opened.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin, size: const Size(360, 780));
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    expect(find.byKey(const ValueKey('board-card-130')), findsNothing);
    await tester.ensureVisible(
      find.byKey(const ValueKey('board-fold-approved')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-fold-approved')));
    await settle(tester);
    expect(find.byKey(const ValueKey('board-card-130')), findsOneWidget);
    container.dispose();

    // A manager: the Team board has no "who has reported" line (that's
    // in Insights).
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss, size: const Size(1600, 2600));
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    expect(find.byKey(const ValueKey('reported-today')), findsNothing);
    expect(find.byKey(const ValueKey('remind-top')), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports fit a phone', (tester) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
      departmentId: 1,
    );
    seedReport(
      10,
      1,
      2,
      status: 'in_progress',
      urgency: 'urgent',
      due: '2026-11-08',
      description: 'A long description of a visa case that is urgent and late',
    );
    const phone = Size(360, 780);
    var container = await pumpAccounts(tester, boss, size: phone);
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    // The tasks' own search is in ⋯ until it's wanted.
    expect(find.byKey(const ValueKey('phone-search')), findsOneWidget);
    expect(find.byKey(const ValueKey('task-search')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('board-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-search')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-search')), findsNothing);
    // The board's columns sit one above the other, each the full width.
    final board = tester.getRect(find.byKey(const ValueKey('task-board')));
    final toDo = tester.getRect(find.byKey(const ValueKey('board-toDo')));
    final review = tester.getRect(find.byKey(const ValueKey('board-review')));
    expect(toDo.width, board.width);
    expect(review.top, greaterThan(toDo.bottom));
    expect(
      inColumn('toDo', find.byKey(const ValueKey('board-card-10'))),
      findsOneWidget,
    );
    // The task opens full screen, with a back arrow.
    await tester.tap(find.byKey(const ValueKey('board-card-10')));
    await settle(tester);
    expect(find.byKey(const ValueKey('detail-done')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);
    expect(find.byKey(const ValueKey('detail-done')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-status')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-mode-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('task-mode-todo')), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    container.dispose();

    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin, size: phone);
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    // A phone opens on what waits for a review; the rest is one choice
    // away, and the figures are on Insights.
    expect(find.byKey(const ValueKey('team-switch')), findsOneWidget);
    await openReportsTab(tester, 'Insights');
    expect(find.byKey(const ValueKey('stat-total')), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -1500),
    );
    await tester.pumpAndSettle();
    container.dispose();
  });

  // ------------------------------------------------------- review fixes ---

  testWidgets('daily reports: a new day and Refresh reload the page', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    Future<void> openDone() async {
      await tester.tap(find.byKey(const ValueKey('add-activity')));
      await tester.pumpAndSettle();
      await choose(tester, 'new-status', 'task-mode-done');
    }

    await openDone();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Mon 9 Nov'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Left open overnight: the app's clock notices the new day and says
    // the reports changed (as the shell does at midnight).
    cloud.reportsToday = DateTime(2026, 11, 10);
    container.read(reportsChangedProvider.notifier).bump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);

    // Work done now is sent for the new day.
    await openDone();
    expect(find.textContaining('Tue 10 Nov'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Next day work',
    );
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    expect(cloud.reports.values.single['report_date'], '2026-11-10');

    // Refresh picks up a task assigned meanwhile.
    seedReport(50, 1, 2, status: 'to_do', description: 'Assigned meanwhile');
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(taskTitle('Assigned meanwhile'), findsOneWidget);
    container.dispose();
  });

  testWidgets('daily reports: the page opens at once from this device', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    seedReport(10, 1, 2, status: 'to_do', description: 'Remembered task');
    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'amina', 'amina-pass-1', remember: true);
    await settle(tester);
    expect(taskTitle('Remembered task'), findsOneWidget);
    container.dispose();

    // Offline next time: the copy saved on this device still shows.
    cloud.offline = true;
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss, size: const Size(1600, 1400));
    await settle(tester);
    expect(container.read(currentUserProvider)?.username, 'amina');
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    expect(find.byKey(const ValueKey('reports-skeleton')), findsNothing);
    expect(taskTitle('Remembered task'), findsOneWidget);
    container.dispose();
  });

  testWidgets('daily reports: a refused queued task stays, the rest go, '
      'and a resend makes no copy', (tester) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    final outbox = container.read(reportOutboxProvider.notifier);

    container.read(navTabProvider.notifier).set(AppTab.start);
    await settle(tester);
    cloud.offline = true;
    // One the server will refuse (no title), one it takes.
    await tester.runAsync(
      () => outbox.save(const ActivityReport(description: '')),
    );
    await tester.runAsync(
      () => outbox.save(const ActivityReport(description: 'Ring the bank')),
    );
    final queued = container.read(reportOutboxProvider);
    expect(queued, hasLength(2));
    final op = queued.last.payload['op'];
    expect(op, isA<String>());

    cloud.offline = false;
    await tester.runAsync(outbox.flush);
    await settle(tester);
    final left = container.read(reportOutboxProvider);
    expect(left, hasLength(1), reason: 'the refused one is kept');
    expect(left.single.error, isNotNull);
    expect(outbox.refusals.values.single, isNotEmpty);
    // Said on any page, not only on Tasks.
    expect(container.read(navTabProvider), isNot(AppTab.dailyReports));
    expect(
      find.textContaining('Something saved offline couldn’t be sent'),
      findsOneWidget,
    );
    expect(outbox.refused, isNull);
    expect(find.byKey(const ValueKey('refused-open')), findsOneWidget);
    final made = cloud.reports.values.where(
      (r) => r['description'] == 'Ring the bank',
    );
    expect(made, hasLength(1));

    // The same new task sent again (its answer was lost): still one.
    await tester.runAsync(
      () => container
          .read(dailyReportsProvider)
          .save(
            ActivityReport(
              description: 'Ring the bank',
              clientOp: op as String,
            ),
          ),
    );
    expect(
      cloud.reports.values.where((r) => r['description'] == 'Ring the bank'),
      hasLength(1),
    );
    container.dispose();
  });

  testWidgets('daily reports: editing keeps counts for removed outputs', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    seedReport(
      10,
      1,
      2,
      status: 'in_progress',
      outputs: {'visa_grants': 2, 'visa_lodgements': 1},
      description: 'Old style report',
      due: '2024-01-15',
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-10')));
    await settle(tester);
    // Changed in the task itself. A due date far in the past still opens
    // the picker.
    await tester.tap(find.byKey(const ValueKey('detail-due-other')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    // The title is changed after pressing its pencil.
    await tester.tap(find.byKey(const ValueKey('detail-edit')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('detail-title')),
      'Old style report, fixed',
    );
    // Saved once typing stops, kept as it is, still on the list.
    await autosaved(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('detail-saved'))).data,
      'Saved',
    );
    expect(cloud.reports[10]!['description'], 'Old style report, fixed');
    expect(cloud.reports[10]!['status'], 'in_progress');
    expect(cloud.reports[10]!['review'], 'none');
    expect(cloud.reports[10]!['outputs'], {
      'visa_grants': 2,
      'visa_lodgements': 1,
    });
    container.dispose();
  });

  testWidgets('accounts: backing out of a temporary password ends it', (
    tester,
  ) async {
    cloud.addUser('ellis', 'temp-1234', mustChange: true, name: 'Ellis');
    final container = await pumpAccounts(tester, boss);
    await signIn(tester, 'ellis', 'temp-1234');
    expect(find.text('Welcome, Ellis'), findsOneWidget);
    expect(cloud.userTokens, hasLength(1));
    await tester.tap(find.text('Back'));
    await settle(tester);
    expect(cloud.userTokens, isEmpty);
    expect(find.byKey(const ValueKey('login-username')), findsOneWidget);
    container.dispose();
  });

  testWidgets('accounts: a server hiccup doesn’t end an offline sign-in', (
    tester,
  ) async {
    cloud.addUser('gray', 'gray-pw1', role: UserRole.adminTeam);
    var container = await pumpAccounts(tester, boss);
    await signIn(tester, 'gray', 'gray-pw1');
    container.dispose();

    cloud.offline = true;
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss);
    await signIn(tester, 'gray', 'gray-pw1');
    expect(container.read(currentUserProvider)?.username, 'gray');

    // Back online, but the server refuses for another reason.
    cloud.offline = false;
    cloud.failNextLogin = 'other';
    await tester.runAsync(
      () => container.read(cloudSyncProvider.notifier).syncNow(),
    );
    await tester.pumpAndSettle();
    expect(container.read(currentUserProvider)?.username, 'gray');
    expect(AuthRepository(boss).knowsUser('gray'), isTrue);

    // Next time it works.
    await tester.runAsync(
      () => container.read(cloudSyncProvider.notifier).syncNow(),
    );
    await tester.pumpAndSettle();
    expect(container.read(cloudSyncProvider).adminLinked, isTrue);
    container.dispose();
  });

  testWidgets('accounts: a late online sign-in after signing out is ended', (
    tester,
  ) async {
    cloud.addUser('gray', 'gray-pw1', role: UserRole.adminTeam);
    var container = await pumpAccounts(tester, boss);
    await signIn(tester, 'gray', 'gray-pw1');
    container.dispose();

    cloud.offline = true;
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss);
    await signIn(tester, 'gray', 'gray-pw1');
    expect(container.read(currentUserProvider)?.username, 'gray');
    cloud.userTokens.clear();

    // Back online; the sign-in is slow, and Gray signs out meanwhile.
    cloud.offline = false;
    final gate = cloud.loginGate = Completer<void>();
    final sync = container.read(cloudSyncProvider.notifier);
    late Future<void> running;
    await tester.runAsync(() async {
      running = sync.syncNow();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(cloud.logins.last, 'gray');
    await tester.runAsync(sync.signOutUser);
    gate.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.runAsync(() => running);
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(currentUserProvider), isNull);
    expect(cloud.userTokens, isEmpty, reason: 'the late sign-in was ended');
    container.dispose();
  });

  // ------------------------------------------------- quality of life ------

  testWidgets('admin deletes accounts; reports need a second yes', (
    tester,
  ) async {
    cloud.addUser('admin', 'admin-pass-1', role: UserRole.admin, name: 'Admin');
    cloud.addUser('temp', 'temp-pass-1', name: 'Temp Person');
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    seedReport(10, 3, 2);
    final container = await pumpAccounts(
      tester,
      admin,
      size: const Size(1600, 3000),
    );
    await signIn(tester, 'admin', 'admin-pass-1');
    container.read(navTabProvider.notifier).set(AppTab.settings);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-cat-people')));
    await settle(tester);

    // No reports: deleted after one confirmation.
    await tester.tap(find.byKey(const ValueKey('user-menu-temp')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-user')));
    await settle(tester);
    expect(cloud.users.values.any((u) => u.username == 'temp'), isFalse);
    expect(find.byKey(const ValueKey('user-temp')), findsNothing);

    // With reports: offered "switch off instead"; that keeps everything.
    await tester.tap(find.byKey(const ValueKey('user-menu-amina')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-user')));
    await settle(tester);
    expect(find.textContaining('1 daily report was recorded'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('delete-switch-off-instead')));
    await settle(tester);
    expect(cloud.users[3]!.active, isFalse);
    expect(cloud.reports, hasLength(1));

    // Or deleted with the reports.
    await tester.tap(find.byKey(const ValueKey('user-menu-amina')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete-user')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-delete-with-reports')));
    await settle(tester);
    expect(cloud.users.containsKey(3), isFalse);
    expect(cloud.reports, isEmpty);

    // Never your own account.
    await tester.tap(find.byKey(const ValueKey('user-menu-admin')));
    await tester.pumpAndSettle();
    expect(find.text('Delete account…'), findsNothing);
    container.dispose();
  });

  testWidgets('the last username is filled in next time', (tester) async {
    bool focused(String key) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode
        .hasFocus;
    cloud.addUser('mary.wanjiku', 'mary-pass-1', name: 'Mary');
    var container = await pumpAccounts(tester, boss);
    // Nobody signed in here before: the cursor waits in Username (given
    // once the page is drawn, not before; see LoginScreen.initState).
    expect(focused('login-username'), isTrue);
    await signIn(tester, 'mary.wanjiku', 'mary-pass-1');
    await tester.tap(find.byKey(const ValueKey('account-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('sign-out')));
    await settle(tester);
    container.dispose();

    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, boss);
    await settle(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('login-username')))
          .controller!
          .text,
      'mary.wanjiku',
    );
    expect(focused('login-password'), isTrue);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: reminder dot, Ctrl+Enter, add again, discard', (
    tester,
  ) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    // Someone to review it: the head of the department.
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    // Nothing yet today: a dot on Daily reports.
    expect(find.byKey(const ValueKey('report-due-dot')), findsOneWidget);

    // Ctrl+Enter saves.
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await choose(tester, 'new-status', 'task-mode-done');
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Weekly visa audit',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(cloud.reports.values.single['description'], 'Weekly visa audit');
    expect(find.byKey(const ValueKey('report-due-dot')), findsNothing);

    // Do again: a copy to start from.
    // Do again: from the task, In review on the board.
    await tester.tap(inColumn('review', taskTitle('Weekly visa audit')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('repeat-report')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('report-description')))
          .controller!
          .text,
      'Weekly visa audit',
    );
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    expect(cloud.reports, hasLength(2));
    expect(cloud.reports.values.last['review'], 'submitted');
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);

    // Cancel after typing doesn't ask: Undo brings the draft back.
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Half typed',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Not saved.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-undo')));
    await tester.pumpAndSettle();
    expect(find.text('Half typed'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(cloud.reports, hasLength(2));
    container.dispose();
  });

  testWidgets('daily reports: new task, tick, delete, wrap up, offline, '
      'keys, notifications', (tester) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    // Someone to review it: the head of the department.
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2000),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);

    /// New task, from the bar over the board: its title, then Save.
    Future<void> add(String title) async {
      await tester.tap(find.byKey(const ValueKey('add-activity')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('report-description')),
        title,
      );
      await tester.tap(find.byKey(const ValueKey('report-save')));
      await settle(tester);
    }

    for (final title in [
      'Call embassy',
      'Book flights',
      'Renew passport',
      'Email the school',
    ]) {
      await add(title);
    }
    expect(cloud.reports, hasLength(4));
    int idOf(String title) =>
        cloud.reports.values.firstWhere((r) => r['description'] == title)['id']
            as int;
    final callId = idOf('Call embassy');
    final flights = idOf('Book flights');
    final passport = idOf('Renew passport');
    final school = idOf('Email the school');
    expect(cloud.reports[callId]!['status'], 'to_do');

    // The department records counts, so Mark done asks for them.
    await tester.tap(find.byKey(ValueKey('submit-$callId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('submit-confirm')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Delete, from the task: it asks, then it's hidden at once and Undo
    // keeps it.
    Future<void> delete() async {
      await tester.tap(find.byKey(ValueKey('board-card-$school')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('delete-report')));
      await tester.pumpAndSettle();
      expect(find.text('Delete this task?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-delete-task')));
      await tester.pumpAndSettle();
    }

    await delete();
    expect(find.byKey(ValueKey('board-card-$school')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('report-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('board-card-$school')), findsOneWidget);
    expect(cloud.reports.containsKey(school), isTrue);
    // Without Undo it goes when the message does.
    await delete();
    await tester.pump(const Duration(seconds: 8));
    await settle(tester);
    expect(cloud.reports.containsKey(school), isFalse);

    // Wrap up my day: tick what got done.
    await tester.tap(find.byKey(const ValueKey('wrap-up')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('wrap-$flights')));
    await tester.pump();
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(ValueKey('wrap-$flights')))
          .value,
      isTrue,
    );
    await tester.tap(find.byKey(ValueKey('wrap-$passport')));
    await tester.pump();
    await tester.enterText(
      find.byKey(ValueKey('wrap-$passport-visa_lodgements')),
      '2',
    );
    expect(find.text('Send 2 for review'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wrap-submit')));
    await settle(tester);
    expect(cloud.reports[flights]!['review'], 'submitted');
    expect(cloud.reports[passport]!['review'], 'submitted');
    expect(cloud.reports[passport]!['outputs'], {'visa_lodgements': 2});
    // Undo takes both back.
    await tester.tap(find.byKey(const ValueKey('report-undo')));
    await settle(tester);
    expect(cloud.reports[flights]!['review'], 'none');
    expect(cloud.reports[passport]!['status'], 'in_progress');
    expect(
      cloud.reportChanges.where(
        (c) =>
            c['action'] == 'withdrawn' &&
            [flights, passport].contains(c['report_id']),
      ),
      hasLength(2),
    );

    // Offline: kept on this device, marked Not sent yet, and sent later
    // for that day.
    cloud.offline = true;
    await add('Scanned passports');
    expect(
      cloud.reports.values.where(
        (r) => r['description'] == 'Scanned passports',
      ),
      isEmpty,
    );
    expect(find.text('Not saved yet'), findsWidgets);
    cloud.offline = false;
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    final scanned = cloud.reports.values.firstWhere(
      (r) => r['description'] == 'Scanned passports',
    );
    expect(scanned['status'], 'to_do');
    expect(container.read(reportOutboxProvider), isEmpty);
    expect(find.text('Not saved yet'), findsNothing);

    // Keys: N opens a new task, / searches.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'New task'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Ring the bank',
    );
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    expect(
      cloud.reports.values.firstWhere(
        (r) => r['description'] == 'Ring the bank',
      )['status'],
      'to_do',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'task search');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    // A notification opens its task without looking it up, and an old
    // 4 pm reminder opens a new task.
    cloud.notifications.addAll([
      {
        'id': 90,
        'user_id': 1,
        'kind': 'assigned',
        'report_id': callId,
        'actor_id': 1,
        'body': 'Call embassy',
        'created_at': '2026-11-09T08:00:00Z',
        'read': false,
      },
      {
        'id': 91,
        'user_id': 1,
        'kind': 'reminder',
        'report_id': null,
        'actor_id': null,
        'body': 'Nothing submitted yet today',
        'created_at': '2026-11-09T13:00:00Z',
        'read': false,
      },
    ]);
    // The bell hears of them (and the page reloads) before they're opened.
    await tester.runAsync(
      () => container.read(reportBadgeProvider.notifier).refresh(),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('report-bell')));
    await settle(tester);
    final lists = cloud.calls.where((c) => c == 'report_list').length;
    await tester.tap(find.byKey(const ValueKey('notification-90')));
    await settle(tester);
    expect(find.byKey(const ValueKey('task-id')), findsOneWidget);
    expect(cloud.calls.where((c) => c == 'report_list').length, lists);
    // Opening it read it; the other is still new.
    expect(cloud.notifications.firstWhere((n) => n['id'] == 90)['read'], true);
    expect(
      cloud.notifications.firstWhere((n) => n['id'] == 91)['read'],
      isNot(true),
    );
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('report-bell')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('notification-91')));
    await settle(tester);
    expect(find.widgetWithText(AlertDialog, 'New task'), findsOneWidget);
    container.dispose();
  });

  testWidgets('daily reports: on a phone the bar over the board fits, and '
      'New task adds', (tester) async {
    cloud.addUser('amina', 'amina-pass-1', name: 'Amina', departmentId: 2);
    cloud.reports[5] = seedReport(5, 1, 2, status: 'to_do');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(360, 780),
    );
    await signIn(tester, 'amina', 'amina-pass-1');
    await settle(tester);
    expect(find.byKey(const ValueKey('my-board-bar')), findsOneWidget);
    // On a phone, Wrap up lives in the ⋯ menu; New task is the round button.
    await tester.tap(find.byKey(const ValueKey('board-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wrap-up')), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Scan the offer letters',
    );
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(
      cloud.reports.values.where(
        (r) => r['description'] == 'Scan the offer letters',
      ),
      hasLength(1),
    );
    container.dispose();
  });

  testWidgets('daily reports: on a phone, Assign a task on Team is for the '
      'person being looked at', (tester) async {
    final zawadi = cloud
        .addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2)
        .id;
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(390, 844),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    // A phone keeps the filters in one sheet.
    await tester.tap(find.byKey(const ValueKey('team-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-person')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zawadi').last);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('phone-filters-done')));
    await tester.pumpAndSettle();
    // The round button in the corner.
    await tester.tap(find.byKey(const ValueKey('assign-task-top')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('assigned-$zawadi')), findsOneWidget);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('daily reports: one tap finishes a task when there are no '
      'counts', (tester) async {
    cloud.addUser('ken', 'ken-pass-1', name: 'Ken');
    cloud.reports[5] = seedReport(5, 1, null, status: 'to_do');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'ken', 'ken-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    // The circle on its card.
    await tester.tap(find.byKey(const ValueKey('submit-5')));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    // Ken has no department, so nobody reviews it: it's simply done,
    // dated today, and off the list.
    expect(cloud.reports[5]!['status'], 'done');
    expect(cloud.reports[5]!['review'], 'none');
    expect(cloud.reports[5]!['report_date'], '2026-11-09');
    expect(find.byKey(const ValueKey('submit-5')), findsNothing);
    // Undo: back on the list as Doing.
    await tester.tap(find.byKey(const ValueKey('report-undo')));
    await settle(tester);
    expect(cloud.reports[5]!['review'], 'none');
    expect(cloud.reports[5]!['status'], 'in_progress');
    expect(
      inColumn('toDo', find.byKey(const ValueKey('board-card-5'))),
      findsOneWidget,
    );
    expect(
      cloud.comments.where(
        (c) => c['report_id'] == 5 && c['kind'] == 'submitted',
      ),
      isEmpty,
    );
    container.dispose();
  });

  testWidgets('who has reported: remind one person or everyone not yet '
      'reported (once a day), and leave isn’t chased', (tester) async {
    final ellis = cloud
        .addUser('ellis', 'ellis-pass-1', name: 'Ellis Kim', departmentId: 1)
        .id;
    final devon = cloud
        .addUser('devon', 'devon-pass-1', name: 'Devon', departmentId: 2)
        .id;
    final amani = cloud
        .addUser('amani', 'amani-pass-1', name: 'Amani', departmentId: 2)
        .id;
    final grace = cloud
        .addUser('grace', 'grace-pass-1', name: 'Grace', departmentId: 2)
        .id;
    cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
    );
    cloud.offToday.add(amani);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    // Amani is off: not counted, not reminded, and says so.
    await openReportsTab(tester, 'Insights');
    final who = find.byKey(const ValueKey('who-reported'));
    await tester.ensureVisible(who);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: who, matching: find.text('Off today')),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('remind-$amani')), findsNothing);

    // One person.
    await tester.tap(find.byKey(ValueKey('remind-$ellis')));
    await settle(tester);
    expect(find.text('Reminded Ellis Kim'), findsOneWidget);
    final nudge = cloud.notifications.singleWhere((n) => n['user_id'] == ellis);
    expect(nudge['kind'], 'reminder');
    expect(nudge['body'], 'Ruth reminded you to send today’s report.');
    expect(find.byKey(ValueKey('reminded-$ellis')), findsOneWidget);

    // Everyone left: Devon and Grace (not Ellis again, not Amani).
    await tester.tap(find.byKey(const ValueKey('remind-all')));
    await settle(tester);
    expect(find.text('Reminded 2 people'), findsOneWidget);
    expect(
      cloud.notifications
          .where((n) => n['kind'] == 'reminder')
          .map((n) => n['user_id']),
      unorderedEquals([ellis, devon, grace]),
    );
    expect(find.byKey(const ValueKey('remind-all')), findsNothing);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('a task given to you: its title, urgency and due date are '
      'set by whoever gave it', (tester) async {
    final ruth = cloud
        .addUser(
          'ruth',
          'ruth-pass-1',
          name: 'Ruth',
          reportAccess: ReportAccess.manager,
        )
        .id;
    final ellis = cloud
        .addUser('ellis', 'ellis-pass-1', name: 'Ellis', departmentId: 2)
        .id;
    seedReport(
      90,
      ellis,
      2,
      status: 'to_do',
      due: '2026-11-20',
      urgency: 'high',
      assignedBy: ruth,
      description: 'Call the embassy',
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'ellis', 'ellis-pass-1');
    await settle(tester);
    // On the card: High as a word, no task number.
    expect(find.byKey(const ValueKey('board-urgency-90')), findsOneWidget);
    expect(find.text('#90'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('board-card-90')));
    await settle(tester);
    // Title, urgency and due date read as text, marked as Ruth's; more
    // time is asked for.
    expect(find.byKey(const ValueKey('detail-title-text')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-due-locked')), findsOneWidget);
    expect(find.textContaining('Set by Ruth'), findsWidgets);
    expect(find.byKey(const ValueKey('detail-ask-time')), findsOneWidget);
    for (final key in ['detail-title', 'detail-urgency', 'detail-due-other']) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    // What they can change is still there: the status.
    expect(find.byKey(const ValueKey('detail-status-locked')), findsNothing);

    // Online refuses it too.
    final task = ActivityReport.fromJson(cloud._reportJson(cloud.reports[90]!));
    await expectLater(
      container
          .read(dailyReportsProvider)
          .save(task.copyWith(dueDate: DateTime(2026, 12, 30))),
      throwsA(
        isA<CloudException>().having((e) => e.code, 'code', 'set_by_assigner'),
      ),
    );
    expect(cloud.reports[90]!['due_date'], '2026-11-20');
    container.dispose();
  });

  testWidgets('sent for review: locked for its owner until they take it '
      'back, an admin too; given work keeps its title', (tester) async {
    final ada = cloud
        .addUser(
          'ada',
          'ada-pass-1',
          name: 'Ada',
          role: UserRole.admin,
          departmentId: 2,
        )
        .id;
    final ruth = cloud
        .addUser(
          'ruth',
          'ruth-pass-1',
          name: 'Ruth',
          reportAccess: ReportAccess.manager,
        )
        .id;
    seedReport(95, ada, 2, description: 'Renew the licence');
    // Sent half an hour ago: still within the two hours to take it back.
    cloud.reports[95]!['submitted_at'] = DateTime.now()
        .toUtc()
        .subtract(const Duration(minutes: 30))
        .toIso8601String();
    seedReport(
      96,
      ada,
      2,
      status: 'to_do',
      assignedBy: ruth,
      description: 'Book the venue',
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'ada', 'ada-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-95')));
    await settle(tester);
    // Nothing to change or delete, and it says why; taking it back is
    // offered.
    for (final key in ['detail-title', 'detail-details', 'delete-report']) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    expect(find.byKey(const ValueKey('detail-status-locked')), findsOneWidget);
    expect(find.byKey(const ValueKey('take-back-countdown')), findsOneWidget);
    expect(find.byKey(const ValueKey('withdraw-report')), findsOneWidget);
    final service = container.read(dailyReportsProvider);
    final sent = ActivityReport.fromJson(cloud._reportJson(cloud.reports[95]!));
    await expectLater(
      service.save(sent.copyWith(description: 'Renew it')),
      throwsA(
        isA<CloudException>().having(
          (e) => e.code,
          'code',
          'already_submitted',
        ),
      ),
    );
    await expectLater(service.delete(95), throwsA(isA<CloudException>()));
    expect(cloud.reports[95]!['description'], 'Renew the licence');
    // Taken back: hers to change again.
    await service.withdraw(95);
    final back = ActivityReport.fromJson(cloud._reportJson(cloud.reports[95]!));
    await service.save(back.copyWith(description: 'Renew it'));
    expect(cloud.reports[95]!['description'], 'Renew it');

    // Given to her by Ruth: the title stays Ruth's, admin or not.
    final given = ActivityReport.fromJson(
      cloud._reportJson(cloud.reports[96]!),
    );
    await expectLater(
      service.save(given.copyWith(description: 'Book a venue')),
      throwsA(
        isA<CloudException>().having((e) => e.code, 'code', 'set_by_assigner'),
      ),
    );
    // What was asked for too; the counts and the status are hers.
    await expectLater(
      service.save(given.copyWith(details: 'Two quotes so far')),
      throwsA(
        isA<CloudException>().having((e) => e.code, 'code', 'set_by_assigner'),
      ),
    );
    await service.save(given.copyWith(status: ReportStatus.inProgress));
    expect(cloud.reports[96]!['status'], 'in_progress');
    container.dispose();
  });

  testWidgets('sent for review: whoever gave it can’t change or delete it, '
      'only comment', (tester) async {
    final ruth = cloud
        .addUser(
          'ruth',
          'ruth-pass-1',
          name: 'Ruth',
          reportAccess: ReportAccess.manager,
        )
        .id;
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(98, sam.id, 2, assignedBy: ruth, description: 'Book the hall');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('board-card-98')));
    await settle(tester);
    for (final key in ['detail-title', 'detail-details', 'delete-report']) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    expect(find.byKey(const ValueKey('detail-status-locked')), findsOneWidget);
    expect(
      find.textContaining('Approve it, or return it with a note'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('approve-report')), findsOneWidget);
    // A comment still goes on it; the + adds it once there's text.
    final send = find.byKey(const ValueKey('comment-send'));
    expect(send, findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('comment-field')),
      'Which hall?',
    );
    await tester.pump();
    await tester.tap(send);
    await settle(tester);
    expect(
      cloud.comments.where((c) => c['body'] == 'Which hall?'),
      hasLength(1),
    );
    // Shown in the timeline as a comment, in full.
    expect(
      find.byWidgetPredicate((w) => '${w.key}'.contains('message-')),
      findsOneWidget,
    );
    final service = container.read(dailyReportsProvider);
    final sent = ActivityReport.fromJson(cloud._reportJson(cloud.reports[98]!));
    await expectLater(
      service.save(sent.copyWith(description: 'Book a hall')),
      throwsA(
        isA<CloudException>().having(
          (e) => e.code,
          'code',
          'already_submitted',
        ),
      ),
    );
    await expectLater(service.delete(98), throwsA(isA<CloudException>()));
    expect(cloud.reports[98]!['description'], 'Book the hall');
    container.dispose();
  });

  testWidgets('@someone in a task\'s details tells them once', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final mary = cloud.addUser(
      'mary',
      'mary-pass-1',
      name: 'Mary Wanjiku',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(
      10,
      1,
      2,
      status: 'to_do',
      assignedBy: 2,
      description: 'Audit January files',
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('board-card-10')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('detail-edit')));
    await tester.pumpAndSettle();
    final details = find.byKey(const ValueKey('detail-details'));
    await tester.enterText(details, 'Ask @wan');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-mention-mary')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(details).controller!.text, 'Ask @mary ');
    await tester.enterText(details, 'Ask @mary about the March ones');
    await autosaved(tester);
    bool toldMary(Map<String, Object?> n) =>
        n['user_id'] == mary.id && n['kind'] == 'mention';
    expect(cloud.notifications.where(toldMary), hasLength(1));
    expect(
      cloud.notifications.firstWhere(toldMary)['body'],
      startsWith('Details: Ask @mary'),
    );
    // Saved again with Mary still named: not told twice.
    final service = container.read(dailyReportsProvider);
    final task = ActivityReport.fromJson(cloud._reportJson(cloud.reports[10]!));
    await service.save(task.copyWith(details: '${task.details} and February'));
    expect(cloud.notifications.where(toldMary), hasLength(1));
    container.dispose();
  });

  testWidgets('a head sees work in their department but only whoever '
      'gave it changes it', (tester) async {
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final ellis = cloud
        .addUser('ellis', 'ellis-pass-1', name: 'Ellis', departmentId: 2)
        .id;
    cloud.addUser('devon', 'devon-pass-1', name: 'Devon', departmentId: 2);
    cloud.addUser('olu', 'olu-pass-1', name: 'Olu', departmentId: 1);
    seedReport(91, ellis, 2, status: 'to_do', description: 'File the visas');
    seedReport(97, ellis, 2, status: 'to_do', description: 'Scan passports');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'hana', 'hana-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('board-card-91')));
    await settle(tester);
    // Ellis's own task: Hana reads it, comments on it, and changes nothing.
    expect(find.byKey(const ValueKey('detail-title-text')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-due-locked')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-status-locked')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-give')), findsNothing);
    expect(find.byKey(const ValueKey('detail-saved')), findsNothing);
    expect(find.byKey(const ValueKey('comment-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('delete-report')), findsNothing);
    container.dispose();
  });

  testWidgets('your own work can’t be deleted while it waits for review', (
    tester,
  ) async {
    final ellis = cloud
        .addUser('ellis', 'ellis-pass-1', name: 'Ellis', departmentId: 2)
        .id;
    seedReport(92, ellis, 2, description: 'Sent offer letters');
    seedReport(93, ellis, 2, status: 'to_do', description: 'Draft letters');
    final container = await pumpAccounts(tester, boss);
    await signIn(tester, 'ellis', 'ellis-pass-1');
    await settle(tester);
    final service = container.read(dailyReportsProvider);
    await expectLater(service.delete(92), throwsA(isA<CloudException>()));
    expect(cloud.reports.containsKey(92), isTrue);
    await service.delete(93);
    expect(cloud.reports.containsKey(93), isFalse);
    container.dispose();
  });

  testWidgets('a due time: saved, shown on the card and in the task, '
      'kept when not sent', (tester) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(
      84,
      sam.id,
      2,
      status: 'to_do',
      due: '2026-11-10',
      description: 'Call the bank',
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    // No time: by 5 pm, said only in the task.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board-card-84')),
        matching: find.text('Due tomorrow'),
      ),
      findsOneWidget,
    );
    final service = container.read(dailyReportsProvider);
    final t = ActivityReport.fromJson(cloud._reportJson(cloud.reports[84]!));
    expect(t.dueMinute, isNull);
    expect(t.dueAt, DateTime(2026, 11, 10, 17));
    await service.save(t.copyWith(dueMinute: 15 * 60 + 30));
    expect(cloud.reports[84]!['due_time'], '15:30:00');
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board-card-84')),
        matching: find.text('Due tomorrow, 3:30 pm'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('board-card-84')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('detail-due-time')),
        matching: find.text('By 3:30 pm'),
      ),
      findsOneWidget,
    );
    // Back to 5 pm, saved at once.
    await tester.tap(find.byKey(const ValueKey('detail-due-time-clear')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('detail-due-time')),
        matching: find.text('By 5 pm'),
      ),
      findsOneWidget,
    );
    expect(cloud.reports[84]!['due_time'], isNull);
    // No date: no time either.
    final dated = ActivityReport.fromJson(
      cloud._reportJson(cloud.reports[84]!),
    );
    await service.save(dated.copyWith(dueDate: null));
    expect(cloud.reports[84]!['due_time'], isNull);
    expect(dueTimeText(9 * 60), '9 am');
    expect(dueTimeText(12 * 60 + 5), '12:05 pm');
    expect(dueTimeText(0), '12 am');
    container.dispose();
  });

  testWidgets('files on a task: listed with size and who, counted on the '
      'card, removed by whoever added them; an older database says so', (
    tester,
  ) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(85, sam.id, 2, status: 'to_do', description: 'Visa file');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    final service = container.read(dailyReportsProvider);
    final added = await tester.runAsync(
      () => service.addFile(
        85,
        name: 'passport.pdf',
        bytes: Uint8List.fromList(List.filled(2048, 7)),
      ),
    );
    expect(added!.size, 2048);
    expect(
      await tester.runAsync(() => service.fileBytes(added.id)),
      hasLength(2048),
    );
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(find.byKey(const ValueKey('board-files-85')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-card-85')));
    await settle(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('files-title')))
          .textSpan!
          .toPlainText(),
      'Files   1',
    );
    expect(find.text('passport.pdf'), findsOneWidget);
    expect(find.textContaining('2 KB · You'), findsOneWidget);
    expect(find.byKey(const ValueKey('file-attach')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('file-remove-${added.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('file-remove-confirm')));
    await settle(tester);
    expect(cloud.files, isEmpty);
    expect(find.text('passport.pdf'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);

    // An older database: said plainly, and nothing to attach with.
    cloud.noFiles = true;
    await tester.tap(find.byKey(const ValueKey('board-card-85')));
    await settle(tester);
    expect(find.byKey(const ValueKey('files-unavailable')), findsOneWidget);
    expect(find.byKey(const ValueKey('file-attach')), findsNothing);
    container.dispose();
  });

  testWidgets('board: new work given to you sits apart until opened; pin '
      'to top; delete from the card', (tester) async {
    final ruth = cloud
        .addUser(
          'ruth',
          'ruth-pass-1',
          name: 'Ruth',
          reportAccess: ReportAccess.manager,
        )
        .id;
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(80, sam.id, 2, status: 'to_do', description: 'Own task');
    seedReport(81, sam.id, 2, status: 'to_do', description: 'Older task');
    seedReport(
      82,
      sam.id,
      2,
      status: 'to_do',
      assignedBy: ruth,
      description: 'Book the hall',
    );
    // Given to Sam and not opened yet.
    cloud.reports[82]!['opened_at'] = null;
    // In review: no tick, so the title leads the card.
    seedReport(83, sam.id, 2, description: 'Lodged visas', urgency: 'urgent');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    double top(int id) =>
        tester.getTopLeft(find.byKey(ValueKey('board-card-$id'))).dy;

    // New: under its own heading at the top of To do, marked with a dot.
    expect(find.byKey(const ValueKey('board-new-section')), findsOneWidget);
    expect(find.text('New · 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('board-fresh-82')), findsOneWidget);
    expect(top(82), lessThan(top(80)));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('board-earlier-section'))).dy,
      allOf(greaterThan(top(82)), lessThan(top(80))),
    );

    // The card in review: urgency and the menu on the title's line, no
    // empty row above it.
    final title = tester.getTopLeft(find.text('Lodged visas')).dy;
    final urgency = tester
        .getTopLeft(find.byKey(const ValueKey('board-urgency-83')))
        .dy;
    expect((title - urgency).abs(), lessThan(8));

    // Opened: no longer new.
    await tester.tap(find.byKey(const ValueKey('board-card-82')));
    await settle(tester);
    expect(cloud.reports[82]!['opened_at'], isNotNull);
    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(find.byKey(const ValueKey('board-new-section')), findsNothing);
    expect(find.byKey(const ValueKey('board-fresh-82')), findsNothing);

    // Pinned: first in To do, with a pin; unpinned, back in its place.
    await cardMenu(tester, 81, 'pin');
    await settle(tester);
    expect(cloud.reports[81]!['pinned_by'], [sam.id]);
    expect(find.byKey(const ValueKey('board-pinned-81')), findsOneWidget);
    for (final other in [80, 82]) {
      expect(top(81), lessThan(top(other)));
    }
    await cardMenu(tester, 81, 'pin');
    await settle(tester);
    expect(cloud.reports[81]!['pinned_by'], isEmpty);
    expect(find.byKey(const ValueKey('board-pinned-81')), findsNothing);

    // Delete from the card: only where it's allowed, and it asks first.
    await tester.tap(find.byKey(const ValueKey('board-menu-82')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-delete-82')), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-menu-83')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-delete-83')), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await cardMenu(tester, 80, 'delete');
    expect(find.text('Delete this task?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(cloud.reports.containsKey(80), isTrue);
    await cardMenu(tester, 80, 'delete');
    await tester.tap(find.byKey(const ValueKey('board-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('board-card-80')), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await settle(tester);
    expect(cloud.reports.containsKey(80), isFalse);
    container.dispose();
  });

  testWidgets('checklist: add, tick, change and remove items; the card '
      'shows how many are done', (tester) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(90, sam.id, 2, status: 'to_do', description: 'Visa pack');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    expect(find.byKey(const ValueKey('board-checklist-90')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('board-card-90')));
    await settle(tester);
    final add = find.byKey(const ValueKey('checklist-add'));
    await tester.ensureVisible(add);
    await tester.enterText(add, 'Passport copy');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.enterText(add, 'Bank statement');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    var items = cloud.reports[90]!['checklist']! as List;
    expect(
      [for (final i in items) (i as Map)['text']],
      ['Passport copy', 'Bank statement'],
    );
    expect(find.text('0 of 2'), findsOneWidget);

    // Ticked: saved at once, counted.
    final first = (items.first as Map)['id'];
    await tester.tap(find.byKey(ValueKey('checklist-tick-$first')));
    await settle(tester);
    items = cloud.reports[90]!['checklist']! as List;
    expect((items.first as Map)['done'], isTrue);
    expect(find.text('1 of 2'), findsOneWidget);

    // Changed: tap the text, type, Enter.
    final second = (items.last as Map)['id'];
    await tester.tap(find.byKey(ValueKey('checklist-text-$second')));
    await settle(tester);
    await tester.enterText(
      find.byKey(ValueKey('checklist-edit-$second')),
      'Bank statement (3 months)',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    items = cloud.reports[90]!['checklist']! as List;
    expect((items.last as Map)['text'], 'Bank statement (3 months)');

    await tester.tap(find.byKey(const ValueKey('detail-close')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('board-checklist-90')),
        matching: find.text('1/2'),
      ),
      findsOneWidget,
    );

    // Removed.
    await tester.tap(find.byKey(const ValueKey('board-card-90')));
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('checklist-link-$first')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('checklist-remove-$first')));
    await settle(tester);
    expect(cloud.reports[90]!['checklist'], hasLength(1));
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('a new task can carry a checklist from the start', (
    tester,
  ) async {
    cloud.addUser('sam', 'sam-pass-1', name: 'Sam', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-activity')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Prepare the intake',
    );
    // The checklist is one tap away, under the chips.
    await tester.tap(find.byKey(const ValueKey('report-more')));
    await tester.pump();
    final add = find.descendant(
      of: find.byKey(const ValueKey('report-checklist')),
      matching: find.byKey(const ValueKey('checklist-add')),
    );
    await tester.ensureVisible(add);
    await tester.enterText(add, 'Book the room');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('report-save')));
    await settle(tester);
    final saved = cloud.reports.values.firstWhere(
      (r) => r['description'] == 'Prepare the intake',
    );
    expect(
      [for (final i in saved['checklist']! as List) (i as Map)['text']],
      ['Book the room'],
    );
    container.dispose();
  });

  testWidgets('waiting on someone: asks who, shows on the card in violet, '
      'and Resume takes it back to doing', (tester) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(91, sam.id, 2, status: 'to_do', description: 'Get the COE');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-menu-91')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-status-91-waiting')));
    await settle(tester);
    expect(find.text('Waiting on who?'), findsOneWidget);
    // Nothing said: asked again.
    await tester.tap(find.byKey(const ValueKey('block-save')));
    await settle(tester);
    expect(find.text('Say who or what it’s waiting on.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('block-reason')),
      'the university',
    );
    await tester.tap(find.byKey(const ValueKey('block-save')));
    await settle(tester);
    expect(cloud.reports[91]!['status'], 'waiting');
    expect(cloud.reports[91]!['blocker'], 'the university');
    expect(find.byKey(const ValueKey('board-waiting-91')), findsOneWidget);
    expect(find.text('Waiting on the university'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('board-menu-91')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-status-91-in_progress')));
    await settle(tester);
    expect(cloud.reports[91]!['status'], 'in_progress');
    expect(find.byKey(const ValueKey('board-waiting-91')), findsNothing);
    container.dispose();
  });

  testWidgets('snooze: off the board until the day, folded under To do, '
      'and Wake brings it back', (tester) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(92, sam.id, 2, status: 'to_do', description: 'Call the bank');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-menu-92')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-snooze-92')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-snooze-92-Tomorrow')));
    await settle(tester);
    // The day after the online database's today (Mon 9 Nov here).
    expect(cloud.reports[92]!['snoozed_until'], '2026-11-10');
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(find.byKey(const ValueKey('board-card-92')), findsNothing);
    expect(find.text('Snoozed · 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-snoozed-section')));
    await settle(tester);
    expect(find.byKey(const ValueKey('board-snoozed-92')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-unsnooze-92')));
    await settle(tester);
    expect(cloud.reports[92]!['snoozed_until'], isNull);
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(find.byKey(const ValueKey('board-card-92')), findsOneWidget);
    container.dispose();
  });

  testWidgets('drag a card above another in To do: your order is saved and '
      'kept', (tester) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(93, sam.id, 2, status: 'to_do', description: 'First one');
    seedReport(94, sam.id, 2, status: 'to_do', description: 'Second one');
    seedReport(95, sam.id, 2, status: 'to_do', description: 'Third one');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    double top(int id) =>
        tester.getTopLeft(find.byKey(ValueKey('board-card-$id'))).dy;
    final order = [93, 94, 95]..sort((a, b) => top(a).compareTo(top(b)));
    final last = order.last;
    final firstId = order.first;

    // Long-pressed (touch) or dragged (mouse), then dropped on the top card.
    final from = tester.getCenter(find.byKey(ValueKey('board-card-$last')));
    final to = tester.getTopLeft(find.byKey(ValueKey('board-card-$firstId')));
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.moveTo(to + const Offset(40, 4));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(to + const Offset(40, 2));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await settle(tester);
    expect(cloud.reorders, isNotEmpty);
    expect(cloud.reorders.last.first, last);
    expect(top(last), lessThan(top(firstId)));

    // Kept after a reload.
    await tester.tap(find.byKey(const ValueKey('reports-refresh')));
    await settle(tester);
    expect(top(last), lessThan(top(firstId)));
    container.dispose();
  });

  testWidgets('select several cards: pin them together, then delete them '
      'together after asking', (tester) async {
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(96, sam.id, 2, status: 'to_do', description: 'Alpha');
    seedReport(97, sam.id, 2, status: 'to_do', description: 'Beta');
    seedReport(98, sam.id, 2, status: 'to_do', description: 'Gamma');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-select-mode')));
    await settle(tester);
    expect(find.byKey(const ValueKey('bulk-bar')), findsOneWidget);
    // Tapping a card chooses it instead of opening it.
    await tester.tap(find.byKey(const ValueKey('board-card-96')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-97')));
    await settle(tester);
    expect(find.byKey(const ValueKey('detail-close')), findsNothing);
    expect(find.text('2 chosen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bulk-pin')));
    await settle(tester);
    expect(cloud.reports[96]!['pinned_by'], [sam.id]);
    expect(cloud.reports[97]!['pinned_by'], [sam.id]);
    expect(cloud.reports[98]!['pinned_by'] ?? const [], isEmpty);
    // Done: back to the usual bar.
    expect(find.byKey(const ValueKey('bulk-bar')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('board-select-mode')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-96')));
    await tester.tap(find.byKey(const ValueKey('board-card-98')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('bulk-delete')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('bulk-delete-confirm')));
    await settle(tester);
    expect(cloud.reports.containsKey(96), isFalse);
    expect(cloud.reports.containsKey(98), isFalse);
    expect(cloud.reports.containsKey(97), isTrue);
    container.dispose();
  });

  testWidgets('@mentions: a list of people while typing (Enter picks), and '
      'highlighted once written', (tester) async {
    cloud.addUser('mary', 'mary-pass-1', name: 'Mary Wanjiru', departmentId: 2);
    final sam = cloud.addUser(
      'sam',
      'sam-pass-1',
      name: 'Sam',
      departmentId: 2,
    );
    seedReport(99, sam.id, 2, status: 'to_do', description: 'Intake call');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-99')));
    await settle(tester);
    final field = find.byKey(const ValueKey('comment-field'));
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, 'Thanks @ma');
    await settle(tester);
    expect(find.byKey(const ValueKey('mention-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('mention-mary')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(tester.widget<TextField>(field).controller!.text, 'Thanks @mary ');
    expect(find.byKey(const ValueKey('mention-list')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('comment-send')));
    await settle(tester);
    // In the timeline, @mary stands out.
    final highlighted = find.byWidgetPredicate((w) {
      final InlineSpan? span = switch (w) {
        RichText() => w.text,
        SelectableText() => w.textSpan,
        _ => null,
      };
      if (span == null) return false;
      var found = false;
      span.visitChildren((s) {
        if (s.toPlainText() == '@mary' && s.style?.fontWeight != null) {
          found = true;
        }
        return !found;
      });
      return found;
    });
    expect(highlighted, findsWidgets);
    container.dispose();
  });

  testWidgets('week summary: per person, with totals, the share sent on '
      'time, and late tasks under a name', (tester) async {
    cloud.addUser(
      'ruth',
      'ruth-pass-1',
      name: 'Ruth',
      reportAccess: ReportAccess.manager,
    );
    cloud.weekSummary = [
      {
        'user_id': 31,
        'name': 'Alice',
        'department_name': 'Visas',
        'given': 3,
        'added': 1,
        'sent': 4,
        'on_time': 3,
        'approved': 2,
        'returned': 1,
        'open': 2,
        'waiting': 1,
        'blocked': 0,
        'late': 1,
        'late_titles': [
          {'id': 501, 'title': 'Chase the COE', 'due_date': '2026-12-01'},
        ],
      },
      {
        'user_id': 32,
        'name': 'Bob',
        'given': 0,
        'added': 0,
        'sent': 0,
        'on_time': 0,
        'approved': 0,
        'returned': 0,
        'open': 0,
        'waiting': 0,
        'blocked': 0,
        'late': 0,
        'late_titles': [],
      },
    ];
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'ruth', 'ruth-pass-1');
    await settle(tester);
    container.read(navTabProvider.notifier).set(AppTab.dailyReports);
    await settle(tester);
    container.read(reportFocusProvider.notifier).request(ReportFocus.reporting);
    await settle(tester);
    expect(find.byKey(const ValueKey('week-summary')), findsOneWidget);
    // Asked for this week, from Monday (the online database's today is
    // Mon 9 Nov here).
    expect(cloud.weekSummaryFrom, '2026-11-09');
    expect(find.text('75% sent by its due time'), findsOneWidget);
    expect(find.byKey(const ValueKey('week-row-31')), findsOneWidget);
    // Nothing this week: hidden until asked.
    expect(find.byKey(const ValueKey('week-row-32')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('week-summary-quiet')));
    await settle(tester);
    expect(find.byKey(const ValueKey('week-row-32')), findsOneWidget);
    // And hidden again.
    await tester.tap(find.byKey(const ValueKey('week-summary-quiet')));
    await settle(tester);
    expect(find.byKey(const ValueKey('week-row-32')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('week-row-31')));
    await settle(tester);
    expect(find.text('Chase the COE'), findsOneWidget);
    // The week before; there's no week after this one.
    await tester.tap(find.byKey(const ValueKey('week-summary-prev')));
    await settle(tester);
    expect(cloud.weekSummaryFrom, '2026-11-02');
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('Ctrl+K: commands first; "> new" finds New task, and Enter '
      'opens it on Daily reports', (tester) async {
    cloud.addUser('sam', 'sam-pass-1', name: 'Sam', departmentId: 2);
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'sam', 'sam-pass-1');
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.text('Commands'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '> new task');
    await settle(tester);
    expect(find.text('Add a task to your board'), findsOneWidget);
    expect(find.text('Pages'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(container.read(navTabProvider), AppTab.dailyReports);
    expect(find.byKey(const ValueKey('report-description')), findsOneWidget);
    container.dispose();
  });

  testWidgets('both boards: To do, In review, Approved; open work, started '
      'or blocked, is under To do', (tester) async {
    final ellis = cloud
        .addUser('ellis', 'ellis-pass-1', name: 'Ellis', departmentId: 2)
        .id;
    seedReport(94, ellis, 2, status: 'to_do', description: 'Not started');
    seedReport(95, ellis, 2, status: 'in_progress', description: 'Started');
    seedReport(96, ellis, 2, status: 'blocked', description: 'Stuck');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'ellis', 'ellis-pass-1');
    await settle(tester);
    Finder inColumn(String col, int id) => find.descendant(
      of: find.byKey(ValueKey('board-$col')),
      matching: find.byKey(ValueKey('board-card-$id')),
    );
    for (final col in ['toDo', 'review', 'approved']) {
      expect(find.byKey(ValueKey('board-$col')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('board-doing')), findsNothing);
    expect(inColumn('toDo', 94), findsOneWidget);
    expect(inColumn('toDo', 95), findsOneWidget);
    // Started work says so on its card.
    expect(find.byKey(const ValueKey('board-started-95')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-started-94')), findsNothing);
    // Blocked stays in To do, in red with its reason.
    expect(inColumn('toDo', 96), findsOneWidget);
    expect(find.byKey(const ValueKey('board-blocked-96')), findsOneWidget);
    expect(find.text('Clinic closed'), findsOneWidget);
    // No status pill to repeat the column.
    expect(find.byKey(const ValueKey('board-status-94')), findsNothing);

    // Unblocked.
    await tester.tap(find.byKey(const ValueKey('board-menu-96')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-status-96-in_progress')));
    await settle(tester);
    expect(cloud.reports[96]!['status'], 'in_progress');
    expect(find.byKey(const ValueKey('board-blocked-96')), findsNothing);
    // The tick marks it done and sends it for review.
    expect(find.byTooltip('Mark done and send for review'), findsWidgets);
    expect(tester.takeException(), isNull);
    container.dispose();
  });

  testWidgets('a reminder can’t be sent by staff', (tester) async {
    cloud.addUser('ellis', 'ellis-pass-1', name: 'Ellis', departmentId: 1);
    final devon = cloud
        .addUser('devon', 'devon-pass-1', name: 'Devon', departmentId: 1)
        .id;
    final container = await pumpAccounts(tester, boss);
    await signIn(tester, 'ellis', 'ellis-pass-1');
    await settle(tester);
    await expectLater(
      container.read(dailyReportsProvider).remind([devon]),
      throwsA(isA<CloudException>()),
    );
    expect(cloud.notifications.where((n) => n['kind'] == 'reminder'), isEmpty);
    container.dispose();
  });

  // ------------------------------------------------ team: daily reports ---

  testWidgets('daily reports: a repeating task comes back when done', (
    tester,
  ) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    seedReport(
      60,
      1,
      2,
      status: 'to_do',
      due: '2026-11-02',
      description: 'Weekly returns',
    )['repeat'] = 'weekly';
    // Someone to review it: the head of the department.
    cloud.addUser(
      'hana',
      'hana-pass-1',
      name: 'Hana',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    expect(find.byKey(const ValueKey('board-repeat-60')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('board-menu-60')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('board-send-60')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit-confirm')));
    await settle(tester);
    expect(cloud.reports[60]!['review'], 'submitted');
    expect(cloud.reports[60]!['repeat'], isNull);
    final next = cloud.reports.values.singleWhere(
      (r) => r['description'] == 'Weekly returns' && r['id'] != 60,
    );
    // Due 2 Nov, done on 9 Nov: the next one is the first week after.
    expect(next['due_date'], '2026-11-16');
    expect(next['repeat'], 'weekly');
    expect(next['status'], 'to_do');
    container.dispose();
  });

  testWidgets('daily reports: a task set to repeat every month', (
    tester,
  ) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    seedReport(61, 1, 2, status: 'to_do', description: 'Monthly stock take');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 1400),
    );
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-61')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('detail-repeat')));
    await tester.tap(find.byKey(const ValueKey('detail-repeat-monthly')));
    await settle(tester);
    expect(cloud.reports[61]!['repeat'], 'monthly');
    container.dispose();
  });

  testWidgets('team: one person’s week as a PDF from their row', (
    tester,
  ) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(30, 1, 2, description: 'Lodged visas');
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Insights');
    final button = find.byKey(const ValueKey('weekly-pdf-1'));
    await tester.ensureVisible(button);
    expect(
      find.byTooltip('This week’s report for Zawadi (PDF)'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('export-report')));
    await tester.tap(find.byKey(const ValueKey('export-report')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-pdf')));
    await settle(tester);
    // The board's own Export makes the PDF too.
    expect(find.textContaining('Couldn’t make the report'), findsNothing);
    expect(find.textContaining('save the file'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 6));
    cloud.calls.clear();
    await tester.tap(button);
    await settle(tester);
    // Read for that person and made into a PDF; then the save step (which
    // has no file dialog in a test) says what happened.
    expect(cloud.calls, containsAll(['report_summary', 'report_list']));
    expect(find.textContaining('Couldn’t make the report'), findsNothing);
    expect(find.textContaining('save the file'), findsOneWidget);
    container.dispose();
  });

  testWidgets('team: an @mention tells that person', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    final mary = cloud.addUser(
      'mary',
      'mary-pass-1',
      name: 'Mary Wanjiku',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(
      10,
      1,
      2,
      status: 'to_do',
      assignedBy: 2,
      description: 'Audit January files',
    );
    final container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('board-card-10')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('comment-field')), '@wan');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mention-mary')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('comment-field'));
    expect(tester.widget<TextField>(field).controller!.text, '@mary ');
    await tester.enterText(field, '@mary can you check these?');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('comment-send')));
    await settle(tester);
    expect(
      cloud.notifications.where(
        (n) => n['user_id'] == mary.id && n['kind'] == 'mention',
      ),
      hasLength(1),
    );
    container.dispose();
  });

  testWidgets('team: comments go both ways and notify', (tester) async {
    cloud.addUser('zawadi', 'zawadi-pass1', name: 'Zawadi', departmentId: 2);
    cloud.addUser(
      'grace',
      'grace-pass-1',
      name: 'Grace',
      departmentId: 2,
      reportAccess: ReportAccess.head,
    );
    seedReport(
      10,
      1,
      2,
      status: 'to_do',
      assignedBy: 2,
      description: 'Audit January files',
    );
    var container = await pumpAccounts(
      tester,
      boss,
      size: const Size(1600, 2600),
    );
    await signIn(tester, 'grace', 'grace-pass-1');
    await settle(tester);
    await openReportsTab(tester, 'Team');
    await tester.tap(find.byKey(const ValueKey('board-card-10')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('comment-field')),
      'Start with the Australian ones',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('comment-send')));
    await settle(tester);
    expect(
      find.textContaining('Start with the Australian ones', findRichText: true),
      findsOneWidget,
    );
    expect(
      cloud.notifications.single,
      allOf(containsPair('user_id', 1), containsPair('kind', 'comment')),
    );
    container.dispose();

    // Zawadi replies; Grace hears.
    await tester.pumpWidget(const SizedBox());
    container = await pumpAccounts(tester, admin, size: const Size(1600, 2600));
    await signIn(tester, 'zawadi', 'zawadi-pass1');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-card-10')));
    await settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('task-detail')),
        matching: find.textContaining(
          'Start with the Australian ones',
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('comment-field')),
      'Will do',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('comment-send')));
    await settle(tester);
    expect(cloud.comments, hasLength(2));
    expect(
      cloud.notifications.last,
      allOf(containsPair('user_id', 2), containsPair('kind', 'comment')),
    );
    container.dispose();
  });

  test('daily reports: the model reads the server’s tasks', () {
    final t = ActivityReport.fromJson({
      'id': 42,
      'user_id': 1,
      'user_name': 'Amina',
      'department_id': 2,
      'report_date': '2026-11-09',
      'description': 'Lodged visas',
      'details': 'Three files',
      'outputs': {'visa_lodgements': 3},
      'status': 'done',
      'urgency': 'urgent',
      'review': 'returned',
      'submitted_at': '2026-11-09T11:30:00Z',
      'last_review_note': 'Add the receipts',
      'assigned_by': 2,
      'assigned_by_name': 'Grace',
    });
    expect(t.ref, '#42');
    expect(t.urgency, TaskUrgency.urgent);
    expect(t.review, ReviewState.returned);
    expect(t.isOpen, isTrue); // returned work is open again
    expect(t.isSubmitted, isFalse);
    expect(t.submittedAt, isNotNull);
    expect(t.lastReviewNote, 'Add the receipts');
    final save = t.toSaveJson(submit: true, note: 'Done now');
    expect(save['submit'], true);
    expect(save['note'], 'Done now');
    expect(save['urgency'], 'urgent');
    expect(save['status'], 'done');
    // Unknown codes from a newer server don't break older screens.
    final odd = ActivityReport.fromJson({
      'description': 'x',
      'status': 'something_new',
      'urgency': 'extreme',
      'review': 'later',
    });
    expect(odd.status, ReportStatus.toDo);
    expect(odd.urgency, TaskUrgency.normal);
    expect(odd.review, ReviewState.none);
    // Every urgency has its own colour.
    expect({
      for (final u in TaskUrgency.values) u.color(Brightness.light),
    }, hasLength(TaskUrgency.values.length));
  });

  // UI_REVIEW_CAPTURE=1: pictures of the 3.4.0 task features, in each size
  // reviewed (tool/shots/review, not kept in git).
  for (final (mode, size, scale) in [
    ('desktop', const Size(1600, 1000), 1.0),
    ('tablet-large-text', const Size(820, 1180), 1.3),
    ('phone', const Size(390, 844), 1.0),
    ('hi-res', const Size(3000, 2000), 1.0),
  ]) {
    Future<void> shot(WidgetTester tester, String name) => expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../tool/shots/review/$mode-tasks340-$name.png'),
    );
    Future<ProviderContainer> open(WidgetTester tester, String user) async {
      final container = await pumpAccounts(tester, boss, size: size);
      tester.view.devicePixelRatio = mode == 'hi-res' ? 2 : 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      await signIn(tester, user, '$user-pass-1');
      await settle(tester);
      container.read(navTabProvider.notifier).set(AppTab.dailyReports);
      await settle(tester);
      return container;
    }

    testWidgets(
      'pictures: board, choosing, a task, a new task, commands at $mode',
      skip: Platform.environment['UI_REVIEW_CAPTURE'] != '1',
      (tester) async {
        final sam = cloud.addUser(
          'sam',
          'sam-pass-1',
          name: 'Sam',
          departmentId: 2,
        );
        seedReport(
          120,
          sam.id,
          2,
          status: 'to_do',
          due: '2026-11-11',
          description: 'Prepare the January intake pack',
        )['checklist'] = [
          {'id': 'a', 'text': 'Offer letters', 'done': true},
          {'id': 'b', 'text': 'Visa checklist', 'done': true},
          {'id': 'c', 'text': 'Airport pickup list', 'done': false},
        ];
        cloud.reports[120]!['details'] =
            'Ask @mary for the passport copies before Friday.';
        seedReport(
          121,
          sam.id,
          2,
          status: 'waiting',
          description: 'Lodge the student visa for Wanjiru',
        )['blocker'] = 'the embassy to open bookings';
        seedReport(
          122,
          sam.id,
          2,
          status: 'in_progress',
          urgency: 'urgent',
          description: 'Call the university about the late COE',
        );
        seedReport(
          123,
          sam.id,
          2,
          status: 'to_do',
          description: 'Renew the agency licence',
        )['snoozed_until'] = '2026-11-16';
        seedReport(
          124,
          sam.id,
          2,
          status: 'to_do',
          description: 'Book the hall for parents evening',
        );
        final container = await open(tester, 'sam');
        await shot(tester, 'board');
        await tester.tap(find.byKey(const ValueKey('board-select-mode')));
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('board-card-120')));
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('board-card-124')));
        await settle(tester);
        await shot(tester, 'bulk');
        await tester.tap(find.byKey(const ValueKey('bulk-done')));
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('board-card-120')));
        await settle(tester);
        await shot(tester, 'detail');
        // The new-task window and Ctrl K are pictured where there's a
        // keyboard.
        if (mode == 'phone') {
          await tester.pump(const Duration(seconds: 8));
          await settle(tester);
          container.dispose();
          return;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('add-activity')));
        await settle(tester);
        await tester.enterText(
          find.byKey(const ValueKey('report-description')),
          'Plan the welcome day',
        );
        final add = find.descendant(
          of: find.byKey(const ValueKey('report-checklist')),
          matching: find.byKey(const ValueKey('checklist-add')),
        );
        await tester.ensureVisible(add);
        await tester.enterText(add, 'Book the hall\nOrder lunch\nPrint tags');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle(tester);
        await shot(tester, 'editor');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(tester);
        await shot(tester, 'palette');
        await tester.pump(const Duration(seconds: 8));
        await settle(tester);
        container.dispose();
      },
    );

    testWidgets(
      'pictures: week summary at $mode',
      skip: Platform.environment['UI_REVIEW_CAPTURE'] != '1',
      (tester) async {
        cloud.addUser(
          'ruth',
          'ruth-pass-1',
          name: 'Ruth',
          reportAccess: ReportAccess.manager,
        );
        Map<String, Object?> row(
          int id,
          String name,
          List<int> n, [
          List<Map<String, Object?>> late = const [],
        ]) => {
          'user_id': id,
          'name': name,
          'department_name': 'Visas',
          'given': n[0],
          'added': n[1],
          'sent': n[2],
          'on_time': n[3],
          'approved': n[4],
          'returned': n[5],
          'open': n[6],
          'waiting': n[7],
          'blocked': n[8],
          'late': late.length,
          'late_titles': late,
        };
        cloud.weekSummary = [
          row(
            31,
            'Alice Wanjiru',
            [6, 2, 7, 6, 5, 1, 3, 1, 0],
            [
              {'id': 501, 'title': 'Chase the COE', 'due_date': '2026-11-06'},
            ],
          ),
          row(32, 'Brian Otieno', [4, 0, 4, 4, 4, 0, 1, 0, 0]),
          row(
            33,
            'Cyrus Kip',
            [5, 1, 3, 2, 2, 1, 4, 0, 1],
            [
              {
                'id': 502,
                'title': 'Send the bank letters',
                'due_date': '2026-11-04',
              },
              {
                'id': 503,
                'title': 'Renew the licence',
                'due_date': '2026-11-05',
              },
            ],
          ),
          row(34, 'David Mwangi', [0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ];
        final container = await open(tester, 'ruth');
        container
            .read(reportFocusProvider.notifier)
            .request(ReportFocus.reporting);
        await settle(tester);
        await tester.ensureVisible(find.byKey(const ValueKey('week-row-33')));
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('week-row-33')));
        await settle(tester);
        await shot(tester, 'week');
        await tester.pump(const Duration(seconds: 8));
        await settle(tester);
        container.dispose();
      },
    );
  }
}

List<String> reportChangesFor(FakeCloud cloud, int id) => [
  for (final c in cloud.reportChanges)
    if (c['report_id'] == id) c['action'] as String,
];
