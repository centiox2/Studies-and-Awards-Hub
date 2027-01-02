import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../widgets/app_select.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';

/// Settings › Help › Design system (admins): opens the gallery.
class DesignSystemSection extends StatelessWidget {
  const DesignSystemSection({super.key});

  @override
  Widget build(BuildContext context) => AppPanel(
    title: 'Design system',
    subtitle:
        'Every colour, size and part the app is built from, in light and '
        'dark, for a mouse and for a finger.',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: AppButton(
          'Open the gallery',
          key: const ValueKey('open-design-gallery'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DesignGallery()),
          ),
        ),
      ),
    ),
  );
}

/// The design system itself: the real parts, live, so what's agreed and
/// what's built can be compared. Made-up names only.
class DesignGallery extends StatefulWidget {
  const DesignGallery({super.key});

  @override
  State<DesignGallery> createState() => _DesignGalleryState();
}

class _DesignGalleryState extends State<DesignGallery> {
  bool? _dark;
  bool? _touch;

  static const _sections = <(String, String, Widget)>[
    (
      'Colours',
      'One accent. A tint is kept for what needs a person.',
      _Colours(),
    ),
    ('Text', 'Geist, in three weights. Never in capitals.', _TextStyles()),
    ('Corners and spacing', 'Smaller things, smaller corners.', _Shapes()),
    ('Icons', 'One icon for each meaning, outlined.', _Icons()),
    (
      'Buttons',
      'How strong a button looks says how much it matters. One main button '
          'on a page.',
      _Buttons(),
    ),
    (
      'Tabs, switches and chips',
      'Tabs change what you look at, a switch how, a chip which.',
      _Choices(),
    ),
    ('Fields', 'The label stays above the field.', _Fields()),
    (
      'Tags and status',
      'In lists the usual states are a dot and a word.',
      _Tags(),
    ),
    ('People', 'The colour follows the person.', _People()),
    ('Cards and figures', 'A card holds one subject.', _Cards()),
    ('Lists', 'Pressing a row opens it.', _Lists()),
    ('Windows and messages', 'As loud as the need, no louder.', _Messages()),
    ('Empty and loading', 'What would be here, and what to do.', _Empty()),
  ];

  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context);
    final dark = _dark ?? outer.brightness == Brightness.dark;
    final touch = _touch ?? AppSizes.of(outer).isTouch;
    return Theme(
      data: buildAppTheme(
        dark ? Brightness.dark : Brightness.light,
        touch: touch,
      ),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final pad = clarityHPad(context);
          return Scaffold(
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad - 8, 12, pad, 12),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AppIconButton(
                          AppIcons.back,
                          name: 'Back',
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        Semantics(
                          header: true,
                          child: Text(
                            'Design system',
                            style: theme.textTheme.headlineMedium,
                          ),
                        ),
                        AppSegments<bool>(
                          options: const [
                            (false, 'Light', ValueKey('gallery-light')),
                            (true, 'Dark', ValueKey('gallery-dark')),
                          ],
                          selected: dark,
                          onChanged: (v) => setState(() => _dark = v),
                        ),
                        AppSegments<bool>(
                          options: const [
                            (false, 'Mouse', ValueKey('gallery-mouse')),
                            (true, 'Finger', ValueKey('gallery-finger')),
                          ],
                          selected: touch,
                          onChanged: (v) => setState(() => _touch = v),
                        ),
                      ],
                    ),
                  ),
                  const Divider(),
                  Expanded(
                    child: ListView.builder(
                      key: const ValueKey('design-gallery'),
                      padding: EdgeInsets.fromLTRB(pad, 24, pad, 48),
                      itemCount: _sections.length,
                      itemBuilder: (context, i) {
                        final (title, rule, child) = _sections[i];
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1100),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 48),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Semantics(
                                    header: true,
                                    child: Text(
                                      title,
                                      style: theme.textTheme.titleLarge,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    rule,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: context.clarity.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  child,
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Things side by side, wrapping.
class _Row extends StatelessWidget {
  const _Row(this.children, {this.gap = 12, this.top = false});

  final List<Widget> children;
  final double gap;

  /// Lined up at the top instead of the middle.
  final bool top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Wrap(
      spacing: gap,
      runSpacing: 12,
      crossAxisAlignment: top
          ? WrapCrossAlignment.start
          : WrapCrossAlignment.center,
      children: children,
    ),
  );
}

/// A small name over a few examples.
class _Name extends StatelessWidget {
  const _Name(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: microLabel(Theme.of(context))),
  );
}

class _Colours extends StatelessWidget {
  const _Colours();

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    Widget swatches(String name, List<(String, Color)> colours) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Name(name),
        _Row([
          for (final (label, colour) in colours)
            SizedBox(
              width: 100,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: colour,
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      border: Border.all(color: c.border),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
        ], top: true),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        swatches('Surfaces', [
          ('Page', c.bg),
          ('Menu', c.chrome),
          ('Card', c.surface),
          ('Floating', c.surfaceRaised),
          ('Card, pointed at', c.fill),
          ('Chosen', c.selectedBg),
        ]),
        swatches('Lines', [
          ('Between rows', c.borderSubtle),
          ('Card', c.border),
          ('Button', c.borderStrong),
          ('Field', c.control),
        ]),
        swatches('Words and the accent', [
          ('Main words', c.text),
          ('Second', c.textSecondary),
          ('Quiet', c.textMuted),
          ('Icons only', c.faint),
          ('Accent', c.accent),
          ('Delete', c.danger),
        ]),
        swatches('Data', [
          ('New', c.seriesNew),
          ('Existing', c.seriesExisting),
          ('Money', c.seriesThird),
          ('Fourth', c.seriesFourth),
        ]),
      ],
    );
  }
}

