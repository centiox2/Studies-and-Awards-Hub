import 'package:flutter/material.dart';

/// "Removed X · Undo", the card shown after a delete. It goes away by itself.
/// [margin]: where the page has something at the bottom to keep in sight.
void showUndoSnack(
  BuildContext context,
  String message,
  VoidCallback onUndo, {
  EdgeInsets? margin,
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        margin: margin,
        duration: const Duration(seconds: 8),
        // Flutter keeps a card with a button up until it's tapped otherwise.
        persist: false,
        showCloseIcon: true,
        action: SnackBarAction(label: 'Undo', onPressed: onUndo),
      ),
    );
}
