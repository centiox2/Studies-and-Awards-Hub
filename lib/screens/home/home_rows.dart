import 'package:flutter/material.dart';

import '../../design/app_theme.dart';

/// A row on Home: an icon, a title over one quiet line, and what can be
/// done with it at the end. A tap opens it. At least 48 px high.
class HomeRow extends StatelessWidget {
  const HomeRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.detail,
    this.warn = false,
    this.iconColors,
    this.news,
    this.trailing,
    this.titleLines = 1,
    required this.onTap,
  });

  final IconData? icon;

  /// In place of the icon: someone's face.
  final Widget? leading;

  /// The icon's tile (its background and colour); null: plain.
  final ToneSet? iconColors;
  final String title;
  final String? detail;

  /// The line under the title is a warning ("Overdue").
  final bool warn;

  /// How much is new about it, before [trailing].
  final Widget? news;
  final Widget? trailing;
  final int titleLines;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
            child: Row(
              children: [
                leading ??
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: iconColors?.bg ?? c.neutralBg,
                        borderRadius: BorderRadius.circular(Dt.rSm),
                      ),
                      child: Icon(
                        icon,
                        size: 17,
                        color: iconColors?.fg ?? c.textSecondary,
                      ),
                    ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: titleLines,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (detail != null && detail!.isNotEmpty)
                        Text(
                          detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: warn ? c.negativeFg : c.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                ?news,
                if (trailing != null) ...[const SizedBox(width: 4), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
