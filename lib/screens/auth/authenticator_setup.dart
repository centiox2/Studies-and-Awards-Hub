import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/sign_in_safety.dart';
import '../../widgets/parts/parts.dart';
import 'code_form.dart';

/// Setting up an authenticator: the password (if it wasn't given just now),
/// the square to scan, its first code, and the recovery codes to keep. Used
/// in a window (Settings) and at the gate (the office needs one).
class AuthenticatorSetup extends ConsumerStatefulWidget {
  const AuthenticatorSetup({
    super.key,
    required this.onDone,
    required this.leave,
    required this.onLeave,
  });

  /// It's on, and the recovery codes were kept.
  final VoidCallback onDone;
  final String leave;
  final VoidCallback onLeave;

  @override
  ConsumerState<AuthenticatorSetup> createState() => _AuthenticatorSetupState();
}

enum _Step { working, password, scan, code, recovery, trouble }

class _AuthenticatorSetupState extends ConsumerState<AuthenticatorSetup> {
  var _step = _Step.working;
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  ({String secret, String name})? _new;
  List<String> _recovery = const [];

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _step = _Step.working);
    try {
      final made = await ref.read(signInSafetyProvider).startSetup();
      if (!mounted) return;
      setState(() {
        _new = made;
        _step = _Step.scan;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final ask = e is CloudException && e.code == 'confirm_needed';
        _step = ask ? _Step.password : _Step.trouble;
        _error = ask ? null : signInSafetyProblem(e);
      });
    }
  }

  Future<void> _confirm() async {
    if (_busy || _password.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      final wrong = await ref
          .read(signInSafetyProvider)
          .confirm(_password.text);
      if (wrong != null) error = signInSafetyProblem(wrong);
    } catch (e) {
      error = signInSafetyProblem(e);
    }
    if (!mounted) return;
    _password.clear();
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error == null) await _start();
  }

  Future<String?> _first(String code) async {
    try {
      final said = await ref.read(signInSafetyProvider).finishSetup(code);
      if (said.error case final wrong?) return signInSafetyProblem(wrong);
      if (mounted) {
        setState(() {
          _recovery = said.recovery;
          _step = _Step.recovery;
        });
      }
      return null;
    } catch (e) {
      return signInSafetyProblem(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.textMuted);
    final leave = AppButton(
      widget.leave,
      key: const ValueKey('authenticator-leave'),
      kind: ButtonKind.quiet,
      wide: true,
      onPressed: widget.onLeave,
    );
    Widget page(String title, String text, List<Widget> rest) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrText(title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: Dt.s4),
        TrText(text, style: muted),
        const SizedBox(height: Dt.s16),
        ...rest,
      ],
    );
    return switch (_step) {
      _Step.working => const Padding(
        padding: EdgeInsets.all(Dt.s24),
        child: AppLoading(),
      ),
      _Step.trouble => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppNote(
            title: 'It can’t be set up now',
            text: _error,
            tone: Tone.red,
            action: AppButton(
              'Try again',
              size: ButtonSize.small,
              onPressed: _start,
            ),
          ),
          const SizedBox(height: Dt.s8),
          leave,
        ],
      ),
      _Step.password => page(
        'Is it you?',
        'Setting up an authenticator starts with your password.',
        [
          PasswordField(
            key: const ValueKey('authenticator-password'),
            controller: _password,
            label: 'Your password',
            autofocus: true,
            errorText: _error,
            onSubmitted: (_) => _confirm(),
          ),
          const SizedBox(height: Dt.s16),
          AppButton(
            'Continue',
            key: const ValueKey('authenticator-password-send'),
            kind: ButtonKind.main,
            size: ButtonSize.large,
            wide: true,
            working: _busy,
            onPressed: _confirm,
          ),
          const SizedBox(height: Dt.s8),
          leave,
        ],
      ),
      _Step.scan => page(
        'Scan this with your phone',
        'In Google Authenticator or Microsoft Authenticator, press + and '
            'scan the square.',
        [
          Center(
            child: ScanSquare(SignInSafety.appLink(_new!.secret, _new!.name)),
          ),
          const SizedBox(height: Dt.s12),
          _TypedSecret(_new!.secret),
          const SizedBox(height: Dt.s16),
          AppButton(
            'I’ve scanned it',
            key: const ValueKey('authenticator-scanned'),
            kind: ButtonKind.main,
            size: ButtonSize.large,
            wide: true,
            onPressed: () => setState(() => _step = _Step.code),
          ),
          const SizedBox(height: Dt.s8),
          leave,
        ],
      ),
      _Step.code => CodeForm(
        title: 'Now its first code',
        text: 'The six digits the app shows for S&A Hub.',
        recovery: false,
        onCode: _first,
        leave: 'Back to the square',
        onLeave: () => setState(() => _step = _Step.scan),
      ),
      _Step.recovery => RecoveryCodes(_recovery, onKept: widget.onDone),
    };
  }
}

