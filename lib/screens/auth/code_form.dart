import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/parts.dart';

/// Asks for the six digits an authenticator app shows, or (the phone is
/// lost) one of the recovery codes. Six digits are sent by themselves.
/// [onCode] says what's wrong with it, or null when it was right.
class CodeForm extends StatefulWidget {
  const CodeForm({
    super.key,
    required this.title,
    required this.text,
    required this.onCode,
    required this.leave,
    required this.onLeave,
    this.recovery = true,
  });

  final String title;
  final String text;
  final Future<String?> Function(String code) onCode;

  /// The way out: "Back", "Sign out".
  final String leave;
  final VoidCallback onLeave;

  /// A recovery code does too (not for the first code of a new one).
  final bool recovery;

  @override
  State<CodeForm> createState() => _CodeFormState();
}

class _CodeFormState extends State<CodeForm> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  bool _byRecovery = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final code = _code.text.trim();
    if (_busy) return;
    if (code.isEmpty) {
      setState(() => _error = 'Type the code first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onCode(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      if (error != null) _code.clear();
    });
    if (error != null) _focus.requestFocus();
  }

  void _typed(String text) {
    if (_error != null) setState(() => _error = null);
    if (!_byRecovery && text.length == 6) _send();
  }

  void _switch() {
    setState(() {
      _byRecovery = !_byRecovery;
      _error = null;
      _code.clear();
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrText(widget.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: Dt.s4),
        TrText(
          _byRecovery
              ? 'One of the ten codes you saved when you set up your '
                    'authenticator. Each works once.'
              : widget.text,
          style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: Dt.s16),
        AppTextField(
          _byRecovery ? 'Recovery code' : 'Code',
          key: const ValueKey('code-field'),
          controller: _code,
          focusNode: _focus,
          autofocus: !context.sizes.isTouch,
          example: _byRecovery ? 'abcd-efgh-ijkl-mnop' : '123456',
          error: _error,
          keyboard: _byRecovery ? TextInputType.text : TextInputType.number,
          formatters: [
            if (_byRecovery)
              LengthLimitingTextInputFormatter(24)
            else ...[
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
          ],
          onChanged: _typed,
          onSubmitted: (_) => _send(),
        ),
        const SizedBox(height: Dt.s16),
        AppButton(
          'Continue',
          key: const ValueKey('code-send'),
          kind: ButtonKind.main,
          size: ButtonSize.large,
          wide: true,
          working: _busy,
          onPressed: _send,
        ),
        const SizedBox(height: Dt.s8),
        if (widget.recovery)
          AppButton(
            _byRecovery ? 'Use the authenticator app' : 'I don’t have my phone',
            key: const ValueKey('code-recovery'),
            kind: ButtonKind.quiet,
            wide: true,
            onPressed: _busy ? null : _switch,
          ),
        AppButton(
          widget.leave,
          key: const ValueKey('code-leave'),
          kind: ButtonKind.quiet,
          wide: true,
          onPressed: _busy ? null : widget.onLeave,
        ),
      ],
    );
  }
}
