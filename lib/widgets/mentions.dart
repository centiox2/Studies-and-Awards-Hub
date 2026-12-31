import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../state/app_state.dart';
import 'parts/people.dart';
import 'suggest_box.dart';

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
/// be, by the field ([SuggestBox]).
class MentionAutocomplete extends StatelessWidget {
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

  /// The most listed.
  static const _most = 30;

  @override
  Widget build(BuildContext context) => SuggestBox<MentionPerson>(
    controller: controller,
    matches: (c) => mentionMatches(c, people, limit: _most),
    insert: insertMention,
    idOf: (p) => p.username,
    keyPrefix: keyPrefix,
    // More people are known by now: an "@" already typed lists them.
    version: people.length,
    row: (context, p, width) {
      final theme = Theme.of(context);
      return Row(
        children: [
          PersonFace(p.fullName, size: 22),
          const SizedBox(width: 10),
          // The name first: only what's left over is for the username.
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
                color: context.clarity.textMuted,
              ),
            ),
          ),
        ],
      );
    },
    child: child,
  );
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
