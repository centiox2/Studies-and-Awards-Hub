part of 'app_insights_screen.dart';

/// What a problem is, in words.
String problemTitle(AppProblem p) {
  if (p.ended) return 'The app closed without being closed';
  if (p.frozen) {
    final page = p.message.split(' ').last;
    return 'The app stood still on ${pageName(page)}';
  }
  // ("TypeError: null check · while building TaskDetail")
  return p.message.replaceAll(' · ', ', ');
}

String _problemWhy(AppProblem p) => switch (p.source) {
  'ended' =>
    'A crash, the app being ended while it was frozen, or the computer '
        'losing power: they look the same from here.',
  'frozen' => 'Nothing moved for three seconds or more.',
  'startupError' => 'While the app was opening.',
  'handled' => 'They were shown that something didn’t work.',
  'flutterError' => 'While a part of the screen was being drawn.',
  _ => 'Nothing in the app expected it.',
};

String _whenSeen(DateTime at) {
  final now = DateTime.now();
  final day = DateUtils.dateOnly(at);
  final time = DateFormat('h:mm a').format(at).toLowerCase();
  if (day == DateUtils.dateOnly(now)) return 'today at $time';
  if (day == DateUtils.dateOnly(now).subtract(const Duration(days: 1))) {
    return 'yesterday at $time';
  }
  return DateFormat('d MMM').format(at);
}

class _Problems extends ConsumerStatefulWidget {
  const _Problems();

  @override
  ConsumerState<_Problems> createState() => _ProblemsState();
}