class _TextStyles extends StatelessWidget {
  const _TextStyles();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.clarity;
    return AppRows(
      children: [
        for (final (name, style) in [
          ('Sign-in', t.headlineLarge!),
          ('Figure', Dt.tab(t.displaySmall!)),
          ('Page title', t.headlineMedium!),
          ('Window title', t.titleLarge!),
          ('Card title', t.titleMedium!),
          ('Words', t.bodyMedium!),
          ('Strong words', t.titleSmall!),
          ('Label, button', t.labelMedium!),
          ('Second line', t.bodySmall!),
          ('Small heading', t.labelSmall!.copyWith(color: c.textMuted)),
          ('Smallest', AppText.smallest.copyWith(color: c.textMuted)),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${style.fontSize!.round()} / '
                  '${(style.fontSize! * style.height!).round()}',
                  style: Dt.tab(t.bodySmall!),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Shapes extends StatelessWidget {
  const _Shapes();

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Row([
          for (final (name, r) in [
            ('Tags', Dt.rTag),
            ('Small buttons', Dt.rInner),
            ('Buttons, fields', Dt.rSm),
            ('Cards, menus', Dt.rMd),
            ('Windows', Dt.rLg),
          ])
            SizedBox(
              width: 112,
              child: Column(
                children: [
                  Container(
                    width: 72,
                    height: 56,
                    decoration: BoxDecoration(
                      color: c.surface,
                      border: Border.all(color: c.control),
                      borderRadius: BorderRadius.circular(r),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(name, textAlign: TextAlign.center, style: small),
                  Text('${r.round()}', style: small),
                ],
              ),
            ),
        ]),
        _Row([
          for (final s in [
            Dt.s2,
            Dt.s4,
            Dt.s6,
            Dt.s8,
            Dt.s12,
            Dt.s16,
            Dt.s20,
            Dt.s24,
            Dt.s32,
            Dt.s48,
          ])
            Column(
              children: [
                Container(width: s, height: 24, color: c.accent),
                const SizedBox(height: 6),
                Text('${s.round()}', style: small),
              ],
            ),
        ], gap: 20),
      ],
    );
  }
}

class _Icons extends StatelessWidget {
  const _Icons();

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 16,
    children: [
      for (final (icon, name) in AppIcons.all)
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(13) > 18 ? 140 : 104,
          child: Column(
            children: [
              Icon(icon, size: 20, color: context.clarity.textSecondary),
              const SizedBox(height: 6),
              Text(
                name,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
    ],
  );
}

class _Buttons extends StatefulWidget {
  const _Buttons();

  @override
  State<_Buttons> createState() => _ButtonsState();
}

class _ButtonsState extends State<_Buttons> {
  bool _filter = true;
  bool _working = false;

  void _none() {}

  Future<void> _work() async {
    setState(() => _working = true);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted) setState(() => _working = false);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Row([
        AppButton(
          'New task',
          kind: ButtonKind.main,
          icon: AppIcons.add,
          onPressed: _none,
        ),
        AppButton('Export', icon: AppIcons.download, onPressed: _none),
        AppButton('Clear filters', kind: ButtonKind.quiet, onPressed: _none),
        AppButton(
          'Delete',
          kind: ButtonKind.delete,
          icon: AppIcons.delete,
          onPressed: _none,
        ),
        AppButton(
          'Delete task',
          kind: ButtonKind.deleteForGood,
          onPressed: _none,
        ),
      ]),
      _Row([
        AppButton('Small', size: ButtonSize.small, onPressed: _none),
        AppButton('Regular', onPressed: _none),
        AppButton('Large', size: ButtonSize.large, onPressed: _none),
        AppButton('Send', shortcut: 'Ctrl ↵', onPressed: _none),
        AppButton('This week', opensList: true, onPressed: _none),
        AppButton(
          'Save changes',
          key: const ValueKey('gallery-work'),
          kind: ButtonKind.main,
          working: _working,
          onPressed: _work,
        ),
        const AppButton(
          'Approve',
          onPressed: null,
          whyOff: 'Only the department head can approve',
        ),
      ]),
      _Row([
        AppIconButton(AppIcons.search, name: 'Search', onPressed: _none),
        AppIconButton(
          AppIcons.filter,
          name: 'Filter',
          on: _filter,
          onPressed: () => setState(() => _filter = !_filter),
        ),
        AppIconButton(
          AppIcons.notifications,
          name: 'Notifications',
          count: 3,
          onPressed: _none,
        ),
        AppIconButton(
          AppIcons.close,
          name: 'Close',
          small: true,
          onPressed: _none,
        ),
        FloatingAction('New task', onPressed: _none),
      ]),
    ],
  );
}

class _Choices extends StatefulWidget {
  const _Choices();

  @override
  State<_Choices> createState() => _ChoicesState();
}

class _ChoicesState extends State<_Choices> {
  int _tab = 0;
  int _view = 1;
  final _chips = {'Mine', 'Due: this week'};
  bool _passport = true;
  bool _bank = false;
  bool _step = true;
  bool _sound = true;

  void _flip(String chip) => setState(
    () => _chips.contains(chip) ? _chips.remove(chip) : _chips.add(chip),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      UnderlineTabs<int>(
        tabs: const [
          (0, 'My week'),
          (1, 'To-do'),
          (2, 'Team'),
          (3, 'Insights'),
        ],
        selected: _tab,
        badges: const {1: ('4', false)},
        onChanged: (v) => setState(() => _tab = v),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: AppSegments<int>(
          options: const [
            (0, 'Day', null),
            (1, 'Week', null),
            (2, 'Month', null),
          ],
          selected: _view,
          onChanged: (v) => setState(() => _view = v),
        ),
      ),
      const SizedBox(height: 16),
      _Row([
        AppChip(
          'Mine',
          selected: _chips.contains('Mine'),
          onTap: () => _flip('Mine'),
        ),
        AppChip(
          'Overdue',
          count: 2,
          selected: _chips.contains('Overdue'),
          onTap: () => _flip('Overdue'),
        ),
        AppChip(
          'Due: this week',
          selected: _chips.contains('Due: this week'),
          onTap: () => _flip('Due: this week'),
          onClear: _chips.contains('Due: this week')
              ? () => _flip('Due: this week')
              : null,
        ),
        const AppChip('Not available', selected: false, onTap: null),
      ], gap: 8),
      _Row([
        TickLine(
          'Passport',
          on: _passport,
          onChanged: (v) => setState(() => _passport = v),
        ),
        TickLine(
          'Bank statement',
          on: _bank,
          onChanged: (v) => setState(() => _bank = v),
        ),
        const TickLine('Offer letter', on: false, onChanged: null),
        TickLine(
          'A step that is done',
          on: _step,
          shape: TickShape.round,
          onChanged: (v) => setState(() => _step = v),
        ),
        Semantics(
          label: 'Sound',
          child: Switch(
            value: _sound,
            onChanged: (v) => setState(() => _sound = v),
          ),
        ),
      ], gap: 24),
    ],
  );
}

class _Fields extends StatefulWidget {
  const _Fields();

  @override
  State<_Fields> createState() => _FieldsState();
}

class _FieldsState extends State<_Fields> {
  final _name = TextEditingController();
  final _email = TextEditingController(text: 'grace@example');
  final _amount = TextEditingController(text: '48,500');
  final _reference = TextEditingController(text: 'SA-2041');
  final _search = TextEditingController();
  final _note = TextEditingController();
  String? _country = 'Australia';

  @override
  void dispose() {
    for (final t in [_name, _email, _amount, _reference, _search, _note]) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fields = [
      AppTextField(
        'Paid by',
        controller: _name,
        example: 'First and last name',
      ),
      AppTextField(
        'Email',
        controller: _email,
        optional: true,
        error: _email.text.endsWith('.com')
            ? null
            : 'Add the end of the address, such as .com',
        onChanged: (_) => setState(() {}),
      ),
      AppTextField(
        'Amount',
        controller: _amount,
        before: 'KSh',
        numbers: true,
        hint: 'Without cents',
      ),
      AppTextField(
        'Reference',
        controller: _reference,
        whyLocked: 'Only an admin can change this',
      ),
      AppTextField(
        'Search',
        controller: _search,
        icon: AppIcons.search,
        example: 'Name or reference',
      ),
      AppField(
        'Country',
        child: AppSelect<String>(
          value: _country,
          isExpanded: true,
          onChanged: (v) => setState(() => _country = v),
          items: [
            for (final c in ['Australia', 'Canada', 'Germany'])
              DropdownMenuItem(value: c, child: Text(c)),
          ],
        ),
      ),
      AppTextField(
        'Note',
        controller: _note,
        lines: 3,
        example: 'What should the next person know?',
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final two = box.maxWidth >= 600;
        final width = two ? (box.maxWidth - 16) / 2 : box.maxWidth;
        return Wrap(
          spacing: 16,
          runSpacing: 20,
          children: [for (final f in fields) SizedBox(width: width, child: f)],
        );
      },
    );
  }
}

class _Tags extends StatelessWidget {
  const _Tags();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Name('Tags'),
      _Row([
        AppTag('To do'),
        AppTag('Doing', tone: Tone.blue),
        AppTag('In review', tone: Tone.purple),
        AppTag('Blocked', tone: Tone.red),
        AppTag('Approved', tone: Tone.green),
        AppTag('Returned', tone: Tone.amber),
        AppTag('Not sent yet', tone: Tone.amber, icon: AppIcons.notSent),
        AppTag('Doing', tone: Tone.blue, opensList: true),
        AppTag('You', small: true),
        CountBadge(12),
        CountBadge(3, forYou: true),
      ], gap: 8),
      _Name('In lists and tables'),
      _Row([
        StatusWord('To do'),
        StatusWord('Doing', tone: Tone.blue),
        StatusWord('In review', tone: Tone.purple),
        StatusWord('Approved', tone: Tone.green),
        DateWord('Fri 8 Jan'),
        DateWord('Due today', tone: Tone.amber),
        DateWord('Overdue, Tue 29 Dec', tone: Tone.red),
      ], gap: 20),
      _Name('A phone’s menu'),
      SizedBox(
        width: 375,
        child: PhoneBar(
          selected: 1,
          items: [
            PhoneBarItem(icon: Icon(Icons.home_outlined), label: 'Home'),
            PhoneBarItem(
              icon: Badge(label: Text('3'), child: Icon(Icons.forum_outlined)),
              label: 'Inbox',
            ),
            PhoneBarItem(icon: Icon(AppIcons.task), label: 'Tasks'),
            PhoneBarItem(icon: Icon(Icons.menu), label: 'More'),
          ],
        ),
      ),
      _Name('Urgency and progress'),
      _Row([
        UrgencyBars(1, name: 'Low'),
        UrgencyBars(2, name: 'Normal'),
        UrgencyBars(3, name: 'High'),
        UrgencyBars(4, name: 'Urgent'),
        SizedBox(width: 240, child: ProgressLine('Documents', value: 4, of: 6)),
      ], gap: 24),
    ],
  );
}

class _People extends StatelessWidget {
  const _People();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return _Row([
      const PersonFace('Ellis', size: 20),
      const PersonFace('Devon'),
      const PersonFace('Tori', size: 36),
      const PersonFace('Jem', size: 56),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const PersonFace('Grace'),
          const SizedBox(width: 8),
          Text('Grace', style: t.titleSmall),
          const SizedBox(width: 8),
          const YouTag(),
        ],
      ),
      PeopleStack(const [
        'Ellis',
        'Devon',
        'Brian',
        'Tori',
        'Jem',
        'Grace',
      ], behind: context.clarity.bg),
    ], gap: 20);
  }
}

