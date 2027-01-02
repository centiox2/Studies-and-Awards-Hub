import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/account_services.dart' show describeAccountError;
import '../../services/app_info.dart';
import '../../services/insights_service.dart';
import '../../services/security_insights.dart';
import '../../services/usage/feature_names.dart';
import '../../services/usage/worth_a_look.dart';
import '../../state/app_state.dart';
import '../../state/usage_state.dart';
import '../../widgets/app_select.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/section_tabs.dart';
import '../daily_reports/report_editor.dart' show reportSnack;
import '../settings/activity_log.dart' show auditPeopleProvider;
import '../settings/hand_over_window.dart';
import '../settings/settings_index.dart' show settingPlaces;
import 'insight_charts.dart';
import 'trend_chart.dart';
import '../../models/dates.dart';

part 'insights_devices.dart';
part 'insights_overview.dart';
part 'insights_paths.dart';
part 'insights_problems.dart';
part 'insights_security.dart';
part 'insights_use.dart';
part 'insights_visits.dart';

/// The parts of Insights and security.
enum InsightsView {
  overview('Overview'),
  use('Pages and features'),
  paths('Paths'),
  visits('Visits'),
  problems('Errors'),
  devices('Devices'),
  security('Security'),
  notes('Notes');

  const InsightsView(this.label);
  final String label;

  /// Whether the days, the role and the device apply.
  bool get filtered => index < problems.index;
}

final insightsViewProvider =
    NotifierProvider<InsightsViewNotifier, InsightsView>(
      InsightsViewNotifier.new,
    );

class InsightsViewNotifier extends Notifier<InsightsView> {
  @override
  InsightsView build() => InsightsView.overview;

  void open(InsightsView view) => state = view;
}

