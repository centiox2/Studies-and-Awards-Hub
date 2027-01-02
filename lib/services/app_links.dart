import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';

/// What a link opens.
enum LinkKind {
  /// A page: sahub://page/students
  page,

  /// A Daily reports task: sahub://task/123
  task,

  /// A student in the Student tracker (Airtable's record): sahub://student/rec…
  student,

  /// An application, by the student's name as the app keys it:
  /// sahub://client/wanjiru%20kamau
  client,

  /// A staff member's record: sahub://staff/4
  staff,

  /// A table, a record in it, or that record's comments:
  /// sahub://table/3/rec…/comments
  table,

  /// A chat of the Inbox, or a message in it: sahub://chat/5/123
  chat,

  /// A payment: sahub://payment/123
  payment,

  /// A notification, as tapped in the list: sahub://notification/123; the
  /// list itself: sahub://notifications
  notification,

  /// Straight to the new task box: sahub://new/task
  newTask,

  /// Straight to a new to-do: sahub://new/todo
  newTodo,

  /// The converter with the camera open, for papers: sahub://new/scan
  newScan,
}

/// A link into S&A Hub ("sahub://…"): from another app, a chat, the
/// Android home-screen widget, or Recently viewed.
class AppLink {
  const AppLink(this.kind, [this.id = '']);

  static const scheme = 'sahub';

  final LinkKind kind;

  /// The task's number, the student's record, the page's name…
  final String id;

  AppLink.page(AppTab tab) : this(LinkKind.page, tab.name);
  AppLink.payment(int id) : this(LinkKind.payment, '$id');
  AppLink.task(int id) : this(LinkKind.task, '$id');
  AppLink.record(int table, String rec, {bool comments = false})
    : this(LinkKind.table, '$table/$rec${comments ? '/comments' : ''}');

  AppLink.table(int table, [String? rec])
    : this(LinkKind.table, rec == null ? '$table' : '$table/$rec');
  AppLink.chat(int chat, [int? message])
    : this(LinkKind.chat, message == null ? '$chat' : '$chat/$message');
  AppLink.notification(int id) : this(LinkKind.notification, '$id');

  /// The Security tab of Insights and security.
  static const security = 'security';

  /// The page, for a page link (null for an unknown one).
  AppTab? get tab => kind == LinkKind.page
      // (Part of a page, for what the server sends.)
      ? id == security
            ? AppTab.appInsights
            : AppTab.values.where((t) => t.name == id).firstOrNull
      : null;

  String get url => switch (kind) {
    LinkKind.newTask => '$scheme://new/task',
    LinkKind.newTodo => '$scheme://new/todo',
    LinkKind.newScan => '$scheme://new/scan',
    LinkKind.table => '$scheme://table/$id',
    LinkKind.chat => '$scheme://chat/$id',
    LinkKind.notification when id.isEmpty => '$scheme://notifications',
    _ => '$scheme://${kind.name}/${Uri.encodeComponent(id)}',
  };

  /// Null when it isn't one of S&A Hub's (or is unreadable).
  static AppLink? parse(String? raw) {
    if (raw == null) return null;
    final Uri uri;
    final List<String> rest;
    try {
      uri = Uri.parse(raw.trim());
      // Read here: "%FF" in it can't be read as text.
      rest = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    } catch (_) {
      return null;
    }
    if (uri.scheme != scheme) return null;
    final id = rest.isEmpty ? '' : rest.first;
    if (id.length > 200) return null;
    switch (uri.host) {
      case 'new':
        return switch (id) {
          'task' => const AppLink(LinkKind.newTask),
          'todo' => const AppLink(LinkKind.newTodo),
          'scan' => const AppLink(LinkKind.newScan),
          _ => null,
        };
      case 'page':
        final link = AppLink(LinkKind.page, id);
        return link.tab == null ? null : link;
      case 'task' || 'staff' || 'payment':
        final n = int.tryParse(id);
        if (n == null || n <= 0) return null;
        return AppLink(LinkKind.values.byName(uri.host), '$n');
      case 'notifications':
        return const AppLink(LinkKind.notification);
      case 'notification':
        final n = int.tryParse(id);
        return n == null || n <= 0 ? null : AppLink.notification(n);
      case 'student':
        return RegExp(r'^rec[A-Za-z0-9]{3,30}$').hasMatch(id)
            ? AppLink(LinkKind.student, id)
            : null;
      case 'table':
        final path = rest.join('/');
        return RegExp(r'^[1-9]\d{0,14}(/rec[A-Za-z0-9]{14}(/comments)?)?$')
                .hasMatch(path)
            ? AppLink(LinkKind.table, path)
            : null;
      case 'chat':
        final path = rest.join('/');
        return RegExp(r'^[1-9]\d{0,14}(/[1-9]\d{0,14})?$').hasMatch(path)
            ? AppLink(LinkKind.chat, path)
            : null;
      case 'client':
        return id.trim().isEmpty ? null : AppLink(LinkKind.client, id);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is AppLink && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => url;
}

/// A link that came in and is waiting to be opened (until someone is
/// signed in who may open it).
final pendingLinkProvider = NotifierProvider<PendingLink, AppLink?>(
  PendingLink.new,
);

class PendingLink extends Notifier<AppLink?> {
  @override
  AppLink? build() => null;

  void open(AppLink link) => state = link;
  void done() => state = null;
}

/// Links from outside the app: Android (MainActivity.kt) and Windows
/// (windows/runner) hand them over on this channel, the one the app was
/// opened with first.
class AppLinks {
  static const channel = MethodChannel('sahub/links');

  /// Set by main() for the real app on Android and Windows.
  static bool enabled = false;

  static void listen(void Function(AppLink link) onLink) {
    if (!enabled || kIsWeb) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'link') {
        final link = AppLink.parse(call.arguments as String?);
        if (link != null) onLink(link);
      }
      return null;
    });
    channel
        .invokeMethod<String>('initialLink')
        .then(
          (raw) {
            final link = AppLink.parse(raw);
            if (link != null) onLink(link);
          },
          onError: (_) {
            // An older build without links: nothing to open.
          },
        );
  }
}

