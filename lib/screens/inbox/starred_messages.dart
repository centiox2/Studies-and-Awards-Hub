import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/inbox_service.dart';
import '../../state/app_state.dart';
import '../../widgets/motion.dart' show Skeleton;
import '../../widgets/parts/parts.dart';
import '../daily_reports/chat/send_later.dart' show timeWords;
import 'chat_face.dart';

/// The messages this person starred, from all their chats. Pressing one
/// opens its chat there.
Future<void> showStarredMessages(BuildContext context) => showAppWindow<void>(
  context: context,
  builder: (_) => const _StarredWindow(),
);

class _StarredWindow extends ConsumerStatefulWidget {
  const _StarredWindow();

  @override
  ConsumerState<_StarredWindow> createState() => _StarredWindowState();
}

class _StarredWindowState extends ConsumerState<_StarredWindow> {
  List<InboxFound>? _all;
  String? _problem;
  final _going = <int>{};

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    setState(() => _problem = null);
    try {
      final all = await ref.read(inboxServiceProvider).starred();
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _problem = describeInboxError(e));
    }
  }

  void _open(InboxFound f) {
    final requests = ref.read(chatRequestProvider.notifier);
    Navigator.of(context).pop();
    requests.open(ChatRequest(f.chat, message: f.id));
  }

  Future<void> _off(InboxFound f) async {
    if (!_going.add(f.id)) return;
    setState(() => _problem = null);
    try {
      await ref.read(inboxServiceProvider).star(f.chat, [f.id], on: false);
      if (mounted) {
        setState(() => _all = [..._all!.where((x) => x.id != f.id)]);
      }
    } catch (e) {
      if (mounted) setState(() => _problem = describeInboxError(e));
    } finally {
      _going.remove(f.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final me = ref.read(currentUserProvider)?.id ?? 0;
    final chats = ref.watch(inboxListProvider).value;
    return AppWindow(
      key: const ValueKey('starred-window'),
      title: 'Starred messages',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_problem case final problem?) ...[
            AppNote(
              title: problem,
              tone: Tone.red,
              action: all != null
                  ? null
                  : AppButton(
                      'Try again',
                      size: ButtonSize.small,
                      onPressed: _read,
                    ),
            ),
            const SizedBox(height: Dt.s12),
          ],
          if (all == null && _problem == null)
            const Skeleton(lines: 3)
          else if (all != null && all.isEmpty)
            const EmptyMessage(
              icon: Icons.star_outline_rounded,
              title: 'No starred messages',
              text:
                  'Press a message and choose Star, to find it again here. '
                  'Only you see your stars.',
              compact: true,
            )
          else if (all != null)
            AppRows(
              children: [
                for (final f in all)
                  AppListRow(
                    key: ValueKey('starred-${f.id}'),
                    leading: switch (chats?.chat(f.chat)) {
                      final chat? => ChatFace.of(chat, me, size: 32),
                      null => ChatFace.person(f.userName, size: 32),
                    },
                    title: f.words.replaceAll(RegExp(r'\s+'), ' ').trim(),
                    second: [
                      if (f.userId == me) 'You' else f.userName,
                      if (chats?.chat(f.chat) case final chat?
                          when chat.isGroup)
                        chat.title(me),
                      timeWords(f.at),
                    ].join(' · '),
                    onTap: () => _open(f),
                    actions: [
                      AppIconButton(
                        Icons.star_rounded,
                        key: ValueKey('starred-off-${f.id}'),
                        name: 'Take the star off',
                        onPressed: () => _off(f),
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
