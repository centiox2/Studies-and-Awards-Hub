import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/app_links.dart';
import '../../services/client_file.dart' show ClientStep;
import '../../services/home_jobs.dart';
import '../../services/students_service.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../open_link.dart';
import '../students/students_screen.dart' show showStudentDetails;
import 'home_rows.dart';

/// What a client at this step waits for. Null: their visa was refused.
String _waits(ClientStep? step) => switch (step) {
  null => 'Visa refused',
  ClientStep.enquiry => 'Application to send',
  ClientStep.applied => 'Waiting for an offer',
  ClientStep.offer => 'Fees to pay',
  ClientStep.fees => 'Waiting for the COE or CAS',
  ClientStep.coe => 'Visa to lodge',
  ClientStep.lodged => 'Waiting for the visa',
  ClientStep.decision => 'Visa decided, to depart',
  ClientStep.departed => 'Departed',
};

String _since(DateTime d) =>
    DateFormat(d.year == DateTime.now().year ? 'd MMM' : 'd MMM y').format(d);

/// Shows a list; what was pressed in it opens on its own page.
Future<void> _look(BuildContext context, WidgetRef ref, Widget window) async {
  final link = await showAppWindow<AppLink>(
    context: context,
    builder: (_) => window,
  );
  if (link != null && context.mounted) await openAppLink(context, ref, link);
}

/// How many clients wait at each step, from enquiry to departure. A press
/// shows who, the longest waiting first.
class HomeClientsCard extends ConsumerWidget {
  const HomeClientsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final counted = ref.watch(homeClientsProvider).value;
    if (counted == null) return const SizedBox.shrink();
    final rows = <(ClientStep?, int)>[
      for (final MapEntry(:key, :value) in counted.steps.entries) (key, value),
      if (counted.refused > 0) (null, counted.refused),
    ];
    final most = rows.fold(1, (m, r) => r.$2 > m ? r.$2 : m);
    return AppPanel(
      key: const ValueKey('home-clients-steps'),
      title: 'Clients by step',
      compactHeader: true,
      trailing: counted.total == 0 ? null : '${counted.total} on their way',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Dt.s12, Dt.s8, Dt.s12, Dt.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (counted.scopes.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(Dt.s8, 0, Dt.s8, Dt.s8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AppSegments<ClientScope>(
                    options: [
                      for (final s in counted.scopes)
                        (s, s.label, ValueKey('home-scope-${s.name}')),
                    ],
                    selected: ref.watch(homeScopeProvider) ?? counted.scope,
                    onChanged: ref.read(homeScopeProvider.notifier).choose,
                  ),
                ),
              ),
            if (rows.isEmpty)
              const InlineEmpty(
                'No client is on the way at the moment.',
                icon: Icons.route_outlined,
              ),
            for (final (step, n) in rows)
              _StepRow(
                key: ValueKey('home-step-${step?.name ?? 'refused'}'),
                name: _waits(step),
                count: n,
                share: n / most,
                color: step == null ? c.negativeFg : c.seriesExisting,
                onTap: () =>
                    _look(context, ref, _WaitingWindow(counted.scope, step)),
              ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    super.key,
    required this.name,
    required this.count,
    required this.share,
    required this.color,
    required this.onTap,
  });

  final String name;
  final int count;
  final double share;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final words = Theme.of(context).textTheme.bodyMedium!;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.all(Dt.s8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(name, style: words)),
                    const SizedBox(width: Dt.s12),
                    Text(
                      '$count',
                      style: Dt.tab(words)
                          .copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: Dt.s6),
                GrowIn(
                  axis: Axis.horizontal,
                  child: FilledBar(share: share, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What waits in the tables for the person's department.
class HomeWorkCard extends ConsumerWidget {
  const HomeWorkCard({super.key});

  static const _icons = {
    'welcome': Icons.waving_hand_outlined,
    'referrals': Icons.group_add_outlined,
    'checks': Icons.fact_check_outlined,
    'issues': Icons.report_problem_outlined,
    'audits': Icons.rule_outlined,
    'maturing': Icons.event_outlined,
    'returns': Icons.keyboard_return,
    'refunds': Icons.currency_exchange,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(homeWorkProvider).value ?? const <HomeJob>[];
    final waiting = [
      for (final j in jobs)
        if (j.count > 0) j,
    ];
    return AppPanel(
      key: const ValueKey('home-work'),
      title: 'Waiting in the tables',
      compactHeader: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Dt.s12, Dt.s8, Dt.s12, Dt.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (waiting.isEmpty)
              const InlineEmpty(
                'Nothing waits in your department’s tables.',
                icon: Icons.check,
              ),
            for (final j in waiting)
              HomeRow(
                key: ValueKey('home-work-${j.key}'),
                icon: _icons[j.key] ?? Icons.table_chart_outlined,
                title: j.title,
                titleLines: 2,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: Dt.s8),
                  child: Text(
                    '${j.count}',
                    style: Dt.tab(Theme.of(context).textTheme.bodyMedium!)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                onTap: () => _look(context, ref, _WorkWindow(j)),
              ),
          ],
        ),
      ),
    );
  }
}

