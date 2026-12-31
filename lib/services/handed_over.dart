import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';

/// Words and files on their way into a message box (shared from another
/// app): it takes them when it opens, or at once when it's open. Nothing is
/// sent until the person presses Send.
class HandedOver {
  const HandedOver(this.to, this.text, this.files);

  /// Which box: the key its draft is kept under.
  final String to;
  final String text;
  final List<(String, Uint8List)> files;
}

final handedOverProvider = NotifierProvider<HandOver, HandedOver?>(
  HandOver.new,
);

class HandOver extends Notifier<HandedOver?> {
  @override
  HandedOver? build() {
    // Never for the next person who signs in here.
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  void give(String to, String text, List<(String, Uint8List)> files) => state =
      text.isEmpty && files.isEmpty ? null : HandedOver(to, text, files);

  void done() => state = null;
}
