import 'package:flutter/material.dart';

import '../design/tone.dart';

/// What a kind of notification is about: the filters over the list.
enum NotificationTopic { tasks, students, leave, tables, other }

/// Every kind of notification this version knows, in the order Settings
/// lists them: its icon and colour, what it's called in Settings, and
/// whether it pops up.
///
/// ADDING A KIND. The server's list is the one that counts (one row in
/// private.notification_kinds: see the top of supabase/migrations/
/// 20270114090000_notifications.sql). When it sends a title and a link
/// (private.notify_open), nothing is needed here: the list, pop-ups,
/// sounds, Settings and taps all work, under [other]. Add a value below for
/// its own icon, colour and filter:
///
///     gridComment('grid_comment', Icons.mode_comment_outlined, Tone.blue,
///         NotificationTopic.tables),
///
/// Its words come from the server's row and title; a kind without a title
/// of its own is worded in [ReportNotification.title]. Where a tap goes:
/// its link (services/app_links.dart), else screens/daily_reports/
/// open_notification.dart.
enum NotificationKind {
  assigned(
    'assigned',
    Icons.assignment_ind_outlined,
    Tone.neutral,
    NotificationTopic.tasks,
    label: 'A task is given to you',
    hint: 'Or a task of yours is updated',
    popsUp: true,
  ),
  reassigned(
    'reassigned',
    Icons.swap_horiz,
    Tone.neutral,
    NotificationTopic.tasks,
    label: 'Your task is given to someone else',
  ),
  submitted(
    'submitted',
    Icons.outbox_outlined,
    Tone.purple,
    NotificationTopic.tasks,
    label: 'A task you gave is sent for review',
  ),
  approved(
    'approved',
    Icons.verified_outlined,
    Tone.green,
    NotificationTopic.tasks,
    label: 'Your task is approved',
  ),
  returned(
    'returned',
    Icons.undo,
    Tone.red,
    NotificationTopic.tasks,
    label: 'Your task is returned',
    hint: 'With what to fix',
    popsUp: true,
  ),
  comment(
    'comment',
    Icons.chat_bubble_outline,
    Tone.blue,
    NotificationTopic.tasks,
    label: 'Messages on your tasks',
    hint: 'From anyone on the task',
    popsUp: true,
  ),
  mention(
    'mention',
    Icons.alternate_email,
    Tone.blue,
    NotificationTopic.tasks,
    label: 'Someone mentions you',
    hint: 'With @ in a comment or a task',
    popsUp: true,
  ),
  blocked(
    'blocked',
    Icons.block,
    Tone.red,
    NotificationTopic.tasks,
    label: 'Someone is blocked on a task',
    hint: 'Tasks you gave or oversee',
  ),

  /// No longer sent; older ones may still be in the list.
  dueToday(
    'due_today',
    Icons.today_outlined,
    Tone.amber,
    NotificationTopic.tasks,
  ),
  overdue(
    'overdue',
    Icons.warning_amber_outlined,
    Tone.red,
    NotificationTopic.tasks,
    label: 'A task isn’t sent for review by its due time',
    hint: 'Yours, or one you gave (5 pm when it has no time)',
    popsUp: true,
  ),
  reminder(
    'reminder',
    Icons.edit_note_outlined,
    Tone.amber,
    NotificationTopic.tasks,
    label: 'Daily report reminder',
    hint: 'When a manager reminds you',
    popsUp: true,
  ),

  /// Students with no dated note in 30 days (Student tracker).
  followUp(
    'follow_up',
    Icons.person_search_outlined,
    Tone.neutral,
    NotificationTopic.students,
    label: 'Students to follow up',
    hint: 'Each morning, yours with no dated note in Airtable for 30 days',
    popsUp: true,
  ),

  /// A client's passport, visa or other document expires soon.
  docExpiry(
    'doc_expiry',
    Icons.event_busy_outlined,
    Tone.neutral,
    NotificationTopic.students,
    label: 'A client’s document expires soon',
    hint:
        'Passport, visa and the like: 30, 14 and 7 days before, and on the day',
    popsUp: true,
  ),

