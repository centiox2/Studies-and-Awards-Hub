import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

import 'shared_items.dart';

const _channel = MethodChannel('client_tracker/share');

/// Calls [onShared] for what was shared when the app was opened that way,
/// and for anything shared while it runs. (Android: MainActivity.kt.)
void listenForShares(void Function(SharedItems items) onShared) {
  if (!Platform.isAndroid) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'share') {
      final items = SharedItems.of(call.arguments);
      if (items != null) onShared(items);
    }
  });
  _channel.invokeMethod<Object?>('initialShare').then((raw) {
    final items = SharedItems.of(raw);
    if (items != null) onShared(items);
  }, onError: (_) {});
}

/// Files are never kept: the share hands the app *copies* (in its cache);
/// delete them once they've been read. The originals aren't touched.
Future<void> deleteSharedCopies(Iterable<String> paths) async {
  if (!Platform.isAndroid) return;
  for (final p in paths) {
    try {
      await File(p).delete();
    } catch (_) {}
  }
}

/// How big the shared file is.
Future<int> sharedSize(SharedFile file) => File(file.path).length();

Future<Uint8List> readShared(SharedFile file) => File(file.path).readAsBytes();
