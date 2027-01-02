import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/account_services.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../../models/dates.dart';

/// Settings › Data › Nightly online backup (admins): when the online
/// database was last copied, and how the last nights went.
class OnlineBackupSection extends ConsumerWidget {
  const OnlineBackupSection({super.key});

  static String _when(DateTime t) {
    final now = DateTime.now();
    final time = Dates.time.format(t);
    if (DateUtils.isSameDay(t, now)) return 'today at $time';
    if (DateUtils.isSameDay(t, DateTime(now.year, now.month, now.day - 1))) {
      return 'yesterday at $time';
    }
    return '${Dates.longDay.format(t)} at $time';
  }

  static String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final asked = ref.watch(backupStatusProvider);
    final s = asked.value;
    final good = s?.lastGood;
    final Widget body;
    if (s == null) {
      body = asked.hasError && !asked.isLoading
          ? AppNote(
              title: 'Couldn’t load this',
              text: describeAccountError(asked.error!),
              tone: Tone.red,
              action: AppButton(
                'Try again',
                size: ButtonSize.small,
                onPressed: () => ref.invalidate(backupStatusProvider),
              ),
            )
          : const Skeleton(lines: 2);
    } else if (good == null) {
      body = const AppNote(
        key: ValueKey('online-backup-none'),
        title: 'No night noted yet',
        text: 'The first one shows here in the morning.',
      );
    } else {
      final about = [
        if (good.records != null)
          '${NumberFormat.decimalPattern().format(good.records)} records',
        if (good.tables != null) '${good.tables} tables',
        if (good.bytes != null) _size(good.bytes!),
      ].join(' · ');
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppNote(
            key: ValueKey(s.late ? 'online-backup-late' : 'online-backup-ok'),
            tone: s.late ? Tone.red : Tone.green,
            icon: s.late ? null : Icons.cloud_done_outlined,
            title: s.late
                ? 'Last night’s backup wasn’t made'
                : 'Backed up ${_when(good.at)}',
            text: s.late
                ? 'The last good one is from ${_when(good.at)}. Look at the '
                      'runs of the backup project on GitHub to see why.'
                : '$about. A trial restore matched it.',
          ),
          const SizedBox(height: Dt.s16),
          Text('Last nights', style: theme.textTheme.labelMedium),
          const SizedBox(height: Dt.s8),
          Wrap(
            spacing: Dt.s6,
            runSpacing: Dt.s6,
            children: [
              for (final r in s.runs)
                AppTag(
                  Dates.weekdayDay.format(r.at),
                  tone: r.ok ? Tone.green : Tone.red,
                  icon: r.ok ? AppIcons.chosen : AppIcons.close,
                ),
            ],
          ),
        ],
      );
    }
    return AppPanel(
      key: const ValueKey('online-backup-section'),
      title: 'Nightly online backup',
      icon: Icons.cloud_done_outlined,
      subtitle:
          'Every night the whole online database is copied, tried out and '
          'locked away.',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: body,
      ),
    );
  }
}
