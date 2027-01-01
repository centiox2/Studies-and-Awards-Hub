import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';

/// A password field with a show/hide button.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.errorText,
    this.autofocus = false,
    this.enabled = true,
    this.newPassword = false,
    this.onSubmitted,
    this.focusNode,
    this.helperText,
    this.what = 'password',
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String label;
  final String? errorText;
  final String? helperText;

  /// What's hidden, in its button's words: a password, or a key.
  final String what;
  final bool autofocus;
  final bool enabled;

  /// A password being chosen (not typed in to sign in).
  final bool newPassword;
  final ValueChanged<String>? onSubmitted;

  /// Its button is no higher than the field on a computer, so the box is as
  /// high as the others; a finger gets its full size.
  static BoxConstraints endSize(BuildContext context) {
    final touch = context.sizes.isTouch;
    return BoxConstraints.tightFor(
      width: touch ? 48 : 40,
      height: touch ? 48 : 36,
    );
  }

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _show = false;

  /// Caps Lock is on: said under the field, since a password typed in
  /// capitals is the commonest "wrong password".
  bool _capsLock = false;

  @override
  void initState() {
    super.initState();
    _capsLock = _capsOn;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  static bool get _capsOn => HardwareKeyboard.instance.lockModesEnabled
      .contains(KeyboardLockMode.capsLock);

  bool _onKey(KeyEvent event) {
    final on = _capsOn;
    if (on != _capsLock && mounted) setState(() => _capsLock = on);
    return false;
  }

  @override
  Widget build(BuildContext context) => AppField(
    tr(widget.label),
    child: TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      obscureText: !_show,
      autocorrect: false,
      enableSuggestions: false,
      // (A key isn't offered to the phone's passwords.)
      autofillHints: widget.what != 'password'
          ? null
          : [
              widget.newPassword
                  ? AutofillHints.newPassword
                  : AutofillHints.password,
            ],
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        errorText: widget.errorText,
        errorMaxLines: 4,
        helperText: _capsLock && widget.errorText == null
            ? tr('Caps Lock is on')
            : widget.helperText,
        helperMaxLines: 4,
        suffixIconConstraints: PasswordField.endSize(context),
        suffixIcon: IconButton(
          tooltip: tr('${_show ? 'Hide' : 'Show'} ${widget.what}'),
          icon: Icon(
            _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
            size: 18,
          ),
          onPressed: () => setState(() => _show = !_show),
        ),
      ),
    ),
  );
}
