import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../repositories/auth_repository.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/password_check.dart';
import '../../services/sign_in_safety.dart';
import '../../state/app_state.dart';
import '../../state/app_visibility.dart';
import '../../state/cloud_sync.dart';
import '../../services/app_diagnostic_log.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/messages.dart';
import '../../widgets/password_strength.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/password_field.dart';
import 'code_form.dart';
import 'front_door.dart';
import '../../widgets/parts/fields.dart';

/// The first screen when nobody is signed in: username, password and
/// "Remember me". A brand-new online database (no accounts yet) asks for the
/// first admin account instead; someone signing in with a temporary password
/// chooses their own before going on.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

enum _Stage { checking, signIn, setup, newPassword, code, waiting }

class _LoginScreenState extends ConsumerState<LoginScreen> {
  var _stage = _Stage.checking;

  /// Signed in with a temporary password: kept until they choose their own.
  UserSignIn? _temporary;
  String _temporaryPassword = '';
  bool _remember = false;

  /// The password was right, and something more is needed: a code, or an
  /// admin to let this device in.
  ({String username, String password, bool remember})? _half;

  @override
  void initState() {
    super.initState();
    // Someone signed in here before: the accounts are set up, so the form
    // shows at once (the check below still runs, in case the online
    // database was started afresh).
    if (ref.read(authRepositoryProvider).hasSignedInBefore) {
      _stage = _Stage.signIn;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkStatus());
  }

  Future<void> _checkStatus() async {
    final sync = ref.read(cloudSyncProvider.notifier);
    unawaited(sync.start());
    final status = await sync.usersStatus().timeout(
      const Duration(seconds: 10),
      onTimeout: () => null,
    );
    if (!mounted || _stage != _Stage.checking && _stage != _Stage.signIn) {
      return;
    }
    setState(() => _stage = status == 'empty' ? _Stage.setup : _Stage.signIn);
  }

  void _needsNewPassword(UserSignIn signIn, String temporary, bool remember) {
    setState(() {
      _temporary = signIn;
      _temporaryPassword = temporary;
      _remember = remember;
      _stage = _Stage.newPassword;
    });
  }

  void _needsMore(
    String why,
    String username,
    String password,
    bool remember,
  ) => setState(() {
    _half = (username: username, password: password, remember: remember);
    _stage = why == 'code_needed' ? _Stage.code : _Stage.waiting;
  });

  void _startOver() => setState(() {
    _half = null;
    _stage = _Stage.signIn;
  });

