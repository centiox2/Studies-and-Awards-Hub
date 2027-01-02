import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../design/app_theme.dart';
import '../../../models/inbox.dart';
import '../../../widgets/mentions.dart' show mentionPattern;
import '../../../services/open_outside.dart';

/// A conversation's colours, from the app's own: your messages in its pale
/// blue, others' on white with an edge, as cards are.
class ChatColors {
  const ChatColors._({
    required this.paper,
    required this.drawing,
    required this.mine,
    required this.mineSoft,
    required this.theirs,
    required this.theirsSoft,
    required this.edge,
    required this.text,
    required this.muted,
    required this.link,
    required this.wave,
  });

  factory ChatColors._from(Clarity c) {
    final dark = c.brightness == Brightness.dark;
    return ChatColors._(
      paper: dark ? c.bg : c.fill,
      drawing: dark ? c.fill : c.track,
      mine: c.blue.bg,
      mineSoft: dark
          ? Color.alphaBlend(c.text.withValues(alpha: .08), c.blue.bg)
          : c.surface,
      theirs: dark ? c.surfaceRaised : c.surface,
      theirsSoft: dark ? c.neutral.bg : c.fill,
      edge: dark ? c.borderStrong : c.border,
      text: c.text,
      muted: c.textMuted,
      link: c.blue.fg,
      wave: c.faint,
    );
  }

  /// Behind the messages, and the drawings on it (chat_wallpaper.dart): so
  /// near each other that small words over them stay easy to read.
  final Color paper;
  final Color drawing;

  /// Your own message, and what's quoted or attached in it.
  final Color mine;
  final Color mineSoft;
  final Color theirs;
  final Color theirsSoft;

  /// Round others' messages.
  final Color edge;
  final Color text;

  /// Times, and what goes with a message.
  final Color muted;
  final Color link;

  /// A voice message's bars.
  final Color wave;

  static final _light = ChatColors._from(Clarity.light);
  static final _dark = ChatColors._from(Clarity.dark);

  static ChatColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;
}

/// The colour of someone's name where they're quoted: their disc's
/// ([Clarity.person]), dark or light enough to read on a bubble.
Color chatName(Clarity c, String name) {
  final dark = c.brightness == Brightness.dark;
  return switch (c.personPlace(name)) {
    0 => dark ? const Color(0xFFFFC97A) : const Color(0xFF8A5A00),
    1 => dark ? const Color(0xFFA9C3FF) : Dt.brandNavy,
    2 => dark ? const Color(0xFF5EEAD4) : const Color(0xFF0B6B57),
    3 => dark ? const Color(0xFFC9B8FF) : const Color(0xFF6D28D9),
    4 => dark ? const Color(0xFFFFB08A) : const Color(0xFFB0380A),
    _ => dark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8),
  };
}

/// A message's shape: rounded as cards are, others' with an edge.
class BubblePainter extends CustomPainter {
  const BubblePainter({required this.color, this.edge});

  final Color color;
  final Color? edge;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(Dt.rMd),
    );
    canvas.drawRRect(box, Paint()..color = color);
    if (edge case final edge?) {
      canvas.drawRRect(
        box.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = edge,
      );
    }
  }

  @override
  bool shouldRepaint(BubblePainter old) =>
      old.color != color || old.edge != edge;
}

/// Opens [page] in the browser (a task's own link: in this app).
Future<void> openWebPage(Uri page) async {
  try {
    await openOutside(page);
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
    this.maxLines,
    this.mentionLook,
    this.selectable = false,
  });

  final String text;
  final TextStyle style;
  final Color mention;
  final Color link;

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
                TextStyle(color: widget.mention, fontWeight: FontWeight.w600),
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
  Widget build(BuildContext context) {
    return widget.selectable
        ? SelectableText.rich(TextSpan(children: _spans), style: widget.style)
        : Text.rich(
            TextSpan(children: _spans),
            maxLines: widget.maxLines,
            overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
            style: widget.style,
          );
  }
}

/// "0:18".
String clockText(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// A message in a few words: for a quote of it, and what is being answered.
String shortMessage({
  required String body,
  required List<({String name, bool photo, int? voiceMs})> files,
  bool deleted = false,
  SharedCard? card,
}) {
  if (deleted) return 'This message was deleted';
  if (body.trim().isNotEmpty) return body.trim();
  final f = files.firstOrNull;
  if (f == null) return card == null ? '' : sharedName(card);
  final more = files.length > 1 ? ' and ${files.length - 1} more' : '';
  if (f.voiceMs case final ms?) {
    return 'Voice message · ${clockText(Duration(milliseconds: ms))}$more';
  }
  return '${f.photo ? 'Photo' : f.name}$more';
}

/// What kind of thing is shared in a message, in a word.
String sharedName(SharedCard card) => switch (card.kind) {
  SharedKind.task => 'Task',
  SharedKind.table => card.link.split('/').length > 4 ? 'Airtable' : 'Table',
  SharedKind.student => 'Student',
  SharedKind.client => 'Client',
  SharedKind.news => 'News',
  SharedKind.revenue => 'Revenue',
  SharedKind.payment => 'Payment',
  SharedKind.page => 'Page',
  null => 'Something from S&A Hub',
};
