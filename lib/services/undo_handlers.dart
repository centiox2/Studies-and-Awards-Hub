import '../state/app_state.dart';
import '../state/mobile_navigation.dart' show availableAppTabsProvider;
import 'change_history.dart';
import 'student_undo.dart';
import 'todo_service.dart';

/// Teaches Recent changes how to take back each kind of change. Called once
/// at start-up (and by tests).
void registerUndoHandlers() {
  // Money: only while the person may still change payments (an admin who
  // can edit, with the Money page), as on the Money page itself.
  for (final kind in const ['money.add', 'money.edit', 'money.delete']) {
    ChangeHistory.register(kind, (ref, data) async {
      if (!ref.read(availableAppTabsProvider).contains(AppTab.revenue) ||
          !ref.read(isAdminProvider) ||
          !ref.read(canEditProvider)) {
        return UndoOutcome.notAllowed;
      }
      return ref.read(appActionsProvider).undoRevenue(kind, data);
    });
  }
  // Clients: a status or step day goes back (the server checks the
  // person may still change students).
  ChangeHistory.register('client.update', undoStudentChange);
  // To-dos: deleted or cleared ones come back.
  for (final kind in const ['todo.remove', 'todo.archive']) {
    ChangeHistory.register(
      kind,
      (ref, data) async =>
          ref.read(todoListProvider.notifier).undoRemoval(kind, data),
    );
  }
}
