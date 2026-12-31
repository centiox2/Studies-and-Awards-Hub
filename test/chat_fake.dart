import 'package:client_tracker/models/daily_report.dart' show CommentReaction;
import 'package:client_tracker/screens/daily_reports/chat/chat_style.dart'
    show BubblePainter;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A task's conversation as the online database answers it.
Map<String, Object?> chatReply(
  List<Map<String, Object?>> messages, {
  int? upto,
  List<Map<String, Object?>> people = const [],
  List<Map<String, Object?>> typing = const [],
}) => {
  'stamp': '${messages.length}',
  'messages': [
    for (final m in messages) {...m},
  ],
  // All seen, unless said.
  'upto':
      upto ??
      messages.fold<int>(
        0,
        (top, m) => (m['id']! as int) > top ? m['id']! as int : top,
      ),
  'people': people,
  'typing': typing,
};

/// The online database's side of one or more tasks' conversations, for
/// person [me]: answers the `task_chat…` calls and keeps what they change.
class FakeChat {
  FakeChat(this.rows, {this.me = 1, this.name = 'Amina Wanjiku', this.upto});

  /// Every message, with its `report_id`.
  final List<Map<String, Object?>> rows;
  final int me;
  final String name;
  int? upto;
  List<Map<String, Object?>> people = [];
  List<Map<String, Object?>> typing = [];

  /// Files put online for a message to come.
  final files = <int, Map<String, Object?>>{};
  int _next = 60;

  static bool isChat(String rpc) => rpc.startsWith('task_chat');

  static String now() => DateTime.now().toUtc().toIso8601String();

  Map<String, Object?> reply(Object? task) => chatReply(
    [
      for (final r in rows)
        if (r['report_id'] == task) r,
    ],
    upto: upto,
    people: people,
    typing: typing,
  );

  Map<String, Object?> _row(Object? id) =>
      rows.firstWhere((r) => r['id'] == id);

  Object? call(String rpc, Map<String, Object?> p) {
    switch (rpc) {
      case 'task_chat':
        if (p['p_seen'] case final int seen when upto != null) upto = seen;
        return reply(p['p_report']);
      case 'task_chat_send':
        rows.add({
          'id': _next++,
          'report_id': p['p_report'],
          'user_id': me,
          'user_name': name,
          'kind': 'comment',
          'body': p['p_body'],
          if (p['p_card'] case final String link)
            'card': {'link': link, 'kind': 'page', 'ok': true},
          'parent_id': p['p_reply'],
          'created_at': now(),
          'files': [
            for (final id in (p['p_files'] as List?) ?? const []) files[id],
          ],
        });
        return reply(p['p_report']);
      case 'task_chat_file':
        final id = _next++;
        return files[id] = {
          'id': id,
          'report_id': p['p_report'],
          'name': p['p_name'],
          'mime': p['p_mime'],
          'size': 1000,
          'user_id': me,
          'user_name': name,
          'created_at': now(),
          'voice_ms': p['p_voice_ms'],
          'wave': p['p_wave'],
        };
      case 'task_chat_edit':
        final r = _row(p['p_comment']);
        r['body'] = p['p_body'];
        r['edited_at'] = now();
        return reply(r['report_id']);
      case 'task_chat_delete':
        final r = _row(p['p_comment']);
        r['body'] = '';
        r['files'] = const <Object?>[];
        r['deleted'] = true;
        r['deleted_by'] = me;
        return reply(r['report_id']);
      case 'task_chat_react':
        final r = _row(p['p_comment']);
        final emoji = p['p_emoji']! as String;
        final all = [
          for (final x in (r['reactions'] as List?) ?? const [])
            CommentReaction.fromJson((x as Map).cast<String, Object?>()),
        ];
        final had = all.where((x) => x.emoji == emoji).firstOrNull;
        final ids = [
          for (final id in had?.userIds ?? const <int>[])
            if (id != me) id,
          if (!(had?.userIds.contains(me) ?? false)) me,
        ];
        r['reactions'] = [
          for (final x in all)
            if (x.emoji != emoji)
              {'emoji': x.emoji, 'user_ids': x.userIds, 'names': x.names},
          if (ids.isNotEmpty)
            {
              'emoji': emoji,
              'user_ids': ids,
              'names': [for (final _ in ids) ''],
            },
        ];
        return reply(r['report_id']);
      case 'task_chat_forward':
        return (p['p_reports']! as List).length;
    }
    return null;
  }
}

/// Opens a row under People or Linked to in a task ("helpers",
/// "reviewer", "owner", "students" (when linked before), "countries", "payments"), if it isn't.
Future<void> openTaskRow(WidgetTester tester, String row) async {
  if (find.byKey(ValueKey('detail-open-$row')).evaluate().isNotEmpty) return;
  final f = find.byKey(ValueKey('detail-row-$row'));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// On a phone or an upright tablet: the task's Conversation tab.
Future<void> openTalkTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('tab-conversation')));
  await tester.pumpAndSettle();
}

/// Opens what can be done with message [id].
Future<void> openMessageMenu(WidgetTester tester, int id) async {
  final f = find.byKey(ValueKey('message-$id'));
  // One just past the edge of the list too.
  final any = find.byKey(ValueKey('message-$id'), skipOffstage: false);
  // Further away it isn't built yet: up the list, then down.
  for (final by in const [200.0, -200.0]) {
    for (var i = 0; i < 12 && any.evaluate().isEmpty; i++) {
      await tester.drag(
        find.byKey(const ValueKey('chat-list')),
        Offset(0, by),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
    }
  }
  await tester.ensureVisible(any);
  await tester.pumpAndSettle();
  // As it's opened there: a right click on Windows, else a long press.
  final windows = defaultTargetPlatform == TargetPlatform.windows;
  await (windows
      ? (Finder f) => tester.tap(f, buttons: kSecondaryButton)
      : tester.longPress)(
    find
        .descendant(
          of: f,
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is BubblePainter,
          ),
        )
        .first,
  );
  await tester.pumpAndSettle();
}
