import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/camera_photo.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import 'grid_files.dart' show describeGridFileError;

/// A photo straight from the camera to a file field: taken, looked at, then
/// added. One that couldn't be sent is kept to try again.

/// The cell a photo is being taken for, on this device: Android may close
/// the app to make room for the camera, and the photo then waits.
const _waitingKey = 'tables.photo.waiting';

/// Takes a photo for the cell named [cell] and shows it, to [add]. What
/// went wrong, or null.
Future<String?> takeGridPhoto(
  BuildContext context,
  WidgetRef ref, {
  required String cell,
  required Future<void> Function(String name, Uint8List bytes) add,
}) async {
  final camera = ref.read(cameraPhotoProvider);
  final prefs = ref.read(uiPrefProvider);
  final mine = _mine(ref, cell);
  void waiting(bool on) => prefs.set(_waitingKey, on ? mine : '');
  waiting(true);
  final Uint8List? taken;
  try {
    taken = await camera.take();
  } catch (e) {
    return describeCameraError(e);
  } finally {
    waiting(false);
  }
  if (taken != null && context.mounted) {
    await _show(context, camera, taken, add, waiting: waiting);
  }
  return null;
}

/// Shows the photo taken for [cell] just before Android closed the app, if
/// there is one.
Future<void> findGridPhoto(
  BuildContext context,
  WidgetRef ref, {
  required String cell,
  required Future<void> Function(String name, Uint8List bytes) add,
}) async {
  final camera = ref.read(cameraPhotoProvider);
  final prefs = ref.read(uiPrefProvider);
  final mine = _mine(ref, cell);
  if (prefs.get(_waitingKey) != mine) return;
  void waiting(bool on) => prefs.set(_waitingKey, on ? mine : '');
  waiting(false);
  try {
    final photo = await camera.lost();
    if (photo != null && context.mounted) {
      await _show(context, camera, photo, add, waiting: waiting);
    }
  } catch (_) {
    // It can be taken again.
  }
}

String _mine(WidgetRef ref, String cell) =>
    '${ref.read(currentUserProvider)?.id}/$cell';

Future<void> _show(
  BuildContext context,
  CameraPhoto camera,
  Uint8List photo,
  Future<void> Function(String name, Uint8List bytes) add, {
  required void Function(bool on) waiting,
}) => showAppDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _PhotoDialog(camera: camera, photo: photo, add: add, waiting: waiting),
);

class _PhotoDialog extends StatefulWidget {
  const _PhotoDialog({
    required this.camera,
    required this.photo,
    required this.add,
    required this.waiting,
  });

  /// Notes that the camera is open for this cell, in case Android closes
  /// the app meanwhile; and that it isn't any more.
  final void Function(bool on) waiting;
  final CameraPhoto camera;
  final Uint8List photo;
  final Future<void> Function(String name, Uint8List bytes) add;

  @override
  State<_PhotoDialog> createState() => _PhotoDialogState();
}

class _PhotoDialogState extends State<_PhotoDialog> {
  late Uint8List _photo = widget.photo;
  late String _name = _named();
  bool _busy = false, _failed = false;
  String? _error;

  static String _named() =>
      'Photo ${DateFormat('yyyy-MM-dd HH.mm.ss').format(DateTime.now())}.jpg';

  Future<void> _again() async {
    setState(() => _busy = true);
    widget.waiting(true);
    try {
      final next = await widget.camera.take();
      if (!mounted || next == null) return;
      setState(() {
        _photo = next;
        _name = _named();
        _failed = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeCameraError(e));
    } finally {
      widget.waiting(false);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.add(_name, _photo);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
        _error = describeGridFileError(e);
      });
    }
  }

  Future<void> _close() async {
    if (_busy) return;
    if (_failed) {
      final sure = await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: const Text('Throw this photo away?'),
          content: const Text('It hasn’t been added to the record.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Keep it'),
            ),
            FilledButton(
              key: const ValueKey('grid-photo-away'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Throw away'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final screen = MediaQuery.sizeOf(context);
    return PopScope(
      canPop: !_busy && !_failed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AppDialog(
        key: const ValueKey('grid-photo-dialog'),
        title: const Text('Add this photo?'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Dt.rMd),
                  child: ColoredBox(
                    color: c.neutralBg,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: screen.height * .55,
                        minHeight: 120,
                      ),
                      child: Image.memory(
                        _photo,
                        key: const ValueKey('grid-photo'),
                        fit: BoxFit.contain,
                        // No larger in memory than it's shown.
                        cacheWidth: 1200,
                        gaplessPlayback: true,
                        semanticLabel: 'The photo taken',
                        errorBuilder: (_, _, _) => Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              'It can’t be shown here, but it can be added.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: c.textMuted),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Text(
                  _failed ? '$error The photo is kept.' : error,
                  key: const ValueKey('grid-photo-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('grid-photo-cancel'),
            onPressed: _busy ? null : _close,
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('grid-photo-again'),
            onPressed: _busy ? null : _again,
            child: const Text('Retake'),
          ),
          FilledButton(
            key: const ValueKey('grid-photo-add'),
            onPressed: _busy ? null : _add,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_failed ? 'Try again' : 'Add photo'),
          ),
        ],
      ),
    );
  }
}
