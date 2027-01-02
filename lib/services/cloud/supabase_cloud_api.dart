import 'dart:async';
import 'dart:convert';

import 'package:supabase/supabase.dart';

import '../../config/cloud_config.dart';
import '../../models/app_user.dart';
import '../app_diagnostic_log.dart';
import '../app_info.dart';
import 'cloud_api.dart';

/// [CloudApi] on Supabase: database functions for reading, pushing and the
/// admin password, and Realtime for live changes.
class SupabaseCloudApi implements CloudApi {
  /// [deviceKey]: this device's own ([SessionSecrets.deviceKey]).
  SupabaseCloudApi({required String deviceKey})
    : _client = SupabaseClient(
        CloudConfig.url,
        CloudConfig.publishableKey,
        headers: deviceHeaders(deviceKey),
      );

  /// What goes with every question: which device asks (a sign-in works only
  /// on its own), and the version of the app on it.
  static Map<String, String> deviceHeaders(String deviceKey) => {
    'x-sahub-device': deviceKey,
    'x-sahub-version': AppInfo.version,
  };

  final SupabaseClient _client;
  RealtimeChannel? _channel;
  final _changes = StreamController<CloudChange>.broadcast();
  final _connection = StreamController<bool>.broadcast();

  static const _codes = {
    'wrong_password',
    'not_signed_in',
    'already_claimed',
    'unclaimed',
    'password_too_short',
    'wrong_recovery_code',
    'not_allowed',
    'unknown_profile',
    'locked',
    'address_locked',
    'deactivated',
    // Safer sign-in (docs/safer-sign-in.md).
    ...gateCodes,
    'confirm_needed',
    'need_own_code',
    'version_too_new',
    'code_in_use',
    'bad_username',
    'bad_name',
    'username_taken',
    'last_admin',
    'own_account',
    'same_password',
    'unknown_user',
    'use_accounts',
    'no_department',
    'future_date',
    'date_too_old',
    'due_date_required',
    'description_required',
    'unknown_report',
    'bad_outputs',
    'name_taken',
    'unknown_department',
    'bad_access',
    'has_reports',
    'too_many_items',
    'bad_request',
    'not_submitted',
    'blocker_required',
    'bad_urgency',
    'bad_status',
    'already_submitted',
    'comment_required',
    'bad_decision',
    'title_required',
    'accounts_only',
    'airtable_token_rejected',
    'no_airtable_token',
    'airtable_not_found',
    'airtable_limit',
    'airtable_budget',
    'airtable_empty',
    'airtable_too_many_pages',
    'airtable_sync_failed',
    'tracker_table_missing',
    'unknown_student',
    'nothing_to_change',
    'bad_step',
    'gemini_key_required',
    'invalid_key',
    'invalid_model',
    // Refusals the app has its own words for (they read as "other"
    // before, so the plain message never showed).
    'access_denied',
    'admin_required',
    'already_seen',
    'ask_busy',
    'ask_length',
    'ask_limit',
    'ask_not_ready',
    'bad_contact',
    'bad_country',
    'bad_date',
    'bad_file',
    'bad_reviewer',
    'bad_snooze',
    'blocked_file_type',
    'collection_running',
    'department_in_use',
    'file_name_required',
    'file_too_big',
    'files_away',
    'invalid_provider',
    'invalid_url',
    'job_not_configured',
    'needs_review',
    'news_ai_key_required',
    'no_access',
    'no_visa_folder',
    'note_too_long',
    'research_running',
    'role_name_taken',
    'set_by_assigner',
    'source_not_verified',
    'status_by_doer',
    'steps_by_assigner',
    'take_back_expired',
    'ticks_by_doer',
    'too_many',
    'too_many_files',
    'unknown_list',
    'unknown_role',
    'visa_items_required',
    'visa_list_exists',
    'visa_type_required',
    'waiting_required',
    // Tables, and what Airtable says to a change.
    'airtable_bad_value',
    'airtable_columns',
    'airtable_gone',
    'airtable_field_refused',
    'airtable_only',
    'airtable_schema_denied',
    'airtable_unreachable',
    'airtable_unsure',
    'airtable_write_denied',
    'airtable_choice_refused',
    'bad_choices',
    'too_many_choices',
    'bad_type',
    'bad_value',
    'first_column',
    'link_not_allowed',
    'link_not_in_airtable',
    'no_choices',
    'table_read_only',
    'too_long',
    'too_many_columns',
    'too_many_views',
    'unknown_choice',
    'unknown_column',
    'unknown_file',
    'unknown_record',
    'unknown_table',
    'unknown_view',
    'airtable_table_denied',
    'airtable_too_few',
    'bad_field_name',
    'comment_empty',
    'comment_too_long',
    'file_missing',
    'manage_by_admin',
    'name_not_allowed',
    'too_many_records',
    'too_many_tables',
    'unknown_comment',
    // The Inbox and conversations.
    'bad_card',
    'group_empty',
    'group_full',
    'group_name',
    'inbox_closed',
    'inbox_full',
    'last_manager',
    'not_a_comment',
    'nothing_to_send',
    'person_left',
    'unknown_chat',
    // Time off, profiles, templates, documents, receipts and favourites.
    'already_decided',
    'bad_allowance',
    'bad_dates',
    'bad_email',
    'bad_emoji',
    'bad_kind',
    'bad_phone',
    'bad_photo',
    'bad_ref',
    'bad_scope',
    'bad_start_date',
    'bad_template',
    'cancelled',
    'cannot_cancel',
    'label_needed',
    'label_too_long',
    'no_working_days',
    'not_found',
    'not_synced',
    'overlaps',
    'photo_too_big',
    'refund_no_receipt',
    'start_date_admin_only',
    'template_name_required',
    'template_name_taken',
    'template_name_too_long',
    'title_too_long',
    'too_far',
    'too_many_templates',
    'too_old',
    'unknown_payment',
    'unknown_template',
    // Tools: templates, forms and what things cost.
    'bad_costs',
    'bad_link',
    'cost_name_too_long',
    'course_required',
    'form_empty',
    'form_name_required',
    'form_name_too_long',
    'form_note_too_long',
    'forms_full',
    'template_too_long',
    'template_words_required',
    'too_many_cost_sheets',
    'too_many_forms',
    'topic_too_long',
    'unknown_cost_sheet',
    'unknown_form',
  };

