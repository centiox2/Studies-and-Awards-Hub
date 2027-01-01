import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/airtable_sync_service.dart';
import '../../services/students_service.dart' show describeStudentsError;
import '../../widgets/panels.dart';
import '../../widgets/parts/logo_loading.dart';

/// Settings › Airtable (admins): the sync's health in one place: when
/// Applications and Student tracker were last read, any problem, and how
/// many of this month's Airtable API calls (shared by both) are used.
class AirtableSection extends ConsumerStatefulWidget {
  const AirtableSection({super.key});

  @override
  ConsumerState<AirtableSection> createState() => _AirtableSectionState();
}

class _AirtableSectionState extends ConsumerState<AirtableSection> {
  bool _busy = false;

  static String _when(DateTime? t) =>
      t == null ? 'not yet' : DateFormat('d MMM, h:mm a').format(t);

  Future<void> _readAll({required bool fromTables}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final r = await ref.read(airtableSyncProvider).syncNow(full: true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            r.error != null
                ? describeAirtableError(r.error!)
                : r.skipped != null
                ? 'A sync is already running. Try again in a minute.'
                : fromTables
                ? 'Asked for. Both tables are read in full within a few '
                      'minutes.'
                : 'Read all ${r.total} applications (${r.calls} calls)'
                      '${r.nothingChanged ? ' — no changes' : ''}.',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(describeAirtableError(e))));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(airtableStatusProvider);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    final async = ref.watch(airtableStatusProvider);
    final s = async.value;
    Widget health(
      String what,
      String key, {
      required bool failing,
      required DateTime? ok,
      required DateTime? full,
      required String extra,
      bool own = false,
      String? error,
      DateTime? errorAt,
    }) => Container(
      key: ValueKey('airtable-health-$key'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border.all(
          color: failing ? theme.colorScheme.error : theme.colorScheme.outline,
        ),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                failing ? Icons.error_outline : Icons.check_circle_outline,
                size: 18,
                color: failing
                    ? theme.colorScheme.error
                    : context.clarity.positiveFg,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(what, style: theme.textTheme.titleSmall)),
              Text(failing ? 'Failing' : 'Working', style: muted),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (own)
                'From the app’s own table'
              else ...[
                'Last good read: ${_when(ok)}',
                'Last full read: ${_when(full)}',
              ],
              if (extra.isNotEmpty) extra,
            ].join(' · '),
            style: muted,
          ),
          if (failing && error != null) ...[
            const SizedBox(height: 4),
            Text(
              'Last try (${_when(errorAt)}): $error',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );

    return AppPanel(
      title: 'Airtable',
      icon: Icons.sync_alt,
      trailing: s == null
          ? null
          : !s.enabled
          ? 'Off'
          : s.failing || (s.students?.failing ?? false)
          ? 'Failing'
          : '${_n(s.callsThisMonth)} of ${_n(s.limit)} calls',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s != null && s.fromTables
                  ? 'Applications and Students are filled from the app’s own '
                        'tables, so what changes on Tables shows in them '
                        'within a minute. While Airtable is still in charge '
                        'of a table, it’s read every 5 minutes, 8 am to 7 pm, '
                        'Monday to Saturday, and in full every night. Tables '
                        'and trackers share the workspace’s ${_n(s.limit)} '
                        'API calls a month; at ${_n(s.stopAt)} reading waits '
                        'for next month.'
                  : 'Applications and Students both read from Airtable: '
                        'what changed every 5 minutes, 8 am to 7 pm, Monday to '
                        'Saturday. Applications is read in full every night at 2 am, '
                        'Students early every Monday. '
                        'They share the workspace’s ${_n(s?.limit ?? 100000)} API calls '
                        'a month; above ${_n(s?.slowAt ?? 70000)} Applications reads '
                        'once an hour, and above ${_n(s?.stopAt ?? 85000)} it waits for '
                        'next month (the CSV upload still works).',
              style: muted,
            ),
            const SizedBox(height: 12),
            if (async.isLoading && !async.hasError && s == null)
              const Align(
                alignment: Alignment.centerLeft,
                child: LogoLoading(size: 18),
              )
            else if (s == null)
              Text(
                'Can’t check right now — it needs the internet.',
                style: muted,
              )
            else if (!s.enabled)
              Text('The Airtable sync is switched off.', style: muted)
            else ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  key: const ValueKey('airtable-usage'),
                  value: (s.callsThisMonth / s.limit).clamp(0, 1).toDouble(),
                  minHeight: 8,
                  color: s.paused
                      ? theme.colorScheme.error
                      : s.slowedDown
                      ? Colors.orange
                      : null,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${s.callsThisMonth} of ${s.limit} API calls used this month'
                '${s.paused
                    ? ' — paused until the 1st'
                    : s.slowedDown
                    ? ' — reading once an hour'
                    : ''}.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              health(
                'Applications',
                'applications',
                failing: s.failing,
                ok: s.lastOkAt,
                full: s.lastFullAt,
                extra: '',
                own: s.ownTable,
                error: s.lastError == null
                    ? null
                    : describeAirtableError(s.lastError!),
                errorAt: s.lastErrorAt,
              ),
              if (s.students case final st?)
                health(
                  'Students',
                  'students',
                  failing: st.failing,
                  ok: st.lastOkAt,
                  full: st.lastFullAt,
                  extra:
                      '${st.count} ${st.count == 1 ? 'student' : 'students'}',
                  own: st.ownTable,
                  error: st.lastError == null
                      ? null
                      : describeStudentsError(st.lastError!),
                  errorAt: st.lastErrorAt,
                ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('airtable-read-all'),
                  onPressed: _busy
                      ? null
                      : () => _readAll(fromTables: s.fromTables),
                  icon: _busy
                      ? const LogoLoading(size: 14)
                      : const Icon(Icons.cloud_download_outlined, size: 16),
                  label: const Text('Read everything now'),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Also picks up records deleted in Airtable (normally caught '
                'at night). Uses about one call per 100 records.',
                style: muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 100000 as "100,000".
String _n(int n) => NumberFormat.decimalPattern('en').format(n);