/// Insights and security (docs/app-insights.md): which parts of the app are
/// used, how people move through it, what goes wrong, the devices it runs on,
/// how safe things are, and what the team would like better. Admins only.
class AppInsightsScreen extends ConsumerWidget {
  const AppInsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(insightsViewProvider);
    final pad = clarityHPad(context);
    final open = ref.watch(
      appProblemsProvider.select(
        (p) => p.value?.where((x) => !x.fixed && !x.ended).length ?? 0,
      ),
    );
    final notes = ref.watch(
      teamNotesProvider.select((n) => n.value?.where((x) => !x.done).length),
    );
    final alerts = ref.watch(unseenAlertsProvider).value ?? 0;
    Widget centred(Widget child) => Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, SectionTabs.top, pad, Dt.s12),
          child: centred(
            UnderlineTabs<InsightsView>(
              key: const ValueKey('insights-view'),
              tabs: [for (final v in InsightsView.values) (v, tr(v.label))],
              badges: {
                if (open > 0) InsightsView.problems: ('$open', true),
                if (alerts > 0) InsightsView.security: ('$alerts', true),
                if ((notes ?? 0) > 0) InsightsView.notes: ('$notes', true),
              },
              selected: view,
              onChanged: ref.read(insightsViewProvider.notifier).open,
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(usageVisitsProvider);
              ref.invalidate(teamNotesProvider);
              ref.invalidate(appProblemsProvider);
              ref.invalidate(usageOverviewProvider);
              ref.invalidate(usageMoreProvider);
              ref.invalidate(appDevicesProvider);
              ref.invalidate(safetyProvider);
              ref.invalidate(unseenAlertsProvider);
              ref.invalidate(weekSummariesProvider);
              try {
                await ref.read(usageOverviewProvider.future);
              } catch (_) {} // Said on the page.
            },
            child: RiseSwitcher(
              child: ListView(
                key: PageStorageKey('insights-${view.name}'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(pad, Dt.s4, pad, Dt.s32),
                children: [
                  if (view.filtered) ...[
                    centred(const _Filters()),
                    const SizedBox(height: Dt.s16),
                  ],
                  centred(switch (view) {
                    InsightsView.overview => const _Counted(_Overview.new),
                    InsightsView.use => const _Counted(_Use.new),
                    InsightsView.paths => const _Counted(_Paths.new),
                    InsightsView.problems => const _Problems(),
                    InsightsView.visits => const _Visits(),
                    InsightsView.devices => const _Devices(),
                    InsightsView.security => const _Security(),
                    InsightsView.notes => const _Notes(),
                  }),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _platformName(String p) => switch (p) {
  'windows' || 'Windows' => 'Windows',
  'android' || 'Android' => 'Android',
  'ios' || 'iOS' => 'iPhone',
  'web' || 'Web' => 'Browser',
  'macos' || 'macOS' => 'Mac',
  'linux' || 'Linux' => 'Linux',
  _ => p,
};

/// Which days, and whose.
class _Filters extends ConsumerWidget {
  const _Filters();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(insightsFilterProvider);
    final set = ref.read(insightsFilterProvider.notifier);
    final u = ref.watch(usageOverviewProvider).value;
    // (What's chosen stays in the list, also while that is read again.)
    final roles = {...?u?.roles, ?f.role}.toList()..sort();
    final platforms = {...?u?.platforms, ?f.platform}.toList()..sort();
    final visits = ref.watch(insightsViewProvider) == InsightsView.visits;
    final now = ref.watch(usageMoreProvider).value?.now ?? 0;
    final theme = Theme.of(context);
    // Both beside each other, on a phone too.
    final choice = math.min(
      170.0,
      (MediaQuery.sizeOf(context).width - 2 * Dt.s16 - Dt.s12) / 2,
    );
    return Wrap(
      spacing: Dt.s12,
      runSpacing: Dt.s8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!visits)
          AppSegments<int>(
            options: const [
              (7, '7 days', ValueKey('insights-7')),
              (30, '30 days', ValueKey('insights-30')),
              (90, '90 days', ValueKey('insights-90')),
            ],
            selected: f.days,
            onChanged: set.days,
          ),
        SizedBox(
          width: choice,
          child: AppSelect<String?>(
            key: const ValueKey('insights-role'),
            isDense: true,
            isExpanded: true,
            value: f.role,
            items: [
              DropdownMenuItem(value: null, child: Text(tr('Everyone'))),
              for (final r in roles) DropdownMenuItem(value: r, child: Text(r)),
            ],
            onChanged: set.role,
          ),
        ),
        SizedBox(
          width: choice,
          child: AppSelect<String?>(
            key: const ValueKey('insights-platform'),
            isDense: true,
            isExpanded: true,
            value: f.platform,
            items: [
              DropdownMenuItem(value: null, child: Text(tr('All devices'))),
              for (final p in platforms)
                DropdownMenuItem(value: p, child: Text(_platformName(p))),
            ],
            onChanged: set.platform,
          ),
        ),
        if (now > 0)
          Row(
            key: const ValueKey('insights-now'),
            mainAxisSize: MainAxisSize.min,
            children: [
              MeaningDot(context.clarity.tone(Tone.green).solid, size: 8),
              const SizedBox(width: Dt.s8),
              Flexible(
                child: Text(
                  '${many(now, 'person', 'people')} in the app now',
                  style: theme.textTheme.labelMedium,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// A part drawn from the overview: loading, failed, not switched on, nothing
/// yet, or the part itself.
class _Counted extends ConsumerWidget {
  const _Counted(this.child);

  final Widget Function(UsageOverview u) child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asked = ref.watch(usageOverviewProvider);
    final u = asked.value;
    if (u == null) {
      return asked.hasError
          ? _Failed(
              asked.error!,
              () => ref.refresh(usageOverviewProvider.future),
            )
          : const _Loading();
    }
    if (!u.hasData && u.earlier.every((d) => d.opens == 0)) {
      return u.on ? _NothingYet(u) : const _SwitchedOff();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child(u),
        const SizedBox(height: Dt.s20),
        _Recording(u),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Skeleton(lines: 3),
      SizedBox(height: Dt.s24),
      Skeleton(lines: 8),
    ],
  );
}

class _Failed extends StatelessWidget {
  const _Failed(this.error, this.again);

  final Object error;
  final Future<void> Function() again;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Dt.s32),
    child: LoadFailed(
      describeAccountError(error),
      centered: true,
      onRetry: again,
    ),
  );
}

/// Not counting: what it would count, and the switch.
class _SwitchedOff extends ConsumerWidget {
  const _SwitchedOff();

  @override
  Widget build(BuildContext context, WidgetRef ref) => ClarityCard(
    child: EmptyMessage(
      key: const ValueKey('insights-off'),
      icon: Icons.insights_outlined,
      title: 'The app’s use isn’t counted yet',
      text:
          'Switch it on to see which pages and features are used, the ways '
          'people take, and forms they give up on. Errors are kept either way.',
      actions: [
        AppButton(
          'Switch it on',
          key: const ValueKey('insights-switch-on'),
          kind: ButtonKind.main,
          onPressed: () => _switchOn(context, ref),
        ),
      ],
    ),
  );
}

class _NothingYet extends StatelessWidget {
  const _NothingYet(this.u);

  final UsageOverview u;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const ClarityCard(
        child: EmptyMessage(
          key: ValueKey('insights-nothing'),
          icon: Icons.hourglass_empty,
          title: 'Nothing here yet',
          text:
              'It counts from the next time someone opens the app, and '
              'shows a few minutes later. With a role or device chosen, '
              'there may be nothing from them.',
        ),
      ),
      const SizedBox(height: Dt.s20),
      _Recording(u),
    ],
  );
}

/// Since when it counts, and the way to stop.
class _Recording extends ConsumerWidget {
  const _Recording(this.u);

  final UsageOverview u;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = u.onSince;
    return AppNote(
      key: const ValueKey('insights-recording'),
      tone: Tone.neutral,
      icon: on == null ? Icons.pause_circle_outline : Icons.visibility_outlined,
      title: on == null
          ? 'Counting is switched off'
          : 'Counting since ${Dates.dayLongMonthYear.format(on)}'
                '${u.changedBy.isEmpty ? '' : ', switched on by ${u.changedBy}'}',
      text:
          'Roles, never names; a role fewer than three people have is '
          '“Other”. Nothing anyone typed. Steps are deleted after 30 days, '
          'daily totals after two years.',
      action: AppButton(
        on == null ? 'Switch it on' : 'Stop counting',
        key: const ValueKey('insights-switch'),
        kind: ButtonKind.quiet,
        size: ButtonSize.small,
        onPressed: () =>
            on == null ? _switchOn(context, ref) : _switch(context, ref, false),
      ),
    );
  }
}

Future<void> _switchOn(BuildContext context, WidgetRef ref) async {
  final sure = await showAppWindow<bool>(
    context: context,
    builder: (_) => const _SwitchOnWindow(),
  );
  if (sure == true && context.mounted) await _switch(context, ref, true);
}

Future<void> _switch(BuildContext context, WidgetRef ref, bool on) async {
  final messenger = ScaffoldMessenger.of(context);
  final watch = ref.read(usageWatchProvider.notifier);
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    await ref.read(insightsServiceProvider).switchOn(on);
    watch.set(on);
    container.invalidate(usageOverviewProvider);
    reportSnack(
      messenger,
      on
          ? 'Counting from now on, as people open the app'
          : 'Stopped. What was counted stays.',
    );
  } catch (e) {
    reportSnack(messenger, describeAccountError(e));
  }
}

class _SwitchOnWindow extends StatelessWidget {
  const _SwitchOnWindow();

  @override
  Widget build(BuildContext context) {
    Widget line(IconData icon, String title, String text) => Padding(
      padding: const EdgeInsets.only(bottom: Dt.s16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: context.clarity.textMuted),
          const SizedBox(width: Dt.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TrText(title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: Dt.s2),
                TrText(text),
              ],
            ),
          ),
        ],
      ),
    );
    return AppWindow(
      key: const ValueKey('insights-on-window'),
      title: 'Count how the app is used?',
      main: AppButton(
        'Switch it on',
        key: const ValueKey('insights-on-sure'),
        kind: ButtonKind.main,
        onPressed: () => Navigator.of(context).pop(true),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          line(
            Icons.check,
            'What is counted',
            'Pages opened and for how long, buttons pressed, the order of '
                'both, and forms opened and saved.',
          ),
          line(
            Icons.block,
            'What isn’t',
            'Names, clients, amounts, or anything typed. There are no '
                'pictures or video of the screen.',
          ),
          line(
            Icons.groups_outlined,
            'Tell the team first',
            'They see it in Settings, but it’s fair to say so yourself. '
                'Kenya’s Data Protection Act may ask for more: check before '
                'you switch it on.',
          ),
        ],
      ),
    );
  }
}
