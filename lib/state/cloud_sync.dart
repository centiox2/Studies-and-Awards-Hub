import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/cloud_config.dart';
import '../models/account_role.dart';
import '../repositories/auth_repository.dart' show PreparedHash;
import '../services/app_diagnostic_log.dart';
import '../services/app_info.dart';
import '../services/cloud/cloud_api.dart';
import '../services/cloud/supabase_cloud_api.dart';
import '../services/cloud/sync_engine.dart';
import '../services/phone_alerts.dart' show PhoneAlerts;
import '../services/session_secrets.dart' show SessionSecrets;
import 'app_state.dart';
import 'sign_in_gate.dart';
import 'app_visibility.dart';

enum SyncPhase {
  /// Online sync isn't set up in this build (or in tests).
  off,
  connecting,

  /// Connected; live updates are flowing.
  live,

  /// No connection — the app keeps working and catches up later.
  offline,

  /// Something was refused; see [CloudSyncState.message].
  error,
}

/// How the admin's sign-in went online.
enum CloudLink { linked, wrongPassword, offline, off }

class CloudSyncState {
  const CloudSyncState({
    this.phase = SyncPhase.off,
    this.lastSynced,
    this.pending = 0,
    this.adminLinked = false,
    this.claimed,
    this.message,
    this.heldBack = 0,
  });

  final SyncPhase phase;
  final DateTime? lastSynced;

  /// Local changes not yet sent.
  final int pending;

  /// This device can send changes (it holds an admin token).
  final bool adminLinked;

  /// Whether an online admin password exists (null: not known yet).
  final bool? claimed;
  final String? message;

  /// Changes the online database refused on their own, set aside so the
  /// rest could be sent (see [CloudSyncController.heldBack]).
  final int heldBack;

  CloudSyncState copyWith({
    SyncPhase? phase,
    DateTime? lastSynced,
    int? pending,
    bool? adminLinked,
    bool? claimed,
    String? message,
    bool clearMessage = false,
    int? heldBack,
  }) => CloudSyncState(
    phase: phase ?? this.phase,
    lastSynced: lastSynced ?? this.lastSynced,
    pending: pending ?? this.pending,
    adminLinked: adminLinked ?? this.adminLinked,
    claimed: claimed ?? this.claimed,
    message: clearMessage ? null : (message ?? this.message),
    heldBack: heldBack ?? this.heldBack,
  );
}

/// Makes the cloud connection; null when sync is off (tests, or a build
/// without it). Overridable in tests with a fake.
final cloudApiFactoryProvider = Provider<CloudApi? Function()>(
  (ref) =>
      () => CloudConfig.active
      ? SupabaseCloudApi(deviceKey: ref.read(authRepositoryProvider).deviceKey)
      : null,
);

final cloudSyncProvider = NotifierProvider<CloudSyncController, CloudSyncState>(
  CloudSyncController.new,
);

class CloudSyncController extends Notifier<CloudSyncState> {
  static const _tokenKey = 'cloud_admin_token';
  static const _teamTokenKey = 'cloud_team_token';
  static const _directorTokenKey = 'cloud_director_token';
  static const _viewerTokenKey = 'cloud_viewer_token';

  CloudApi? _api;
  SyncEngine? _engine;
  String? _token;

  /// The admin team's token: sends their changes (not revenue).
  String? _teamToken;

  /// The view-only profiles' tokens: they read the data (the director's
  /// with revenue).
  String? _directorToken;
  String? _viewerToken;

  /// Personal accounts: the signed-in person's online sign-in (null before
  /// anyone signs in, or when they signed in without internet and it
  /// hasn't been made online yet).
  String? _userToken;

  /// Signed in without internet: made online once the connection is back
  /// (the password is kept in memory only, until then).
  ({String username, String password, bool remember})? _pendingLogin;

  /// Whether the person ticked "Remember me".
  bool _remember = false;
  DateTime? _lastSessionCheck;

  bool get _accounts => ref.read(accountsEnabledProvider);

  /// What changes are sent with: the admin's token if this device has one
  /// (personal accounts: the person's own, if their role may change data).
  String? get _pushToken {
    if (_accounts) {
      return (ref.read(sessionProvider)?.canEdit ?? false) ? _userToken : null;
    }
    return _token ?? _teamToken;
  }

  /// What the data is read with: the open profile's own token, so each
  /// profile gets only what it may see.
  String? get _readToken => _accounts
      ? (ref.read(currentUserProvider) == null ? null : _userToken)
      : switch (ref.read(sessionProvider)) {
          UserRole.admin => _token,
          UserRole.adminTeam => _teamToken,
          UserRole.director => _directorToken,
          UserRole.team => _viewerToken,
          null => null,
        };

  /// Whether the open profile can read the online data on this device.
  bool get canRead => _readToken != null;

  final _tokensLoaded = Completer<void>();

  /// Done once this device's saved sign-ins are loaded (right away when
  /// online sync is off).
  Future<void> get ready =>
      _api == null ? Future.value() : _tokensLoaded.future;

  /// Asked for while downloading: download again after, but only when
  /// it can bring something new — a change arrived online
  /// ([_changedDuring]), or the sign-in changed since the download began.
  bool _again = false;
  bool _changedDuring = false;
  (String?, String?)? _tokensUsed;
  Timer? _pingTimer;
  Timer? _flushTimer;
  Timer? _heartbeat;
  StreamSubscription<CloudChange>? _changes;
  StreamSubscription<bool>? _connection;
  bool _connecting = false;

