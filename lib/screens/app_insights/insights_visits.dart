part of 'app_insights_screen.dart';

/// The latest visits, and each one step by step.
class _Visits extends ConsumerStatefulWidget {
  const _Visits();

  @override
  ConsumerState<_Visits> createState() => _VisitsState();
}

class _VisitsState extends ConsumerState<_Visits> {
  bool _problems = false;

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(usageVisitsProvider(_problems));
    final on = ref.watch(usageOverviewProvider.select((u) => u.value?.on));
    final all = asked.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppChip(
            'With a problem',
            key: const ValueKey('insights-with-problem'),
            selected: _problems,
            onTap: () => setState(() => _problems = !_problems),
          ),
        ),
        const SizedBox(height: Dt.s12),
        if (all == null)
          asked.hasError
              ? _Failed(
                  asked.error!,
                  () => ref.refresh(usageVisitsProvider(_problems).future),
                )
              : const _Loading()
        else if (all.isEmpty)
          on == false
              ? const _SwitchedOff()
              : ClarityCard(
                  child: EmptyMessage(
                    icon: Icons.route_outlined,
                    title: _problems ? 'No visits with a problem' : 'No visits',
                    text:
                        'Visits of the last 30 days are listed here, newest '
                        'first.',
                  ),
                )
        else
          AppRows(
            children: [
              for (final v in all)
                AppListRow(
                  key: ValueKey('insights-visit-${v.id}'),
                  leading: Icon(
                    v.platform == 'windows' || v.platform == 'web'
                        ? Icons.desktop_windows_outlined
                        : Icons.phone_android,
                    size: 20,
                    color: context.clarity.textMuted,
                  ),
                  title: v.route.isEmpty
                      ? 'A short look'
                      : '${v.route.map(pageName).join(' → ')}'
                            '${v.pages > v.route.length ? ' → …' : ''}',
                  second:
                      '${_visitTime(v)} · ${v.role} · '
                      '${_platformName(v.platform)} ${v.version}',
                  trailing: [
                    if (v.errors > 0)
                      AppTag(many(v.errors, 'problem'), tone: Tone.red),
                    Text(
                      spell(v.seconds),
                      style: Dt.tab(Theme.of(context).textTheme.bodySmall!),
                    ),
                  ],
                  onTap: () => showAppWindow<void>(
                    context: context,
                    width: WindowWidth.large,
                    builder: (_) => _VisitWindow(v),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

String _visitTime(UsageVisit v) =>
    '${DateFormat('EEE d MMM').format(v.started)}, about ${hourName(v.started.hour)}';

/// A step in words.
String stepWords(UsageStep s) => switch (s.kind) {
  StepKind.page => 'Opened ${pageName(s.name)}',
  StepKind.tap => 'Pressed “${featureName(s.name)}”',
  StepKind.open => switch (s.name) {
    'menu' => 'A menu opened',
    'sheet' => 'A sheet came up',
    'page' => 'A page opened over it',
    _ => 'A window opened',
  },
  StepKind.close => switch (s.name) {
    'menu' => 'The menu closed',
    'sheet' => 'The sheet went away',
    'page' => 'Back to the page before',
    _ => 'The window closed',
  },
  StepKind.form => 'Form opened: ${formName(s.name)}',
  StepKind.done => 'Form saved: ${formName(s.name)}',
  StepKind.error => 'Was shown that something didn’t work',
  StepKind.crash => 'An error in the app',
  StepKind.slow => 'The app stood still for ${s.name} s',
  StepKind.away => 'Left the app alone',
  StepKind.back => 'Came back',
};

IconData _stepIcon(UsageStep s) => switch (s.kind) {
  StepKind.page => _pageIcon(s.name),
  StepKind.tap => Icons.touch_app_outlined,
  StepKind.open => Icons.open_in_new,
  StepKind.close => Icons.close,
  StepKind.form => Icons.edit_note,
  StepKind.done => Icons.check,
  StepKind.error || StepKind.crash => Icons.error_outline,
  StepKind.slow => Icons.hourglass_bottom,
  StepKind.away => Icons.pause,
  StepKind.back => Icons.play_arrow_outlined,
};

Tone _stepTone(UsageStep s) => switch (s.kind) {
  StepKind.error || StepKind.crash => Tone.red,
  StepKind.slow => Tone.amber,
  StepKind.done => Tone.green,
  _ => Tone.neutral,
};

/// "0:05", "12:40", "1:02:03" since the visit began.
String _clock(int s) {
  String two(int n) => '$n'.padLeft(2, '0');
  final h = s ~/ 3600, m = s ~/ 60 % 60;
  return h > 0 ? '$h:${two(m)}:${two(s % 60)}' : '$m:${two(s % 60)}';
}

/// A visit played back: where they were and what they did, a step at a time
/// (not a film: only what the steps say), with every step under it.
class _VisitWindow extends ConsumerStatefulWidget {
  const _VisitWindow(this.visit);

  final UsageVisit visit;

  @override
  ConsumerState<_VisitWindow> createState() => _VisitWindowState();
}

class _VisitWindowState extends ConsumerState<_VisitWindow>
    with SingleTickerProviderStateMixin {
  static const _each = Duration(milliseconds: 900);

  /// Moves to the next step each time it has run.
  late final _beat = AnimationController(vsync: this, duration: _each)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
  int _at = 0;
  int _length = 0;
  final _list = ScrollController();

  @override
  void dispose() {
    _beat.dispose();
    _list.dispose();
    super.dispose();
  }

  bool get _playing => _beat.isAnimating;

  void _next() {
    if (_at >= _length - 1) {
      setState(_beat.reset);
      return;
    }
    _go(_at + 1, playing: true);
  }

  void _go(int i, {bool playing = false}) {
    setState(() => _at = i.clamp(0, math.max(0, _length - 1)));
    playing ? _beat.forward(from: 0) : _beat.reset();
    // The step stays in view.
    if (!_list.hasClients) return;
    final row = _rowHeight(context);
    final want = (row * _at - _list.position.viewportDimension / 2 + row / 2)
        .clamp(0.0, _list.position.maxScrollExtent);
    final time = Motion.of(context, Motion.medium);
    time == Duration.zero
        ? _list.jumpTo(want)
        : _list.animateTo(want, duration: time, curve: Motion.curve);
  }

  void _play() {
    if (_playing) {
      setState(_beat.reset);
    } else {
      _go(_at >= _length - 1 ? 0 : _at, playing: true);
    }
  }

  static double _rowHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(38);

  @override
  Widget build(BuildContext context) {
    final v = widget.visit;
    final asked = ref.watch(usageStepsProvider(v.id));
    final steps = asked.value;
    _length = steps?.length ?? 0;
    return AppWindow(
      key: const ValueKey('visit-window'),
      title: 'A visit, step by step',
      width: WindowWidth.large,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_visitTime(v)} · ${v.role} · ${_platformName(v.platform)} '
            '${v.version} · ${spell(v.seconds)}',
          ),
          const SizedBox(height: Dt.s16),
          if (steps == null)
            asked.hasError
                ? _Failed(
                    asked.error!,
                    () => ref.refresh(usageStepsProvider(v.id).future),
                  )
                : const Skeleton(lines: 8)
          else if (steps.isEmpty)
            const PanelEmpty(
              icon: Icons.route_outlined,
              title: 'The steps are no longer kept',
            )
          else
            ..._player(context, steps),
        ],
      ),
    );
  }

  List<Widget> _player(BuildContext context, List<UsageStep> steps) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final at = _at.clamp(0, steps.length - 1);
    final step = steps[at];
    final page = steps
        .take(at + 1)
        .lastWhere(
          (s) => s.kind == StepKind.page,
          orElse: () => const UsageStep(0, StepKind.page, ''),
        )
        .name;
    final row = _rowHeight(context);
    final tone = c.tone(_stepTone(step));
    return [
      // Where they are, and what they just did.
      Container(
        padding: const EdgeInsets.all(Dt.s20),
        decoration: BoxDecoration(
          color: c.track,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: Column(
          children: [
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              child: Row(
                key: ValueKey(page),
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(_pageIcon(page), size: 22, color: c.textMuted),
                  const SizedBox(width: Dt.s8),
                  Flexible(
                    child: Text(
                      pageName(page),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Dt.s12),
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              child: Container(
                key: ValueKey('visit-step-$at'),
                padding: const EdgeInsets.symmetric(
                  horizontal: Dt.s12,
                  vertical: Dt.s8,
                ),
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border.all(color: c.border),
                  borderRadius: BorderRadius.circular(Dt.rPill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_stepIcon(step), size: 16, color: tone.solid),
                    const SizedBox(width: Dt.s8),
                    Flexible(
                      child: Text(
                        stepWords(step),
                        key: const ValueKey('visit-now'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: Dt.s8),
      Row(
        children: [
          AppIconButton(
            Icons.skip_previous,
            key: const ValueKey('visit-prev'),
            name: 'Step back',
            onPressed: at == 0 ? null : () => _go(at - 1),
          ),
          AppIconButton(
            _playing ? Icons.pause : Icons.play_arrow,
            key: const ValueKey('visit-play'),
            name: _playing ? 'Pause' : 'Play',
            onPressed: steps.length < 2 ? null : _play,
          ),
          AppIconButton(
            Icons.skip_next,
            key: const ValueKey('visit-next'),
            name: 'Step on',
            onPressed: at >= steps.length - 1 ? null : () => _go(at + 1),
          ),
          Expanded(
            child: steps.length < 2
                ? const SizedBox.shrink()
                : Slider(
                    key: const ValueKey('visit-slider'),
                    max: steps.length - 1,
                    divisions: steps.length - 1,
                    value: at.toDouble(),
                    semanticFormatterCallback: (i) =>
                        stepWords(steps[i.round()]),
                    onChanged: (i) => _go(i.round()),
                  ),
          ),
          Text(
            '${at + 1} of ${steps.length}',
            style: Dt.tab(theme.textTheme.bodySmall!),
          ),
        ],
      ),
      const SizedBox(height: Dt.s8),
      SizedBox(
        height: math.min(
          row * steps.length,
          // As much as the window has room for.
          math.max(300, MediaQuery.sizeOf(context).height - 460),
        ),
        child: ListView.builder(
          key: const ValueKey('visit-steps-list'),
          controller: _list,
          itemExtent: row,
          itemCount: steps.length,
          itemBuilder: (context, i) {
            final s = steps[i];
            final now = i == at;
            return InkWell(
              key: ValueKey('visit-step-row-$i'),
              borderRadius: BorderRadius.circular(Dt.rInner),
              onTap: () => _go(i),
              child: AnimatedContainer(
                duration: Motion.of(context, Motion.fast),
                padding: const EdgeInsets.symmetric(horizontal: Dt.s8),
                decoration: BoxDecoration(
                  color: now ? c.selectedBg : c.selectedBg.withValues(alpha: 0),
                  borderRadius: BorderRadius.circular(Dt.rInner),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: MediaQuery.textScalerOf(context).scale(54),
                      child: Text(
                        _clock(s.seconds),
                        maxLines: 1,
                        style: Dt.tab(theme.textTheme.bodySmall!)
                            .copyWith(color: c.textMuted),
                      ),
                    ),
                    Icon(
                      _stepIcon(s),
                      size: 16,
                      color: _stepTone(s) == Tone.neutral
                          ? c.textMuted
                          : c.tone(_stepTone(s)).solid,
                    ),
                    const SizedBox(width: Dt.s12),
                    Expanded(
                      child: Text(
                        stepWords(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // (A page is a heading among its steps.)
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.text,
                          fontWeight: s.kind == StepKind.page
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ];
  }
}
