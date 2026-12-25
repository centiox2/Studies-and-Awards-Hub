import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_jobs.dart';
import '../../services/converter/converter_problem.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pictures.dart';
import '../../widgets/app_select.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import 'page_thumbs.dart';

/// The chosen tool's choices, with good ones made already.
class ConverterOptionsCard extends ConsumerWidget {
  const ConverterOptionsCard({
    super.key,
    required this.state,
    required this.thumbs,
  });

  final ConverterState state;
  final PageThumbs thumbs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = state;
    final o = s.options;
    final notifier = ref.read(converterProvider.notifier);
    void set(ConverterOptions next) => notifier.setOptions(next);
    final pictures = s.items.any((i) => i.kind.picture);
    final pdfs = s.items.any((i) => i.kind == FileKind.pdf);
    final children = switch (s.tool!) {
      // Nothing to choose: it looks as it does in Word.
      ConverterTool.word => const <Widget>[],
      ConverterTool.pages => [
        _Fields([
          _Field('Name', _NameField(state: s)),
          _Field(
            'Save as',
            AppSelect<SplitWay>(
              key: const ValueKey('converter-split'),
              value: o.split,
              isExpanded: true,
              decoration: const InputDecoration(isDense: true),
              items: const [
                DropdownMenuItem(value: SplitWay.one, child: Text('One PDF')),
                DropdownMenuItem(
                  value: SplitWay.each,
                  child: Text('A PDF for each page'),
                ),
                DropdownMenuItem(
                  value: SplitWay.parts,
                  child: Text('Parts of a few pages'),
                ),
              ],
              onChanged: (v) => set(o.copyWith(split: v)),
            ),
          ),
          if (o.split == SplitWay.parts)
            _Field(
              'Pages in each part',
              _NumberField(
                key: const ValueKey('converter-part-pages'),
                value: o.partPages,
                from: 1,
                to: 1000,
                onChanged: (v) => set(o.copyWith(partPages: v)),
              ),
            ),
          if (pictures)
            _Field(
              'Paper for pictures',
              AppSelect<PagePaper>(
                key: const ValueKey('converter-paper'),
                value: o.paper,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                items: [
                  for (final p in PagePaper.values)
                    DropdownMenuItem(value: p, child: Text(p.label)),
                ],
                onChanged: (v) => set(o.copyWith(paper: v)),
              ),
            ),
        ]),
        if (pictures) ...[
          _Tick(
            key: const ValueKey('converter-margin'),
            title: 'White margin round pictures',
            value: o.margin,
            onChanged: (v) => set(o.copyWith(margin: v)),
          ),
          _Tick(
            key: const ValueKey('converter-full'),
            title: 'Keep pictures at full quality',
            detail: 'Bigger file. Off: sharp on screen and on paper.',
            value: o.fullQuality,
            onChanged: (v) => set(o.copyWith(fullQuality: v)),
          ),
        ],
      ],
      ConverterTool.shrink => [
        _Field(
          'Each file under',
          _LimitField(
            key: const ValueKey('converter-limit'),
            value: o.limit,
            onChanged: (v) => set(o.copyWith(limit: v)),
          ),
        ),
        if (pdfs)
          _Tick(
            key: const ValueKey('converter-flatten'),
            title: 'Pages may become pictures if nothing else is enough',
            detail:
                'Their text can’t be searched or copied then. You’re told '
                'when it happens.',
            value: o.flatten,
            onChanged: (v) => set(o.copyWith(flatten: v)),
          ),
      ],
      ConverterTool.toPictures => [
        _Fields([
          _Field('Format', _Format(options: o, onChanged: set)),
          _Field(
            'Detail',
            AppSelect<int>(
              key: const ValueKey('converter-dpi'),
              value: const [100, 200, 300].contains(o.dpi) ? o.dpi : 200,
              isExpanded: true,
              decoration: const InputDecoration(isDense: true),
              items: const [
                DropdownMenuItem(value: 100, child: Text('Small, for email')),
                DropdownMenuItem(value: 200, child: Text('Sharp (200 dpi)')),
                DropdownMenuItem(value: 300, child: Text('Print (300 dpi)')),
              ],
              onChanged: (v) => set(o.copyWith(dpi: v)),
            ),
          ),
        ]),
      ],
      ConverterTool.picture => [
        _Fields([
          _Field('Format', _Format(options: o, onChanged: set)),
          _Field(
            'Size',
            AppSelect<String>(
              key: const ValueKey('converter-size'),
              value: switch (o.size) {
                SizeWay.keep => 'keep',
                SizeWay.longSide => 'long',
                SizeWay.exact =>
                  photoSizes.any((p) => p.id == o.photo) ? o.photo : 'exact',
              },
              isExpanded: true,
              menuMaxHeight: 420,
              decoration: const InputDecoration(isDense: true),
              items: [
                const DropdownMenuItem(value: 'keep', child: Text('As it is')),
                const DropdownMenuItem(
                  value: 'long',
                  child: Text('Longer side at most'),
                ),
                for (final p in photoSizes)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(
                      'Passport ${p.label}: ${p.detail}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const DropdownMenuItem(
                  value: 'exact',
                  child: Text('Exact pixels'),
                ),
              ],
              onChanged: (v) {
                final photo = photoSizes.where((p) => p.id == v).firstOrNull;
                set(switch (v) {
                  'keep' => o.copyWith(size: SizeWay.keep),
                  'long' => o.copyWith(size: SizeWay.longSide),
                  _ when photo != null => o.copyWith(
                    size: SizeWay.exact,
                    photo: () => photo.id,
                    width: photo.width,
                    height: photo.height,
                    whole: false,
                  ),
                  _ => o.copyWith(size: SizeWay.exact, photo: () => null),
                });
              },
            ),
          ),
          if (o.size == SizeWay.longSide)
            _Field(
              'Pixels on the longer side',
              _NumberField(
                key: const ValueKey('converter-long'),
                value: o.longSide,
                from: 16,
                to: 6000,
                onChanged: (v) => set(o.copyWith(longSide: v)),
              ),
            ),
          if (o.size == SizeWay.exact && o.photo == null) ...[
            _Field(
              'Width, pixels',
              _NumberField(
                key: const ValueKey('converter-width'),
                value: o.width,
                from: 16,
                to: 6000,
                onChanged: (v) => set(o.copyWith(width: v)),
              ),
            ),
            _Field(
              'Height, pixels',
              _NumberField(
                key: const ValueKey('converter-height'),
                value: o.height,
                from: 16,
                to: 6000,
                onChanged: (v) => set(o.copyWith(height: v)),
              ),
            ),
          ],
        ]),
        _Tick(
          key: const ValueKey('converter-under'),
          title: 'Keep each under ${sizeInWords(o.limit)}',
          value: o.underLimit,
          onChanged: (v) => set(o.copyWith(underLimit: v)),
        ),
        if (o.underLimit)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _LimitField(
              key: const ValueKey('converter-picture-limit'),
              value: o.limit,
              onChanged: (v) => set(o.copyWith(limit: v)),
            ),
          ),
        if (o.size == SizeWay.exact)
          _Tick(
            key: const ValueKey('converter-whole'),
            title: 'Keep the whole picture',
            detail: 'White at the sides, instead of cutting it to fit.',
            value: o.whole,
            onChanged: (v) => set(o.copyWith(whole: v)),
          ),
        _Crops(state: s, thumbs: thumbs),
      ],
    };
    return ClarityCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: IgnorePointer(
        ignoring: s.busy,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Presets(state: s),
            ...children,
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: _SavePreset(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Saved choices, one tap each.
class _Presets extends ConsumerWidget {
  const _Presets({required this.state});
  final ConverterState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(converterProvider.notifier);
    final now = state.options.toJson();
    final own = [
      for (final p in state.presets)
        if (p.tool == state.tool) p,
    ];
    final all = [
      for (final p in builtInPresets)
        if (p.tool == state.tool) p,
      ...own,
    ];
    if (all.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final p in all)
            InputChip(
              key: ValueKey('converter-preset-${p.name}'),
              label: Text(p.name),
              showCheckmark: false,
              selected: p.choices.entries.every((e) => now[e.key] == e.value),
              onPressed: () => notifier.usePreset(p),
              deleteButtonTooltipMessage: 'Forget “${p.name}”',
              onDeleted: own.contains(p)
                  ? () => notifier.removePreset(p)
                  : null,
            ),
        ],
      ),
    );
  }
}

