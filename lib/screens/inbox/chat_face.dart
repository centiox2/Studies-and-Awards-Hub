import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../models/daily_report.dart';
import '../../services/inbox_service.dart';
import '../../widgets/parts/people.dart';

/// A chat's round picture: the other person's, a group's own or its
/// people, or the office's announcements.
class ChatFace extends StatelessWidget {
  const ChatFace.person(String this.name, {super.key, this.size = 44})
    : icon = null,
      office = false,
      chat = null,
      picture = null;

  /// [picture]: the number of the one of group [chat], null for none.
  const ChatFace.group({super.key, this.size = 44, this.chat, this.picture})
    : name = null,
      office = false,
      icon = AppIcons.team;
  const ChatFace.office({super.key, this.size = 44, this.chat, this.picture})
    : name = null,
      office = true,
      icon = Icons.campaign_outlined;
  const ChatFace.task({super.key, this.size = 44})
    : name = null,
      office = false,
      chat = null,
      picture = null,
      icon = AppIcons.task;

  factory ChatFace.of(InboxChat chat, int me, {double size = 44}) => chat.office
      ? ChatFace.office(size: size, chat: chat.id, picture: chat.picture)
      : chat.isGroup
      ? ChatFace.group(size: size, chat: chat.id, picture: chat.picture)
      : ChatFace.person(chat.title(me), size: size);

  final String? name;
  final IconData? icon;
  final double size;
  final bool office;
  final int? chat;
  final int? picture;

  @override
  Widget build(BuildContext context) {
    if (name case final name?) return PersonFace(name, size: size);
    final look = context.clarity.tone(
      office
          ? Tone.purple
          : icon == AppIcons.task
          ? Tone.amber
          : Tone.blue,
    );
    final plain = ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: look.bg, shape: BoxShape.circle),
        child: Icon(icon, size: size * .5, color: look.fg),
      ),
    );
    if ((chat, picture) case (final chat?, final no?)) {
      return _GroupPicture(chat: chat, no: no, size: size, without: plain);
    }
    return plain;
  }
}

/// The picture a group's managers gave it; [without] until it has come.
class _GroupPicture extends ConsumerWidget {
  const _GroupPicture({
    required this.chat,
    required this.no,
    required this.size,
    required this.without,
  });

  final int chat;
  final int no;
  final double size;
  final Widget without;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      FutureBuilder<Uint8List?>(
        // (Read once: the same answer each time it's asked for.)
        future: ref.read(inboxServiceProvider).groupPicture(chat, no),
        builder: (context, read) => switch (read.data) {
          final bytes? => ExcludeSemantics(
            child: PersonFace('', size: size, photo: bytes),
          ),
          null => without,
        },
      );
}
