import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../design/app_theme.dart';
import '../../../widgets/mentions.dart' show mentionPattern;

/// The conversation's own colours: a warm paper, your messages in the
/// office's navy with its gold, others' on white.
class ChatColors {
  const ChatColors._({
    required this.paper,
    required this.wallLine,
    required this.wallGold,
    required this.chip,
    required this.chipText,
    required this.mine,
    required this.mineText,
    required this.mineSoft,
    required this.mineMuted,
    required this.theirs,
    required this.theirsText,
    required this.theirsSoft,
    required this.theirsMuted,
    required this.gold,
    required this.bar,
    required this.wave,
    required this.link,
  });

  final Color paper;

  /// The drawings on the paper (chat_wallpaper.dart): faint, so words over
  /// them stay easy to read.
  final Color wallLine;
  final Color wallGold;
  final Color chip;
  final Color chipText;

  /// Your own message, what's quoted or attached in it, and its time.
  final Color mine;
  final Color mineText;
  final Color mineSoft;
  final Color mineMuted;
  final Color theirs;
  final Color theirsText;
  final Color theirsSoft;
  final Color theirsMuted;
  final Color gold;

  /// Behind the message box.
  final Color bar;
  final Color wave;
  final Color link;

  static const _light = ChatColors._(
    paper: Color(0xFFF3F0E4),
    wallLine: Color(0xFFE2DBC5),
    wallGold: Color(0xFFF0D596),
    chip: Color(0xFFFFFFFF),
    chipText: Color(0xFF3C4149),
    mine: Dt.brandNavy,
    mineText: Color(0xFFFFFFFF),
    mineSoft: Color(0xFF26375F),
    mineMuted: Color(0xFFB9C3D9),
    theirs: Color(0xFFFFFFFF),
    theirsText: Color(0xFF1F2023),
    theirsSoft: Color(0xFFF3F0E4),
    theirsMuted: Color(0xFF66656E),
    gold: Color(0xFFFFBE0B),
    bar: Color(0xFFF3F3F4),
    wave: Color(0xFFB6BACB),
    link: Color(0xFF1D4ED8),
  );

  static const _dark = ChatColors._(
    paper: Color(0xFF0E0F0F),
    wallLine: Color(0xFF1E2126),
    wallGold: Color(0xFF3A3013),
    chip: Color(0xFF1C1C1F),
    chipText: Color(0xFFD0D6E0),
    mine: Color(0xFF14336E),
    mineText: Color(0xFFF7F8F8),
    mineSoft: Color(0xFF274781),
    mineMuted: Color(0xFFB9C3D9),
    theirs: Color(0xFF1F2023),
    theirsText: Color(0xFFF7F8F8),
    theirsSoft: Color(0xFF2B2C30),
    theirsMuted: Color(0xFF9DA2AC),
    gold: Color(0xFFFFBE0B),
    bar: Color(0xFF161718),
    wave: Color(0xFF5B606B),
    link: Color(0xFFA9C3FF),
  );

  static ChatColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;
}

/// How someone looks in the conversation: their round initial and their
/// name over what they write. By their place among the people on the task,
/// so two people never look the same until there are many.
({Color disc, Color onDisc, Color name}) chatPerson(int place, Brightness b) {
  const ink = Color(0xFF1B1B1D);
  const white = Color(0xFFFFFFFF);
  final dark = b == Brightness.dark;
  return switch (place % 6) {
    0 => (
      disc: const Color(0xFFFFBE0B),
      onDisc: ink,
      name: dark ? const Color(0xFFA9C3FF) : Dt.brandNavy,
    ),
    1 => (
      disc: dark ? const Color(0xFF2B4A86) : Dt.brandNavy,
      onDisc: white,
      name: dark ? const Color(0xFFFFC97A) : const Color(0xFF8A5A00),
    ),
    2 => (
      disc: const Color(0xFF0E7C66),
      onDisc: white,
      name: dark ? const Color(0xFF5EEAD4) : const Color(0xFF0B6B57),
    ),
    3 => (
      disc: const Color(0xFF7C3AED),
      onDisc: white,
      name: dark ? const Color(0xFFC9B8FF) : const Color(0xFF6D28D9),
    ),
    4 => (
      disc: const Color(0xFFC2410C),
      onDisc: white,
      name: dark ? const Color(0xFFFFB08A) : const Color(0xFFB0380A),
    ),
    _ => (
      disc: const Color(0xFF2563EB),
      onDisc: white,
      name: dark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8),
    ),
  };
}

/// Someone's initial on a coloured disc.
class ChatInitial extends StatelessWidget {
  const ChatInitial(
    this.name, {
    super.key,
    required this.place,
    this.size = 32,
  });

  final String name;
  final int place;
  final double size;

  @override
  Widget build(BuildContext context) {
    final look = chatPerson(place, Theme.of(context).brightness);
    final n = name.trim();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: look.disc, shape: BoxShape.circle),
        child: Text(
          n.isEmpty ? '?' : n.characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: Dt.font,
            fontSize: size * .4,
            fontWeight: FontWeight.w700,
            color: look.onDisc,
          ),
        ),
      ),
    );
  }
}

/// A message's shape: rounded, its top corner drawn out to a point towards
/// whoever wrote it when it's the first of theirs.
class BubblePainter extends CustomPainter {
  const BubblePainter({
    required this.color,
    required this.mine,
    required this.tail,
    required this.shadow,
  });

  final Color color;
  final bool mine;
  final bool tail;
  final bool shadow;

  static const radius = Radius.circular(12);

