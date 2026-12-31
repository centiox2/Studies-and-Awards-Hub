import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/app_links.dart';
import '../../services/inbox_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/panels.dart';
import '../../widgets/motion.dart' show Skeleton;
import '../../widgets/parts/parts.dart';
import '../dashboard/overview_cards.dart' show OverviewViewAll;
import '../inbox/chat_face.dart';
import '../inbox/chat_pane.dart' show lastLine;
import '../open_link.dart';
import 'home_rows.dart';

/// "Unread chats": who wrote, and what they last said. Only there while
/// there are some.
class HomeChatsCard extends ConsumerWidget {
  const HomeChatsCard({super.key});

  static const shown = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider)?.id ?? 0;
    final list = ref.watch(inboxListProvider);
    final news = [
      for (final c in list.value?.chats ?? const <InboxChat>[])
        if (c.isNew && !c.muted) c,
    ]..sort((a, b) => b.at.compareTo(a.at));
    final count = ref.watch(inboxCountProvider);
    return AppPanel(
      key: const ValueKey('home-chats'),
      title: 'Unread chats',
      compactHeader: true,
      trailingWidget: OverviewViewAll(
        key: const ValueKey('home-open-inbox'),
        tooltip: 'Open the Inbox',
        onPressed: () => ref.read(appActionsProvider).selectTab(AppTab.inbox),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (news.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: list.isLoading && !list.hasValue
                    ? const Skeleton(lines: 2)
                    : Text(
                        '$count ${count == 1 ? 'chat has' : 'chats have'} '
                        'something new.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
              ),
            for (final chat in news.take(shown))
              HomeRow(
                key: ValueKey('home-chat-${chat.id}'),
                leading: ChatFace.of(chat, me, size: 32),
                title: chat.title(me),
                detail: switch (chat.last) {
                  final last? => lastLine(last, me, group: chat.isGroup),
                  null => 'You were added',
                },
                trailing: chat.unread > 0
                    ? Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Semantics(
                          label: 'New messages',
                          child: CountBadge(chat.unread, forYou: true),
                        ),
                      )
                    : null,
                onTap: () => openAppLink(context, ref, AppLink.chat(chat.id)),
              ),
            if (news.length > shown)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('home-chats-all'),
                  onPressed: () =>
                      ref.read(appActionsProvider).selectTab(AppTab.inbox),
                  child: Text('All ${news.length} in the Inbox'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
