import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart';
import '../../../widgets/motion.dart';
import '../../../widgets/parts/logo_loading.dart';
import '../../../widgets/parts/people.dart';
import '../comment_reactions.dart' show reactedBy;
import 'chat_controller.dart';
import 'chat_motion.dart';
import 'chat_poll.dart';
import 'chat_shared_card.dart';
import 'chat_style.dart';
import 'chat_ticks.dart';
import '../../../l10n/words.dart';

final _clock = DateFormat('HH:mm');

/// How far a message has got.
///
/// [sent]: not everyone it's for is online; [got]: it's with all of them;
/// [seen]: everyone has opened it.
enum ChatTick { none, waiting, failed, sent, got, seen }

/// The message another one answers, as it's quoted in it.
class ChatQuote {
  const ChatQuote({
    required this.who,
    required this.words,
    this.mine = false,
    this.onTap,
  });

  final String who;

  /// Your own message.
  final bool mine;
  final String words;

  /// Goes to it.
  final VoidCallback? onTap;
}

/// What a [ChatBubble] shows and what can be done with it.
class ChatBubble extends StatefulWidget {
  const ChatBubble({
    super.key,
    required this.mine,
    required this.first,
    required this.name,
    required this.body,
    required this.at,
    required this.controller,
    this.message,
    this.files = const [],
    this.outgoing = const [],
    this.card,
    this.faces = true,
    this.quote,
    this.tick = ChatTick.none,
    this.seenBy = '',
    this.deleted,
    this.below,
    this.lit = false,
    this.meta,
    this.onMenu,
    this.onFile,
    this.onSave,
    this.onReact,
    this.onVote,
    this.onVotes,
    this.onAnswer,
  });

  final bool mine;

  /// The first of several in a row by the same person: it has the point,
  /// and their name and initial.
  final bool first;
  final String name;

  final String body;
  final DateTime at;
  final ChatController controller;

  /// Null: a note that came with a review, or a message on its way.
  final ReportComment? message;
  final List<ReportFile> files;

  /// Files still on their way.
  final List<ChatFile> outgoing;

  /// What's shared with one on its way ([message] has its own).
  final SharedCard? card;

  /// Others' names and initials show (not between two people).
  final bool faces;
  final ChatQuote? quote;
  final ChatTick tick;

  /// Who has seen it, over its ticks.
  final String seenBy;

  /// "You deleted this message".
  final String? deleted;

  /// A line under it (why it hasn't gone, Try again).
  final Widget? below;

  /// Just gone to from an answer to it.
  final bool lit;
  final ReportsMeta? meta;

  /// Opens what can be done with it, at a place on the screen.
  final void Function(Offset at)? onMenu;
  final void Function(ReportFile f)? onFile;
  final void Function(ReportFile f)? onSave;
  final void Function(String emoji)? onReact;

  /// A poll: chooses answers, and shows who chose what.
  final Future<bool> Function(Set<int> choices)? onVote;
  final VoidCallback? onVotes;

  /// Adds an answer to a poll that takes them.
  final VoidCallback? onAnswer;

