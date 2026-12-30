import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../widgets/parts/people.dart';

/// A chat's round picture: the other person's, or a group's people.
class ChatFace extends StatelessWidget {
  const ChatFace.person(String this.name, {super.key, this.size = 44})
    : icon = null;
  const ChatFace.group({super.key, this.size = 44})
    : name = null,
      icon = AppIcons.team;
  const ChatFace.task({super.key, this.size = 44})
    : name = null,
      icon = AppIcons.task;

  factory ChatFace.of(InboxChat chat, int me, {double size = 44}) =>
      chat.isGroup
      ? ChatFace.group(size: size)
      : ChatFace.person(chat.title(me), size: size);

  final String? name;
  final IconData? icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (name case final name?) return PersonFace(name, size: size);
    final c = context.clarity;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: c.neutralBg, shape: BoxShape.circle),
        child: Icon(icon, size: size * .5, color: c.textSecondary),
      ),
    );
  }
}