  /// How far the point reaches out.
  static const point = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: tail && !mine ? Radius.zero : radius,
      topRight: tail && mine ? Radius.zero : radius,
      bottomLeft: radius,
      bottomRight: radius,
    );
    final path = Path()..addRRect(box);
    if (tail) {
      final x = mine ? size.width : 0.0;
      final out = mine ? point : -point;
      path.addPath(
        Path()
          ..moveTo(x, 0)
          ..lineTo(x + out, 0)
          ..lineTo(x, 9)
          ..close(),
        Offset.zero,
      );
    }
    if (shadow) canvas.drawShadow(path, const Color(0x66000000), 1, false);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(BubblePainter old) =>
      old.color != color ||
      old.mine != mine ||
      old.tail != tail ||
      old.shadow != shadow;
}

/// Opens [page] in the browser (a task's own link: in this app).
Future<void> openWebPage(Uri page) async {
  try {
    await launchUrl(page, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Nothing on this device opens it.
  }
}

/// The device's own colour emoji. The app's font has a plain ❤ (and a few
/// others) of its own, which would show in one colour.
const emojiFont = TextStyle(
  fontFamily: 'Segoe UI Emoji',
  fontFamilyFallback: ['Noto Color Emoji', 'Emoji'],
);

/// Signs asked for as emoji (they end in U+FE0F): ❤️ ⚠️ ✔️.
final _asEmoji = RegExp(r'[\u00A9\u00AE\u2000-\u33FF]\uFE0F');

/// [text], its emoji in [emojiFont] where the app's font has its own.
List<InlineSpan> emojiSpans(String text) {
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in _asEmoji.allMatches(text)) {
    if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start)));
    out.add(TextSpan(text: m.group(0), style: emojiFont));
    at = m.end;
  }
  if (at < text.length) out.add(TextSpan(text: text.substring(at)));
  return out;
}

final _webAddress = RegExp(r'(?:https?|sahub)://[^\s<>"]+');
final _ending = RegExp(r'''[.,;:!?)\]}']+$''');

/// A message's words: @names stand out, and web addresses open when
/// pressed.
class ChatWords extends StatefulWidget {
  const ChatWords(
    this.text, {
    super.key,
    required this.style,
    required this.mention,
    required this.link,
    this.after,
    this.maxLines,
    this.mentionLook,
    this.selectable = false,
  });

  final String text;
  final TextStyle style;
  final Color mention;
  final Color link;

  /// Room kept after the last word (the time sits there).
  final Size? after;
  final int? maxLines;

  /// How an @name looks (null: bold, in [mention]).
  final TextStyle? mentionLook;

  /// Its words can be marked and copied by themselves.
  final bool selectable;

  @override
  State<ChatWords> createState() => _ChatWordsState();
}

class _ChatWordsState extends State<ChatWords> {
  final _taps = <TapGestureRecognizer>[];
  late List<InlineSpan> _spans = _make();

  void _forget() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void didUpdateWidget(ChatWords old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text ||
        old.style != widget.style ||
        old.mention != widget.mention ||
        old.mentionLook != widget.mentionLook ||
        old.link != widget.link) {
      _forget();
      _spans = _make();
    }
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  List<InlineSpan> _make() {
    final text = widget.text;
    final out = <InlineSpan>[];
    void words(String part) {
      var at = 0;
      for (final m in mentionPattern.allMatches(part)) {
        if (m.start > at) out.addAll(emojiSpans(part.substring(at, m.start)));
        out.add(
          TextSpan(
            text: m.group(0),
            style:
                widget.mentionLook ??
                TextStyle(color: widget.mention, fontWeight: FontWeight.w700),
          ),
        );
        at = m.end;
      }
      if (at < part.length) out.addAll(emojiSpans(part.substring(at)));
    }

    var at = 0;
    for (final m in _webAddress.allMatches(text)) {
      final address = m.group(0)!.replaceFirst(_ending, '');
      final uri = Uri.tryParse(address);
      if (uri == null) continue;
      words(text.substring(at, m.start));
      at = m.start + address.length;
      final tap = TapGestureRecognizer()..onTap = () => openWebPage(uri);
      _taps.add(tap);
      out.add(
        TextSpan(
          text: address,
          style: TextStyle(
            color: widget.link,
            decoration: TextDecoration.underline,
            decorationColor: widget.link,
          ),
          recognizer: tap,
          mouseCursor: SystemMouseCursors.click,
        ),
      );
    }
    words(text.substring(at));
    return out;
  }

  @override
  Widget build(BuildContext context) => widget.selectable
      ? SelectableText.rich(TextSpan(children: _spans), style: widget.style)
      : Text.rich(
          TextSpan(
            children: [
              ..._spans,
              if (widget.after case final room?)
                WidgetSpan(
                  child: SizedBox(width: room.width, height: room.height),
                ),
            ],
          ),
          maxLines: widget.maxLines,
          overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
          style: widget.style,
        );
}

/// "0:18".
String clockText(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// A message in a few words: for a quote of it, and what is being answered.
String shortMessage({
  required String body,
  required List<({String name, bool photo, int? voiceMs})> files,
  bool deleted = false,
}) {
  if (deleted) return 'This message was deleted';
  if (body.trim().isNotEmpty) return body.trim();
  final f = files.firstOrNull;
  if (f == null) return '';
  final more = files.length > 1 ? ' and ${files.length - 1} more' : '';
  if (f.voiceMs case final ms?) {
    return 'Voice message · ${clockText(Duration(milliseconds: ms))}$more';
  }
  return '${f.photo ? 'Photo' : f.name}$more';
}