/// Starts listening for links (read once by the app).
final appLinksProvider = Provider<void>((ref) {
  AppLinks.listen((link) => ref.read(pendingLinkProvider.notifier).open(link));
});

// ------------------------------------------------------- recently viewed ---

/// Something opened lately: a task, student, client, staff record or table.
class RecentItem {
  const RecentItem({
    required this.link,
    required this.title,
    this.subtitle = '',
    required this.at,
  });

  final AppLink link;
  final String title;
  final String subtitle;
  final DateTime at;

  Map<String, Object?> toJson() => {
    'url': link.url,
    'title': title,
    'subtitle': subtitle,
    'at': at.toUtc().toIso8601String(),
  };

  static RecentItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final link = AppLink.parse(raw['url'] as String?);
    final at = DateTime.tryParse('${raw['at']}');
    final title = raw['title'];
    if (link == null || at == null || title is! String || title.isEmpty) {
      return null;
    }
    return RecentItem(
      link: link,
      title: title,
      subtitle: raw['subtitle'] as String? ?? '',
      at: at.toLocal(),
    );
  }
}

/// The last things this person opened, newest first. Kept on this device
/// (per person), never uploaded.
final recentlyViewedProvider =
    NotifierProvider<RecentlyViewed, List<RecentItem>>(RecentlyViewed.new);

class RecentlyViewed extends Notifier<List<RecentItem>> {
  static const keep = 12;

  String? get _key {
    final user = ref.read(currentUserProvider);
    final role = ref.read(sessionProvider);
    if (user == null && role == null) return null;
    return 'recent.${user == null ? 'profile.${role!.name}' : 'user.${user.id}'}';
  }

  @override
  List<RecentItem> build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    ref.watch(sessionProvider);
    final key = _key;
    final saved = key == null ? null : ref.read(uiPrefProvider).get(key);
    if (saved == null) return const [];
    try {
      return List.unmodifiable([
        for (final raw in jsonDecode(saved) as List) ?RecentItem.fromJson(raw),
      ]);
    } catch (_) {
      return const [];
    }
  }

  /// [link] was just opened; it moves to the front.
  void note(AppLink link, String title, {String subtitle = ''}) {
    final key = _key;
    if (key == null || title.trim().isEmpty) return;
    final next = [
      RecentItem(
        link: link,
        title: title.trim(),
        subtitle: subtitle.trim(),
        at: DateTime.now(),
      ),
      for (final r in state)
        if (r.link != link) r,
    ].take(keep).toList();
    state = List.unmodifiable(next);
    ref
        .read(uiPrefProvider)
        .set(key, jsonEncode([for (final r in next) r.toJson()]));
  }

  /// One that can't be opened any more (deleted, or no longer allowed).
  void forget(AppLink link) {
    final key = _key;
    if (key == null) return;
    final next = [
      for (final r in state)
        if (r.link != link) r,
    ];
    state = List.unmodifiable(next);
    ref
        .read(uiPrefProvider)
        .set(key, jsonEncode([for (final r in next) r.toJson()]));
  }

  void clear() {
    final key = _key;
    if (key != null) ref.read(uiPrefProvider).remove(key);
    state = const [];
  }
}

/// Notes [link] as opened, from anywhere with a [BuildContext] under the
/// app's ProviderScope (detail dialogs).
void noteViewed(
  ProviderContainer container,
  AppLink link,
  String title, {
  String subtitle = '',
}) {
  try {
    container
        .read(recentlyViewedProvider.notifier)
        .note(link, title, subtitle: subtitle);
  } catch (_) {
    // No database (a test without one): nothing kept.
  }
}

/// Copies [link] for pasting into a chat or email.
Future<void> copyAppLink(AppLink link) =>
    Clipboard.setData(ClipboardData(text: link.url));

/// Whether [link] opens [tab]'s content (for access checks).
AppTab linkTab(AppLink link) => switch (link.kind) {
  LinkKind.page => link.tab ?? AppTab.start,
  LinkKind.task || LinkKind.newTask => AppTab.dailyReports,
  LinkKind.student => AppTab.students,
  LinkKind.client => AppTab.applications,
  LinkKind.staff => AppTab.staff,
  LinkKind.table => AppTab.tables,
  LinkKind.chat => AppTab.inbox,
  LinkKind.payment => AppTab.revenue,
  LinkKind.newScan => AppTab.converter,
  // (Everyone has the bell: openAppLink doesn't ask for a page.)
  LinkKind.notification => AppTab.home,
  LinkKind.newTodo => AppTab.todo,
};
