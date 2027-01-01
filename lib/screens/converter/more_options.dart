import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';

import '../../services/converter/converter_state.dart';
import '../../services/converter/pdf_tools.dart';
import '../../services/converter/scan/clean_page.dart';
import '../../services/converter/sheet/sheet_job.dart';
import '../../services/converter/text_reader.dart' show readsPictures;
import '../../widgets/parts/logo_loading.dart';
import 'corner_editor.dart';
import 'cover_editor.dart';
import 'fill_editor.dart';
import 'option_fields.dart';
import 'page_thumbs.dart';
import 'sign_editor.dart';

/// Opens the pages of [item] for the tools that work on them by hand.
Future<void> openPagesFor(
  BuildContext context,
  ConverterTool tool,
  ConverterItem item,
) => switch (tool) {
  ConverterTool.sign => showSignEditor(context, item),
  ConverterTool.fill => showFillEditor(context, item),
  ConverterTool.cover => showCoverEditor(context, item),
  _ => Future.value(),
};

/// Papers photographed or scanned: how they should come out.
class ScanOptions extends ConsumerWidget {
  const ScanOptions({super.key, required this.state, required this.thumbs});
  final ConverterState state;
  final PageThumbs thumbs;

  static const _names = [
    'Passport',
    'ID card',
    'Transcript',
    'Certificate',
    'Bank statement',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final o = state.options;
    final notifier = ref.read(converterProvider.notifier);
    void set(ConverterOptions next) => notifier.setOptions(next);
    final items = state.taken;
    final scale = MediaQuery.textScalerOf(context).scale(1);

    // "Passport – Name": the client's name stays when the paper changes.
    final typed = o.name.trim();
    final paper = _names
        .where((n) => typed == n || typed.startsWith('$n – '))
        .firstOrNull;
    String named(String n) {
      final rest = paper == null
          ? (typed.startsWith('Scan 20') ? '' : typed)
          : typed.substring(paper.length).replaceFirst(' – ', '').trim();
      return rest.isEmpty ? n : '$n – $rest';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          items.length == 1
              ? 'Tap the page if its outline isn’t right.'
              : 'Tap a page if its outline isn’t right.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 190 + 54 + 18 * scale,
          child: ListView.separated(
            key: const ValueKey('converter-scans'),
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => _ScanCell(
              key: ValueKey('converter-scan-${items[i].id}'),
              state: state,
              item: items[i],
              thumbs: thumbs,
              number: i + 1,
              last: i == items.length - 1,
            ),
          ),
        ),
        const SizedBox(height: 10),
        OptionFields([
          OptionField(
            'Look',
            OptionSelect<PageLook>(
              key: const ValueKey('converter-look'),
              value: o.look,
              values: [for (final l in PageLook.values) (l, l.label)],
              onChanged: (v) => set(o.copyWith(look: v)),
            ),
          ),
          OptionField(
            'Name',
            OptionText(
              key: const ValueKey('converter-scan-name'),
              value: o.name,
              most: 120,
              hint: notifier.suggestedName,
              onChanged: (v) => set(o.copyWith(name: v)),
            ),
          ),
          OptionField(
            'Save as',
            OptionSelect<bool>(
              key: const ValueKey('converter-scan-as'),
              value: o.scanPictures,
              values: const [(false, 'One PDF'), (true, 'JPG pictures')],
              onChanged: (v) => set(o.copyWith(scanPictures: v)),
            ),
          ),
        ]),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final n in _names)
              ChoiceChip(
                key: ValueKey('converter-scan-name-$n'),
                label: Text(n),
                showCheckmark: false,
                selected: paper == n,
                onSelected: (_) => set(o.copyWith(name: named(n))),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (items.length > 1 && !o.scanPictures)
          OptionTick(
            key: const ValueKey('converter-two-sides'),
            title: 'Two on each page',
            detail: 'Front and back of an ID card on one sheet.',
            value: o.twoSides,
            onChanged: (v) => set(o.copyWith(twoSides: v)),
          ),
        if (readsPictures && !o.scanPictures)
          OptionTick(
            key: const ValueKey('converter-searchable'),
            title: 'Make the words searchable',
            detail: 'They can be found and copied in the PDF. Takes longer.',
            value: o.searchable,
            onChanged: (v) => set(o.copyWith(searchable: v)),
          ),
      ],
    );
  }
}