class _ProblemsState extends ConsumerState<_Problems> {
  bool _fixed = false;

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(appProblemsProvider);
    final all = asked.value;
    if (all == null) {
      return asked.hasError
          ? _Failed(asked.error!, () => ref.refresh(appProblemsProvider.future))
          : const _Loading();
    }
    final fixed = all.where((p) => p.fixed).length;
    final shown = [
      for (final p in all)
        if (p.fixed == _fixed) p,
    ]..sort(_order);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppSegments<bool>(
            options: [
              (
                false,
                'Open (${all.length - fixed})',
                const ValueKey('insights-open'),
              ),
              (true, 'Fixed ($fixed)', const ValueKey('insights-fixed')),
            ],
            selected: _fixed,
            onChanged: (v) => setState(() => _fixed = v),
          ),
        ),
        const SizedBox(height: Dt.s16),
        if (shown.isEmpty)
          ClarityCard(
            child: EmptyMessage(
              icon: Icons.check,
              title: _fixed ? 'None marked as fixed' : 'No open problems',
              text: _fixed
                  ? 'Open a problem and press Mark as fixed. You’re told if '
                        'it comes back in a newer version.'
                  : 'Errors on any device are sent here by themselves, and '
                        'go after 30 days without happening again.',
            ),
          )
        else
          AppRows(
            children: [
              for (final p in shown)
                AppListRow(
                  key: ValueKey('insights-problem-${p.group}'),
                  leading: Icon(
                    p.ended
                        ? Icons.power_settings_new
                        : p.frozen
                        ? Icons.hourglass_bottom
                        : Icons.error_outline,
                    size: 20,
                    color: p.fixed
                        ? context.clarity.textMuted
                        : context.clarity
                              .tone(p.ended || p.frozen ? Tone.amber : Tone.red)
                              .solid,
                  ),
                  title: problemTitle(p),
                  second: [
                    'Last ${_whenSeen(p.last)}',
                    if (p.versions.isNotEmpty) 'version ${p.versions.first}',
                    p.platforms.map(_platformName).join(', '),
                  ].join(' · '),
                  trailing: [
                    if (p.back) const AppTag('Back', tone: Tone.red),
                    StatusWord(
                      many(p.people, 'person', 'people'),
                      tone: p.people > 2 ? Tone.red : Tone.neutral,
                    ),
                    Text(
                      many(p.count, 'time'),
                      style: Dt.tab(Theme.of(context).textTheme.bodySmall!),
                    ),
                  ],
                  onTap: () => showAppWindow<void>(
                    context: context,
                    width: WindowWidth.large,
                    builder: (_) => _ProblemWindow(p),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  /// Back first, then errors over stand-stills, then the most people.
  static int _order(AppProblem a, AppProblem b) {
    int rank(AppProblem p) => p.back
        ? 0
        : p.ended
        ? 3
        : p.frozen
        ? 2
        : 1;
    final by = rank(a) - rank(b);
    if (by != 0) return by;
    final people = b.people - a.people;
    return people != 0 ? people : b.last.compareTo(a.last);
  }
}

class _ProblemWindow extends ConsumerStatefulWidget {
  const _ProblemWindow(this.problem);

  final AppProblem problem;

  @override
  ConsumerState<_ProblemWindow> createState() => _ProblemWindowState();
}

class _ProblemWindowState extends ConsumerState<_ProblemWindow> {
  bool _busy = false;
  String? _error;

  AppProblem get p => widget.problem;

  Future<void> _mark() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(insightsServiceProvider).setFixed(p.group, !p.fixed);
      container.invalidate(appProblemsProvider);
      if (!mounted) return;
      Navigator.of(context).pop();
      reportSnack(
        messenger,
        p.fixed
            ? 'Open again'
            : 'Marked as fixed. You’re told if it comes back.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeAccountError(e);
      });
    }
  }

  String get _asText => [
    p.message,
    '${many(p.count, 'time')}, ${many(p.people, 'person', 'people')}'
        ' · versions ${p.versions.join(', ')} · ${p.platforms.join(', ')}',
    if (p.stack.trim().isNotEmpty) ...['', p.stack.trimRight()],
    if (p.context.trim().isNotEmpty) ...[
      '',
      'What led to it:',
      p.context.trimRight(),
    ],
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    Widget fact(String name, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Dt.s4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(96),
            child: TrText(name, style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(color: c.text),
            ),
          ),
        ],
      ),
    );
    Widget code(String key, String title, String text) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: Dt.s16),
        GroupHeading(title),
        const SizedBox(height: Dt.s8),
        Container(
          key: ValueKey(key),
          padding: const EdgeInsets.all(Dt.s12),
          constraints: const BoxConstraints(maxHeight: 260),
          decoration: BoxDecoration(
            color: c.track,
            borderRadius: BorderRadius.circular(Dt.rSm),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              text.trimRight(),
              style: Dt.mono(
                context,
                size: theme.textTheme.bodySmall?.fontSize,
                color: c.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
    return AppWindow(
      key: const ValueKey('problem-window'),
      title: problemTitle(p),
      width: WindowWidth.large,
      cancel: 'Close',
      main: AppButton(
        p.fixed ? 'Open again' : 'Mark as fixed',
        key: const ValueKey('problem-fixed'),
        kind: ButtonKind.main,
        working: _busy,
        onPressed: _busy ? null : _mark,
      ),
      extra: AppButton(
        'Copy',
        key: const ValueKey('problem-copy'),
        kind: ButtonKind.quiet,
        icon: Icons.copy_outlined,
        onPressed: () async {
          final messenger = ScaffoldMessenger.of(context);
          await Clipboard.setData(ClipboardData(text: _asText));
          reportSnack(messenger, 'Problem copied');
        },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TrText(_problemWhy(p)),
          const SizedBox(height: Dt.s12),
          if (p.back) ...[
            AppNote(
              tone: Tone.red,
              icon: Icons.replay,
              title: 'It’s back',
              text:
                  'Marked as fixed in version ${p.fixedVersion}, and seen '
                  'again in ${p.versions.firstOrNull ?? 'a newer one'}.',
            ),
            const SizedBox(height: Dt.s12),
          ] else if (p.fixedAt case final at?) ...[
            AppNote(
              tone: Tone.green,
              icon: Icons.check,
              title:
                  'Fixed since ${DateFormat('d MMMM').format(at)}'
                  '${p.fixedBy.isEmpty ? '' : ', by ${p.fixedBy}'}',
            ),
            const SizedBox(height: Dt.s12),
          ],
          fact('How often', many(p.count, 'time')),
          fact(
            'Who met it',
            p.who.length > 6
                ? '${p.who.take(6).join(', ')} and ${p.who.length - 6} more'
                : p.who.join(', '),
          ),
          fact('First', _whenSeen(p.first)),
          fact('Last', _whenSeen(p.last)),
          fact('Versions', p.versions.join(', ')),
          fact('Devices', p.platforms.map(_platformName).join(', ')),
          if (_error != null) ...[
            const SizedBox(height: Dt.s8),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ],
          if (p.context.trim().isNotEmpty)
            code('problem-context', 'What led to it', p.context),
          if (p.stack.trim().isNotEmpty)
            code('problem-stack', 'Where in the code', p.stack),
        ],
      ),
    );
  }
}