  /// Signs in with what was typed before (and [code]). Null when that
  /// opened the app or the next page, else what's wrong.
  Future<String?> _goOn([String? code]) async {
    final half = _half;
    if (half == null) return null;
    final sync = ref.read(cloudSyncProvider.notifier);
    try {
      final signIn = await sync
          .checkSignIn(
            half.username,
            half.password,
            remember: half.remember,
            code: code,
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted || !identical(_half, half)) {
        unawaited(sync.discardSignIn(signIn));
        return null;
      }
      if (signIn.user.mustChange) {
        _needsNewPassword(signIn, half.password, half.remember);
      } else {
        sync.completeSignIn(signIn, half.password, remember: half.remember);
      }
      return null;
    } on CloudException catch (e) {
      if (!mounted || !identical(_half, half)) return null;
      switch (e.code) {
        case 'approval_needed':
          if (_stage != _Stage.waiting) {
            setState(() => _stage = _Stage.waiting);
          }
          return null;
        case 'code_needed':
          if (_stage != _Stage.code) setState(() => _stage = _Stage.code);
          return null;
      }
      return signInProblem(e.code);
    } catch (_) {
      return 'Couldn’t reach the online database. Check the connection.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final notice = ref.watch(signInNoticeProvider);
    return FrontDoor(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null && _stage == _Stage.signIn) ...[
            _Notice(notice),
            const SizedBox(height: Dt.s12),
          ],
          switch (_stage) {
            _Stage.checking => const Padding(
              padding: EdgeInsets.all(Dt.s24),
              child: AppLoading(),
            ),
            _Stage.signIn => _SignInForm(
              onTemporaryPassword: _needsNewPassword,
              onMore: _needsMore,
            ),
            _Stage.setup => const _SetupForm(),
            _Stage.code => CodeForm(
              title: 'Your code',
              text:
                  'Open the authenticator app on your phone and type the six '
                  'digits for S&A Hub.',
              onCode: _goOn,
              leave: 'Back',
              onLeave: _startOver,
            ),
            _Stage.waiting => _WaitingForm(onAsk: _goOn, onBack: _startOver),
            _Stage.newPassword => _NewPasswordForm(
              signIn: _temporary!,
              temporary: _temporaryPassword,
              remember: _remember,
              onCancel: () => setState(() {
                // Not finished: end that sign-in online too.
                final temporary = _temporary;
                if (temporary != null) {
                  ref.read(cloudSyncProvider.notifier).discardSignIn(temporary);
                }
                _temporary = null;
                _temporaryPassword = '';
                _stage = _Stage.signIn;
              }),
            ),
          },
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      key: const ValueKey('signin-notice'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}

/// What the forms share: straight on the page, in the browser's or phone's
/// own list of passwords.
class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AutofillGroup(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

Widget _spinnerOr(bool busy, String label) => WorkingWords(busy, Text(label));

/// Usernames are typed in lower case.
final _usernameFormatter = TextInputFormatter.withFunction(
  (old, value) => value.copyWith(text: value.text.toLowerCase()),
);

class _SignInForm extends ConsumerStatefulWidget {
  const _SignInForm({required this.onTemporaryPassword, required this.onMore});

  /// The password was right; [why] says what else is needed.
  final void Function(
    String why,
    String username,
    String password,
    bool remember,
  )
  onMore;

  final void Function(UserSignIn signIn, String temporary, bool remember)
  onTemporaryPassword;

  @override
  ConsumerState<_SignInForm> createState() => _SignInFormState();
}

class _SignInFormState extends ConsumerState<_SignInForm> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _usernameFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _remember = false;
  bool _busy = false;
  String? _error;

  /// The username last signed in with on this device (never the password).
  static const _lastUsernameKey = 'last_username';

  @override
  void initState() {
    super.initState();
    // Focus only once the page has been drawn: the sign-in page is built
    // before the app's first frame, and a field given focus before it has
    // a size made Flutter throw at every start ("StateError while
    // dispatching notifications for FocusNode").
    WidgetsBinding.instance.addPostFrameCallback((_) => _prefillUsername());
  }

  /// Fills in the username last used here and goes straight to the
  /// password; else the cursor waits in Username.
  Future<void> _prefillUsername() async {
    String? last;
    try {
      last = (await SharedPreferences.getInstance()).getString(
        _lastUsernameKey,
      );
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Last username not read', e, s);
    }
    if (!mounted) return;
    // (Not with a finger: the keyboard would cover half the page before
    // it's been seen.)
    final touch = context.sizes.isTouch;
    if (last != null && _username.text.isEmpty) {
      _username.text = last;
      if (!touch) _passwordFocus.requestFocus();
    } else if (!touch && !_passwordFocus.hasFocus) {
      _usernameFocus.requestFocus();
    }
  }

  Future<void> _rememberUsername(String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastUsernameKey, username);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Username not remembered', e, s);
    }
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final username = _username.text.trim().toLowerCase();
    final password = _password.text;
    if (_busy) return;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your username and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final sync = ref.read(cloudSyncProvider.notifier);
    String? error;
    // The offline check is worked out while the server checks the password
    // (and away from the screen, so it doesn't freeze).
    final prepared = AuthRepository.prepareHash(password);
    try {
      final signIn = await sync
          .checkSignIn(username, password, remember: _remember)
          .timeout(const Duration(seconds: 15));
      final hash = await prepared;
      if (!mounted) return;
      TextInput.finishAutofillContext();
      unawaited(_rememberUsername(username));
      if (signIn.user.mustChange) {
        widget.onTemporaryPassword(signIn, password, _remember);
        return;
      }
      sync.completeSignIn(
        signIn,
        password,
        remember: _remember,
        prepared: hash,
      );
      return;
    } on CloudException catch (e) {
      if (e.code == 'code_needed' || e.code == 'approval_needed') {
        if (!mounted) return;
        TextInput.finishAutofillContext();
        unawaited(_rememberUsername(username));
        widget.onMore(e.code, username, password, _remember);
        return;
      }
      error = signInProblem(e.code);
      if (e.code == 'deactivated') {
        ref.read(authRepositoryProvider).forgetUser(username);
      }
    } catch (_) {
      // No internet: someone who signed in on this device before can still
      // get in, and is signed in online once the connection is back.
      if (!mounted) return;
      final auth = ref.read(authRepositoryProvider);
      final blocked = auth.offlineBlock(username);
      final user = blocked != null
          ? null
          : await auth.verifyOfflineAsync(username, password);
      if (!mounted) return;
      if (blocked == OfflineBlock.locked) {
        error =
            'Too many wrong passwords. Try again in 15 minutes, or connect '
            'to the internet and sign in.';
      } else if (blocked == OfflineBlock.needsInternet ||
          (user == null &&
              auth.offlineBlock(username) == OfflineBlock.needsInternet)) {
        error =
            'No internet connection. For your security this device needs '
            'internet to sign you in. Connect and try again.';
      } else if (user != null && user.mustChange) {
        // A temporary password has to be changed, and that needs internet.
        error =
            'You need to choose a new password, and that needs internet. '
            'Connect and try again.';
      } else if (user != null) {
        unawaited(_rememberUsername(username));
        sync.signInOffline(user, password, remember: _remember);
        return;
      } else {
        error = auth.knowsUser(username)
            ? 'Username or password is incorrect.'
            : 'No internet connection. Without internet you can only sign in '
                  'on a device you’ve signed in on before.';
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _password.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    return _Card(
      children: [
        TrText('Sign in', style: theme.textTheme.headlineSmall),
        const SizedBox(height: Dt.s16),
        AppField(
          'Username',
          child: TextField(
            key: const ValueKey('login-username'),
            controller: _username,
            focusNode: _usernameFocus,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            inputFormatters: [_usernameFormatter],
            decoration: InputDecoration(
              hintText: 'e.g. mary.wanjiku',
              // As high as the password's box, which has a button.
              suffixIcon: const SizedBox.shrink(),
              suffixIconConstraints: PasswordField.endSize(context),
            ),
          ),
        ),
        const SizedBox(height: Dt.s12),
        PasswordField(
          key: const ValueKey('login-password'),
          controller: _password,
          focusNode: _passwordFocus,
          label: 'Password',
          enabled: !_busy,
          errorText: _error,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: Dt.s4),
        if (!kIsWeb)
          CheckboxListTile(
            key: const ValueKey('login-remember'),
            value: _remember,
            onChanged: _busy
                ? null
                : (v) => setState(() => _remember = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            horizontalTitleGap: Dt.s4,
            dense: true,
            title: const TrText('Remember me'),
            subtitle: const TrText(
              'Stay signed in on this device for 30 days. Leave unticked on a '
              'shared computer.',
            ),
          ),
        const SizedBox(height: Dt.s8),
        FilledButton(
          key: const ValueKey('login-submit'),
          onPressed: _busy ? null : _submit,
          child: _spinnerOr(_busy, 'Sign in'),
        ),
        const SizedBox(height: Dt.s12),
        TrText(
          'Forgot your password? Ask an admin to reset it.',
          textAlign: TextAlign.center,
          style: muted,
        ),
      ],
    );
  }
}

/// Why signing in didn't work, in words.
String signInProblem(String code) => switch (code) {
  'wrong_password' => 'Username or password is incorrect.',
  'locked' =>
    'Too many wrong passwords. Try again in 15 minutes, or ask an admin to '
        'reset your password.',
  'address_locked' =>
    'Too many wrong passwords from this network. Wait 15 minutes, then try '
        'again.',
  'deactivated' =>
    'This account has been switched off. Ask an admin if you need it again.',
  'update_needed' =>
    'This version is too old to sign in. Update ${Dt.appName}, then try '
        'again.',
  'outside_hours' =>
    'The office has set hours for ${Dt.appName}, and it’s outside them now.',
  'device_refused' =>
    'An admin didn’t let this device in. Ask them if that’s wrong.',
  'wrong_code' || 'code_locked' => signInSafetyProblem(code),
  'needs_update' =>
    'The online database hasn’t been set up for personal accounts yet. Ask '
        'the admin to apply the update.',
  _ => 'Couldn’t sign in ($code). Try again.',
};

/// A new device, where the office lets those in itself: asks again every
/// ten seconds until an admin has said yes (or no).
class _WaitingForm extends StatefulWidget {
  const _WaitingForm({required this.onAsk, required this.onBack});

  final Future<String?> Function() onAsk;
  final VoidCallback onBack;

  @override
  State<_WaitingForm> createState() => _WaitingFormState();
}

class _WaitingFormState extends State<_WaitingForm> {
  Timer? _timer;
  bool _asking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_seen) _ask();
    });
    _life = AppLifecycleListener(onShow: _ask);
  }