/// The same secret, for a phone that can't scan (or this one).
class _TypedSecret extends StatelessWidget {
  const _TypedSecret(this.secret);
  final String secret;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final theme = Theme.of(context);
    final groups = [
      for (var i = 0; i < secret.length; i += 4)
        secret.substring(i, i + 4 > secret.length ? secret.length : i + 4),
    ].join(' ');
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TrText('Or type this key', style: theme.textTheme.bodySmall),
              SelectableText(
                groups,
                key: const ValueKey('authenticator-secret'),
                style: theme.textTheme.labelMedium?.copyWith(color: c.text),
              ),
            ],
          ),
        ),
        const SizedBox(width: Dt.s8),
        AppIconButton(
          Icons.copy_outlined,
          name: 'Copy the key',
          onPressed: () => Clipboard.setData(ClipboardData(text: secret)),
        ),
      ],
    );
  }
}

/// A QR code of [text]: always dark on white, or a phone can't read it.
class ScanSquare extends StatelessWidget {
  const ScanSquare(this.text, {super.key, this.size = 196});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: 'A square to scan with your authenticator app',
    child: Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(Dt.s12),
      decoration: BoxDecoration(
        color: Clarity.forBrightness(Brightness.light).surface,
        border: Border.all(color: context.clarity.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: CustomPaint(painter: _SquarePainter(text)),
    ),
  );
}

class _SquarePainter extends CustomPainter {
  _SquarePainter(this.text)
    : _image = QrImage(
        QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M),
      );

  final String text;
  final QrImage _image;

  @override
  void paint(Canvas canvas, Size size) {
    final n = _image.moduleCount;
    final one = size.width / n;
    final ink = Paint()
      ..color = Dt.brandNavy
      ..isAntiAlias = false;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (!_image.isDark(y, x)) continue;
        canvas.drawRect(
          Rect.fromLTRB(x * one, y * one, (x + 1) * one, (y + 1) * one),
          ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SquarePainter old) => old.text != text;
}

/// The ten codes for when the phone is lost, shown this once.
class RecoveryCodes extends StatefulWidget {
  const RecoveryCodes(this.codes, {super.key, required this.onKept});

  final List<String> codes;
  final VoidCallback onKept;

  @override
  State<RecoveryCodes> createState() => _RecoveryCodesState();
}

class _RecoveryCodesState extends State<RecoveryCodes> {
  bool _copied = false;
  bool _kept = false;

  Future<void> _copy() async {
    await Clipboard.setData(
      ClipboardData(text: 'S&A Hub recovery codes\n${widget.codes.join('\n')}'),
    );
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrText('Keep these safe', style: theme.textTheme.headlineSmall),
        const SizedBox(height: Dt.s4),
        TrText(
          'If you lose your phone, one of these lets you in. Each works once. '
          'They won’t be shown again.',
          style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: Dt.s16),
        Container(
          key: const ValueKey('recovery-codes'),
          padding: const EdgeInsets.all(Dt.s16),
          decoration: BoxDecoration(
            color: c.neutralBg,
            borderRadius: BorderRadius.circular(Dt.rMd),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Wrap(
              runSpacing: Dt.s8,
              children: [
                for (final code in widget.codes)
                  SizedBox(
                    width: box.maxWidth / (box.maxWidth < 300 ? 1 : 2),
                    child: Text(
                      code,
                      style: Dt.tab(theme.textTheme.labelMedium!),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Dt.s12),
        AppButton(
          _copied ? 'Copied' : 'Copy them',
          key: const ValueKey('recovery-copy'),
          icon: _copied ? Icons.check : Icons.copy_outlined,
          wide: true,
          onPressed: _copy,
        ),
        const SizedBox(height: Dt.s8),
        TickLine(
          'I’ve saved them somewhere safe, not only on this phone.',
          key: const ValueKey('recovery-kept'),
          on: _kept,
          onChanged: (v) => setState(() => _kept = v),
        ),
        const SizedBox(height: Dt.s8),
        AppButton(
          'Done',
          key: const ValueKey('recovery-done'),
          kind: ButtonKind.main,
          size: ButtonSize.large,
          wide: true,
          whyOff: 'Save them first',
          onPressed: _kept ? widget.onKept : null,
        ),
      ],
    );
  }
}
