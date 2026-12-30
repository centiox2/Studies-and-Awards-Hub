import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/daily_report.dart';
import '../../../services/daily_reports_service.dart';
import '../../../services/edit_queue.dart';
import '../../../services/inbox_service.dart';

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
  Future<TaskChat?> sendWords(String body, {int? reply});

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
  Future<TaskChat> delete(int message);
  Future<TaskChat> react(int message, String emoji);

  /// Sends a message on to other chats and tasks.
  Future<void> forward(int message, {List<int> chats, List<int> tasks});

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
  Future<TaskChat?> sendWords(String body, {int? reply}) => container
      .read(editQueueProvider.notifier)
      .message(task, body, reply: reply);

  // (A task's conversation has no cards: the link goes in the words.)
  @override
  Future<TaskChat> send(
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) => _service.sendMessage(id!, body, reply: reply, files: files, key: key);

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
  Future<TaskChat> delete(int message) => _service.deleteMessage(id!, message);
  @override
  Future<TaskChat> react(int message, String emoji) =>
      _service.reactMessage(id!, message, emoji);

  @override
  Future<void> forward(
    int message, {
    List<int> chats = const [],
    List<int> tasks = const [],
  }) => chats.isEmpty
      ? _service.forwardMessage(message, tasks)
      : container
            .read(inboxServiceProvider)
            .forward(message, fromTask: true, chats: chats, tasks: tasks);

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

  InboxService get _service => container.read(inboxServiceProvider);

  @override
  TaskChat? get cached => _service.cached(id);
  @override
  String get _draft => 'chat';
  @override
  int get maxLetters => 4000;

  @override
  bool waits(QueuedEdit q) => q.area == EditArea.inbox && q.target == '$id';

  @override
  Future<TaskChat> read({int? seen, bool? typing}) =>
      _service.read(id, seen: seen, typing: typing);

  @override
  Future<TaskChat> older() => _service.older(id);

  @override
  Future<TaskChat?> sendWords(String body, {int? reply}) => container
      .read(editQueueProvider.notifier)
      .chatMessage(id, name, body, reply: reply);

  @override
  Future<TaskChat> send(
    String body, {
    int? reply,
    List<int> files = const [],
    String? key,
    String? card,
  }) =>
      _service.send(id, body, reply: reply, files: files, key: key, card: card);

  @override
  Future<ReportFile> addFile({
    required String name,
    required Uint8List bytes,
    String mime = '',
    int? voiceMs,
    List<int> wave = const [],
  }) => _service.addFile(
    id,
    name: name,
    bytes: bytes,
    mime: mime,
    voiceMs: voiceMs,
    wave: wave,
  );

  @override
  Future<TaskChat> edit(int message, String body) =>
      _service.edit(id, message, body);
  @override
  Future<TaskChat> delete(int message) => _service.delete(id, message);
  @override
  Future<TaskChat> react(int message, String emoji) =>
      _service.react(id, message, emoji);

  @override
  Future<void> forward(
    int message, {
    List<int> chats = const [],
    List<int> tasks = const [],
  }) => _service.forward(message, fromTask: false, chats: chats, tasks: tasks);

  @override
  Future<Uint8List> fileBytes(int file) => _service.fileBytes(file);
  @override
  Future<Uint8List?> linkPicture(int message) => _service.linkPicture(message);
  @override
  Map<String, Object?> pageOf(int message) => {'message': message};
  @override
  String describe(Object e) => describeInboxError(e);
  @override
  void closed() => _service.closed(id);
}
