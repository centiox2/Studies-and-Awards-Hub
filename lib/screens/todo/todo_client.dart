import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/students_service.dart';
import '../../services/todo_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../applications/applications_screen.dart' show showApplicationDetails;
import '../students/students_screen.dart' show showStudentDetails;
import '../../l10n/words.dart';

/// A to-do's link to a student in Student tracker: `student:<id>`.
String studentClientKey(String studentId) => 'student:$studentId';

/// The Student tracker id a to-do is linked to, if it is.
String? studentIdOf(TodoItem t) {
  final k = t.clientKey;
  return k != null && k.startsWith('student:') ? k.substring(8) : null;
}

/// Opens what a to-do is linked to: the student's details or the
/// application's.
Future<void> openTodoClient(
  BuildContext context,
  WidgetRef ref,
  TodoItem t,
) async {
  final messenger = ScaffoldMessenger.of(context);
  void gone(String where) => messenger.showSnackBar(
    SnackBar(content: Text('${t.clientName ?? 'It'} isn’t in $where now.')),
  );

  final studentId = studentIdOf(t);
  if (studentId == null) {
    final app = ref
        .read(applicationRepositoryProvider)
        .all()
        .where((a) => a.key == t.clientKey)
        .firstOrNull;
    if (app == null) return gone('Applications');
    showApplicationDetails(context, ref, app);
    return;
  }

  if (!ref.read(availableAppTabsProvider).contains(AppTab.students)) {
    messenger.showSnackBar(
      const SnackBar(content: TrText('You don’t have the Students page.')),
    );
    return;
  }
  final service = ref.read(studentsProvider);
  var data = ref.read(studentsCacheProvider);
  if (data == null) {
    try {
      data = await service.read();
      ref.read(studentsCacheProvider.notifier).put(data);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: TrText('Couldn’t open Students. Check the internet.'),
        ),
      );
      return;
    }
  }
  var student = data.students.where((s) => s.id == studentId).firstOrNull;
  if (student == null) {
    // The list kept may be older than this student, or without the finished
    // ones: look again before saying it's gone.
    try {
      data = await service.read(withFinished: true);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: TrText('Couldn’t open Students. Check the internet.'),
        ),
      );
      return;
    }
    student = data.students.where((s) => s.id == studentId).firstOrNull;
    if (student == null) return gone('Students');
  }
  if (!context.mounted) return;
  await showStudentDetails(context, student, data);
}
