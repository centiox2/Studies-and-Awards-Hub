import 'dart:typed_data';

import 'shared_items.dart';

/// Calls [onShared] for what was shared when the app was opened that way,
/// and for anything shared while it runs.
void listenForShares(void Function(SharedItems items) onShared) {}

/// Deletes the app's own copies of shared files once they've been read.
Future<void> deleteSharedCopies(Iterable<String> paths) async {}

Future<int> sharedSize(SharedFile file) async => 0;
Future<Uint8List> readShared(SharedFile file) async => Uint8List(0);