  /// How long one call may take before it counts as no connection. The
  /// full download gets longer (it is the biggest answer).
  static const _timeout = Duration(seconds: 30);
  static const _longTimeout = Duration(seconds: 90);
  static const _long = {
    'sync_read',
    'sync_read_changed',
    'sync_read_rows',
    'sync_push',
    'admin_backup',
    'admin_restore_online',
    'airtable_sync_now',
  };

  Future<T> _call<T>(String fn, [Map<String, Object?>? params]) async {
    final trace = AppDiagnosticLog.request(fn);
    try {
      final reply = await _client
          .rpc(fn, params: params)
          .timeout(_long.contains(fn) ? _longTimeout : _timeout);
      final value = reply as T;
      trace?.finish();
      return value;
    } on TypeError catch (e) {
      trace?.finish(failure: 'unexpected_response');
      throw CloudException('other', 'Unexpected answer from $fn: $e');
    } on PostgrestException catch (e) {
      // PGRST202 means this database lacks the requested migration.
      final code = errorCode(e.code, e.message);
      trace?.finish(
        failure: e.message.contains('DELETE requires a WHERE clause')
            ? 'delete_requires_filter'
            : code,
        serverCode: e.code,
      );
      throw CloudException(code, e.message);
    } on TimeoutException {
      trace?.finish(failure: 'timeout');
      rethrow;
    } catch (error) {
      trace?.finish(failure: error.runtimeType.toString());
      rethrow;
    }
  }