  @override
  CloudSyncState build() {
    ref.onDispose(_stop);
    // Any local change: send it shortly (debounced while typing).
    // Changes from the cloud are applied without queueing anything, so
    // whether there is something to send is read from the queue itself.
    ref.listen(dataVersionProvider, (_, _) => _scheduleFlush());
    // Signed out (from the account menu, say): end it online too.
    ref.listen(currentUserProvider, (before, now) {
      if (before != null && now == null) _endUserSession();
    });
    // Another profile opened: its own data (revenue or not).
    ref.listen(sessionProvider, (before, now) {
      if (now != null && now != before) _connect();
    });
    return const CloudSyncState();
  }

  bool get enabled => _api != null;

  /// Starts syncing (once per app run).
  Future<void> start() async {
    if (_api != null) return;
    final api = ref.read(cloudApiFactoryProvider)();
    if (api == null) return;
    _api = api;
    _engine = SyncEngine(ref.read(databaseProvider), api);
    if (_accounts && _userToken == null) {
      final kept = ref.read(authRepositoryProvider).rememberedUser;
      if (kept != null && kept.user.id == ref.read(currentUserProvider)?.id) {
        _userToken = kept.token;
        _remember = true;
      }
    }
    final auth = ref.read(authRepositoryProvider);
    _token = auth.profileToken(_tokenKey);
    _teamToken = auth.profileToken(_teamTokenKey);
    _directorToken = auth.profileToken(_directorTokenKey);
    _viewerToken = auth.profileToken(_viewerTokenKey);
    if (!_tokensLoaded.isCompleted) _tokensLoaded.complete();
    // AI access can start sync while its provider is still initializing.
    await Future<void>.value();
    if (!ref.mounted) return;
    state = state.copyWith(
      phase: SyncPhase.connecting,
      adminLinked: _pushToken != null,
      pending: _engine!.pending,
    );
    _changes = api.changes().listen(_onRemote);
    _connection = api.connection().listen((up) {
      if (!ref.mounted) return;
      // Back after it was down: it may have rung meanwhile.
      if (up && !_rings && _dropped) {
        ref.read(inboxRingProvider.notifier).ring();
      }
      if (_rings && !up) _dropped = true;
      _rings = up;
      if (up && state.phase != SyncPhase.live) {
        _connect(); // back online: catch up
      } else if (!up && state.phase == SyncPhase.live) {
        state = state.copyWith(phase: SyncPhase.offline);
      }
    });
    _heartbeat = Timer.periodic(const Duration(minutes: 1), (_) => _beat());
    // Back from minimised: catch up at once instead of on the next beat.
    ref.listen(appVisibleProvider, (before, visible) {
      if (visible && before == false) _beat();
    });
    await _connect();
  }

  /// Once a minute. Changes waiting to go up are sent even while the
  /// window is minimised (so nothing is lost); reconnecting and checking
  /// the sign-in wait until it can be seen again.
  void _beat() {
    if (!ref.mounted) return;
    if (!ref.read(appVisibleProvider)) {
      final behind = _behind;
      if (behind != null && (_behind = behind + 1) >= behindAtMost) {
        _connect(remote: true);
      } else if (state.phase == SyncPhase.live && (_engine?.pending ?? 0) > 0) {
        _flush();
      }
      return;
    }
    {
      // Now and then, check the sign-in is still good (and keep it going).
      final checked = _lastSessionCheck;
      if (_accounts &&
          _userToken != null &&
          (checked == null ||
              DateTime.now().difference(checked) > const Duration(hours: 6))) {
        unawaited(checkSession());
      }
      if (state.phase == SyncPhase.offline || state.phase == SyncPhase.error) {
        _connect();
      } else if (_behind != null) {
        _connect(remote: true);
      } else if ((_engine?.pending ?? 0) > 0) {
        _flush();
      }
    }
  }

  /// Something changed online that wasn't downloaded, because nobody can
  /// see the window: how many beats ago (null: nothing). It comes when the
  /// window is shown again, or after [behindAtMost], so that's never a big
  /// download.
  int? _behind;
  static const behindAtMost = 15;

  /// The live connection is up: the online database rings when there is
  /// something new. (Not [SyncPhase.live]: a download can succeed while
  /// it's down.)
  bool get rings => _rings;
  bool _rings = false;
  bool _dropped = false;

  /// Downloads the latest data (sending waiting changes first).
  Future<void> syncNow() => _connect();

