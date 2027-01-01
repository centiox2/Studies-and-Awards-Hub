part of 'app_insights_screen.dart';

/// Where people go from a page, and where they came from; and the forms
/// they open without saving.
class _Paths extends StatefulWidget {
  const _Paths(this.u);

  final UsageOverview u;

  @override
  State<_Paths> createState() => _PathsState();
}

class _PathsState extends State<_Paths> {
  String? _page;

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    final theme = Theme.of(context);
    final c = context.clarity;
    // The busiest first; it's the one shown until another is chosen.
    final through = <String, int>{};
    for (final m in u.moves) {
      through[m.from] = (through[m.from] ?? 0) + m.times;
      through[m.to] = (through[m.to] ?? 0) + m.times;
    }
    final pages = through.keys.toList()
      ..sort((a, b) => through[b]! - through[a]!);
    final page = pages.contains(_page) ? _page : pages.firstOrNull;
    // The five most, and the rest together.
    List<(String, String, int)> sides(
      Iterable<UsageMove> moves,
      String Function(UsageMove m) code,
    ) => [for (final m in moves.take(5)) (code(m), pageName(code(m)), m.times)];
    final forms = [
      for (final f in u.forms)
        if (f.opened > 0) f,
    ]..sort((a, b) => b.left - a.left);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppPanel(
          title: 'From page to page',
          subtitle: 'Choose a page, or press one at its sides',
          trailingWidget: page == null
              ? null
              : SizedBox(
                  width: 190,
                  child: AppSelect<String>(
                    key: const ValueKey('insights-path-page'),
                    isDense: true,
                    isExpanded: true,
                    value: page,
                    items: [
                      for (final p in pages)
                        DropdownMenuItem(value: p, child: Text(pageName(p))),
                    ],
                    onChanged: (p) => setState(() => _page = p),
                  ),
                ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Dt.s16, Dt.s20, Dt.s16, Dt.s20),
            child: page == null
                ? const PanelEmpty(
                    icon: Icons.route_outlined,
                    title: 'Nobody moved between pages yet',
                  )
                : Center(
                    child: ConstrainedBox(
                      // (Wider, the names and their headings drift apart.)
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Came from', style: microLabel(theme)),
                              Text('Went to', style: microLabel(theme)),
                            ],
                          ),
                          const SizedBox(height: Dt.s8),
                          FlowChart(
                            page: pageName(page),
                            icon: _pageIcon(page),
                            from: sides(
                              u.moves.where((m) => m.to == page),
                              (m) => m.from,
                            ),
                            to: sides(
                              u.moves.where((m) => m.from == page),
                              (m) => m.to,
                            ),
                            onPick: (p) => setState(() => _page = p),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: Dt.s16),
        AppPanel(
          key: const ValueKey('insights-forms'),
          title: 'Forms opened and saved',
          subtitle: 'The ones left unsaved most, first',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s8, Dt.s20, Dt.s16),
            child: forms.isEmpty
                ? const PanelEmpty(
                    icon: Icons.edit_note,
                    title: 'No forms opened in these days',
                  )
                : Column(
                    children: [
                      for (final f in forms)
                        RankRow(
                          name: formName(f.code),
                          says: '${(f.finishedShare * 100).round()}% saved',
                          share: f.finishedShare,
                          // (Too few to say anything: no colour.)
                          color: f.opened < 8
                              ? c.textMuted
                              : f.finishedShare < 0.6
                              ? c.tone(Tone.amber).solid
                              : c.tone(Tone.green).solid,
                          second:
                              '${count(f.left)} of ${count(f.opened)} closed '
                              'without saving · about '
                              '${spell((f.seconds / f.opened).round())} each',
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
