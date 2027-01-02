import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../models/staff.dart';
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'backup_service.dart';
import 'file_delivery.dart';
import 'opened_notes.dart';
import 'app_diagnostic_log.dart';
import 'plain_error.dart';

/// Saves [bytes] as [fileName] (save dialog on desktop, download on the
/// web) and reports the outcome in a snackbar. True when it was saved.
Future<bool> deliverFile(
  BuildContext context, {
  required String dialogTitle,
  required String fileName,
  required String extension,
  required Uint8List bytes,
}) async {
  try {
    final saved = await saveFileBytes(
      dialogTitle: dialogTitle,
      defaultName: fileName,
      extensions: [extension],
      bytes: bytes,
    );
    if (saved == null) return false;
    OpenedNotes.export(fileName, lines: OpenedNotes.lines(bytes));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved $saved')));
    }
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Couldn’t save the file. ${plainError('export', error)}',
          ),
        ),
      );
    }
    return false;
  }
}

/// Saves a full backup (.json) and records when, for the backup reminder.
///
/// Everything on this device (staff, weeks, numbers, notes, revenue,
/// applications, settings) and, for the admin online, everything that lives
/// only online too: daily reports with their history and comments,
/// departments, accounts (never their passwords) and the activity log.
Future<void> backupToFile(BuildContext context, WidgetRef ref) async {
  final service = ref.read(backupServiceProvider);
  final fileName = BackupService.fileName(DateTime.now());
  var json = service.plainJson();
  var online = false;
  if (ref.read(accountsEnabledProvider) && ref.read(isAdminProvider)) {
    try {
      final data = await ref.read(cloudSyncProvider.notifier).backupOnline();
      final doc = jsonDecode(json) as Map<String, Object?>;
      doc['online'] = data;
      json = const JsonEncoder.withIndent('  ').convert(doc);
      online = true;
    } catch (_) {
      // Offline: the device's data is still worth saving; say what's missing.
    }
  }
  // Encrypted (with the online part inside) before it's written anywhere.
  json = await service.seal(json);
  if (!context.mounted) return;
  final saved = await deliverFile(
    context,
    dialogTitle: 'Back up data',
    fileName: fileName,
    extension: 'json',
    // UTF-8: codeUnits would silently corrupt non-ASCII staff names.
    bytes: Uint8List.fromList(utf8.encode(json)),
  );
  if (saved) ref.read(lastBackupProvider.notifier).markNow();
  if (saved &&
      !online &&
      ref.read(accountsEnabledProvider) &&
      ref.read(isAdminProvider) &&
      context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Saved without daily reports and accounts: they need the internet. '
          'Back up again when online for a full copy.',
        ),
      ),
    );
  }
}

/// The online part of a backup file ([backupToFile]), if it has one.
Map<String, Object?>? onlinePartOf(String json) {
  try {
    final doc = jsonDecode(json);
    if (doc is Map && doc['online'] is Map) {
      return Map<String, Object?>.from(doc['online'] as Map);
    }
  } catch (e, s) {
    AppDiagnosticLog.noteHandled('backup_online_part', e, s);
  }
  return null;
}

/// Exports one week in the original spreadsheet layout (.xlsx).
Future<void> exportWeekToFile(
  BuildContext context,
  WidgetRef ref,
  Week week,
) async {
  final result = ref
      .read(exportServiceProvider)
      .exportWeek(
        week,
        revenue: ref.read(seesRevenueProvider)
            ? ref
                  .read(revenueRepositoryProvider)
                  .entriesBetween(week.startDate, week.endDate)
            : null,
        currency: ref.read(currencyProvider),
      );
  await deliverFile(
    context,
    dialogTitle: 'Export week to Excel',
    fileName:
        'weekly_clients_${DateFormat('yyyyMMdd').format(week.startDate)}.xlsx',
    extension: 'xlsx',
    bytes: result.bytes,
  );
}