class _ScanCell extends ConsumerWidget {
  const _ScanCell({
    super.key,
    required this.state,
    required this.item,
    required this.thumbs,
    required this.number,
    required this.last,
  });
  final ConverterState state;
  final ConverterItem item;
  final PageThumbs thumbs;
  final int number;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final notifier = ref.read(converterProvider.notifier);
    final turn = state.turns[item.id] ?? 0;
    final corners = state.corners[item.id];
    final side = turn % 180 != 0;
    final w = side ? item.height : item.width;
    final h = side ? item.width : item.height;
    final alone = number == 1 && last;
    Widget button(
      String key,
      String tip,
      IconData icon,
      VoidCallback? onPressed,
    ) => Expanded(
      child: IconButton(
        key: ValueKey('converter-scan-$key-${item.id}'),
        tooltip: tip,
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
      ),
    );
    return SizedBox(
      width: 168,
      child: Column(
        children: [
          SizedBox(
            height: 190,
            child: Center(
              child: AspectRatio(
                aspectRatio: w / h,
                child: Semantics(
                  button: true,
                  label: 'Page $number, set its corners',
                  child: InkWell(
                    key: ValueKey('converter-corners-${item.id}'),
                    onTap: () => showCornerEditor(context, item),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ThumbView(thumbs: thumbs, item: item, turn: turn),
                        if (corners != null)
                          CustomPaint(
                            painter: CornersPainter(
                              corners,
                              c.accent,
                              width: 1.5,
                            ),
                          )
                        else
                          const Center(child: LogoLoading(size: 22)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              corners == null
                  ? 'Looking for the page'
                  : corners.isWhole
                  ? 'The whole picture'
                  : 'Page found',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          Row(
            children: [
              if (!alone)
                button(
                  'earlier',
                  'Move earlier',
                  Icons.arrow_back,
                  number == 1 ? null : () => notifier.nudgeItem(item.id, -1),
                ),
              button(
                'turn',
                'Turn right',
                Icons.rotate_right,
                () => notifier.turnPicture(item.id),
              ),
              button(
                'corners',
                'Set the corners',
                Icons.crop_free,
                () => showCornerEditor(context, item),
              ),
              if (!alone)
                button(
                  'later',
                  'Move later',
                  Icons.arrow_forward,
                  last ? null : () => notifier.nudgeItem(item.id, 1),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Excel and tables: how they go on paper.
class SheetOptions extends ConsumerWidget {
  const SheetOptions({super.key, required this.state});
  final ConverterState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = state.options;
    final notifier = ref.read(converterProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionFields([
          OptionField(
            'Paper',
            OptionSelect<SheetPaper>(
              key: const ValueKey('converter-sheet-paper'),
              value: o.sheetPaper,
              values: [for (final p in SheetPaper.values) (p, p.label)],
              onChanged: (v) => notifier.setOptions(o.copyWith(sheetPaper: v)),
            ),
          ),
        ]),
        OptionTick(
          key: const ValueKey('converter-sheet-lines'),
          title: 'Thin lines between cells',
          value: o.sheetLines,
          onChanged: (v) => notifier.setOptions(o.copyWith(sheetLines: v)),
        ),
      ],
    );
  }
}

const _stampInks = [
  (0xb3261e, 'Red'),
  (0x1f3a93, 'Blue'),
  (0x1b6e3a, 'Green'),
  (0x1a1a1a, 'Black'),
];

/// Page numbers and a stamp, with a small page showing where they go.
class StampOptions extends ConsumerWidget {
  const StampOptions({super.key, required this.state});
  final ConverterState state;

  static const _ready = ['Certified copy', 'Copy', 'Draft', 'Confidential'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = state.options;
    final notifier = ref.read(converterProvider.notifier);
    void set(ConverterOptions next) => notifier.setOptions(next);
    final stamped = o.stamp.trim().isNotEmpty;
    final office =
        '${Dt.companyName}, '
        '${DateFormat('d MMMM yyyy').format(DateTime.now())}';
    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionTick(
          key: const ValueKey('converter-numbers'),
          title: 'Page numbers',
          value: o.numbers,
          onChanged: (v) => set(o.copyWith(numbers: v)),
        ),
        if (o.numbers)
          OptionFields([
            OptionField(
              'Written as',
              OptionSelect<NumberWay>(
                key: const ValueKey('converter-number-way'),
                value: o.numberWay,
                values: [for (final n in NumberWay.values) (n, n.label)],
                onChanged: (v) => set(o.copyWith(numberWay: v)),
              ),
            ),
            OptionField(
              'Where',
              OptionSelect<InkPlace>(
                key: const ValueKey('converter-number-place'),
                value: o.numberPlace,
                values: [
                  for (final p in InkPlace.values)
                    if (p != InkPlace.across) (p, p.label),
                ],
                onChanged: (v) => set(o.copyWith(numberPlace: v)),
              ),
            ),
            OptionField(
              'First page is',
              NumberField(
                key: const ValueKey('converter-number-from'),
                value: o.numberFrom,
                from: 1,
                to: 9999,
                onChanged: (v) => set(o.copyWith(numberFrom: v)),
              ),
            ),
          ]),
        OptionFields([
          OptionField(
            'Stamp',
            OptionText(
              key: const ValueKey('converter-stamp'),
              value: o.stamp,
              most: 40,
              hint: 'None',
              onChanged: (v) => set(o.copyWith(stamp: v)),
            ),
          ),
          if (stamped) ...[
            OptionField(
              'Where',
              OptionSelect<InkPlace>(
                key: const ValueKey('converter-stamp-place'),
                value: o.stampPlace,
                values: [for (final p in InkPlace.values) (p, p.label)],
                onChanged: (v) => set(o.copyWith(stampPlace: v)),
              ),
            ),
            OptionField(
              'Colour',
              OptionSelect<int>(
                key: const ValueKey('converter-stamp-color'),
                value: _stampInks.any((i) => i.$1 == o.stampColor)
                    ? o.stampColor
                    : _stampInks.first.$1,
                values: _stampInks,
                onChanged: (v) => set(o.copyWith(stampColor: v)),
              ),
            ),
          ],
        ]),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final t in _ready)
              ChoiceChip(
                key: ValueKey('converter-stamp-$t'),
                label: Text(t),
                showCheckmark: false,
                selected: o.stamp == t,
                onSelected: (_) =>
                    set(o.copyWith(stamp: o.stamp == t ? '' : t)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (stamped) ...[
          OptionField(
            'Smaller line under it',
            OptionText(
              key: const ValueKey('converter-stamp-under'),
              value: o.under,
              hint: 'None',
              onChanged: (v) => set(o.copyWith(under: v)),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ActionChip(
              key: const ValueKey('converter-stamp-office'),
              label: const Text('Office and today’s date'),
              onPressed: () => set(o.copyWith(under: office)),
            ),
          ),
          OptionTick(
            key: const ValueKey('converter-stamp-first'),
            title: 'Stamp the first page only',
            value: o.firstOnly,
            onChanged: (v) => set(o.copyWith(firstOnly: v)),
          ),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 520) return fields;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: fields),
            const SizedBox(width: 20),
            _StampLook(options: o, pages: _pages),
          ],
        );
      },
    );
  }

  int get _pages {
    final first = state.taken.firstOrNull;
    return first == null || first.pages.isEmpty ? 1 : first.pages.length;
  }
}

/// A page as it will be, small.
class _StampLook extends StatelessWidget {
  const _StampLook({required this.options, required this.pages});
  final ConverterOptions options;
  final int pages;

  static const _width = 150.0;

  static Alignment _at(InkPlace p) => switch (p) {
    InkPlace.topLeft => Alignment.topLeft,
    InkPlace.topRight => Alignment.topRight,
    InkPlace.bottomLeft => Alignment.bottomLeft,
    InkPlace.bottomCentre => Alignment.bottomCenter,
    InkPlace.bottomRight => Alignment.bottomRight,
    InkPlace.across => Alignment.center,
  };

  @override
  Widget build(BuildContext context) {
    final o = options;
    final ink = Color(0xff000000 | o.stampColor);
    final across = o.stampPlace == InkPlace.across;
    final stamp = o.stamp.trim(), under = o.under.trim();
    final words = Text(
      stamp.toUpperCase(),
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        color: across ? ink.withValues(alpha: .25) : ink,
        fontSize: across ? 20 : 7,
        fontWeight: FontWeight.w600,
      ),
    );
    return ExcludeSemantics(
      child: Container(
        key: const ValueKey('converter-stamp-look'),
        width: _width,
        height: _width * 1.414,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: context.clarity.border),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              top: 34,
              bottom: 24,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < 12; i++)
                    Container(
                      width: i % 5 == 4 ? 70 : 130 - (i % 3) * 8,
                      height: 2,
                      color: const Color(0xffe2e2e2),
                    ),
                ],
              ),
            ),
            if (stamp.isNotEmpty)
              Align(
                alignment: _at(o.stampPlace),
                child: across
                    ? Transform.rotate(
                        angle: -.6,
                        child: FittedBox(child: words),
                      )
                    : Container(
                        constraints: const BoxConstraints(maxWidth: 110),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: ink),
                          borderRadius: BorderRadius.circular(Dt.rMark),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              words,
                              if (under.isNotEmpty)
                                Text(
                                  under,
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: 4.5,
                                  ), // style: on a tiny page
                                ),
                            ],
                          ),
                        ),
                      ),
              ),
            if (o.numbers)
              Align(
                alignment: _at(o.numberPlace),
                child: Text(
                  o.numberWay.text(o.numberFrom, o.numberFrom + pages - 1),
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 6,
                  ), // style: on a tiny page
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A password put on, or taken off files opened with theirs.
class PasswordOptions extends ConsumerStatefulWidget {
  const PasswordOptions({super.key, required this.state});
  final ConverterState state;

  @override
  ConsumerState<PasswordOptions> createState() => _PasswordOptionsState();
}

class _PasswordOptionsState extends ConsumerState<PasswordOptions> {
  // Shown at first: a slip in it can't be undone.
  bool _hidden = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.state, o = s.options;
    final notifier = ref.read(converterProvider.notifier);
    final opened = s.taken.any((i) => i.opened);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (opened)
          OptionFields([
            OptionField(
              'What to do',
              OptionSelect<bool>(
                key: const ValueKey('converter-password-way'),
                value: o.takeOff,
                values: const [
                  (true, 'Take the password off'),
                  (false, 'Put a new one on'),
                ],
                onChanged: (v) => notifier.setOptions(o.copyWith(takeOff: v)),
              ),
            ),
          ]),
        if (s.takesOff)
          const OptionNote(
            'The new copy opens without a password. The original keeps its.',
          )
        else ...[
          OptionField(
            'Password',
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: OptionText(
                key: const ValueKey('converter-password'),
                value: o.password,
                password: true,
                hidden: _hidden,
                wrong: (t) => t.length < 4 ? 'At least 4 letters' : null,
                onChanged: (v) => notifier.setOptions(o.copyWith(password: v)),
                suffix: IconButton(
                  tooltip: _hidden ? 'Show it' : 'Hide it',
                  onPressed: () => setState(() => _hidden = !_hidden),
                  icon: Icon(
                    _hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                ),
              ),
            ),
          ),
          const OptionNote(
            'Write it down first: nobody can open the file without it, also '
            'not here. It isn’t kept in the app.',
          ),
          if (!opened)
            const OptionNote(
              'To take a password off, add the locked PDF and type its '
              'password.',
            ),
        ],
      ],
    );
  }
}

