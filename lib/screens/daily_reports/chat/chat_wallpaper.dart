import 'dart:async';
import 'dart:math' show pi;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../services/memory_saver.dart' show Lighter;
import '../../../widgets/office_drawings.dart';
import 'chat_style.dart';

/// What a conversation is written on: quiet paper with the office's drawings
/// (caps, passports, planes) and its mark barely on it, in one grey. They
/// are far apart and never stronger than [ChatColors.drawing], so that the
/// eye stays on the messages.
///
/// They are drawn once into one small picture, which is then repeated: that
/// costs next to nothing while messages scroll over it. Every conversation
/// on the screen shares it, and it goes with the last of them.
class ChatWallpaper extends StatefulWidget {
  const ChatWallpaper({super.key, required this.child});

  final Widget child;

  @override
  State<ChatWallpaper> createState() => _ChatWallpaperState();
}

class _ChatWallpaperState extends State<ChatWallpaper> {
  WallpaperSheet? _sheet;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Plain paper for whoever asks their device for more contrast, and where
    // memory is short.
    final plain = MediaQuery.highContrastOf(context) || Lighter.on;
    final next = plain
        ? null
        : WallpaperSheet.take(
            ChatColors.of(context).drawing,
            // Sharper than this isn't seen in lines so faint; it only takes
            // memory.
            MediaQuery.devicePixelRatioOf(context).clamp(1.0, 1.5),
          );
    _sheet?.leave();
    _sheet = next;
  }

  @override
  void dispose() {
    _sheet?.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _WallPainter(ChatColors.of(context).paper, _sheet),
    child: widget.child,
  );
}

/// The part of the wallpaper that repeats, as a picture.
class WallpaperSheet extends ChangeNotifier {
  WallpaperSheet._(this.line, this.ratio) {
    unawaited(_draw());
  }

  final Color line;
  final double ratio;
  int _users = 0;
  bool _gone = false;

  /// Null until it's drawn.
  ui.Image? get image => _image;
  ui.Image? _image;

  static WallpaperSheet? _latest;

  @visibleForTesting
  static WallpaperSheet? get latest => _latest;

  /// The one in use when it's the same, else a new one. Each [take] is
  /// followed by a [leave].
  static WallpaperSheet take(Color line, double ratio) {
    final latest = _latest;
    final sheet = latest != null && latest.line == line && latest.ratio == ratio
        ? latest
        : _latest = WallpaperSheet._(line, ratio);
    sheet._users++;
    return sheet;
  }

  void leave() {
    if (--_users > 0) return;
    _gone = true;
    if (_latest == this) _latest = null;
    _image?.dispose();
    _image = null;
    dispose();
  }

  Future<void> _draw() async {
    final recorder = ui.PictureRecorder();
    final width = (wallpaperSheet.width * ratio).round();
    final height = (wallpaperSheet.height * ratio).round();
    paintWallpaperSheet(
      Canvas(recorder)
        ..scale(width / wallpaperSheet.width, height / wallpaperSheet.height),
      line,
    );
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(width, height);
    } catch (_) {
      // The plain paper stays.
    } finally {
      picture.dispose();
    }
    if (_gone) {
      image?.dispose();
      return;
    }
    _image = image;
    notifyListeners();
  }
}

class _WallPainter extends CustomPainter {
  const _WallPainter(this.paper, this.sheet) : super(repaint: sheet);

  final Color paper;
  final WallpaperSheet? sheet;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = paper);
    final image = sheet?.image;
    if (image == null) return;
    final shader = ui.ImageShader(
      image,
      TileMode.repeated,
      TileMode.repeated,
      Matrix4.diagonal3Values(
        wallpaperSheet.width / image.width,
        wallpaperSheet.height / image.height,
        1,
      ).storage,
      filterQuality: FilterQuality.low,
    );
    canvas.drawRect(all, Paint()..shader = shader);
    shader.dispose();
  }

  @override
  bool shouldRepaint(_WallPainter old) =>
      old.paper != paper || old.sheet != sheet;
}

/// How much further apart the drawings are than on the navy panels, where
/// nobody reads for long.
const _apart = 1.3;

/// The part that repeats.
final wallpaperSheet = wallpaperTile * _apart;

/// Too small to be anything but specks behind words.
const _specks = {'star', 'plus', 'ring', 'dot', 'trail'};

/// Draws the part that repeats. What crosses an edge comes back in on the
/// other side, so no seam shows.
void paintWallpaperSheet(Canvas canvas, Color line) {
  final pen = Paint()
    ..color = line
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final sheet = Offset.zero & wallpaperSheet;
  // The widest drawing reaches this far from its middle.
  final near = sheet.inflate(40);
  for (final (name, x, y, turn) in wallpaperPlaces) {
    if (_specks.contains(name)) continue;
    final path = wallpaperPath(wallpaperDrawings[name]!);
    if (name == 'mark') {
      path.addPath(wallpaperPath(wallpaperDrawings['swoosh']!), Offset.zero);
    }
    for (final dx in [-sheet.width, 0.0, sheet.width]) {
      for (final dy in [-sheet.height, 0.0, sheet.height]) {
        final at = Offset(x * _apart + dx, y * _apart + dy);
        if (!near.contains(at)) continue;
        canvas
          ..save()
          ..translate(at.dx, at.dy)
          ..rotate(turn * pi / 180)
          ..translate(-24, -24)
          ..drawPath(path, pen)
          ..restore();
      }
    }
  }
}