  /// Nobody waits in front of a window that can't be seen: asked again as
  /// soon as it's shown.
  late final AppLifecycleListener _life;
  bool get _seen {
    final now = WidgetsBinding.instance.lifecycleState;
    return now == null || AppVisibility.visibleIn(now);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final error = await widget.onAsk();
    _asking = false;
    if (!mounted) return;
    setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      key: const ValueKey('device-waiting'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrText('Waiting for an admin', style: theme.textTheme.headlineSmall),
        const SizedBox(height: Dt.s4),
        TrText(
          'You haven’t used ${Dt.appName} on this device before. An admin '
          'has been asked to let it in, and it opens by itself when they do.',
          style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: Dt.s24),
        if (_error case final error?)
          AppNote(title: 'Not yet', text: error, tone: Tone.amber)
        else
          const AppLoading(what: 'Waiting for an admin'),
        const SizedBox(height: Dt.s24),
        AppButton(
          'Back',
          key: const ValueKey('device-waiting-back'),
          kind: ButtonKind.quiet,
          wide: true,
          onPressed: widget.onBack,
        ),
      ],
    );
  }
}

/// A brand-new online database: the first account, an admin.
class _SetupForm extends ConsumerStatefulWidget {
  const _SetupForm();

  @override
  ConsumerState<_SetupForm> createState() => _SetupFormState();
}

