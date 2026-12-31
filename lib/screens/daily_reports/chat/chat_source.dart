import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/daily_report.dart';
import '../../../services/daily_reports_service.dart';
import '../../../services/edit_queue.dart';
import '../../../services/inbox_service.dart';

/// Where the message box of a chat or a task keeps its draft.
String draftKeyOf({int? chat, int? task}) =>
    chat != null ? 'chat-$chat' : 'comment-$task';

/// Where a conversation lives online: a task's, or a chat of the Inbox.
/// Everything that shows one (chat_controller.dart and the rest of this
/// folder) is the same for both.
abstract class ChatSource {
  ChatSource(this.container);

  final ProviderContainer container;

  /// Null: only on this device so far, so nobody can talk about it.
  int? get id;

  /// What it's called, in "A message on “…” didn’t go".
  String get name;

  /// The conversation as last read.
  TaskChat? get cached;

  /// Where what's typed is kept until it's sent.
  String get draftKey => '$_draft-$id';
  String get _draft;

  /// The most letters in a message.
  int get maxLetters;

  /// The messages of this conversation that wait to be sent.
  bool waits(QueuedEdit q);

  Future<TaskChat> read({int? seen, bool? typing});

  /// Reads further back.
  Future<TaskChat> older() => read();

  /// Sends words. Null: there's no connection, so they wait here.
  /// [key]: tried again with the same one, it's there once.
  Future<TaskChat?> sendWords(String body, {int? reply, String? key});

  Future<TaskChat> send(
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  });

  Future<ReportFile> addFile({
    required String name,
    required Uint8List bytes,
    String mime = '',
    int? voiceMs,
    List<int> wave = const [],
  });

  Future<TaskChat> edit(int message, String body);
  Future<TaskChat> delete(List<int> messages);
  Future<TaskChat> react(int message, String emoji);

  /// Sends messages on to other chats and tasks ([key]: asked again with
  /// the same one, they're there once).
  Future<void> forward(
    List<int> messages, {
    List<int> chats,
    List<int> tasks,
    String? key,
  });

  Future<Uint8List> fileBytes(int file);
  Future<Uint8List?> linkPicture(int message);

  /// What the link-preview function is asked for a message's page.
  Map<String, Object?> pageOf(int message);

  String describe(Object e);

  /// It's no longer on screen.
  void closed() {}
}

class TaskChatSource extends ChatSource {
  TaskChatSource(super.container, this.task);

  ActivityReport task;

  DailyReportsService get _service => container.read(dailyReportsProvider);

  @override
  int? get id => task.isSaved && !task.pending ? task.id : null;
  @override
  String get name => task.description;
  @override
  TaskChat? get cached => id == null ? null : _service.cachedChat(id!);
  @override
  String get _draft => 'comment';
  @override
  int get maxLetters => 1000;

  @override
  bool waits(QueuedEdit q) =>
      q.area == EditArea.reports && q.target == '$id' && q.text != null;

  @override
  Future<TaskChat> read({int? seen, bool? typing}) =>
      _service.chat(id!, seen: seen, typing: typing);

  @override
  Future<TaskChat?> sendWords(String body, {int? reply, String? key}) =>
      container
          .read(editQueueProvider.notifier)
          .message(task, body, reply: reply, key: key);

  @override
  Future<TaskChat> send(
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) => _service.sendMessage(
    id!,
    body,
    reply: reply,
    files: files,
    key: key,
    card: card,
  );

  @override
  Future<ReportFile> addFile({
    required String name,
    required Uint8List bytes,
    String mime = '',
    int? voiceMs,
    List<int> wave = const [],
  }) => _service.addChatFile(
    id!,
    name: name,
    bytes: bytes,
    mime: mime,
    voiceMs: voiceMs,
    wave: wave,
  );

  @override
  Future<TaskChat> edit(int message, String body) =>
      _service.editMessage(id!, message, body);
  @override
  Future<TaskChat> delete(List<int> messages) async {
    late TaskChat now;
    for (final m in messages) {
      now = await _service.deleteMessage(id!, m);
    }
    return now;
  }

  @override
  Future<TaskChat> react(int message, String emoji) =>
      _service.reactMessage(id!, message, emoji);

  @override
  Future<void> forward(
    List<int> messages, {
    List<int> chats = const [],
    List<int> tasks = const [],
    String? key,
  }) async {
    await container
        .read(inboxServiceProvider)
        .forward(
          messages,
          fromTask: true,
          chats: chats,
          tasks: tasks,
          key: key,
        );
    _service.onChanged?.call();
  }

  @override
  Future<Uint8List> fileBytes(int file) => _service.fileBytes(file);
  @override
  Future<Uint8List?> linkPicture(int message) => _service.linkPicture(message);
  @override
  Map<String, Object?> pageOf(int message) => {'comment': message};
  @override
  String describe(Object e) => describeReportError(e);
}

class InboxChatSource extends ChatSource {
  InboxChatSource(super.container, this.id, this.name);

  @override
  final int id;

  @override
  String name;

  InboxService get service => container.read(inboxServiceProvider);

  @override
  TaskChat? get cached => service.cached(id);
  @override
  String get _draft => 'chat';
  @override
  int get maxLetters => 4000;

  @override
  bool waits(QueuedEdit q) => q.area == EditArea.inbox && q.target == '$id';

  @override
  Future<TaskChat> read({int? seen, bool? typing}) =>
      service.read(id, seen: seen, typing: typing);

  @override
  Future<TaskChat> older() => service.older(id);

  @override
  Future<TaskChat?> sendWords(String body, {int? reply, String? key}) =>
      container
          .read(editQueueProvider.notifier)
          .chatMessage(id, name, body, reply: reply, key: key);

  @override
  Future<TaskChat> send(
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) =>
      service.send(id, body, reply: reply, files: files, key: key, card: card);

  @override
  Future<ReportFile> addFile({
    required String name,
    required Uint8List bytes,
    String mime = '',
    int? voiceMs,
    List<int> wave = const [],
  }) => service.addFile(
    id,
    name: name,
    bytes: bytes,
    mime: mime,
    voiceMs: voiceMs,
    wave: wave,
  );

  @override
  Future<TaskChat> edit(int message, String body) =>
      service.edit(id, message, body);
  @override
  Future<TaskChat> delete(List<int> messages) => service.delete(id, messages);
  @override
  Future<TaskChat> react(int message, String emoji) =>
      service.react(id, message, emoji);

  @override
  Future<void> forward(
    List<int> messages, {
    List<int> chats = const [],
    List<int> tasks = const [],
    String? key,
  }) => service.forward(
    messages,
    fromTask: false,
    chats: chats,
    tasks: tasks,
    key: key,
  );

  @override
  Future<Uint8List> fileBytes(int file) => service.fileBytes(file);
  @override
  Future<Uint8List?> linkPicture(int message) => service.linkPicture(message);
  @override
  Map<String, Object?> pageOf(int message) => {'message': message};
  @override
  String describe(Object e) => describeInboxError(e);
  @override
  void closed() => service.closed(id);
}
