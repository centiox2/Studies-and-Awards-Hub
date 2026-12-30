import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/tone.dart';
import 'app_toast.dart';
import 'parts/buttons.dart';
import 'parts/people.dart';

/// What the app says about something new while it's in front: who it's from,
/// where, and what, on a card of its own ([NotificationCard]).
class NotificationNotice extends AppNotice {
  const NotificationNotice({
    super.key,
    required super.text,
    super.detail,
    super.icon,
    super.tone,
    this.who = '',
    required this.place,
    this.openLabel = 'Open',
    required this.onOpen,
    this.onRead,
  });

  /// Their name, for the face (empty: the kind's icon in its place).
  final String who;

  /// "Inbox", "Tasks"…
  final String place;

  final String openLabel;
  final VoidCallback onOpen;

  /// "Mark as read" (null: there are several).
  final VoidCallback? onRead;
}

/// The card of a [NotificationNotice]. All of it opens what it's about; it's
/// swiped away up or to the side, or closed with its ✕.
class NotificationCard extends StatelessWidget {
  const NotificationCard(this.notice, {super.key, required this.onClose});

  final NotificationNotice notice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final tone = c.tone(notice.tone);
    final touch = context.sizes.isTouch;
    void open() {
      onClose();
      notice.onOpen();
    }

    final kind = Icon(
      notice.icon,
      key: const ValueKey('app-toast-icon'),
      size: notice.who.isEmpty ? 20 : 11,
      color: notice.who.isEmpty
          ? tone.fg
          : Colors.white, // style: on a badge of any tone
    );
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Dt.rLg),
          boxShadow: c.shadowFloat,
        ),
        child: Material(
          key: const ValueKey('app-toast'),
          color: c.surfaceRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rLg),
            side: BorderSide(color: c.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('notification-card'),
            onTap: open,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: SizedBox.square(
                      dimension: 42,
                      child: notice.who.isEmpty
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                color: tone.bg,
                                borderRadius: BorderRadius.circular(Dt.rMd),
                              ),
                              child: Center(child: kind),
                            )
                          : Stack(
                              clipBehavior: Clip.none,
                              children: [
                                PersonFace(notice.who, size: 40),
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    width: 21,
                                    height: 21,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: tone.solid,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: c.surfaceRaised,
                                        width: 2,
                                      ),
                                    ),
                                    child: kind,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${notice.place} · now',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          notice.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (notice.detail case final detail?) ...[
                          const SizedBox(height: 2),
                          Text(
                            detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textSecondary,
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: Dt.s8,
                          runSpacing: Dt.s8,
                          children: [
                            AppButton(
                              notice.openLabel,
                              key: const ValueKey('app-toast-action'),
                              kind: ButtonKind.main,
                              size: ButtonSize.small,
                              onPressed: open,
                            ),
                            if (notice.onRead case final read?)
                              AppButton(
                                'Mark as read',
                                key: const ValueKey('notification-read'),
                                size: ButtonSize.small,
                                onPressed: () {
                                  onClose();
                                  read();
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  // (Its touch area reaches into the card's corner.)
                  Transform.translate(
                    offset: Offset(0, touch ? -6 : -2),
                    child: IconButton(
                      key: const ValueKey('app-toast-close'),
                      tooltip: 'Close',
                      iconSize: 16,
                      color: c.textMuted,
                      onPressed: onClose,
                      icon: const Icon(AppIcons.close),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
