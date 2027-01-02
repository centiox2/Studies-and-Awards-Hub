part of 'app_insights_screen.dart';

/// Every page, every feature that was used, and what nobody touched.
class _Use extends StatefulWidget {
  const _Use(this.u);

  final UsageOverview u;

  @override
  State<_Use> createState() => _UseState();
}

class _UseState extends State<_Use> {
  /// The page whose features are shown (null: all).
  String? _page;
  bool _all = false;

  static const _few = 12;

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    final pages = [
      for (final p in u.pages)
        if (p.uses > 0 || p.seconds > 0) p,
    ];
    final withFeatures = {
      for (final f in u.features)
        if (f.uses > 0) f.page,
    };
    final page = withFeatures.contains(_page) ? _page : null;
    final features = [
      for (final f in u.features)
        if (f.uses > 0 && (page == null || f.page == page)) f,
    ];
    final shown = _all ? features : features.take(_few).toList();
    final untouched = <String, List<String>>{};
    for (final (p, name) in u.untouched) {
      untouched.putIfAbsent(p, () => []).add(name);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppPanel(
          title: 'Pages',
          subtitle: 'By the time spent on them',
          trailing: many(pages.length, 'page'),
          child: Padding(
            padding: _inPanel,
            child: pages.isEmpty
                ? const PanelEmpty(
                    icon: Icons.hourglass_empty,
                    title: 'Nothing in these days',
                  )
                : ShareTable(
                    name: 'Page',
                    heads: _pageHeads,
                    changes: u.comparable,
                    rows: _pageRows(pages),
                  ),
          ),
        ),
        const SizedBox(height: Dt.s16),
        AppPanel(
          title: 'Features',
          subtitle: 'Buttons and lists, by how often they were pressed',
          trailingWidget: SizedBox(
            width: 190,
            child: AppSelect<String?>(
              key: const ValueKey('insights-page'),
              isDense: true,
              isExpanded: true,
              value: page,
              items: [
                DropdownMenuItem(value: null, child: Text(tr('Every page'))),
                for (final p in withFeatures)
                  DropdownMenuItem(value: p, child: Text(pageName(p))),
              ],
              onChanged: (p) => setState(() {
                _page = p;
                _all = false;
              }),
            ),
          ),
          child: Padding(
            padding: _inPanel,
            child: features.isEmpty
                ? const PanelEmpty(
                    icon: Icons.touch_app_outlined,
                    title: 'Nothing pressed in these days',
                  )
                : Column(
                    children: [
                      ShareTable(
                        name: 'Feature',
                        heads: _featureHeads,
                        changes: u.comparable,
                        rows: _featureRows(shown),
                      ),
                      if (features.length > _few)
                        Padding(
                          padding: const EdgeInsets.only(top: Dt.s8),
                          child: AppButton(
                            _all ? 'Show fewer' : 'Show all ${features.length}',
                            key: const ValueKey('insights-more'),
                            kind: ButtonKind.quiet,
                            onPressed: () => setState(() => _all = !_all),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: Dt.s16),
        AppPanel(
          key: const ValueKey('insights-untouched'),
          title: 'Not used in these days',
          subtitle:
              'Of the ${mainFeatures.length} main features. Hard to find, '
              'or not needed?',
          trailing: '${u.untouched.length}',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Dt.s20, Dt.s16, Dt.s20, Dt.s20),
            child: untouched.isEmpty
                ? const PanelEmpty(
                    icon: Icons.check,
                    title: 'Everything was used',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, e) in untouched.entries.indexed) ...[
                        if (i > 0) const SizedBox(height: Dt.s16),
                        GroupHeading(e.key, count: e.value.length),
                        const SizedBox(height: Dt.s8),
                        Wrap(
                          spacing: Dt.s6,
                          runSpacing: Dt.s6,
                          children: [for (final n in e.value) AppTag(n)],
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
