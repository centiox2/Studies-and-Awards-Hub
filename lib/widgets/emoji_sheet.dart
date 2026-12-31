import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../screens/daily_reports/chat/chat_style.dart' show emojiFont;

/// The emoji of the app: for the message box and as reactions. The online
/// database takes the same ones (private.emoji_ok, in
/// 20270201090000_inbox_better.sql).
const appEmoji = [
  '😀', '😄', '😂', '🙂', '😉', '😊', '😍', '😘', //
  '😎', '🤔', '😅', '😇', '🙃', '😴', '😢', '😭',
  '😮', '😬', '😡', '🥳', '🤝', '👍', '👎', '👌',
  '👏', '🙌', '🙏', '💪', '👋', '✌️', '👀', '🫶',
  '❤️', '🔥', '⭐', '🎉', '✅', '❌', '⚠️', '❓',
  '📌', '📎', '📅', '⏰', '📞', '✈️', '🎓', '💰',
];

/// All of [appEmoji], eight in a row.
class EmojiSheet extends StatelessWidget {
  const EmojiSheet({super.key, required this.onPick, this.keys = 'emoji'});

  final ValueChanged<String> onPick;

  /// What each one's key begins with.
  final String keys;

  @override
  // In the middle: a menu rounds its width up.
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: SizedBox(
      width: 8 * 38,
      child: Wrap(
        children: [
          for (final e in appEmoji)
            InkWell(
              key: ValueKey('$keys-$e'),
              borderRadius: BorderRadius.circular(Dt.rSm),
              onTap: () => onPick(e),
              child: SizedBox.square(
                dimension: 38,
                child: Center(
                  child: Text(
                    e,
                    textScaler: TextScaler.noScaling,
                    style: emojiFont.copyWith(fontSize: 21), // style: emoji
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
