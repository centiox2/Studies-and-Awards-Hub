import 'dart:typed_data';

/// Browsers record into memory: no file of ours to name or delete.
Future<String> newVoiceFile() async => '';
Future<Uint8List> takeVoiceFile(String path) =>
    throw UnsupportedError('Voice messages need the app');
Future<void> dropVoiceFile(String path) async {}