  /// [remote]: because something changed online.
  Future<void> _connect({bool remote = false}) async {
    final engine = _engine;
    final api = _api;
    if (engine == null || api == null) return;
    if (_connecting) {
      _again = true;
      if (remote) _changedDuring = true;
      return;
    }
    _connecting = true;
    _again = false;
    _changedDuring = false;
    _behind = null;
    _tokensUsed = null;
    final elapsed = Stopwatch()..start();
    AppDiagnosticLog.record(DiagnosticEvent.syncChanged, 'download_started');
    // The sign-in refused, when it's known which (see [_refused]).
    String? used;
    try {
      final claimed = _accounts
          ? (await api.usersStatus()) == 'ready'
          : (await api.adminStatus()) == 'claimed';
      if (_accounts) unawaited(_endLeftSignIns(api));
      if (_accounts && !await _finishOfflineSignIn(api)) return;
      final read = _readToken;
      final push = _pushToken;
      _tokensUsed = (read, push);
      // Shared profiles may send with another profile's sign-in (the
      // admin's) than they read with: send apart first, so a refusal
      // ends the sign-in that was actually refused.
      if (!_accounts &&
          push != null &&
          read != null &&
          push != read &&
          engine.connected &&
          engine.pending > 0) {
        used = push;
        await engine.flush(push);
      }
      used = read;
      // Before a profile is open there is nothing to read with.
      final changed = read != null
          ? await engine.pull(token: _pushToken, readToken: read)
          : false;
      if (!ref.mounted) return;
      if (changed) _bumpFromRemote();
      AppDiagnosticLog.syncCompleted(
        operation: read == null ? 'checked_connection' : 'download',
        elapsed: elapsed.elapsed,
        pending: engine.pending,
        held: engine.heldBack.length,
        changed: changed,
      );
      state = state.copyWith(
        phase: SyncPhase.live,
        claimed: claimed,
        lastSynced: DateTime.now(),
        pending: engine.pending,
        heldBack: engine.heldBack.length,
        clearMessage: true,
      );
    } on CloudException catch (e) {
      _refused(e, token: used);
    } catch (e, stack) {
      AppDiagnosticLog.recordError(
        DiagnosticEvent.syncFailed,
        AppDiagnosticLog.describeError(e, stack),
      );
      if (ref.mounted) {
        state = state.copyWith(
          phase: SyncPhase.offline,
          pending: engine.pending,
        );
      }
    } finally {
      _connecting = false;
      // Signing in asks to download twice (the sign-in, then the profile
      // it opens) a moment apart: the first already used the new sign-in.
      final again =
          _again && (_changedDuring || _tokensUsed != (_readToken, _pushToken));
      _again = false;
      if (again && ref.mounted) unawaited(_connect(remote: _changedDuring));
    }
  }