class _SavePreset extends ConsumerWidget {
  const _SavePreset();

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton.icon(
    key: const ValueKey('converter-save-preset'),
    onPressed: () async {
      final name = await showAppDialog<String>(
        context: context,
        builder: (_) => const _PresetName(),
      );
      if (name != null) ref.read(converterProvider.notifier).savePreset(name);
    },
    icon: const Icon(Icons.bookmark_add_outlined, size: 16),
    label: const Text('Save these choices'),
  );
}

class _PresetName extends StatefulWidget {
  const _PresetName();

  @override
  State<_PresetName> createState() => _PresetNameState();
}

class _PresetNameState extends State<_PresetName> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    if (_text.text.trim().isNotEmpty) Navigator.of(context).pop(_text.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save these choices'),
    content: SizedBox(
      width: 340,
      child: TextField(
        key: const ValueKey('converter-preset-name'),
        controller: _text,
        autofocus: true,
        maxLength: 40,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Name',
          hintText: 'Visa portal photo',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('converter-preset-save'),
        onPressed: _text.text.trim().isEmpty ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}

/// Fields beside each other where there's room.
class _Fields extends StatelessWidget {
  const _Fields(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final n = (box.maxWidth / (215 * scale)).floor().clamp(
        1,
        math.max(1, children.length),
      );
      final width = (box.maxWidth - gap * (n - 1)) / n;
      return Wrap(
        spacing: gap,
        children: [
          for (final f in children) SizedBox(width: width - .01, child: f),
        ],
      );
    },
  );
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.child);
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        child,
      ],
    ),
  );
}