  /// Postgres codes for "another job has it right now": a lock that wasn't
  /// free (55P03), a deadlock (40P01) or a clash (40001). Worth trying
  /// again in a moment.
  static const busyCodes = {'55P03', '40P01', '40001'};

  /// The server itself is in trouble or restarting: an HTTP error instead
  /// of an answer ("503", "522"), too many calls at once (429), no free
  /// connection to the database (PGRST000 to 003), or a database shutting
  /// down or full (57P01 to 03, 53300). Never a refusal of what was sent.
  static final _serverTrouble = RegExp(
    r'^(5\d\d|429|PGRST00[0-3]|57P0[1-3]|53300)$',
  );

  /// The app's code for a database error: its server code first (PGRST202
  /// means this database lacks the requested function), else the refusal
  /// code in its message.
  static String errorCode(String? serverCode, String message) {
    if (serverCode == 'PGRST202') return 'needs_update';
    if (busyCodes.contains(serverCode)) return 'busy';
    if (serverCode != null && _serverTrouble.hasMatch(serverCode)) {
      return 'busy';
    }
    // It took longer than the database allows.
    if (serverCode == '57014') return 'slow';
    return codeOf(message);
  }

  /// Reads an answer of an unexpected shape as a refusal ("other"), not a
  /// crash.
  static R _shape<R>(String fn, R Function() read) {
    try {
      return read();
    } on TypeError catch (e) {
      throw CloudException('other', 'Unexpected answer from $fn: $e');
    }
  }

  /// The refusal code in a server message. The server raises its codes as
  /// the whole message ("not_allowed", or "has_reports:3"), so only an
  /// exact code at the start counts: a database error that merely contains
  /// a code word ("table is locked") is "other", never mistaken for a
  /// refusal (and never signs anyone out).
  static String codeOf(String message) {
    final m = RegExp(r'^([a-z][a-z0-9_]*)(?::|$)').firstMatch(message.trim());
    final word = m?.group(1);
    if (word == null) return 'other';
    if (word == 'update_required') return 'needs_update';
    return _codes.contains(word) ? word : 'other';
  }

  @override
  Future<Map<String, List<Map<String, Object?>>>> snapshot(String token) async {
    final data = await _call<Map<String, dynamic>>('sync_read', {
      'p_token': token,
    });
    return _shape(
      'sync_read',
      () => {
        for (final MapEntry(:key, :value) in data.entries)
          key: [
            for (final row in value as List)
              Map<String, Object?>.from(row as Map),
          ],
      },
    );
  }

  @override
  Future<SnapshotAnswer> snapshotChanged(
    String token,
    String? mark,
    Map<String, String> have,
  ) async {
    final answer = await _call<Map<String, dynamic>>('sync_read_changed', {
      'p_token': token,
      'p_mark': mark,
      'p_have': have,
    });
    return _shape('sync_read_changed', () {
      final now = answer['mark'] as String?;
      if (answer['unchanged'] == true) {
        return (data: null, mark: now, groups: have, empty: false);
      }
      final data = answer['data'] as Map<String, dynamic>;
      return (
        data: {
          for (final MapEntry(:key, :value) in data.entries)
            key: [
              for (final row in value as List)
                Map<String, Object?>.from(row as Map),
            ],
        },
        mark: now,
        groups: {
          for (final MapEntry(:key, :value)
              in (answer['groups'] as Map? ?? const {}).entries)
            key as String: value as String,
        },
        empty: answer['empty'] == true,
      );
    });
  }

  @override
  Future<RowsAnswer> snapshotRows(
    String token,
    String? mark,
    Map<String, Object?> have,
  ) async {
    final answer = await _call<Map<String, dynamic>>('sync_read_rows', {
      'p_token': token,
      'p_mark': mark,
      'p_have': have,
    });
    return _shape(
      'sync_read_rows',
      () => (
        unchanged: answer['unchanged'] == true,
        mark: answer['mark'] as String?,
        empty: answer['empty'] == true,
        tables: (answer['tables'] as Map? ?? const {})
            .cast<String, Map<String, Object?>>(),
      ),
    );
  }

