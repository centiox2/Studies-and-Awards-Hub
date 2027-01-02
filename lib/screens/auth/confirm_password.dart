import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/sign_in_safety.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/parts/parts.dart';

Future<bool>? _open;

/// Before something that can't easily be undone: asks for the password
/// again. True once it was right; then not again for ten minutes. (Two
/// things asking at once share one window.)
Future<bool> askPasswordAgain(BuildContext context) =>
    _open ??= showAppWindow<bool>(
      context: context,
      width: WindowWidth.small,
      builder: (_) => const _ConfirmWindow(),
    ).then((right) => right ?? false).whenComplete(() => _open = null);

class _ConfirmWindow extends ConsumerStatefulWidget {
  const _ConfirmWindow();

  @override
  ConsumerState<_ConfirmWindow> createState() => _ConfirmWindowState();
}

class _ConfirmWindowState extends ConsumerState<_ConfirmWindow> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    if (_password.text.isEmpty) {
      setState(() => _error = 'Type your password first.');
      return;
    }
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
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
      _password.clear();
    });
  }

  @override
  Widget build(BuildContext context) => AppWindow(
    key: const ValueKey('confirm-password'),
    title: 'Is it you?',
    width: WindowWidth.small,
    main: AppButton(
      'Continue',
      key: const ValueKey('confirm-password-send'),
      kind: ButtonKind.main,
      working: _busy,
      onPressed: _send,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TrText(
          'This can’t easily be undone, so it needs your password. You won’t '
          'be asked again for ten minutes.',
        ),
        const SizedBox(height: Dt.s16),
        PasswordField(
          key: const ValueKey('confirm-password-field'),
          controller: _password,
          label: 'Your password',
          autofocus: true,
          errorText: _error,
          onSubmitted: (_) => _send(),
        ),
      ],
    ),
  );
}