/// The files to sign, fill in or black out: each opens its pages.
class PagesToDo extends ConsumerWidget {
  const PagesToDo({super.key, required this.state, required this.thumbs});
  final ConverterState state;
  final PageThumbs thumbs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final s = state, tool = s.tool!;
    final o = s.options;
    String said(ConverterItem i) {
      final n = switch (tool) {
        ConverterTool.sign => s.marks[i.id]?.length ?? 0,
        ConverterTool.cover => s.covers[i.id]?.length ?? 0,
        _ => s.answers[i.id]?.length ?? 0,
      };
      return switch (tool) {
        _ when n == 0 => 'Nothing yet',
        ConverterTool.sign => n == 1 ? '1 thing added' : '$n things added',
        ConverterTool.cover => n == 1 ? '1 black box' : '$n black boxes',
        _ => n == 1 ? '1 answer' : '$n answers',
      };
    }

    final verb = editorVerb(tool);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OptionNote(switch (tool) {
          ConverterTool.sign =>
            'Put a signature, text, dates or ticks on the pages. Signatures '
                'are forgotten when the app closes.',
          ConverterTool.cover =>
            'What’s under a black box is taken out of the new copy, so nobody '
                'can bring it back.',
          _ => 'Answer the form’s own fields, here instead of on paper.',
        }),
        for (final i in s.taken)
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.borderSubtle)),
            ),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  height: 40,
                  child: ThumbView(
                    thumbs: thumbs,
                    item: i,
                    page: 0,
                    small: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                      Text(
                        said(i),
                        key: ValueKey('converter-done-${i.id}'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: ValueKey('converter-edit-${i.id}'),
                  onPressed: () => openPagesFor(context, tool, i),
                  child: Text(verb),
                ),
              ],
            ),
          ),
        if (tool == ConverterTool.fill)
          OptionTick(
            key: const ValueKey('converter-fill-open'),
            title: 'Answers can still be changed',
            detail: 'Off: they become part of the page.',
            value: o.open,
            onChanged: (v) => ref
                .read(converterProvider.notifier)
                .setOptions(o.copyWith(open: v)),
          ),
      ],
    );
  }
}

/// What the button that opens the pages says.
String editorVerb(ConverterTool tool) => switch (tool) {
  ConverterTool.sign => 'Sign',
  ConverterTool.cover => 'Black out',
  _ => 'Fill in',
};