/// A list read while its window opens.
class _ListWindow<T> extends StatefulWidget {
  const _ListWindow({
    super.key,
    required this.title,
    required this.read,
    required this.most,
    required this.row,
  });

  final String title;
  final Future<List<T>> Function() read;

  /// The server sends no more than this.
  final int most;
  final Widget Function(T) row;

  @override
  State<_ListWindow<T>> createState() => _ListWindowState<T>();
}

class _ListWindowState<T> extends State<_ListWindow<T>> {
  late Future<List<T>> _asked = widget.read();

  @override
  Widget build(BuildContext context) => AppWindow(
    title: widget.title,
    cancel: 'Close',
    child: FutureBuilder<List<T>>(
      future: _asked,
      builder: (context, got) {
        final all = got.data;
        if (got.hasError) {
          return LoadFailed(
            describeStudentsError(got.error!),
            onRetry: () async {
              setState(() => _asked = widget.read());
              try {
                await _asked;
              } catch (_) {
                // (Said above.)
              }
            },
          );
        }
        if (all == null) return const Skeleton(lines: 6);
        if (all.isEmpty) {
          return const PanelEmpty(
            icon: Icons.check,
            title: 'Nobody waits here any more',
            message: 'Home counts again every few minutes.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppRows(children: [for (final x in all) widget.row(x)]),
            if (all.length >= widget.most) ...[
              const SizedBox(height: Dt.s12),
              Text(
                'The first ${widget.most} are shown.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        );
      },
    ),
  );
}

class _WaitingWindow extends ConsumerWidget {
  const _WaitingWindow(this.scope, this.step);

  final ClientScope scope;
  final ClientStep? step;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _ListWindow(
    key: const ValueKey('home-waiting'),
    title: _waits(step),
    read: () => ref.read(homeJobsProvider).waiting(scope, step),
    most: 200,
    row: (w) => AppListRow(
      key: ValueKey('home-waiting-${w.rec}'),
      title: w.name,
      second: [
        if (w.country.isNotEmpty) w.country,
        if (w.contact.isNotEmpty) w.contact,
      ].join(' · '),
      trailing: [
        if (w.since case final day?)
          Text(
            'since ${_since(day)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
      onTap: () {
        final data = ref.read(studentsCacheProvider);
        final student = w.student
            ? data?.students.where((s) => s.id == w.rec).firstOrNull
            : null;
        // (Over the list, to go on with the next one.)
        if (student != null) {
          showStudentDetails(context, student, data!);
          return;
        }
        Navigator.of(context).pop(
          w.student
              ? AppLink(LinkKind.student, w.rec)
              : AppLink.record(w.table, w.rec),
        );
      },
    ),
  );
}

class _WorkWindow extends ConsumerWidget {
  const _WorkWindow(this.job);

  final HomeJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _ListWindow(
    key: const ValueKey('home-work-list'),
    title: job.title,
    read: () => ref.read(homeJobsProvider).records(job.key),
    most: 100,
    row: (r) => AppListRow(
      key: ValueKey('home-work-${r.table}-${r.rec}'),
      title: r.name.isEmpty ? 'No name' : r.name,
      second: [
        r.tableName,
        for (final (column, type, text) in r.cells)
          switch (type) {
            'date' || 'datetime' => switch (DateTime.tryParse(text)) {
              final d? => '$column ${_since(d.toLocal())}',
              null => text,
            },
            'checkbox' => '',
            _ => text,
          },
      ].where((t) => t.isNotEmpty).join(' · '),
      onTap: () => Navigator.of(context).pop(AppLink.record(r.table, r.rec)),
    ),
  );
}