  void _scheduleFlush() {
    final engine = _engine;
    if (engine == null) return;
    final pending = engine.pending;
    if (pending != state.pending) state = state.copyWith(pending: pending);
    if (pending == 0) return;
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(milliseconds: 700), _flush);
  }

  Future<void> _flush() async {
    final engine = _engine;
    final token = _pushToken;
    if (engine == null || token == null || engine.pending == 0) return;
    if (!engine.connected) {
      // Not joined yet: join first (which also sends).
      await _connect();
      return;
    }
    final elapsed = Stopwatch()..start();
    AppDiagnosticLog.record(DiagnosticEvent.syncChanged, 'upload_started');
    try {
      await engine.flush(token);
      if (!ref.mounted) return;
      AppDiagnosticLog.syncCompleted(
        operation: 'upload',
        elapsed: elapsed.elapsed,
        pending: engine.pending,
        held: engine.heldBack.length,
      );
      state = state.copyWith(
        phase: SyncPhase.live,
        lastSynced: DateTime.now(),
        pending: engine.pending,
        heldBack: engine.heldBack.length,
        clearMessage: true,
      );
    } on CloudException catch (e) {
      _refused(e, token: token);
    } catch (e, stack) {
      AppDiagnosticLog.recordError(
        DiagnosticEvent.syncFailed,
        AppDiagnosticLog.describeError(e, stack),
      );
      if (ref.mounted) {
        state = state.copyWith(
          phase: SyncPhase.offline,
          pending: engine.pending,
        );
      }
    }
  }

  /// Some device changed the data: read the latest (once for a burst of
  /// changes, e.g. while someone types numbers in).
  void _onRemote(CloudChange change) {
    if (change.table == CloudChange.inbox) {
      if (!ref.mounted) return;
      ref
          .read(
            (change.typing ? inboxTypingRingProvider : inboxRingProvider)
                .notifier,
          )
          .ring();
      return;
    }
    if (!ref.read(appVisibleProvider)) {
      _behind ??= 0;
      return;
    }
    _pingTimer?.cancel();
    _pingTimer = Timer(const Duration(milliseconds: 800), () {
      if (ref.mounted) _connect(remote: true);
    });
  }

  void _bumpFromRemote() => ref.read(dataVersionProvider.notifier).bump();

  /// [token]: the sign-in that was refused, when known.
  void _refused(CloudException e, {String? token}) {
    AppDiagnosticLog.record(DiagnosticEvent.syncFailed, e.code);
    if (!ref.mounted) return;
    if (gateCodes.contains(e.code)) {
      if (token != null && token != _userToken) return;
      ref.read(signInGateProvider.notifier).set(e.code);
      state = state.copyWith(
        phase: SyncPhase.offline,
        pending: _engine?.pending,
      );
      return;
    }
    if (_accounts && e.code == 'not_signed_in') {
      // The answer to a question asked with a sign-in from before this one.
      if (token != null && token != _userToken) return;
      // Ended online: signed out elsewhere, a new role or password set by
      // an admin, or the account switched off.
      unawaited(
        signOutUser(notice: 'Your sign-in has ended. Please sign in again.'),
      );
      return;
    }
    if (e.code == 'not_signed_in') {
      // That sign-in ran out (or its password was changed): only it ends,
      // not the open profile's when another profile's was refused.
      final role = ref.read(sessionProvider);
      if (token != null) {
        if (_token == token) _setToken(null);
        if (_teamToken == token) _setTeamToken(null);
        if (_directorToken == token) _setRoleToken(UserRole.director, null);
        if (_viewerToken == token) _setRoleToken(UserRole.team, null);
      } else if (role != null) {
        _setRoleToken(role, null);
      } else if (_token != null) {
        _setToken(null);
      } else {
        _setTeamToken(null);
      }
      state = state.copyWith(
        phase: SyncPhase.error,
        adminLinked: _pushToken != null,
        message: 'Switch profile and sign in again to get the latest data.',
      );
      return;
    }
    // The code only: the database's own wording stays out of sight.
    state = state.copyWith(
      phase: SyncPhase.error,
      message: e.code == 'needs_update'
          ? 'The online database needs this version\'s update.'
          : 'The online database refused a change (${e.code}).',
    );
  }

  // ---- Personal accounts ------------------------------------------------

  /// 'empty' (no accounts yet: the first one is set up), 'ready', or null
  /// when it can't be asked (offline).
  Future<String?> usersStatus() async {
    final api = _api;
    if (api == null) return null;
    try {
      return await api.usersStatus();
    } catch (_) {
      return null;
    }
  }

  /// Checks [username] and [password] online. Throws [CloudException]
  /// (wrong_password, locked, deactivated) or, offline, any other error.
  /// The caller finishes with [completeSignIn] (after a first-time new
  /// password, if the account needs one).
  Future<UserSignIn> checkSignIn(
    String username,
    String password, {
    required bool remember,
    String? code,
  }) {
    final api = _api;
    if (api == null) throw StateError('Online sync is off');
    return api.userLogin(
      username.trim().toLowerCase(),
      password,
      remember,
      code: code,
    );
  }

  /// A brand-new online database: the first account, an admin.
  Future<UserSignIn> setupFirstAdmin(
    String username,
    String fullName,
    String password,
  ) {
    final api = _api;
    if (api == null) throw StateError('Online sync is off');
    return api.userSetup(username.trim().toLowerCase(), fullName, password);
  }

  /// The person chooses their own password in place of the temporary one
  /// the admin gave them (at their first sign-in).
  Future<UserSignIn> replaceTemporaryPassword(
    UserSignIn signIn,
    String temporary,
    String next,
  ) async {
    final api = _api;
    if (api == null) throw StateError('Online sync is off');
    await api.userChangePassword(signIn.token, temporary, next);
    return UserSignIn(signIn.token, signIn.user.copyWith(mustChange: false));
  }

  /// The person backed out before finishing (e.g. choosing their own
  /// password): end that sign-in online too.
  Future<void> discardSignIn(UserSignIn signIn) async {
    try {
      await _api?.userLogout(signIn.token);
    } catch (_) {}
  }

  /// Opens the app as [signIn]'s user.
  void completeSignIn(
    UserSignIn signIn,
    String password, {
    required bool remember,
    PreparedHash? prepared,
  }) {
    _userToken = signIn.token;
    _remember = remember;
    _pendingLogin = null;
    _lastSessionCheck = DateTime.now();
    ref
        .read(authRepositoryProvider)
        .saveSignIn(
          signIn.user,
          password,
          token: signIn.token,
          remember: remember,
          prepared: prepared,
        );
    ref.read(signInNoticeProvider.notifier).set(null);
    ref.read(currentUserProvider.notifier).signedIn(signIn.user);
    state = state.copyWith(adminLinked: _pushToken != null);
    unawaited(_connect());
    _touchSession(signIn.token);
  }

  /// Tells the online database which device this sign-in is on and that it
  /// was just used (Settings › Your sessions). Quietly skipped offline or
  /// before the database has this.
  void _touchSession(String token) {
    final api = _api;
    if (api == null) return;
    unawaited(
      api
          .callFunction('user_session_touch', {
            'p_token': token,
            'p_device': AppInfo.device,
          })
          .then((_) {}, onError: (_) {}),
    );
  }

  /// Sends an unexpected error to the online database (Settings › Problems),
  /// with whoever is signed in. Never throws.
  /// False when it wasn't taken: nobody is signed in, or no connection.
  Future<bool> reportError(Map<String, Object?> report) async {
    final api = _api;
    final token = _userToken ?? _readToken;
    if (api == null || token == null) return false;
    try {
      await api.callFunction('report_error', {
        'p_token': token,
        'p_report': report,
      });
      return true;
    } on CloudException catch (e) {
      // (The server didn't want it: the same again won't help.)
      return !const {'slow', 'busy', 'not_signed_in'}.contains(e.code);
    } catch (_) {
      return false;
    }
  }

  /// No internet: opens the app as [user], who signed in on this device
  /// before with this [password]. Signs in online once the connection is
  /// back.
  void signInOffline(AppUser user, String password, {required bool remember}) {
    _userToken = null;
    _remember = remember;
    _pendingLogin = (
      username: user.username,
      password: password,
      remember: remember,
    );
    ref.read(authRepositoryProvider).forgetSignIn();
    ref.read(signInNoticeProvider.notifier).set(null);
    ref.read(currentUserProvider.notifier).signedIn(user);
    state = state.copyWith(adminLinked: false);
  }

  /// Signed in without internet: does it online now. False when that
  /// ended the sign-in (the password was changed, say).
  Future<bool> _finishOfflineSignIn(CloudApi api) async {
    final pending = _pendingLogin;
    if (pending == null ||
        _userToken != null ||
        ref.read(currentUserProvider) == null) {
      return true;
    }
    // Still the same sign-in after the wait? (Signed out, or someone else
    // signed in meanwhile: this late reply is not theirs.)
    bool stale() =>
        !ref.mounted ||
        !identical(_pendingLogin, pending) ||
        _userToken != null ||
        ref.read(currentUserProvider)?.username != pending.username;
    try {
      final signIn = await api.userLogin(
        pending.username,
        pending.password,
        pending.remember,
      );
      if (stale()) {
        // End that online sign-in; nothing here changes.
        unawaited(api.userLogout(signIn.token).then((_) {}, onError: (_) {}));
        return ref.mounted;
      }
      if (signIn.user.mustChange) {
        // That sign-in is not used: end it online too.
        unawaited(api.userLogout(signIn.token).then((_) {}, onError: (_) {}));
        await signOutUser(
          notice: 'An admin gave you a new password. Sign in with it.',
        );
        return false;
      }
      _userToken = signIn.token;
      _pendingLogin = null;
      _lastSessionCheck = DateTime.now();
      ref
          .read(authRepositoryProvider)
          .saveSignIn(
            signIn.user,
            pending.password,
            token: signIn.token,
            remember: pending.remember,
          );
      ref.read(currentUserProvider.notifier).update(signIn.user);
      state = state.copyWith(adminLinked: _pushToken != null);
      return true;
    } on CloudException catch (e) {
      if (stale()) return ref.mounted;
      // It needs more than a password, or an admin's yes: that's done on the
      // sign-in page.
      if (const {
        'code_needed',
        'approval_needed',
        'device_refused',
      }.contains(e.code)) {
        await signOutUser(notice: 'You’re online again. Please sign in.');
        return false;
      }
      // Anything else (a server hiccup, an update not applied yet): stay
      // signed in here and try again on the next connection.
      if (!const {'wrong_password', 'locked', 'deactivated'}.contains(e.code)) {
        return true;
      }
      // Wrong password now, locked or switched off: sign in again.
      ref.read(authRepositoryProvider).forgetUser(pending.username);
      await signOutUser(
        notice: 'Your password or account changed. Please sign in again.',
      );
      return false;
    }
  }

  /// Checks the person's sign-in online: their latest details (a new name
  /// shows straight away) and another 30 days (or a day). Signs them out
  /// if it has ended; offline, nothing changes.
  /// [unlessRecent]: skipped when the sign-in was just made or checked
  /// (the app opening straight after signing in).
  Future<void> checkSession({bool unlessRecent = false}) async {
    final api = _api;
    final token = _userToken;
    if (!_accounts || api == null || token == null) return;
    // Just signed in (or just checked): the sign-in is known to be good.
    final last = _lastSessionCheck;
    if (unlessRecent &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 1)) {
      return;
    }
    _lastSessionCheck = DateTime.now();
    try {
      final user = await api.userSession(token);
      if (!ref.mounted || _userToken != token) return;
      _touchSession(token);
      ref.read(signInGateProvider.notifier).set(null);
      ref.read(authRepositoryProvider).updateUser(user);
      ref.read(currentUserProvider.notifier).update(user);
    } on CloudException catch (e) {
      if (!ref.mounted || _userToken != token) return;
      if (gateCodes.contains(e.code)) {
        // (It says which device it is on, also while it waits.)
        _touchSession(token);
        ref.read(signInGateProvider.notifier).set(e.code);
      } else if (e.code == 'not_signed_in') {
        await signOutUser(
          notice: 'Your sign-in has ended. Please sign in again.',
        );
      }
    } catch (_) {
      // Offline: stay signed in.
    }
  }

  /// Signs the person out, back to the sign-in screen ([notice] says why).
  Future<void> signOutUser({String? notice}) async {
    ref.read(authRepositoryProvider).forgetSignIn();
    ref.read(signInNoticeProvider.notifier).set(notice);
    if (ref.read(currentUserProvider) != null) {
      ref.read(currentUserProvider.notifier).signedOut(); // → _endUserSession
    } else {
      await _endUserSession();
    }
  }

  /// Nobody is signed in any more: forget the sign-in here and online.
  Future<void> _endUserSession() async {
    final token = _userToken;
    _userToken = null;
    _pendingLogin = null;
    _remember = false;
    ref.read(signInGateProvider.notifier).set(null);
    state = state.copyWith(
      adminLinked: false,
      clearMessage: true,
      phase: state.phase == SyncPhase.error ? SyncPhase.live : null,
    );
    final api = _api;
    if (token != null && api != null) {
      try {
        await api.userLogout(token);
      } catch (_) {
        // No internet: kept until there is, or this device would stay
        // signed in online (and a phone would go on getting their
        // notifications).
        if (!ref.mounted) return;
        final auth = ref.read(authRepositoryProvider);
        final left = auth.profileToken(SessionSecrets.endedKey);
        auth.setProfileToken(
          SessionSecrets.endedKey,
          left == null ? token : '$left\n$token',
        );
        unawaited(PhoneAlerts.endSignInLater());
      }
    }
  }

  /// Connected again: sign-ins ended here without internet end online too.
  Future<void> _endLeftSignIns(CloudApi api) async {
    final auth = ref.read(authRepositoryProvider);
    final left = auth.profileToken(SessionSecrets.endedKey);
    if (left == null) return;
    try {
      for (final token in left.split('\n')) {
        await api.userLogout(token);
      }
      if (ref.mounted && auth.profileToken(SessionSecrets.endedKey) == left) {
        auth.setProfileToken(SessionSecrets.endedKey, null);
      }
    } catch (_) {
      // Next time it connects.
    }
  }

  String _needToken() {
    final token = _userToken;
    if (token == null) throw CloudException('not_signed_in');
    return token;
  }

  CloudApi _needApi() => _api ?? (throw StateError('Online sync is off'));

  /// The person's own new password (needs their current one). Throws
  /// [CloudException] (wrong_password, password_too_short, same_password).
  Future<void> changeOwnPassword(String current, String next) async {
    await _needApi().userChangePassword(_needToken(), current, next);
    // Their own account, not a role they're previewing.
    final user = ref.read(currentUserProvider.notifier).ownAccount;
    if (user != null) {
      ref
          .read(authRepositoryProvider)
          .saveSignIn(user, next, token: _userToken, remember: _remember);
    }
  }

  /// Calls an online function as the signed-in person (their token added
  /// as p_token). Daily reports are read and written this way.
  /// What can't easily be undone asks for the password again (the server
  /// says which): then it is asked for, and the call made once more.
  Future<Object?> callAsUser(String name, [Map<String, Object?>? params]) =>
      _confirmed(() => callAsUserOnce(name, params));

  static Future<T> _confirmed<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on CloudException catch (e) {
      final ask = askPasswordAgain;
      if (e.code != 'confirm_needed' || ask == null) rethrow;
      if (!await ask()) throw CloudException('not_confirmed');
      return call();
    }
  }

  /// [callAsUser], where the page asks for the password itself.
  Future<Object?> callAsUserOnce(
    String name, [
    Map<String, Object?>? params,
  ]) async {
    final token = _needToken();
    try {
      return await _needApi().callFunction(name, {
        'p_token': token,
        ...?params,
      });
    } on CloudException catch (e) {
      if (gateCodes.contains(e.code) && ref.mounted && _userToken == token) {
        ref.read(signInGateProvider.notifier).set(e.code);
      }
      rethrow;
    }
  }

  /// Asks for the password in a window of its own (the app sets it: see
  /// confirm_password.dart). True once it was right.
  static Future<bool> Function()? askPasswordAgain;

  /// Through the gate (the code was given, say): everything goes on.
  Future<void> passedGate() async {
    await checkSession();
    if (ref.mounted && ref.read(signInGateProvider) == null) await _connect();
  }

  /// Calls server function [name] (e.g. google-drive) as the signed-in
  /// person: their token goes with [body].
  Future<Object?> callEdgeAsUser(
    String name,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 60),
  }) => _needApi().callEdge(name, {
    'token': _needToken(),
    ...body,
  }, timeout: timeout);

  /// Used by features that load as soon as the signed-in shell is built.
  Future<Object?> callAsUserWhenReady(
    String name, [
    Map<String, Object?>? params,
  ]) async {
    final userId = ref.read(currentUserProvider)?.id;
    if (userId == null) throw CloudException('not_signed_in');
    if (!enabled) unawaited(start());
    await ready;
    if (!ref.mounted || ref.read(currentUserProvider)?.id != userId) {
      throw CloudException('not_signed_in');
    }
    return callAsUser(name, params);
  }

  /// Calls an online function with what this device reads the data with
  /// (any signed-in person or open profile).
  Future<Object?> callAsReader(String name, [Map<String, Object?>? params]) {
    final token = _readToken;
    if (token == null) throw CloudException('not_signed_in');
    return _needApi().callFunction(name, {'p_token': token, ...?params});
  }

  /// Calls an online function with what this device sends changes with
  /// (the admin and the admin team).
  Future<Object?> callAsEditor(String name, [Map<String, Object?>? params]) {
    final token = _pushToken;
    if (token == null) throw CloudException('not_signed_in');
    return _needApi().callFunction(name, {'p_token': token, ...?params});
  }

  /// Admin: every account.
  Future<List<AppUser>> listUsers() => _needApi().adminListUsers(_needToken());

  /// Admin: creates (no [id]; [password] is the temporary one) or changes
  /// an account.
  Future<AppUser> saveUser({
    int? id,
    required String username,
    required String fullName,
    required UserRole role,
    int? staffId,
    bool active = true,
    String? password,
    int? departmentId,
    ReportAccess reportAccess = ReportAccess.employee,
  }) async {
    final saved = await _confirmed(
      () => _needApi().adminSaveUser(_needToken(), {
        'id': ?id,
        'username': username.trim().toLowerCase(),
        'full_name': fullName.trim(),
        'role': role.serverName,
        'staff_id': staffId,
        'active': active,
        'department_id': departmentId,
        'report_access': reportAccess.code,
      }, password: password),
    );
    ref.read(currentUserProvider.notifier).update(saved);
    return saved;
  }

  /// Admin: deletes account [userId]. Someone with daily reports is only
  /// deleted with [withReports]; otherwise this throws
  /// CloudException('has_reports') whose detail holds how many.
  Future<void> deleteUser(int userId, {bool withReports = false}) => callAsUser(
    'admin_delete_user',
    {'p_user_id': userId, 'p_with_reports': withReports},
  );

  /// Admin: limits which pages account [userId] opens ([pages] are AppTab
  /// names; null means every page its role allows, empty means none).
  Future<AppUser> setUserPages(int userId, Set<String>? pages) async {
    final saved = AppUser.fromJson(
      Map<String, Object?>.from(
        await callAsUser('admin_set_user_pages', {
          'p_user_id': userId,
          'p_pages': pages?.toList(),
        }) as Map,
      ),
    );
    ref.read(currentUserProvider.notifier).update(saved);
    return saved;
  }

  /// Admin: which Overview cards ('myDay', 'department') account [userId]
  /// gets.
  Future<AppUser> setUserCards(int userId, Set<String> cards) async {
    final saved = AppUser.fromJson(
      Map<String, Object?>.from(
        await callAsUser('admin_set_user_cards', {
          'p_user_id': userId,
          'p_cards': cards.toList(),
        }) as Map,
      ),
    );
    ref.read(currentUserProvider.notifier).update(saved);
    return saved;
  }

  /// Admin: whether account [userId] sees Revenue › All transactions and
  /// links transactions to tasks (for roles that don't see revenue).
  Future<AppUser> setUserTransactions(int userId, bool on) async {
    final saved = AppUser.fromJson(
      Map<String, Object?>.from(
        await callAsUser('admin_set_user_transactions', {
          'p_user_id': userId,
          'p_on': on,
        }) as Map,
      ),
    );
    ref.read(currentUserProvider.notifier).update(saved);
    return saved;
  }

  /// Admin: the actions (their codes) taken away from account
  /// [userId]. Admins keep every action whatever this says.
  Future<AppUser> setUserActions(int userId, Set<String> blocked) async {
    final saved = AppUser.fromJson(
      Map<String, Object?>.from(
        await callAsUser('admin_set_user_actions', {
          'p_user_id': userId,
          'p_blocked': blocked.toList()..sort(),
        }) as Map,
      ),
    );
    ref.read(currentUserProvider.notifier).update(saved);
    return saved;
  }

  /// Admin: the named roles (Settings › Users › Roles), by name.
  Future<List<AccountRole>> listRoles() async => [
    for (final r in (await callAsUser('admin_list_roles') as List? ?? const []))
      AccountRole.fromJson(Map<String, Object?>.from(r as Map)),
  ];

  /// Admin: adds a role (no [id]) or changes one, and with it everyone who
  /// has it (anyone whose access level changes is signed out).
  Future<AccountRole> saveRole({
    int? id,
    required String name,
    required UserRole base,
    required ReportAccess reportAccess,
    required Set<String>? pages,
    required Set<String> cards,
    Set<String> blocked = const {},
  }) async => AccountRole.fromJson(
    Map<String, Object?>.from(
      await callAsUser('admin_save_role', {
        'p_role': {
          'id': ?id,
          'name': name.trim(),
          'base_role': base.serverName,
          'report_access': reportAccess.code,
          'pages': pages?.toList(),
          'cards': cards.toList(),
          'blocked': blocked.toList(),
        },
      }) as Map,
    ),
  );

  /// Admin: deletes a role; its people keep the settings it gave them.
  Future<void> deleteRole(int id) =>
      callAsUser('admin_delete_role', {'p_role_id': id});

  /// Admin: gives account [userId] role [roleId] with its settings, or
  /// takes the role away (null) leaving the settings as they are.
  Future<AppUser> setUserRole(int userId, int? roleId) async {
    final saved = AppUser.fromJson(
      Map<String, Object?>.from(
        await callAsUser('admin_set_user_role', {
          'p_user_id': userId,
          'p_role_id': roleId,
        }) as Map,
      ),
    );
    ref.read(currentUserProvider.notifier).update(saved);
    return saved;
  }

  /// Admin: everything that lives only online (daily reports, their
  /// history and comments, departments, accounts without passwords, the
  /// audit log), for the full backup.
  Future<Map<String, Object?>> backupOnline() async =>
      Map<String, Object?>.from(await callAsUser('admin_backup') as Map);

  /// Admin: puts back departments and daily reports from a full backup
  /// (only the ones that are missing). Returns how many came back.
  Future<Map<String, Object?>> restoreOnline(Map<String, Object?> data) async =>
      Map<String, Object?>.from(
        await callAsUser('admin_restore_online', {'p_data': data}) as Map,
      );

  /// Admin: a temporary password for someone who forgot theirs.
  Future<void> resetUserPassword(int userId, String password) => _confirmed(
    () => _needApi().adminResetPassword(_needToken(), userId, password),
  );

  /// Signs this device in online with the admin [password]: the first time
  /// anywhere it becomes the online password. Then sends waiting changes.
  Future<CloudLink> linkAdmin(String password) async {
    final api = _api;
    if (api == null) return CloudLink.off;
    try {
      final status = await api.adminStatus();
      final token = status == 'claimed'
          ? await api.login(password)
          : await api.claim(password);
      _setToken(token);
      state = state.copyWith(adminLinked: true, claimed: true);
      unawaited(_connect());
      return CloudLink.linked;
    } on CloudException catch (e) {
      if (const {
        'wrong_password',
        'already_claimed',
        'locked',
        'not_allowed',
      }.contains(e.code)) {
        _setToken(null);
        state = state.copyWith(claimed: true, adminLinked: false);
        return CloudLink.wrongPassword;
      }
      return CloudLink.offline;
    } catch (_) {
      return CloudLink.offline;
    }
  }

  /// Keeps the online password in step when the admin changes it.
  Future<bool> changePassword(String newPassword) async {
    final api = _api;
    final token = _token;
    if (api == null || token == null) return false;
    try {
      await api.setPassword(token, newPassword);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// A new recovery code for a forgotten password; null when this device
  /// isn't signed in online (or is offline).
  Future<String?> createRecoveryCode() async {
    final api = _api;
    final token = _token;
    if (api == null || token == null) return null;
    try {
      return await api.createRecoveryCode(token);
    } catch (_) {
      return null;
    }
  }

  /// Whether a recovery code exists; null when unknown.
  Future<bool?> hasRecoveryCode() async {
    final api = _api;
    final token = _token;
    if (api == null || token == null) return null;
    try {
      return await api.hasRecoveryCode(token);
    } catch (_) {
      return null;
    }
  }

  /// Sets a new online password with a recovery code, and signs this device
  /// in with it. wrongPassword means the code was wrong (or already used).
  Future<CloudLink> recoverAdmin(String code, String newPassword) async {
    final api = _api;
    if (api == null) return CloudLink.off;
    try {
      final token = await api.recover(code, newPassword);
      _setToken(token);
      state = state.copyWith(adminLinked: true, claimed: true);
      unawaited(_connect());
      return CloudLink.linked;
    } on CloudException catch (e) {
      return e.code == 'wrong_recovery_code'
          ? CloudLink.wrongPassword
          : CloudLink.offline;
    } catch (_) {
      return CloudLink.offline;
    }
  }

  /// Which profiles have a password online; null when it can't be asked
  /// (offline, or online sync is off).
  Future<Map<UserRole, bool>?> profileStatus() async {
    final api = _api;
    if (api == null) return null;
    try {
      final status = await api.profileStatus();
      return {
        for (final r in UserRole.others) r: status[r.serverName] ?? false,
      };
    } catch (_) {
      return null;
    }
  }

  /// When [role]'s password last changed online; null when it can't be
  /// asked.
  Future<String?> profileVersion(UserRole role) async {
    final api = _api;
    if (api == null) return null;
    try {
      return (await api.profileVersions())[role.serverName];
    } catch (_) {
      return null;
    }
  }

  /// Checks [role]'s [password] online. The admin team's device can then
  /// send their changes.
  Future<CloudLink> openProfile(UserRole role, String password) async {
    final api = _api;
    if (api == null) return CloudLink.off;
    try {
      final token = await api.profileLogin(role.serverName, password);
      if (token.isNotEmpty) {
        _setRoleToken(role, token);
        if (role == UserRole.adminTeam) {
          state = state.copyWith(adminLinked: true);
        }
        unawaited(_connect());
      }
      return CloudLink.linked;
    } on CloudException catch (e) {
      return e.code == 'wrong_password'
          ? CloudLink.wrongPassword
          : CloudLink.offline;
    } catch (_) {
      return CloudLink.offline;
    }
  }

  /// The admin sets [role]'s password ('' leaves it open). False when it
  /// couldn't be saved online (offline, or not signed in online).
  Future<bool> setProfilePassword(UserRole role, String password) async {
    final api = _api;
    final token = _token;
    if (api == null || token == null) return false;
    try {
      await api.setProfilePassword(token, role.serverName, password);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// This device's data from before cloud data replaced changes that
  /// hadn't been sent (a backup file's contents), if any.
  ({String json, DateTime at})? get recovery => _engine?.recovery;

  void discardRecovery() => _engine?.clearRecovery();

  /// Changes the online database refused on their own (each with why),
  /// set aside so the rest of the queue could be sent.
  List<HeldBackChange> get heldBack => _engine?.heldBack ?? const [];

  /// Sends the set-aside changes again (after the cause was fixed).
  void retryHeldBack() {
    final engine = _engine;
    if (engine == null) return;
    engine.retryHeldBack();
    state = state.copyWith(heldBack: 0, pending: engine.pending);
    _bumpFromRemote();
    unawaited(_flush());
  }

  /// Gives up on the set-aside changes (the online data stays as it is).
  void discardHeldBack() {
    _engine?.clearHeldBack();
    state = state.copyWith(heldBack: 0);
  }

  /// Takes the cloud's data in place of waiting local changes (which are
  /// kept as [recovery]). False when nothing was changed: offline, or the
  /// online data is empty.
  Future<bool> resetFromCloud() async {
    final engine = _engine;
    final read = _readToken;
    if (engine == null || read == null) return false;
    try {
      if (!await engine.resetFromCloud(read)) return false;
      if (!ref.mounted) return true;
      _bumpFromRemote();
      state = state.copyWith(
        phase: SyncPhase.live,
        lastSynced: DateTime.now(),
        pending: engine.pending,
        clearMessage: true,
      );
      return true;
    } catch (_) {
      if (ref.mounted) state = state.copyWith(phase: SyncPhase.offline);
      return false;
    }
  }

  void _setToken(String? token) {
    _token = token;
    ref.read(authRepositoryProvider).setProfileToken(_tokenKey, token);
  }

  void _setTeamToken(String? token) {
    _teamToken = token;
    ref.read(authRepositoryProvider).setProfileToken(_teamTokenKey, token);
  }

  void _setRoleToken(UserRole role, String? token) {
    switch (role) {
      case UserRole.admin:
        _setToken(token);
      case UserRole.adminTeam:
        _setTeamToken(token);
      case UserRole.director || UserRole.team:
        final key = role == UserRole.director
            ? _directorTokenKey
            : _viewerTokenKey;
        if (role == UserRole.director) {
          _directorToken = token;
        } else {
          _viewerToken = token;
        }
        ref.read(authRepositoryProvider).setProfileToken(key, token);
    }
  }

  void _stop() {
    _pingTimer?.cancel();
    _flushTimer?.cancel();
    _heartbeat?.cancel();
    _changes?.cancel();
    _connection?.cancel();
    _api?.dispose();
  }
}

/// Goes up when the online database says something is new in the Inbox.
final inboxRingProvider = NotifierProvider<InboxRing, int>(InboxRing.new);

/// Goes up when someone, in some chat, began or stopped writing.
final inboxTypingRingProvider = NotifierProvider<InboxRing, int>(InboxRing.new);

class InboxRing extends Notifier<int> {
  @override
  int build() => 0;

  void ring() => state++;
}
