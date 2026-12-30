import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/daily_report.dart' show ReportFile, TaskRecordRef;
import '../../services/app_links.dart';
import '../../services/daily_reports_service.dart' show dailyReportsProvider;
import '../../services/grid_tables.dart' show gridTablesProvider;
import '../../services/grid_view_config.dart' show GridWords;
import '../../services/task_records.dart';
import '../../state/app_state.dart';
import '../inbox/share_things.dart' show paymentCard;
import '../open_link.dart' show openAppLink;
import '../revenue/payment_links.dart' show paymentLabel, pickPayment;
import 'chat/chat_shared_card.dart' show showPaymentCard;
import 'report_editor.dart' show reportSnack;
import 'task_files.dart' show TaskFilesState;
import 'task_records.dart' show NewTaskRecords;

/// What a checklist's steps can be about, and how to find, name and open
/// each. What isn't given isn't offered.
class ChecklistLinks {
  const ChecklistLinks({
    this.pickPayment,
    this.paymentName,
    this.openPayment,
    this.pickRecord,
    this.recordName,
    this.openRecord,
    this.addFiles,
    this.fileName,
    this.openFile,
  });

  /// A payment's id; null: this person doesn't see transactions.
  final Future<int?> Function(BuildContext context, Set<int> chosen)?
  pickPayment;

  /// How a payment reads ("KSh 1,500 · 12 Mar · Mary W"); null for those
  /// who don't see transactions, or when it isn't on this device.
  final String? Function(int id)? paymentName;
  final void Function(BuildContext context, int id)? openPayment;

  /// A record of the Tables page.
  final Future<TaskRecordRef?> Function(
    BuildContext context,
    List<TaskRecordRef> chosen,
  )?
  pickRecord;

  /// Its name; null: it's in a table that isn't open to this person, or no
  /// longer with the task.
  final String? Function(TaskRecordRef record)? recordName;
  final void Function(BuildContext context, TaskRecordRef record)? openRecord;

  /// Attaches files to the task, for a step (a task that is saved).
  final Future<List<int>> Function()? addFiles;

  /// Null: it was removed from the task.
  final String? Function(int id)? fileName;
  final void Function(int id)? openFile;

  /// There's something to put on a step.
  bool get any => pickPayment != null || pickRecord != null || addFiles != null;
}

/// The links for a checklist, for whoever is signed in here. [reference]:
/// the task's students, to start a payment search with. [task]: the saved
/// task it's of, whose records and [files] the steps can be about.
ChecklistLinks checklistLinks(
  WidgetRef ref, {
  String reference = '',
  int? task,
  GlobalKey<TaskFilesState>? files,
}) {
  final sees = ref.watch(seesTransactionsProvider);
  final tables = ref.watch(gridTablesProvider).value?.isNotEmpty ?? false;
  final records = task == null
      ? null
      : ref.watch(taskRecordsProvider(task)).value;
  final names = <TaskRecordRef, String>{
    for (final t in records?.tables ?? const <TaskRecordTable>[])
      for (final r in t.data.rows)
        TaskRecordRef(table: t.id, rec: r.rec): const GridWords().name(
          t.data,
          r,
        ),
  };
  final service = ref.read(dailyReportsProvider);
  return ChecklistLinks(
    pickPayment: !sees
        ? null
        : (context, chosen) async => (await pickPayment(
            context,
            chosen: chosen,
            reference: reference,
          ))?.id,
    paymentName: !sees
        ? null
        : (id) => switch (ref.read(revenueRepositoryProvider).entry(id)) {
            final e? => paymentLabel(e, ref.read(currencyProvider)),
            null => null,
          },
    openPayment: !sees
        ? null
        : (context, id) {
            final e = ref.read(revenueRepositoryProvider).entry(id);
            if (e != null) showPaymentCard(context, paymentCard(e));
          },
    pickRecord: !tables
        ? null
        : (context, chosen) async {
            final messenger = ScaffoldMessenger.maybeOf(context);
            final now = await NewTaskRecords.pick(context, chosen);
            final picked = now?.last;
            if (picked == null || task == null || names.containsKey(picked)) {
              return picked;
            }
            // One of the task's records too: that is where its name and
            // fields show.
            try {
              await ref
                  .read(taskRecordsProvider(task).notifier)
                  .link(picked.table, picked.rec);
              return picked;
            } catch (e) {
              if (messenger != null && messenger.mounted) {
                reportSnack(messenger, describeTaskRecordError(e));
              }
              return null;
            }
          },
    recordName: (r) => names[r] ?? (r.name.isEmpty ? null : r.name),
    openRecord: (context, r) =>
        openAppLink(context, ref, AppLink.table(r.table, r.rec)),
    addFiles: task == null || files == null
        ? null
        : () async => [
            for (final f
                in await files.currentState?.attach() ?? const <ReportFile>[])
              f.id,
          ],
    fileName: task == null
        ? null
        : (id) =>
              files?.currentState?.nameOf(id) ??
              service
                  .cachedFiles(task)
                  ?.where((f) => f.id == id)
                  .firstOrNull
                  ?.name,
    openFile: files == null ? null : (id) => files.currentState?.show(id),
  );
}