/// What people wrote could be better.
class _Notes extends ConsumerWidget {
  const _Notes();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asked = ref.watch(teamNotesProvider);
    final all = asked.value;
    if (all == null) {
      return asked.hasError
          ? _Failed(asked.error!, () => ref.refresh(teamNotesProvider.future))
          : const _Loading();
    }
    if (all.isEmpty) {
      return const ClarityCard(
        child: EmptyMessage(
          icon: Icons.lightbulb_outline,
          title: 'No notes yet',
          text:
              'Anyone can write one: press your name in the menu, then '
              '“What could be better?”. You see who wrote it and on which page.',
        ),
      );
    }
    Widget group(String title, List<TeamNote> notes) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupHeading(title, count: notes.length),
        const SizedBox(height: Dt.s8),
        AppRows(children: [for (final n in notes) _NoteRow(n)]),
      ],
    );
    final open = [
      for (final n in all)
        if (!n.done) n,
    ];
    final done = [
      for (final n in all)
        if (n.done) n,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (open.isNotEmpty) group('To look at', open),
        if (open.isNotEmpty && done.isNotEmpty) const SizedBox(height: Dt.s24),
        if (done.isNotEmpty) group('Done', done),
      ],
    );
  }
}

class _NoteRow extends ConsumerStatefulWidget {
  const _NoteRow(this.note);

  final TeamNote note;

  @override
  ConsumerState<_NoteRow> createState() => _NoteRowState();
}

class _NoteRowState extends ConsumerState<_NoteRow> {
  bool _busy = false;

  Future<void> _done() async {
    final n = widget.note;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(insightsServiceProvider).setDone(n.id, !n.done);
      if (mounted) ref.invalidate(teamNotesProvider);
    } catch (e) {
      reportSnack(messenger, describeAccountError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final n = widget.note;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Dt.s16, Dt.s12, Dt.s12, Dt.s12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PersonFace(n.who, size: 32),
          const SizedBox(width: Dt.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  n.body,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: n.done ? c.textMuted : c.text,
                  ),
                ),
                const SizedBox(height: Dt.s4),
                Text(
                  [
                    n.who,
                    if (n.page.isNotEmpty) 'on ${pageName(n.page)}',
                    _whenSeen(n.at),
                    if (n.platform.isNotEmpty) _platformName(n.platform),
                    if (n.version.isNotEmpty) 'version ${n.version}',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Dt.s8),
          AppButton(
            n.done ? 'Open again' : 'Done',
            key: ValueKey('insights-note-${n.id}'),
            kind: n.done ? ButtonKind.quiet : ButtonKind.second,
            size: ButtonSize.small,
            working: _busy,
            onPressed: _busy ? null : _done,
          ),
        ],
      ),
    );
  }
}