class _SetupFormState extends ConsumerState<_SetupForm> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _usernameEdited = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    final username = _username.text.trim().toLowerCase();
    String? error;
    if (name.isEmpty) {
      error = 'Enter your name.';
    } else if (!AppUser.usernamePattern.hasMatch(username)) {
      error = _usernameRules;
    } else if (_password.text.length < AppUser.minPasswordLength) {
      error = 'Use at least ${AppUser.minPasswordLength} characters.';
    } else if (_password.text != _confirm.text) {
      error = 'The passwords don’t match.';
    } else {
      error = weakPasswordProblem(_password.text, [name, username]);
    }
    setState(() => _error = error);
    if (error != null || _busy) return;
    setState(() => _busy = true);
    final sync = ref.read(cloudSyncProvider.notifier);
    if (await passwordLeaked(_password.text, ref.read(leakLookupProvider))) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = passwordLeakedText;
        });
      }
      return;
    }
    if (!mounted) return;
    try {
      final signIn = await sync.setupFirstAdmin(username, name, _password.text);
      sync.completeSignIn(signIn, _password.text, remember: false);
      return;
    } on CloudException catch (e) {
      error = e.code == 'already_claimed'
          ? 'An admin account already exists. Close and reopen the app to '
                'sign in.'
          : 'Couldn’t create the account (${e.code}).';
    } catch (_) {
      error = 'Couldn’t reach the online database. Check the connection.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Card(
      children: [
        TrText(
          'Create the first admin account',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: Dt.s4),
        Text(
          'There are no accounts yet. This one is an admin: it can add '
          'everyone else in Settings › People.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: Dt.textMuted(theme),
          ),
        ),
        const SizedBox(height: Dt.s16),
        AppField(
          'Your name',
          child: TextField(
            key: const ValueKey('setup-name'),
            controller: _name,
            textInputAction: TextInputAction.next,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(),
            onChanged: (v) {
              if (!_usernameEdited) {
                _username.text = AppUser.suggestUsername(v);
              }
            },
          ),
        ),
        const SizedBox(height: Dt.s12),
        AppField(
          'Username',
          child: TextField(
            key: const ValueKey('setup-username'),
            controller: _username,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            inputFormatters: [_usernameFormatter],
            onChanged: (_) => _usernameEdited = true,
            decoration: const InputDecoration(),
          ),
        ),
        const SizedBox(height: Dt.s12),
        PasswordField(
          key: const ValueKey('setup-password'),
          controller: _password,
          label: 'Password',
          newPassword: true,
        ),
        PasswordStrengthLine(controller: _password),
        const SizedBox(height: Dt.s12),
        PasswordField(
          key: const ValueKey('setup-confirm'),
          controller: _confirm,
          label: 'Password again',
          newPassword: true,
          errorText: _error,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: Dt.s16),
        FilledButton(
          key: const ValueKey('setup-submit'),
          onPressed: _busy ? null : _submit,
          child: _spinnerOr(_busy, 'Create account and sign in'),
        ),
      ],
    );
  }
}

