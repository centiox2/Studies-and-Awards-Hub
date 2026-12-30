import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/app_theme.dart';
import '../state/app_state.dart';
import 'parts/people.dart';

/// "@name" in text: the same rule the online database uses to tell
/// people (letters, numbers, dots, dashes and underscores; not inside an
/// email address).
final mentionPattern = RegExp(
  r'(?<![A-Za-z0-9._-])@([A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?)',
);

/// How an @mention looks: blue and bold on a light blue tint, readable in
/// light and dark mode. [inverse]: on a surface of the opposite shade (your
/// own comment bubble).
TextStyle mentionStyle(
  ThemeData theme,
  TextStyle? base, {
  bool inverse = false,
}) {
  final dark = (theme.brightness == Brightness.dark) != inverse;
  final blue = Clarity.forBrightness(dark ? Brightness.dark : Brightness.light)
      .blue;
  return (base ?? const TextStyle()).copyWith(
    color: blue.fg,
    fontWeight: FontWeight.w600,
    backgroundColor: blue.solid.withValues(alpha: dark ? .22 : .12),
  );
}

/// [text] as spans with each @mention highlighted. With [known], only
/// those usernames (lower case) are.
List<InlineSpan> mentionSpans(
  String text,
  ThemeData theme, {
  TextStyle? style,
  Set<String>? known,
  bool inverse = false,
}) {
  final spans = <InlineSpan>[];
  var at = 0;
  for (final m in mentionPattern.allMatches(text)) {
    final name = m.group(1)!.toLowerCase();
    if (known != null && !known.contains(name)) continue;
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    spans.add(
      TextSpan(
        text: text.substring(m.start, m.end),
        style: mentionStyle(theme, style, inverse: inverse),
      ),
    );
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return spans;
}

/// Text with its @mentions highlighted, anywhere in the app.
class MentionText extends StatelessWidget {
  const MentionText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.known,
    this.textAlign,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final Set<String>? known;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = DefaultTextStyle.of(context).style.merge(style);
    if (!text.contains('@')) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
      );
    }
    return Text.rich(
      TextSpan(
        children: mentionSpans(text, theme, style: base, known: known),
      ),
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
    );
  }
}

/// A text field's controller that draws @mentions highlighted as they're
/// typed.
class MentionController extends TextEditingController {
  MentionController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!text.contains('@') || (withComposing && value.isComposingRangeValid)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final theme = Theme.of(context);
    return TextSpan(
      style: style,
      children: mentionSpans(text, theme, style: style).map((s) => s).toList(),
    );
  }
}

/// Who an "@jo" being typed just before the cursor could be (at most
/// [limit]).
List<MentionPerson> mentionMatches(
  TextEditingController c,
  List<MentionPerson> people, {
  int limit = 6,
}) {
  final m = RegExp(r'(?:^|\s)@([A-Za-z0-9._-]*)$').firstMatch(_upToCursor(c));
  if (m == null) return const [];
  final q = m.group(1)!.toLowerCase();
  final starts = <MentionPerson>[];
  final inside = <MentionPerson>[];
  for (final p in people) {
    final names = p.fullName.toLowerCase().split(RegExp(r'\s+'));
    if (p.username.startsWith(q) || names.any((w) => w.startsWith(q))) {
      starts.add(p);
    } else if (q.length > 1 &&
        (p.username.contains(q) || p.fullName.toLowerCase().contains(q))) {
      inside.add(p);
    }
  }
  return [...starts, ...inside].take(limit).toList();
}

/// Puts "@username " in place of what's typed after the @.
void insertMention(TextEditingController c, MentionPerson p) {
  final head = _upToCursor(c);
  final tail = c.text.substring(head.length);
  final done = head.replaceFirst(
    RegExp(r'@[A-Za-z0-9._-]*$'),
    '@${p.username} ',
  );
  c.value = TextEditingValue(
    text: done + tail,
    selection: TextSelection.collapsed(offset: done.length),
  );
}

String _upToCursor(TextEditingController c) {
  final s = c.selection;
  if (!s.isValid || !s.isCollapsed || s.baseOffset > c.text.length) {
    return c.text;
  }
  return c.text.substring(0, s.baseOffset);
}

/// Wraps a text field: typing "@" and part of a name lists who it could
/// be, under the field. ↑ ↓ pick, Enter or Tab puts them in, Esc closes;
/// a click works too.
class MentionAutocomplete extends StatefulWidget {
  const MentionAutocomplete({
    super.key,
    required this.controller,
    required this.people,
    required this.child,
    this.keyPrefix = 'mention',
  });

  final TextEditingController controller;
  final List<MentionPerson> people;
  final Widget child;

  /// Each choice's key: `<keyPrefix>-<username>`.
  final String keyPrefix;

  @override
  State<MentionAutocomplete> createState() => _MentionAutocompleteState();
}