  @override
  Future<void> push(String token, Map<String, Object?> payload) =>
      _call<dynamic>('sync_push', {'p_token': token, 'p_payload': payload});

  @override
  Future<String> adminStatus() => _call<String>('admin_status');

  @override
  Future<String> claim(String password) =>
      _call<String>('admin_claim', {'p_password': password});

  @override
  Future<String> login(String password) =>
      _token('admin_login', {'p_password': password}, 'wrong_password');

  @override
  Future<void> setPassword(String token, String newPassword) => _call<dynamic>(
    'admin_set_password',
    {'p_token': token, 'p_new': newPassword},
  );

  @override
  Stream<CloudChange> changes() {
    _channel ??= _client
        .channel('client-tracker')
        // Only "something changed" (sync_ping); the data itself is read
        // with a profile's token.
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'sync_ping',
          callback: (p) => _changes.add(
            CloudChange(
              table: p.table,
              deleted: p.eventType == PostgresChangeEvent.delete,
              row: Map<String, Object?>.from(
                p.eventType == PostgresChangeEvent.delete
                    ? p.oldRecord
                    : p.newRecord,
              ),
            ),
          ),
        )
        // "Something new in the Inbox", or someone writing (which of the two
        // is the row's number): not in which chat, or whose.
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: CloudChange.inbox,
          callback: (p) => _changes.add(CloudChange.bell(p.newRecord)),
        )
        .subscribe((status, _) {
          AppDiagnosticLog.record(DiagnosticEvent.realtime, status.name);
          _connection.add(status == RealtimeSubscribeStatus.subscribed);
        });
    return _changes.stream;
  }

  @override
  Stream<bool> connection() => _connection.stream;

  @override
  Future<String> createRecoveryCode(String token) =>
      _call<String>('admin_create_recovery_code', {'p_token': token});

  @override
  Future<bool> hasRecoveryCode(String token) =>
      _call<bool>('admin_has_recovery', {'p_token': token});

  @override
  Future<String> recover(String code, String newPassword) => _token(
    'admin_recover',
    {'p_code': code, 'p_new': newPassword},
    'wrong_recovery_code',
  );

  @override
  Future<Map<String, bool>> profileStatus() async {
    final data = await _call<Map<String, dynamic>>('profile_status');
    return {for (final e in data.entries) e.key: e.value == true};
  }

  @override
  Future<Map<String, String>> profileVersions() async {
    final data = await _call<Map<String, dynamic>>('profile_versions');
    return {for (final e in data.entries) e.key: '${e.value}'};
  }

  @override
  Future<String> profileLogin(String role, String password) => _token(
    'profile_login',
    {'p_role': role, 'p_password': password},
    'wrong_password',
  );

  /// A sign-in that answers NULL for a wrong password or code: the server
  /// counts wrong tries, and a raised error would undo that count.
  Future<String> _token(
    String fn,
    Map<String, Object?> params,
    String wrongCode,
  ) async {
    final t = await _call<String?>(fn, params);
    if (t == null || t.isEmpty) throw CloudException(wrongCode, wrongCode);
    return t;
  }

  @override
  Future<void> setProfilePassword(String token, String role, String password) =>
      _call<dynamic>('admin_set_profile_password', {
        'p_token': token,
        'p_role': role,
        'p_password': password,
      });

  // ---- Personal accounts ------------------------------------------------

  UserSignIn _signIn(Map<String, dynamic> data) {
    final error = data['error'];
    if (error is String) throw CloudException(error);
    return _shape(
      'sign-in',
      () => UserSignIn(
        data['token'] as String,
        AppUser.fromJson(Map<String, Object?>.from(data['user'] as Map)),
      ),
    );
  }

  @override
  Future<Object?> callFunction(String name, Map<String, Object?> params) =>
      _call<Object?>(name, params);

  @override
  Future<Object?> callEdge(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final trace = AppDiagnosticLog.request('$name:${body['action'] ?? ''}');
    try {
      final reply = await _client.functions
          .invoke(name, body: body)
          .timeout(timeout);
      trace?.finish();
      return reply.data;
    } on FunctionException catch (e) {
      var code = 'other';
      final details = e.details;
      final map = details is Map
          ? details
          : details is String && details.startsWith('{')
          ? _jsonOrNull(details)
          : null;
      if (map?['error'] case final String c) code = c;
      if (e.status == 404 && map == null) code = 'needs_update';
      trace?.finish(failure: code, serverCode: '${e.status}');
      throw CloudException(code, '$name: ${e.status} $code');
    } on TimeoutException {
      trace?.finish(failure: 'timeout');
      rethrow;
    } catch (error) {
      trace?.finish(failure: error.runtimeType.toString());
      rethrow;
    }
  }

  static Map<String, Object?>? _jsonOrNull(String text) {
    try {
      final v = jsonDecode(text);
      return v is Map ? v.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> usersStatus() => _call<String>('users_status');

  @override
  Future<UserSignIn> userSetup(
    String username,
    String fullName,
    String password,
  ) async => _signIn(
    await _call<Map<String, dynamic>>('user_setup', {
      'p_username': username,
      'p_full_name': fullName,
      'p_password': password,
    }),
  );

  @override
  Future<UserSignIn> userLogin(
    String username,
    String password,
    bool remember, {
    String? code,
  }) async {
    final who = {
      'p_username': username,
      'p_password': password,
      'p_remember': remember,
    };
    Map<String, dynamic> reply;
    try {
      reply = await _call<Map<String, dynamic>>('user_sign_in', {
        ...who,
        'p_device': AppInfo.device,
        'p_code': code,
      });
    } on CloudException catch (e) {
      // An online database from before safer sign-in.
      if (e.code != 'needs_update') rethrow;
      reply = await _call<Map<String, dynamic>>('user_login', who);
    }
    if (reply['need'] case final String what) {
      throw CloudException('${what}_needed');
    }
    return _signIn(reply);
  }

  @override
  Future<AppUser> userSession(String token) async {
    final data = await _call<Map<String, dynamic>>('user_session', {
      'p_token': token,
    });
    if (data['gate'] case final String why) throw CloudException(why);
    return _shape(
      'user_session',
      () => AppUser.fromJson(Map<String, Object?>.from(data)),
    );
  }

  @override
  Future<void> userLogout(String token) =>
      _call<dynamic>('user_logout', {'p_token': token});

  @override
  Future<void> userChangePassword(String token, String current, String next) =>
      _call<dynamic>('user_change_password', {
        'p_token': token,
        'p_current': current,
        'p_new': next,
      });

  @override
  Future<List<AppUser>> adminListUsers(String token) async {
    final data = await _call<List<dynamic>>('admin_list_users', {
      'p_token': token,
    });
    return _shape(
      'admin_list_users',
      () => [
        for (final u in data)
          AppUser.fromJson(Map<String, Object?>.from(u as Map)),
      ],
    );
  }

  @override
  Future<AppUser> adminSaveUser(
    String token,
    Map<String, Object?> user, {
    String? password,
  }) async => AppUser.fromJson(
    Map<String, Object?>.from(
      await _call<Map<String, dynamic>>('admin_save_user', {
        'p_token': token,
        'p_user': {...user, 'password': ?password},
      }),
    ),
  );

  @override
  Future<void> adminResetPassword(String token, int userId, String password) =>
      _call<dynamic>('admin_reset_password', {
        'p_token': token,
        'p_user_id': userId,
        'p_password': password,
      });

  @override
  void dispose() {
    final channel = _channel;
    if (channel != null) _client.removeChannel(channel);
    _channel = null;
    _client.dispose();
    // The streams stay open: a late listener gets nothing rather than a
    // StateError from a closed controller.
  }
}
