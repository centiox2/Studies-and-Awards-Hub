import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../services/app_links.dart';
import 'menu_row.dart';

/// Copies a sahub:// link to what's open (a task, student, client), to
/// paste in a chat: it opens the same thing in S&A Hub on Windows or
/// Android.
class CopyLinkButton extends StatelessWidget {
  const CopyLinkButton(
    this.link, {
    super.key,
    this.what = 'this',
    this.onShare,
  });

  final AppLink link;

  /// "this task", "this student"…
  final String what;

  /// Shares it to a chat, for who has the Inbox: the button then asks which
  /// of the two.
  final VoidCallback? onShare;

  Future<void> _copy(ScaffoldMessengerState? messenger) async {
    await copyAppLink(link);
    if (messenger == null || !messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Link copied. It opens $what in S&A Hub on a computer or phone.',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      Icons.link_rounded,
      size: 19,
      color: Dt.textMuted(Theme.of(context)),
    );
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (onShare case final share?) {
      return PopupMenuButton<VoidCallback>(
        key: const ValueKey('copy-link'),
        tooltip: 'Copy a link or share to a chat',
        style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
        icon: icon,
        onSelected: (run) => run(),
        itemBuilder: (context) => [
          PopupMenuItem(
            key: const ValueKey('copy-link-copy'),
            value: () => _copy(messenger),
            height: context.sizes.menuRow,
            child: const MenuRow(Icons.link_rounded, 'Copy link'),
          ),
          PopupMenuItem(
            key: const ValueKey('copy-link-share'),
            value: share,
            height: context.sizes.menuRow,
            child: const MenuRow(AppIcons.share, 'Share to a chat'),
          ),
        ],
      );
    }
    return IconButton(
      key: const ValueKey('copy-link'),
      tooltip: 'Copy a link to $what',
      visualDensity: VisualDensity.compact,
      onPressed: () => _copy(messenger),
      icon: icon,
    );
  }
}