class _MentionAutocompleteState extends State<MentionAutocomplete> {
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  List<MentionPerson> _matches = const [];
  int _at = 0;
  final _scroll = ScrollController();

  /// The most listed, and how high the list grows before it scrolls.
  static const _most = 30;
  static const _high = 252.0;

  /// Closed with Esc: stays closed until the text changes.
  String? _dismissedFor;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
  }

  @override
  void didUpdateWidget(MentionAutocomplete old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_update);
      widget.controller.addListener(_update);
    }
    // More people are known by now: an "@" already typed lists them.
    if (old.people.length != widget.people.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _update());
    }
  }

  double get _row =>
      MediaQuery.textScalerOf(context).scale(40).clamp(40.0, 60.0);

  void _move(int by) {
    setState(() => _at = (_at + by) % _matches.length);
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final top = _at * _row;
    if (top < p.pixels) {
      _scroll.jumpTo(top);
    } else if (top + _row > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(top + _row - p.viewportDimension);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    _scroll.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    final text = widget.controller.text;
    final next = _dismissedFor == text
        ? const <MentionPerson>[]
        : mentionMatches(widget.controller, widget.people, limit: _most);
    if (_dismissedFor != text) _dismissedFor = null;
    if (next.isEmpty && _matches.isEmpty) return;
    setState(() {
      _matches = next;
      if (_at >= next.length) _at = 0;
    });
    next.isEmpty ? _portal.hide() : _portal.show();
  }

  void _pick(MentionPerson p) {
    insertMention(widget.controller, p);
    _portal.hide();
    setState(() => _matches = const []);
  }

  @override
  Widget build(BuildContext context) {
    final open = _matches.isNotEmpty;
    return CallbackShortcuts(
      bindings: open
          ? {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _move(-1),
              const SingleActivator(LogicalKeyboardKey.enter): () =>
                  _pick(_matches[_at]),
              const SingleActivator(LogicalKeyboardKey.tab): () =>
                  _pick(_matches[_at]),
              const SingleActivator(LogicalKeyboardKey.escape): () {
                _dismissedFor = widget.controller.text;
                _portal.hide();
                setState(() => _matches = const []);
              },
            }
          : const {},
      child: CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) => _list(context),
          child: widget.child,
        ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final box = this.context.findRenderObject() as RenderBox?;
    final sized = box?.hasSize ?? false;
    final width = (sized ? box!.size.width : 320.0).clamp(240.0, 420.0);
    // Opens upwards when there isn't room for it below (a comment box at
    // the bottom of the screen).
    var up = false;
    final rows = min(_matches.length * _row, _high);
    if (sized) {
      // (The keyboard's height from the screen itself: the page may have
      // made room for it already, and then says there's none.)
      final view = View.of(context);
      final screen =
          (view.physicalSize.height - view.viewInsets.bottom) /
          view.devicePixelRatio;
      final top = box!.localToGlobal(Offset.zero).dy;
      final below = screen - (top + box.size.height);
      final needed = rows + 16;
      up = below < needed && top > below;
    }
    return Positioned(
      width: width,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: up ? Alignment.topLeft : Alignment.bottomLeft,
        followerAnchor: up ? Alignment.bottomLeft : Alignment.topLeft,
        offset: Offset(0, up ? -4 : 4),
        child: TapRegion(
          groupId: EditableText,
          child: Material(
            key: ValueKey('${widget.keyPrefix}-list'),
            color: c.surfaceRaised,
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: .25),
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.border),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: SizedBox(
                height: rows,
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.zero,
                  itemExtent: _row,
                  itemCount: _matches.length,
                  itemBuilder: (context, i) {
                    final p = _matches[i];
                    return InkWell(
                      key: ValueKey('${widget.keyPrefix}-${p.username}'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => _pick(p),
                      onHover: (on) {
                        if (on) setState(() => _at = i);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: i == _at ? c.selectedBg : null,
                          borderRadius: BorderRadius.circular(Dt.rSm),
                        ),
                        child: Row(
                          children: [
                            PersonFace(p.fullName, size: 22),
                            const SizedBox(width: 10),
                            // The name first: only what's left over is for
                            // the username.
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: width - 80),
                              child: Text(
                                p.fullName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                p.note.isEmpty ? '@${p.username}' : p.note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Selectable text with its @mentions highlighted (plain when it has
/// none).
Widget selectableMentions(
  BuildContext context,
  String text, {
  Key? key,
  TextStyle? style,
  bool inverse = false,
}) => !text.contains('@')
    ? SelectableText(text, key: key, style: style)
    : SelectableText.rich(
        TextSpan(
          children: mentionSpans(
            text,
            Theme.of(context),
            style: style,
            inverse: inverse,
          ),
        ),
        key: key,
        style: style,
      );