  /// A client waits longer than a week for their offer letter.
  offerWait(
    'offer_wait',
    Icons.hourglass_bottom_outlined,
    Tone.amber,
    NotificationTopic.other,
    label: 'An offer letter is late',
    hint:
        'Your clients who applied over 7 days ago: once, and a list on '
        'Mondays',
    popsUp: true,
  ),

  /// The morning summary: what waits today, in one line.
  digest(
    'digest',
    Icons.wb_sunny_outlined,
    Tone.amber,
    NotificationTopic.other,
    label: 'Morning summary',
    hint: 'What’s due, overdue, to review and unread, at the time you choose',
    popsUp: true,
  ),

  /// Someone asks for leave that you approve (or cancels approved leave).
  leaveRequest(
    'leave_request',
    Icons.luggage_outlined,
    Tone.purple,
    NotificationTopic.leave,
    label: 'Someone asks for leave',
    hint: 'When you approve their leave (department heads and admins)',
    popsUp: true,
  ),

  /// Your leave is approved or declined.
  leaveDecision(
    'leave_decision',
    Icons.event_available_outlined,
    Tone.blue,
    NotificationTopic.leave,
    label: 'Your leave is approved or declined',
    popsUp: true,
  ),

  /// A record in Tables: someone names you in a comment, or comments on one
  /// you follow.
  gridComment(
    'grid_comment',
    Icons.mode_comment_outlined,
    Tone.blue,
    NotificationTopic.tables,
    label: 'Comments on records in Tables',
    hint: 'Someone mentions you, or comments on a record you follow',
    popsUp: true,
  ),
  gridFollow(
    'grid_follow',
    Icons.notifications_active_outlined,
    Tone.purple,
    NotificationTopic.tables,
    label: 'A record you follow changes',
    hint: 'Who changed which fields, a few minutes after they finish',
    popsUp: true,
  ),

  /// A message in the Inbox: shown there, not under the bell.
  message(
    'message',
    Icons.forum_outlined,
    Tone.blue,
    NotificationTopic.other,
    label: 'Messages in the Inbox',
    hint: 'From one person or a group. A muted chat stays quiet',
    popsUp: true,
  ),

  /// Someone signed in to this account on a device it wasn't on before.
  newDevice(
    'new_device',
    Icons.shield_outlined,
    Tone.amber,
    NotificationTopic.other,
    label: 'Your account is used on a new device',
    hint: 'So you can act when it wasn’t you',
    popsUp: true,
  ),

  /// Admins: a problem in the app that is new, or back after it was fixed.
  appError(
    'app_error',
    Icons.error_outline,
    Tone.red,
    NotificationTopic.other,
    label: 'Something goes wrong in the app',
    hint: 'A problem that is new, or back after it was fixed (admins)',
    popsUp: true,
  ),

  /// Admins: someone wrote what could be better.
  appNote(
    'app_note',
    Icons.lightbulb_outline,
    Tone.blue,
    NotificationTopic.other,
    label: 'Someone writes what could be better',
    hint: 'From “What could be better?” (admins)',
    popsUp: false,
  ),

  /// One added to the server after this version: shown with the server's
  /// own title, words and link.
  other(
    '',
    Icons.notifications_none_rounded,
    Tone.neutral,
    NotificationTopic.other,
    popsUp: true,
  );

  const NotificationKind(
    this.code,
    this.icon,
    this.tone,
    this.topic, {
    this.label = '',
    this.hint = '',
    this.popsUp = false,
  });

  /// The server's name for it.
  final String code;
  final IconData icon;
  final Tone tone;
  final NotificationTopic topic;

  /// Settings › Notifications: what and when (empty: no switch of its own).
  final String label;
  final String hint;

  /// Also shown on a phone or computer straight away, unless switched off;
  /// the rest only wait under the bell.
  final bool popsUp;

  static NotificationKind fromCode(String? code) =>
      values.firstWhere((k) => k.code == code, orElse: () => other);
}

/// The kinds that can pop up on a phone or computer.
final popUpKinds = {
  for (final k in NotificationKind.values)
    if (k.popsUp && k != NotificationKind.other) k.code,
};

/// The kinds with a switch in Settings: (kind, what, when).
final notificationKinds = <(String, String, String)>[
  for (final k in NotificationKind.values)
    if (k.label.isNotEmpty) (k.code, k.label, k.hint),
];