const _usernameRules =
    'Usernames are 3 to 32 characters: lower case letters, numbers, dots, '
    'dashes or underscores, starting and ending with a letter or number.';

/// Signed in with the temporary password an admin gave: choose your own.
class _NewPasswordForm extends ConsumerStatefulWidget {
  const _NewPasswordForm({
    required this.signIn,
    required this.temporary,
    required this.remember,
    required this.onCancel,
  });

  final UserSignIn signIn;
  final String temporary;
  final bool remember;
  final VoidCallback onCancel;

  @override
  ConsumerState<_NewPasswordForm> createState() => _NewPasswordFormState();
}

class _NewPasswordFormState extends ConsumerState<_NewPasswordForm> {
  List<String> get _about => [
    widget.signIn.user.fullName,
    widget.signIn.user.username,
  ];
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final next = _password.text;
    String? error = newPasswordProblem(next, _confirm.text);
    if (error == null && next == widget.temporary) {
      error = 'Choose a password different from the temporary one.';
    }
    error ??= weakPasswordProblem(next, _about);
    setState(() => _error = error);
    if (error != null || _busy) return;
    setState(() => _busy = true);
    final sync = ref.read(cloudSyncProvider.notifier);
    if (await passwordLeaked(next, ref.read(leakLookupProvider))) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = passwordLeakedText;
        });
      }
      return;
    }
    if (!mounted) return;
    try {
      final signIn = await sync.replaceTemporaryPassword(
        widget.signIn,
        widget.temporary,
        next,
      );
      TextInput.finishAutofillContext();
      sync.completeSignIn(signIn, next, remember: widget.remember);
      return;
    } on CloudException catch (e) {
      error = e.code == 'not_signed_in'
          ? 'This took too long. Go back and sign in again.'
          : 'Couldn’t save the password (${e.code}).';
    } catch (_) {
      error = 'Couldn’t reach the online database. Check the connection.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Card(
      children: [
        Text(
          'Welcome, ${widget.signIn.user.fullName}',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: Dt.s4),
        Text(
          'You signed in with a temporary password. Choose your own to '
          'continue — at least ${AppUser.minPasswordLength} characters, and '
          'don’t share it.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: Dt.textMuted(theme),
          ),
        ),
        const SizedBox(height: Dt.s16),
        PasswordField(
          key: const ValueKey('new-password'),
          controller: _password,
          label: 'New password',
          autofocus: true,
          newPassword: true,
        ),
        PasswordStrengthLine(controller: _password, about: _about),
        const SizedBox(height: Dt.s12),
        PasswordField(
          key: const ValueKey('new-password-again'),
          controller: _confirm,
          label: 'New password again',
          newPassword: true,
          errorText: _error,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: Dt.s16),
        FilledButton(
          key: const ValueKey('new-password-save'),
          onPressed: _busy ? null : _submit,
          child: _spinnerOr(_busy, 'Save password and continue'),
        ),
        const SizedBox(height: Dt.s8),
        TextButton(
          onPressed: _busy ? null : widget.onCancel,
          child: const TrText('Back'),
        ),
      ],
    );
  }
}

