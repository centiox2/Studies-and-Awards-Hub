import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../services/app_links.dart';

/// Copies a sahub:// link to what's open (a task, student, client), to
/// paste in a chat: it opens the same thing in S&A Hub on Windows or
/// Android.
class CopyLinkButton extends StatelessWidget {
  const CopyLinkButton(this.link, {super.key, this.what = 'this'});

  final AppLink link;

  /// "this task", "this student"…
  final String what;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('copy-link'),
    tooltip: 'Copy a link to $what',
    visualDensity: VisualDensity.compact,
    onPressed: () async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      await copyAppLink(link);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Link copied. It opens $what in S&A Hub on a computer or phone.',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    },
    icon: Icon(
      Icons.link_rounded,
      size: 19,
      color: Dt.textMuted(Theme.of(context)),
    ),
  );
}
