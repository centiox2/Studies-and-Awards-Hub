import '../../state/app_state.dart' show AppTab;
import '../../state/menu_pages.dart' show MenuPage;

/// What the parts of the app are called, for App insights: the codes the
/// app counts itself by ([usageWords]) in words.

/// The main things the app can do, by the name of their button: these are
/// listed as not used when nobody presses them. (test/app_insights_test.dart
/// checks that each is still in the app.)
const mainFeatures = <String, (MenuPage, String)>{
  'home-customise': (MenuPage.home, 'Customise Home'),
  'home-todo-add': (MenuPage.home, 'Add a to-do from Home'),
  'home-write-report': (MenuPage.home, 'Write the daily report'),
  'inbox-row': (MenuPage.inbox, 'Open a chat'),
  'header-new-chat': (MenuPage.inbox, 'New chat'),
  'chat-attach': (MenuPage.inbox, 'Attach to a message'),
  'chat-attach-poll': (MenuPage.inbox, 'Make a poll'),
  'chat-attach-later': (MenuPage.inbox, 'Send later'),
  'chat-record': (MenuPage.inbox, 'Voice message'),
  'chat-find': (MenuPage.inbox, 'Search in a chat'),
  'inbox-starred': (MenuPage.inbox, 'Starred messages'),
  'inbox-status': (MenuPage.inbox, 'Set a status'),
  'board-card': (MenuPage.tasks, 'Open a task'),
  'board-new-task': (MenuPage.tasks, 'New task'),
  'board-approve': (MenuPage.tasks, 'Approve a task'),
  'board-return': (MenuPage.tasks, 'Return a task'),
  'board-snooze': (MenuPage.tasks, 'Snooze a task'),
  'board-customise': (MenuPage.tasks, 'Customise the board'),
  'todo-tick': (MenuPage.tasks, 'Tick a to-do'),
  'todo-send': (MenuPage.tasks, 'Send a to-do to someone'),
  'team-select-mode': (MenuPage.tasks, 'Select several tasks'),
  'visa-board-open': (MenuPage.tasks, 'Visa board'),
  'template-use': (MenuPage.tasks, 'Start a task from a template'),
  'header-new-week': (MenuPage.tracker, 'New week'),
  'tracker-day-off': (MenuPage.tracker, 'Mark a day off'),
  'tracker-leave': (MenuPage.tracker, 'Leave'),
  'applications-table-row': (MenuPage.applications, 'Open an application'),
  'applications-search': (MenuPage.applications, 'Search applications'),
  'applications-filters': (MenuPage.applications, 'Filter applications'),
  'applications-save-filter': (MenuPage.applications, 'Save a filter'),
  'applications-excel': (MenuPage.applications, 'Applications to Excel'),
  'applications-starred': (MenuPage.applications, 'Starred applications'),
  'students-table-row': (MenuPage.students, 'Open a student'),
  'students-search': (MenuPage.students, 'Search students'),
  'students-workload': (MenuPage.students, 'Workload'),
  'students-check': (MenuPage.students, 'Check data'),
  'student-note-add': (MenuPage.students, 'Add a note to a student'),
  'student-message': (MenuPage.students, 'Message a client'),
  'student-document-add': (MenuPage.students, 'Add a document'),
  'tables-item': (MenuPage.tables, 'Open a table'),
  'grid-filter': (MenuPage.tables, 'Filter a table'),
  'grid-group': (MenuPage.tables, 'Group a table'),
  'grid-sort': (MenuPage.tables, 'Sort a table'),
  'grid-open': (MenuPage.tables, 'Open a record'),
  'grid-view-save': (MenuPage.tables, 'Save a view'),
  'grid-view-board': (MenuPage.tables, 'Table as a board'),
  'grid-view-calendar': (MenuPage.tables, 'Table as a calendar'),
  'grid-comment-send': (MenuPage.tables, 'Comment on a record'),
  'grid-print': (MenuPage.tables, 'Print a table'),
  'tables-new': (MenuPage.tables, 'New table'),
  'revenue-add': (MenuPage.revenue, 'Add a payment'),
  'scan-photo': (MenuPage.revenue, 'Read payments from a picture'),
  'revenue-search': (MenuPage.revenue, 'Search payments'),
  'revenue-receipt': (MenuPage.revenue, 'Receipt'),
  'revenue-download': (MenuPage.revenue, 'Download payments'),
  'revenue-share': (MenuPage.revenue, 'Share the day'),
  'reports-period': (MenuPage.reports, 'Choose a period'),
  'reports-compare-menu': (MenuPage.reports, 'Compare'),
  'ai-ask-send': (MenuPage.reports, 'Ask about the figures'),
  'news-article': (MenuPage.news, 'Open an article'),
  'news-share': (MenuPage.news, 'Share an article'),
  'news-save': (MenuPage.news, 'Save an article'),
  'converter-start': (MenuPage.tools, 'Choose a converter tool'),
  'cost-send': (MenuPage.tools, 'Send costs to a client'),
  'template-copy': (MenuPage.tools, 'Copy a template'),
  'form-send': (MenuPage.tools, 'Send a form'),
  'link-send': (MenuPage.tools, 'Send a link'),
};

const _forms = <String, String>{
  'task': 'Task',
  'send-for-review': 'Send for review',
  'todo': 'To-do',
  'quick-todo': 'Quick to-do',
  'leave': 'Leave request',
  'week': 'New week',
  'office-form': 'Form in Tools',
  'template': 'Message template',
  'link': 'Link',
  'cost': 'Save costs',
  'table': 'New table',
  'follow-up': 'Follow-up',
  'poll': 'Poll',
};

/// "payment_add" and the like in words: "Payment add".
String _plain(String code) {
  final words = code.replaceAll(RegExp('[-_.]'), ' ').trim();
  return words.isEmpty
      ? code
      : '${words[0].toUpperCase()}${words.substring(1)}';
}

String formName(String code) => _forms[code] ?? _plain(code);

/// The name of a button or list, without the page's own name in front.
String featureName(String code) => mainFeatures[code]?.$2 ?? _plain(code);

/// A page by its code ([AppTab.name]); '' is somewhere unknown.
String pageName(String code) {
  for (final t in AppTab.values) {
    if (t.name == code) return t.label;
  }
  return code.isEmpty ? 'Elsewhere' : _plain(code);
}