/// What's wrong with a new password typed twice; null when it's fine.
String? newPasswordProblem(String password, String again) {
  if (password.length < AppUser.minPasswordLength) {
    return 'Use at least ${AppUser.minPasswordLength} characters.';
  }
  if (password != again) return 'The two passwords don’t match.';
  return null;
}

/// Said when [password] is easy to guess. [about]: the person's own names.
String? weakPasswordProblem(String password, Iterable<String> about) =>
    passwordStrength(password, about: about) == PasswordStrength.weak
    ? passwordWeakText
    : null;

/// The signed-in person changes their own password (account menu).
Future<void> showChangeOwnPassword(BuildContext context) async {
  final changed = await showAppDialog<bool>(
    context: context,
    builder: (_) => const _ChangeOwnPasswordDialog(),
  );
  if (changed == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: TrText(
          'Password changed. Other devices signed in as you will need to '
          'sign in again.',
        ),
      ),
    );
  }
}

class _ChangeOwnPasswordDialog extends ConsumerStatefulWidget {
  const _ChangeOwnPasswordDialog();

  @override
  ConsumerState<_ChangeOwnPasswordDialog> createState() =>
      _ChangeOwnPasswordDialogState();
}

class _ChangeOwnPasswordDialogState
    extends ConsumerState<_ChangeOwnPasswordDialog> {
  List<String> get _about {
    final me = ref.read(currentUserProvider);
    return [?me?.fullName, ?me?.username];
  }

  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    var error = _current.text.isEmpty
        ? 'Enter your current password.'
        : newPasswordProblem(_password.text, _confirm.text) ??
              weakPasswordProblem(_password.text, _about);
    setState(() => _error = error);
    if (error != null || _busy) return;
    setState(() => _busy = true);
    if (await passwordLeaked(_password.text, ref.read(leakLookupProvider))) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = passwordLeakedText;
        });
      }
      return;
    }
    if (!mounted) return;
    try {
      await ref
          .read(cloudSyncProvider.notifier)
          .changeOwnPassword(_current.text, _password.text);
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on CloudException catch (e) {
      error = switch (e.code) {
        'wrong_password' => 'Your current password is wrong.',
        'same_password' => 'The new password is the same as the current one.',
        'not_signed_in' => 'Your sign-in has ended. Sign out and in again.',
        _ => 'Couldn’t change it (${e.code}).',
      };
    } catch (_) {
      error = 'Changing your password needs an internet connection.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: const TrText('Change your password'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PasswordField(
            key: const ValueKey('own-current'),
            controller: _current,
            label: 'Current password',
            autofocus: true,
          ),
          const SizedBox(height: 10),
          PasswordField(
            key: const ValueKey('own-new'),
            controller: _password,
            label: 'New password',
            newPassword: true,
          ),
          PasswordStrengthLine(controller: _password, about: _about),
          const SizedBox(height: 10),
          PasswordField(
            key: const ValueKey('own-new-again'),
            controller: _confirm,
            label: 'New password again',
            newPassword: true,
            errorText: _error,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
    actions: [
      DismissButton(
        'Cancel',
        onPressed: _busy ? null : () => Navigator.pop(context),
      ),
      FilledButton(
        key: const ValueKey('own-save'),
        onPressed: _busy ? null : _submit,
        child: _spinnerOr(_busy, 'Change password'),
      ),
    ],
  );
}