  @override
  State<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<ChatBubble>
    with SingleTickerProviderStateMixin {
  bool _over = false;
  bool _focused = false;

  /// The reactions it had when it was first built: later ones spring up.
  late final _had = {
    for (final r in widget.message?.reactions ?? const <CommentReaction>[])
      r.emoji,
  };

  /// Gone to from a reply or a search: it lights up, and goes out slowly.
  AnimationController? _light;

  @override
  void initState() {
    super.initState();
    _had;
    if (widget.lit) _lit();
  }

  void _lit() {
    final light = _light ??= AnimationController(
      vsync: this,
      duration: Motion.medium,
      reverseDuration: const Duration(milliseconds: 700),
    );
    unawaited(widget.lit ? light.forward() : light.reverse());
  }

  @override
  void didUpdateWidget(ChatBubble old) {
    super.didUpdateWidget(old);
    if (widget.lit != old.lit) _lit();
  }

  @override
  void dispose() {
    _light?.dispose();
    super.dispose();
  }

  /// Others' initials sit in this much room.
  static const _gutter = 42.0;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final c = ChatColors.of(context);
    final theme = Theme.of(context);
    final reactions = w.message?.reactions ?? const <CommentReaction>[];
    return LayoutBuilder(
      builder: (context, box) {
        final gutter = w.faces ? _gutter : BubblePainter.point;
        final room = box.maxWidth - (w.mine ? 0 : gutter) - 10;
        final widest = math.min(math.min(room, box.maxWidth * .86), 460.0);
        final bubble = _bubble(context, theme, c, widest);
        final column = Column(
          crossAxisAlignment: w.mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            bubble,
            // (The first one makes room for itself.)
            if (reactions.isNotEmpty)
              Arrive(
                play: _had.isEmpty,
                mine: w.mine,
                child: _reactions(theme, c, reactions),
              ),
            ?w.below,
          ],
        );
        return Padding(
          padding: EdgeInsets.only(top: w.first ? 8 : 3),
          child: Row(
            mainAxisAlignment: w.mine
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!w.mine)
                SizedBox(
                  width: gutter,
                  child: w.first && w.faces
                      ? Align(
                          alignment: Alignment.topLeft,
                          child: PersonFace(w.name, size: 30),
                        )
                      : null,
                ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: widest),
                child: column,
              ),
              // Room for the point.
              if (w.mine) const SizedBox(width: BubblePainter.point),
            ],
          ),
        );
      },
    );
  }

  Widget _bubble(
    BuildContext context,
    ThemeData theme,
    ChatColors c,
    double widest,
  ) {
    final w = widget;
    final fg = w.mine ? c.mineText : c.theirsText;
    final muted = w.mine ? c.mineMuted : c.theirsMuted;
    final soft = w.mine ? c.mineSoft : c.theirsSoft;
    final base = (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
      height: 1.4,
      color: fg,
    );
    final small = base.copyWith(
      fontSize: AppText.caption.fontSize,
      height: 1.2,
      color: muted,
    );
    final stamp = _stamp(small, c);
    final stampRoom = _stampRoom(context, small);
    final message = w.message;
    final photos = [
      for (final f in w.files)
        if (f.isPhoto && !f.gone) f,
    ];
    final voices = [
      for (final f in w.files)
        if (f.isVoice && !f.gone) f,
    ];
    final others = [
      for (final f in w.files)
        if (f.gone || !f.isPhoto && !f.isVoice) f,
    ];
    final wide = math.min(widest, 300.0) - 12;
    final sending = [
      for (final f in w.outgoing)
        f.isPhoto
            ? _GoingPhoto(file: f, width: wide, soft: soft)
            : _outgoing(f, base, soft, c),
    ];
    final words = w.deleted != null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.block_rounded, size: 15, color: muted),
              const SizedBox(width: 6),
              Flexible(
                child: ChatWords(
                  w.deleted!,
                  style: base.copyWith(
                    fontStyle: FontStyle.italic,
                    color: muted,
                  ),
                  mention: muted,
                  link: muted,
                  after: stampRoom,
                ),
              ),
            ],
          )
        : w.body.isEmpty || message?.poll != null
        ? null
        : ChatWords(
            w.body,
            style: base,
            mention: w.mine ? c.gold : c.link,
            link: w.mine ? c.gold : c.link,
            after: stampRoom,
          );
    final cards = [
      if (message?.poll case final poll? when w.deleted == null)
        ChatPollCard(
          question: w.body,
          poll: poll,
          me: w.controller.me,
          mine: w.mine,
          width: wide,
          base: base,
          small: small.copyWith(height: 1.4),
          soft: soft,
          onVote: w.onVote,
          onVotes: w.onVotes,
          onAnswer: w.onAnswer,
        ),
      if (photos.length == 1)
        _ChatPhoto(
          file: photos.single,
          controller: w.controller,
          width: wide,
          height: wide * .66,
          soft: soft,
          onTap: () => w.onFile?.call(photos.single),
        )
      else if (photos.isNotEmpty)
        SizedBox(
          width: wide,
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final f in photos)
                _ChatPhoto(
                  file: f,
                  controller: w.controller,
                  width: (wide - 4) / 2,
                  height: (wide - 4) / 2,
                  soft: soft,
                  onTap: () => w.onFile?.call(f),
                ),
            ],
          ),
        ),
      for (final f in others) _fileCard(f, base, small, soft, c, wide),
      if (message?.card ?? w.card case final card? when w.deleted == null)
        ChatSharedCard(
          key: ValueKey('shared-${message?.id ?? 'going'}'),
          card: card,
          width: wide,
          soft: soft,
          base: base,
          small: small,
          going: message == null,
        ),
      if (message?.link case final link?)
        _LinkCard(
          key: ValueKey(link.url),
          message: message!,
          link: link,
          controller: w.controller,
          width: wide,
          soft: soft,
          base: base,
          small: small,
        ),
      for (final f in voices)
        ChatVoice(file: f, controller: w.controller, mine: w.mine),
      ...sending,
    ];
    final inside = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!w.mine && w.first && w.faces)
          _in(
            Text(
              w.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: base.copyWith(
                fontSize: theme.textTheme.labelMedium?.fontSize,
                fontWeight: FontWeight.w600,
                color: chatName(Clarity.of(theme), w.name),
              ),
            ),
          ),
        if (message?.forwarded ?? false)
          _in(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.shortcut_rounded, size: 14, color: muted),
                const SizedBox(width: 4),
                TrText(
                  'Forwarded',
                  style: small.copyWith(
                    fontSize: theme.textTheme.bodySmall?.fontSize,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ),
        // As wide as the rest of the message.
        if (w.quote case final quote?)
          SizedBox(
            width: cards.isEmpty
                ? double.infinity
                : w.outgoing.isEmpty && voices.isEmpty
                ? wide
                : null,
            child: _quote(quote, base, soft, c),
          ),
        for (final card in cards)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: card,
          ),
        if (words != null)
          // No wider than what it goes with.
          cards.isEmpty
              ? _in(words)
              : ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide),
                  child: _in(words),
                ),
        // Nothing to sit beside: the time has a line of its own.
        if (words == null) SizedBox(height: stampRoom.height + 2),
      ],
    );
    final painted = AnimatedBuilder(
      animation: _light ?? kAlwaysDismissedAnimation,
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(6, cards.isEmpty ? 7 : 5, 6, 7),
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: stampRoom.width + 8),
              child: w.quote != null && cards.isEmpty
                  ? IntrinsicWidth(child: inside)
                  : inside,
            ),
          ),
          Positioned(right: 11, bottom: 6, child: stamp),
        ],
      ),
      builder: (context, child) {
        final own = w.mine ? c.mine : c.theirs;
        final light = _light?.value ?? 0;
        return CustomPaint(
          painter: BubblePainter(
            color: light == 0
                ? own
                : Color.alphaBlend(c.gold.withValues(alpha: .3 * light), own),
            mine: w.mine,
            tail: w.first,
            shadow: theme.brightness == Brightness.light,
          ),
          child: child,
        );
      },
    );
    final open = w.onMenu;
    if (open == null) return painted;
    final touch = switch (theme.platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: touch
            ? (d) {
                unawaited(Feedback.forLongPress(context));
                open(d.globalPosition);
              }
            : null,
        onSecondaryTapUp: (d) => open(d.globalPosition),
        child: touch
            ? painted
            : Stack(
                children: [
                  painted,
                  Positioned(
                    top: 3,
                    right: 3,
                    // Out of the way of what's under it until it shows.
                    child: IgnorePointer(
                      ignoring: !_over && !_focused,
                      child: AnimatedOpacity(
                        duration: Motion.of(context, Motion.press),
                        opacity: _over || _focused ? 1 : 0,
                        child: _menuButton(
                          open,
                          w.mine ? c.mine : c.theirs,
                          fg,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _menuButton(void Function(Offset at) open, Color bg, Color fg) =>
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (on) => setState(() => _focused = on),
        child: Builder(
          builder: (context) => Material(
            color: bg,
            shape: const CircleBorder(),
            child: InkWell(
              key: ValueKey('chat-menu-${widget.message?.id}'),
              customBorder: const CircleBorder(),
              onTap: () {
                final box = context.findRenderObject()! as RenderBox;
                open(box.localToGlobal(Offset(0, box.size.height)));
              },
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 20,
                  color: fg,
                  semanticLabel: 'More',
                ),
              ),
            ),
          ),
        ),
      );

  static Widget _in(Widget child) =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: child);

  String get _time => widget.message?.editedAt != null && widget.deleted == null
      ? 'Edited ${_clock.format(widget.at)}'
      : _clock.format(widget.at);

  static const _tickSize = 16.0;
  static const _starSize = 13.0;
  bool get _starred =>
      (widget.message?.starred ?? false) && widget.deleted == null;

  /// Room for three, so that nothing moves as they come.
  static final _tickWidth = ChatTicks.widthOf(2, _tickSize) + 4;

  Size _stampRoom(BuildContext context, TextStyle style) {
    final text = TextPainter(
      text: TextSpan(text: _time, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = Size(
      text.width +
          (widget.tick == ChatTick.none ? 0 : _tickWidth) +
          (_starred ? _starSize + 3 : 0) +
          14,
      text.height,
    );
    text.dispose();
    return size;
  }

  Widget _stamp(TextStyle style, ChatColors c) {
    final key = ValueKey(
      'tick-${widget.tick.name}-${widget.message?.id ?? 'going'}',
    );
    Widget icon(IconData icon, Color? color, String words) => Icon(
      icon,
      key: key,
      size: _tickSize,
      color: color,
      semanticLabel: words,
    );
    Widget ticks(int count, Color? color, String words) =>
        ChatTicks(count, key: key, size: _tickSize, color: color, label: words);
    final mark = switch (widget.tick) {
      ChatTick.none => null,
      ChatTick.waiting => icon(
        Icons.schedule_rounded,
        style.color,
        'Being sent',
      ),
      ChatTick.failed => icon(Icons.error_outline_rounded, c.gold, 'Not sent'),
      ChatTick.sent => ticks(1, style.color, 'Sent'),
      ChatTick.got => ticks(2, style.color, 'Reached'),
      ChatTick.seen => ticks(2, c.gold, 'Seen'),
    };
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_starred) ...[
          Icon(
            AppIcons.starred,
            size: _starSize,
            color: style.color,
            semanticLabel: 'Starred',
          ),
          const SizedBox(width: 3),
        ],
        Text(_time, style: style),
        if (mark != null) ...[const SizedBox(width: 4), SwapPop(child: mark)],
      ],
    );
    return widget.seenBy.isEmpty
        ? row
        : Tooltip(message: widget.seenBy, child: row);
  }

  Widget _quote(ChatQuote q, TextStyle base, Color soft, ChatColors c) {
    final mine = widget.mine;
    return Padding(
      padding: const EdgeInsets.only(top: 1, bottom: 3),
      child: Material(
        color: soft,
        borderRadius: BorderRadius.circular(Dt.rSm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('quote-${widget.message?.id}'),
          onTap: q.onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.gold, width: 3)),
            ),
            padding: const EdgeInsets.fromLTRB(9, 5, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  q.who,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: base.copyWith(
                    fontSize: Theme.of(context).textTheme.bodySmall?.fontSize,
                    fontWeight: FontWeight.w600,
                    color: mine
                        ? c.gold
                        : q.mine
                        ? c.link
                        : chatName(context.clarity, q.who),
                  ),
                ),
                Text(
                  q.words,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: base.copyWith(
                    fontSize: Theme.of(context).textTheme.labelMedium?.fontSize,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _reactions(ThemeData theme, ChatColors c, List<CommentReaction> all) {
    final id = widget.message!.id;
    final meta = widget.meta;
    return Transform.translate(
      offset: const Offset(0, -5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final r in all)
              PopIn(
                key: ValueKey('pop-${r.emoji}'),
                play: !_had.contains(r.emoji),
                child: Pressed(
                  to: .88,
                  child: Tooltip(
                    message: meta == null ? '' : reactedBy(r, meta),
                    triggerMode: TooltipTriggerMode.longPress,
                    child: Material(
                      color: c.chip,
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: meta != null && r.userIds.contains(meta.myId)
                              ? c.gold
                              : c.paper,
                          width: 1.2,
                        ),
                      ),
                      child: InkWell(
                        key: ValueKey('reaction-$id-${r.emoji}'),
                        customBorder: const StadiumBorder(),
                        onTap: widget.onReact == null
                            ? null
                            : () => widget.onReact!(r.emoji),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: r.emoji, style: emojiFont),
                                if (r.count > 1) TextSpan(text: ' ${r.count}'),
                              ],
                            ),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: c.chipText,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _fileCard(
    ReportFile f,
    TextStyle base,
    TextStyle small,
    Color soft,
    ChatColors c,
    double width,
  ) => SizedBox(
    width: width,
    child: Material(
      color: soft,
      borderRadius: BorderRadius.circular(Dt.rMd),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('chat-file-${f.id}'),
        onTap: widget.onFile == null || f.gone ? null : () => widget.onFile!(f),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
          child: Row(
            children: [
              FileEnding(f.ending),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: base.copyWith(
                        fontSize: Theme.of(context)
                            .textTheme
                            .labelMedium
                            ?.fontSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      f.gone
                          ? 'Cleared to make room'
                          : '${fileKind(f.ending)} · ${f.sizeText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small.copyWith(
                        fontSize: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.fontSize,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              if (!f.gone)
                IconButton(
                  key: ValueKey('chat-file-save-${f.id}'),
                  tooltip: 'Save a copy',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onSave == null
                      ? null
                      : () => widget.onSave!(f),
                  icon: Icon(
                    Icons.download_rounded,
                    size: 20,
                    color: base.color,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _outgoing(
    ChatFile f,
    TextStyle base,
    Color soft,
    ChatColors c,
  ) => Container(
    width: 230,
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: soft,
      borderRadius: BorderRadius.circular(Dt.rMd),
    ),
    child: Row(
      children: [
        Icon(
          f.voice != null
              ? Icons.mic_rounded
              : Icons.insert_drive_file_outlined,
          size: 20,
          color: base.color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            f.voice == null
                ? f.name
                : 'Voice message · ${clockText(Duration(milliseconds: f.voice!.ms))}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: base.copyWith(
              fontSize: Theme.of(context).textTheme.labelMedium?.fontSize,
            ),
          ),
        ),
      ],
    ),
  );
}

/// A photo on its way: seen at once, paler until it's there.
class _GoingPhoto extends StatelessWidget {
  const _GoingPhoto({
    required this.file,
    required this.width,
    required this.soft,
  });

  final ChatFile file;
  final double width;
  final Color soft;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Dt.rMd),
    child: Container(
      color: soft,
      width: width,
      height: width * .66,
      child: Image.memory(
        file.bytes,
        cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        opacity: const AlwaysStoppedAnimation(.55),
        semanticLabel: 'Photo: ${file.name}, being sent',
        errorBuilder: (_, _, _) =>
            Icon(Icons.image_outlined, color: ChatColors.of(context).mineMuted),
      ),
    ),
  );
}

/// "PDF" on a gold square.
class FileEnding extends StatelessWidget {
  const FileEnding(this.ending, {super.key});

  final String ending;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 38,
      height: 42,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: ChatColors.of(context).gold,
        borderRadius: BorderRadius.circular(Dt.rSm),
      ),
      child: FittedBox(
        child: Text(
          ending,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: Dt.font,
            fontSize: AppText.smallest.fontSize,
            fontWeight: FontWeight.w600,
            color: Clarity.onGold,
          ),
        ),
      ),
    ),
  );
}

/// "Sheet" for XLSX: what a file is, in a word.
String fileKind(String ending) => switch (ending) {
  'XLS' || 'XLSX' || 'CSV' || 'ODS' => 'Sheet',
  'DOC' || 'DOCX' || 'ODT' || 'RTF' => 'Document',
  'PPT' || 'PPTX' => 'Slides',
  'TXT' || 'MD' => 'Text',
  'ZIP' || 'RAR' || '7Z' => 'Folder',
  'FILE' => 'File',
  _ => ending,
};

/// A photo, fetched when it comes on screen, drawn no larger than it shows.
class _ChatPhoto extends StatefulWidget {
  const _ChatPhoto({
    required this.file,
    required this.controller,
    required this.width,
    required this.height,
    required this.soft,
    required this.onTap,
  });

  final ReportFile file;
  final ChatController controller;
  final double width;
  final double height;
  final Color soft;
  final VoidCallback onTap;

  @override
  State<_ChatPhoto> createState() => _ChatPhotoState();
}

class _ChatPhotoState extends State<_ChatPhoto> {
  ImageProvider? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _image = widget.controller.photoNow('f${widget.file.id}');
    if (_image == null) _load();
  }

  Future<void> _load() async {
    try {
      final image = await widget.controller.photo(widget.file);
      if (mounted) setState(() => _image = image);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final broken = Center(
      child: Icon(
        Icons.image_not_supported_outlined,
        color: ChatColors.of(context).theirsMuted,
      ),
    );
    return Semantics(
      label: 'Photo: ${widget.file.name}',
      button: true,
      child: Material(
        color: widget.soft,
        borderRadius: BorderRadius.circular(Dt.rMd),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('chat-photo-${widget.file.id}'),
          onTap: () {
            if (!_failed) return widget.onTap();
            setState(() => _failed = false);
            _load();
          },
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: _failed
                ? const Center(child: TrText('Press to load the photo'))
                : _image == null
                ? null
                : Image(
                    image: _image!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => broken,
                  ),
          ),
        ),
      ),
    );
  }
}

/// The page a message links to: its picture (or the office's colours), its
/// title, a line about it and its site.
class _LinkCard extends StatefulWidget {
  const _LinkCard({
    super.key,
    required this.message,
    required this.link,
    required this.controller,
    required this.width,
    required this.soft,
    required this.base,
    required this.small,
  });

  final ReportComment message;
  final LinkPreview link;
  final ChatController controller;
  final double width;
  final Color soft;
  final TextStyle base;
  final TextStyle small;

  @override
  State<_LinkCard> createState() => _LinkCardState();
}

class _LinkCardState extends State<_LinkCard> {
  ImageProvider? _image;

  @override
  void initState() {
    super.initState();
    if (!widget.link.hasImage) return;
    _image = widget.controller.photoNow('l${widget.link.url}');
    if (_image != null) return;
    widget.controller.linkPicture(widget.message).then((image) {
      if (mounted) setState(() => _image = image);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final c = ChatColors.of(context);
    final uri = Uri.tryParse(w.link.url);
    return SizedBox(
      width: w.width,
      child: Material(
        color: w.soft,
        borderRadius: BorderRadius.circular(Dt.rMd),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('link-card-${w.message.id}'),
          onTap: uri == null ? null : () => openWebPage(uri),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: w.width * .34,
                color: Dt.brandNavy,
                child: _image == null
                    ? Icon(Icons.language_rounded, size: 30, color: c.gold)
                    : Image(
                        image: _image!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.language_rounded,
                          size: 30,
                          color: c.gold,
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w.link.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: w.base.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (w.link.about.isNotEmpty)
                      Text(
                        w.link.about,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: w.small.copyWith(
                          fontSize: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.fontSize,
                          height: 1.4,
                        ),
                      ),
                    Text(
                      w.link.site,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: w.small.copyWith(
                        fontSize: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.fontSize,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A voice message: play or pause, how it goes up and down (press along it
/// to go there), and how long it is (played: how far).
class ChatVoice extends StatelessWidget {
  const ChatVoice({
    super.key,
    required this.file,
    required this.controller,
    required this.mine,
  });

  final ReportFile file;
  final ChatController controller;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final c = ChatColors.of(context);
    final long = Duration(milliseconds: file.voiceMs ?? 0);
    final muted = mine ? c.mineMuted : c.theirsMuted;
    return ValueListenableBuilder(
      valueListenable: controller.voice,
      builder: (context, state, _) {
        final on = state?.file == file.id ? state : null;
        final part = on == null || long == Duration.zero
            ? 0.0
            : (on.at.inMilliseconds / long.inMilliseconds).clamp(0.0, 1.0);
        final playing = on?.playing ?? false;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: c.gold,
                shape: const CircleBorder(),
                child: InkWell(
                  key: ValueKey('voice-play-${file.id}'),
                  customBorder: const CircleBorder(),
                  onTap: () => controller.playVoice(file),
                  child: SizedBox.square(
                    dimension: 40,
                    child: on?.loading ?? false
                        ? const Center(
                            child: LogoLoading(
                              size: 18,
                              color: Clarity.onGold,
                              plain: true,
                            ),
                          )
                        : Icon(
                            playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 26,
                            color: Clarity.onGold,
                            semanticLabel: playing
                                ? 'Pause'
                                : 'Play the voice message',
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: SizedBox(
                  width: 140,
                  height: 30,
                  child: LayoutBuilder(
                    builder: (context, box) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) => controller.seekVoice(
                        file,
                        (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                      ),
                      child: CustomPaint(
                        painter: WavePainter(
                          file.wave,
                          part: part,
                          color: mine ? c.mineMuted : c.wave,
                          played: mine ? c.gold : c.link,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                clockText(on == null || on.at == Duration.zero ? long : on.at),
                style: TextStyle(
                  fontFamily: Dt.font,
                  fontSize: AppText.cell.fontSize,
                  color: muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              // Once it plays: how fast.
              if (on == null)
                const SizedBox(width: 4)
              else
                _VoiceSpeed(controller: controller, color: muted),
            ],
          ),
        );
      },
    );
  }
}

/// "1.5×": how fast voice messages play; a press makes it faster.
class _VoiceSpeed extends StatelessWidget {
  const _VoiceSpeed({required this.controller, required this.color});

  final ChatController controller;
  final Color color;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: ChatController.voiceSpeed,
    builder: (context, rate, _) {
      final text = rate == rate.roundToDouble() ? '${rate.round()}×' : '$rate×';
      return Tooltip(
        message: 'How fast it plays',
        child: InkWell(
          key: const ValueKey('voice-speed'),
          borderRadius: BorderRadius.circular(Dt.rPill),
          onTap: controller.nextVoiceSpeed,
          child: Container(
            constraints: const BoxConstraints(minWidth: 40, minHeight: 32),
            alignment: Alignment.center,
            child: Text(
              text,
              semanticsLabel: 'Plays at $text',
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ),
      );
    },
  );
}

/// How loud a voice message is along the way, as bars; what has been
/// played in [played].
class WavePainter extends CustomPainter {
  const WavePainter(
    this.wave, {
    required this.part,
    required this.color,
    required this.played,
  });

  final List<int> wave;
  final double part;
  final Color color;
  final Color played;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 5.0;
    final n = math.max(1, size.width ~/ step);
    for (var i = 0; i < n; i++) {
      // As many bars as there's room for, from those it has.
      final loud = wave.isEmpty ? 20 : wave[i * wave.length ~/ n];
      final h = math.max(3.0, size.height * loud / 100);
      final x = i * step + step / 2;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        Paint()
          ..color = (i + .5) / n <= part ? played : color
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(WavePainter old) =>
      old.part != part ||
      old.color != color ||
      old.played != played ||
      !identical(old.wave, wave);
}