class _Tick extends StatelessWidget {
  const _Tick({
    super.key,
    required this.title,
    this.detail,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      checked: value,
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(Dt.rMd),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Checkbox(
                  value: value,
                  onChanged: (v) => onChanged(v ?? false),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyMedium),
                    if (detail != null)
                      Text(detail!, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Format extends StatelessWidget {
  const _Format({required this.options, required this.onChanged});
  final ConverterOptions options;
  final ValueChanged<ConverterOptions> onChanged;

  @override
  Widget build(BuildContext context) => AppSelect<bool>(
    key: const ValueKey('converter-format'),
    value: options.png,
    isExpanded: true,
    decoration: const InputDecoration(isDense: true),
    items: const [
      DropdownMenuItem(value: false, child: Text('JPG (smaller)')),
      DropdownMenuItem(value: true, child: Text('PNG (exact)')),
    ],
    onChanged: (v) => onChanged(options.copyWith(png: v)),
  );
}

/// The new PDF's name; the suggested one until something is typed.
class _NameField extends ConsumerStatefulWidget {
  const _NameField({required this.state});
  final ConverterState state;

  @override
  ConsumerState<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends ConsumerState<_NameField> {
  late final _text = TextEditingController(text: widget.state.options.name);

  @override
  void didUpdateWidget(_NameField old) {
    super.didUpdateWidget(old);
    if (widget.state.options.name != _text.text) {
      _text.text = widget.state.options.name;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('converter-name'),
    controller: _text,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(
      isDense: true,
      hintText: ref.read(converterProvider.notifier).suggestedName,
    ),
    onChanged: (v) => ref
        .read(converterProvider.notifier)
        .setOptions(widget.state.options.copyWith(name: v)),
  );
}

/// A whole number; what's out of range isn't taken and says so.
class _NumberField extends StatefulWidget {
  const _NumberField({
    super.key,
    required this.value,
    required this.from,
    required this.to,
    required this.onChanged,
  });

  final int value;
  final int from;
  final int to;
  final ValueChanged<int> onChanged;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _text = TextEditingController(text: '${widget.value}');
  bool _wrong = false;

  @override
  void didUpdateWidget(_NumberField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && int.tryParse(_text.text) != widget.value) {
      _text.text = '${widget.value}';
      _wrong = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Checked(
    wrong: () => _wrong,
    child: TextField(
      controller: _text,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(5),
      ],
      decoration: InputDecoration(
        isDense: true,
        errorText: _wrong ? '${widget.from} to ${widget.to}' : null,
      ),
      onChanged: (v) {
        final n = int.tryParse(v);
        final ok = n != null && n >= widget.from && n <= widget.to;
        setState(() => _wrong = !ok);
        if (ok) widget.onChanged(n);
      },
    ),
  );
}

/// A field the page's [Form] asks before anything is made, so a refused
/// number doesn't quietly run with the one before it.
class _Checked extends StatelessWidget {
  const _Checked({required this.wrong, required this.child});
  final bool Function() wrong;
  final Widget child;

  @override
  Widget build(BuildContext context) => FormField<void>(
    validator: (_) => wrong() ? '' : null,
    builder: (_) => child,
  );
}

/// A size limit: a number and KB or MB.
class _LimitField extends StatefulWidget {
  const _LimitField({super.key, required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_LimitField> createState() => _LimitFieldState();
}

class _LimitFieldState extends State<_LimitField> {
  late bool _mb = widget.value >= 1000000;
  late final _text = TextEditingController(text: _shown);
  bool _wrong = false;

  String get _shown {
    final n = widget.value / (_mb ? 1000000 : 1000);
    return n == n.roundToDouble() ? '${n.round()}' : '$n';
  }

  int? get _typed {
    final n = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    if (n == null) return null;
    final bytes = (n * (_mb ? 1000000 : 1000)).round();
    return bytes < 10000 || bytes > 100000000 ? null : bytes;
  }

  @override
  void didUpdateWidget(_LimitField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && _typed != widget.value) {
      _mb = widget.value >= 1000000;
      _text.text = _shown;
      _wrong = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed() {
    final n = _typed;
    setState(() => _wrong = n == null);
    if (n != null) widget.onChanged(n);
  }

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Flexible(
        flex: 3,
        child: _Checked(
          wrong: () => _wrong,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: TextField(
              controller: _text,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: InputDecoration(
                isDense: true,
                errorText: _wrong ? '10 KB to 100 MB' : null,
              ),
              onChanged: (_) => _changed(),
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        flex: 2,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 100),
          child: AppSelect<bool>(
            key: const ValueKey('converter-limit-unit'),
            value: _mb,
            isExpanded: true,
            decoration: const InputDecoration(isDense: true),
            items: const [
              DropdownMenuItem(value: true, child: Text('MB')),
              DropdownMenuItem(value: false, child: Text('KB')),
            ],
            onChanged: (v) {
              _mb = v ?? _mb;
              _changed();
            },
          ),
        ),
      ),
    ],
  );
}

/// Each picture as it will come out: turn it, and (for an exact size)
/// drag it into place.
class _Crops extends StatelessWidget {
  const _Crops({required this.state, required this.thumbs});
  final ConverterState state;
  final PageThumbs thumbs;

  @override
  Widget build(BuildContext context) {
    final items = state.taken;
    final o = state.options;
    final crop = o.size == SizeWay.exact && !o.whole;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (crop)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              'Drag each picture so the face sits right, and zoom with the '
              'bar. Check the country’s own photo rules too.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        SizedBox(
          height: 190 + (crop ? 48 : 0) + 52 + 4 * scale,
          child: ListView.separated(
            key: const ValueKey('converter-crops'),
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => _CropCell(
              key: ValueKey('converter-crop-${items[i].id}'),
              state: state,
              item: items[i],
              thumbs: thumbs,
            ),
          ),
        ),
      ],
    );
  }
}

class _CropCell extends ConsumerWidget {
  const _CropCell({
    super.key,
    required this.state,
    required this.item,
    required this.thumbs,
  });

  final ConverterState state;
  final ConverterItem item;
  final PageThumbs thumbs;

  static const _high = 190.0;
  static const _width = 180.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final o = state.options;
    final turn = state.turns[item.id] ?? 0;
    final exact = o.size == SizeWay.exact;
    final crop = exact && !o.whole;
    final notifier = ref.read(converterProvider.notifier);
    final cut = state.crops[item.id] ?? const PictureCrop();
    final Widget view;
    if (crop) {
      final side = turn % 180 != 0;
      final (w, h) = side
          ? (item.height, item.width)
          : (item.width, item.height);
      final fit = math.min(_width / o.width, _high / o.height);
      final frame = Size(o.width * fit, o.height * fit);
      final (l, t, pw, ph) = cut.part(w, h, o.width, o.height);
      final scale = frame.width / pw;
      // Never past the picture's edge, so a drag back moves it at once.
      void to(double x, double y, double zoom) {
        final next = PictureCrop(zoom: zoom).part(w, h, o.width, o.height);
        final fx = next.$3 / w / 2, fy = next.$4 / h / 2;
        notifier.setCrop(
          item.id,
          PictureCrop(
            x: fx >= .5 ? .5 : x.clamp(fx, 1 - fx),
            y: fy >= .5 ? .5 : y.clamp(fy, 1 - fy),
            zoom: zoom,
          ),
        );
      }

      void move(double dx, double dy) =>
          to(cut.x - dx / scale / w, cut.y - dy / scale / h, cut.zoom);
      view = CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              move(-4, 0),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              move(4, 0),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(0, -4),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(0, 4),
        },
        child: Focus(
          child: Builder(
            builder: (context) => RawGestureDetector(
              key: ValueKey('converter-drag-${item.id}'),
              gestures: {
                // Takes the drag from the page's scrolling.
                _TakeDrag: GestureRecognizerFactoryWithHandlers<_TakeDrag>(
                  _TakeDrag.new,
                  (r) => r.onMove = (d) {
                    Focus.of(context).requestFocus();
                    // The latest place: several moves can come between
                    // two frames.
                    final at =
                        ref.read(converterProvider).crops[item.id] ??
                        const PictureCrop();
                    to(
                      at.x - d.dx / scale / w,
                      at.y - d.dy / scale / h,
                      at.zoom,
                    );
                  },
                ),
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: Container(
                  width: frame.width,
                  height: frame.height,
                  foregroundDecoration: BoxDecoration(
                    border: Border.all(
                      color: Focus.of(context).hasFocus
                          ? c.accent
                          : c.borderStrong,
                    ),
                  ),
                  child: ClipRect(
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: ColoredBox(color: Colors.white),
                        ),
                        Positioned(
                          left: -l * scale,
                          top: -t * scale,
                          width: w * scale,
                          height: h * scale,
                          child: RotatedBox(
                            quarterTurns: turn ~/ 90,
                            child: ItemPicture(item, side: 900),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } else if (exact) {
      view = AspectRatio(
        aspectRatio: o.width / o.height,
        child: Container(
          color: Colors.white,
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: c.borderStrong),
          ),
          child: ThumbView(thumbs: thumbs, item: item, turn: turn),
        ),
      );
    } else {
      view = ThumbView(thumbs: thumbs, item: item, turn: turn);
    }
    return SizedBox(
      width: _width,
      child: Column(
        children: [
          SizedBox(
            height: _high,
            child: Center(child: view),
          ),
          if (crop)
            SizedBox(
              height: 48,
              child: Slider(
                key: ValueKey('converter-zoom-${item.id}'),
                min: 1,
                max: 4,
                value: cut.zoom.clamp(1, 4),
                semanticFormatterCallback: (v) =>
                    'Zoom ${(v * 100).round()} percent',
                onChanged: (v) => notifier.setCrop(
                  item.id,
                  PictureCrop(x: cut.x, y: cut.y, zoom: v),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              IconButton(
                key: ValueKey('converter-turn-picture-${item.id}'),
                tooltip: 'Turn right',
                onPressed: () => notifier.turnPicture(item.id),
                icon: const Icon(Icons.rotate_right, size: 18),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A drag that wins at once, over any scrolling around it.
class _TakeDrag extends OneSequenceGestureRecognizer {
  void Function(Offset by)? onMove;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) onMove?.call(event.localDelta);
    stopTrackingIfPointerNoLongerDown(event);
  }

  @override
  String get debugDescription => 'crop drag';

  @override
  void didStopTrackingLastPointer(int pointer) {}
}