class _Cards extends StatelessWidget {
  const _Cards();

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiGrid(
          minWidth: 200,
          children: [
            KpiCard(
              label: 'New clients',
              value: '23',
              unit: 'this week',
              caption: '↑ 5 from last week',
              markerColor: c.seriesNew,
            ),
            KpiCard(
              label: 'Existing clients',
              value: '41',
              unit: 'this week',
              caption: '↓ 3 from last week',
              markerColor: c.seriesExisting,
            ),
            KpiCard(
              label: 'Revenue',
              value: 'KSh 482,300',
              caption: 'December so far',
              markerColor: c.seriesThird,
            ),
            const KpiCard(
              label: 'Today',
              value: '–',
              caption: 'Not entered yet',
            ),
          ],
        ),
        const SizedBox(height: 16),
        ClarityCard(
          onTap: () {},
          child: Text(
            'A card that opens something: its edge firms up under the '
            'pointer.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ],
    );
  }
}

class _Lists extends StatefulWidget {
  const _Lists();

  @override
  State<_Lists> createState() => _ListsState();
}

class _ListsState extends State<_Lists> {
  final _chosen = {1};

  void _flip(int i) =>
      setState(() => _chosen.contains(i) ? _chosen.remove(i) : _chosen.add(i));

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String, String, List<Widget>)>[
      (
        'Lodge visa for Amina Example',
        'Visa, Australia, 4 of 6 documents',
        'Devon',
        const [
          UrgencyBars(4, name: 'Urgent'),
          DateWord('Mon 28 Dec', tone: Tone.red),
        ],
      ),
      (
        'Call Brian Example about the intake',
        'Follow-up, 3 messages',
        'Tori',
        const [StatusWord('Done', tone: Tone.green)],
      ),
      (
        'Prepare the December report',
        'Report',
        'Grace',
        const [DateWord('Fri 8 Jan')],
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupHeading('Due this week', count: rows.length),
        const SizedBox(height: 8),
        AppRows(
          children: [
            for (final (i, (title, second, who, facts)) in rows.indexed)
              AppListRow(
                title: title,
                second: second,
                selected: _chosen.contains(i),
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TickMark(on: _chosen.contains(i)),
                    const SizedBox(width: 12),
                    PersonFace(who, size: context.sizes.isTouch ? 36 : 28),
                  ],
                ),
                trailing: facts,
                actions: [
                  AppIconButton(
                    AppIcons.more,
                    name: 'More actions',
                    small: true,
                    onPressed: () {},
                  ),
                ],
                onTap: () => _flip(i),
              ),
          ],
        ),
        if (_chosen.isNotEmpty) ...[
          const SizedBox(height: 16),
          Align(
            child: ChosenBar(
              count: _chosen.length,
              onClear: () => setState(_chosen.clear),
              actions: [
                AppButton('Assign', kind: ButtonKind.quiet, onPressed: () {}),
                AppButton('Move', kind: ButtonKind.quiet, onPressed: () {}),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Messages extends StatelessWidget {
  const _Messages();

  // A window opened from here has the gallery's looks, not the app's.
  Future<void> _window(BuildContext context) {
    final theme = Theme.of(context);
    return showAppWindow<void>(
      context: context,
      builder: (_) => Theme(
        data: theme,
        child: Builder(
          builder: (context) => AppWindow(
            title: 'New task',
            extra: AppButton(
              'Attach',
              icon: AppIcons.attach,
              kind: ButtonKind.quiet,
              onPressed: () {},
            ),
            main: AppButton(
              'Create task',
              kind: ButtonKind.main,
              onPressed: () => Navigator.of(context).pop(),
            ),
            child: const _TaskForm(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Row([
        AppButton(
          'Open a window',
          key: const ValueKey('gallery-window'),
          onPressed: () => _window(context),
        ),
        AppButton(
          'Ask before deleting',
          key: const ValueKey('gallery-ask'),
          onPressed: () => askToDelete(
            context,
            title: 'Delete this task?',
            what:
                'Its checklist and 2 messages are deleted too. This can’t be '
                'undone.',
            action: 'Delete task',
          ),
        ),
        AppButton(
          'Show a message',
          key: const ValueKey('gallery-message'),
          onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Task moved to Done'),
              action: SnackBarAction(label: 'Undo', onPressed: () {}),
            ),
          ),
        ),
      ]),
      AppNote(
        tone: Tone.amber,
        icon: AppIcons.notSent,
        title: 'You are offline',
        text: '3 changes will be sent when the connection is back.',
        action: AppButton('See them', size: ButtonSize.small, onPressed: () {}),
      ),
      const SizedBox(height: 12),
      const AppNote(
        title: 'You are seeing this as Devon',
        text: 'Nothing you do here is saved.',
      ),
      const SizedBox(height: 12),
      const AppNote(
        tone: Tone.red,
        title: '2 rows could not be read',
        text: 'Check the date column in rows 14 and 22, then import again.',
      ),
    ],
  );
}

class _TaskForm extends StatefulWidget {
  const _TaskForm();

  @override
  State<_TaskForm> createState() => _TaskFormState();
}

class _TaskFormState extends State<_TaskForm> {
  final _task = TextEditingController();
  final _details = TextEditingController();

  @override
  void dispose() {
    _task.dispose();
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      AppTextField(
        'Task',
        controller: _task,
        autofocus: true,
        example: 'Send offer letter',
      ),
      const SizedBox(height: 16),
      AppTextField('Details', controller: _details, optional: true, lines: 3),
    ],
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final two = box.maxWidth >= 600;
      final width = two ? (box.maxWidth - 16) / 2 : box.maxWidth;
      return Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          for (final child in [
            EmptyMessage(
              icon: AppIcons.student,
              title: 'No students yet',
              text: 'They show here once your name is on them in Airtable.',
              actions: [AppButton('See all students', onPressed: () {})],
            ),
            EmptyMessage(
              icon: AppIcons.problem,
              tone: Tone.red,
              title: 'Could not load applications',
              text: 'Last seen today at 09:12.',
              actions: [
                AppButton(
                  'Try again',
                  icon: AppIcons.refresh,
                  onPressed: () {},
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.all(20),
              child: Skeleton(lines: 4),
            ),
            const Padding(
              padding: EdgeInsets.all(20),
              child: _Row([
                LogoLoading(),
                LogoLoading(size: 30),
                LogoLoading(size: 60),
              ]),
            ),
            const Padding(
              padding: EdgeInsets.all(20),
              child: InlineEmpty('Nothing due this week.'),
            ),
          ])
            SizedBox(
              width: width,
              child: ClarityCard(padding: EdgeInsets.zero, child: child),
            ),
        ],
      );
    },
  );
}
