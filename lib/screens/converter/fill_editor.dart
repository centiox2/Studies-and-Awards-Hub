import 'dart:math' as math;

import 'package:flutter/material.dart' hide FormField;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pdf_form.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import 'page_editor.dart';
import '../../l10n/words.dart';

/// Answers the fields of the form [item].
Future<void> showFillEditor(BuildContext context, ConverterItem item) =>
    showAppDialog<void>(
      context: context,
      page: true,
      barrierDismissible: false,
      builder: (_) => _FillEditor(item),
    );

class _FillEditor extends ConsumerStatefulWidget {
  const _FillEditor(this.item);
  final ConverterItem item;

  @override
  ConsumerState<_FillEditor> createState() => _FillEditorState();
}

class _FillEditorState extends ConsumerState<_FillEditor> {
  final _scroll = PageEditorScroll();
  List<FormField>? _fields;
  bool _failed = false;
  int? _now;

  int get _id => widget.item.id;
  Map<int, String> get _answers =>
      ref.read(converterProvider).answers[_id] ?? const {};

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final f = await ref
          .read(converterToolsProvider)
          .fields(widget.item.bytes);
      if (mounted) setState(() => _fields = f);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _set(FormField f, String value) => ref
      .read(converterProvider.notifier)
      .setAnswers(_id, {..._answers, f.id: value});

  String _value(FormField f) => _answers[f.id] ?? f.value;

  List<FormField> get _typed => [
    for (final f in _fields ?? const <FormField>[])
      if (!f.fixed && (f.kind == FieldKind.text || f.kind == FieldKind.choice))
        f,
  ];

  void _tap(FormField f, FieldBox b) {
    setState(() => _now = f.id);
    switch (f.kind) {
      case FieldKind.tick || FieldKind.one:
        // The one that's on goes off again.
        _set(f, _value(f) == b.on ? '' : b.on ?? 'On');
      case FieldKind.text || FieldKind.choice:
        _ask(f);
    }
  }

  /// Asks for [f], and what comes after it for as long as Next is chosen.
  Future<void> _ask(FormField f) async {
    FormField? now = f;
    while (now != null && mounted) {
      final it = now;
      setState(() => _now = it.id);
      _scroll.to(it.boxes.first.page, it.boxes.first.top);
      final all = _typed;
      final i = all.indexWhere((x) => x.id == it.id);
      final said = await showAppDialog<(String, bool)>(
        context: context,
        builder: (_) => _Answer(
          field: it,
          value: _value(it),
          place: '${i + 1} of ${all.length}',
          last: i == all.length - 1,
        ),
      );
      if (said == null || !mounted) return;
      if (said.$1 != _value(it)) _set(it, said.$1);
      now = said.$2 && i + 1 < all.length ? all[i + 1] : null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final answers =
        ref.watch(converterProvider.select((s) => s.answers[_id])) ?? const {};
    final fields = _fields;
    final open = [
      for (final f in fields ?? const <FormField>[])
        if (!f.fixed) f,
    ];
    String value(FormField f) => answers[f.id] ?? f.value;
    final done = open.where((f) => value(f).trim().isNotEmpty).length;
    return PageEditor(
      key: const ValueKey('fill-editor'),
      item: widget.item,
      title: 'Fill in the form',
      scroll: _scroll,
      hint: _failed
          ? 'Its fields can’t be read. Use “Sign a PDF” to put text '
                'on the pages.'
          : fields == null
          ? 'Looking for its fields'
          : open.isEmpty
          ? 'Nothing in it can be filled in. Use “Sign a PDF” to put '
                'text on the pages.'
          : 'Tap a box to answer it. $done of ${open.length} filled in.',
      tools: [
        if (_typed.isNotEmpty)
          OutlinedButton(
            key: const ValueKey('fill-next'),
            onPressed: () => _ask(
              _typed.where((f) => value(f).trim().isEmpty).firstOrNull ??
                  _typed.first,
            ),
            child: Text(done == 0 ? 'Start at the top' : 'Next empty one'),
          ),
      ],
      over: (context, page, size) => Stack(
        children: [
          for (final f in open)
            for (final b in f.boxes)
              if (b.page == page)
                _FieldView(
                  key: ValueKey('fill-${f.id}-${b.number}'),
                  field: f,
                  box: b,
                  size: size,
                  points: widget.item.pages[page].$2,
                  value: value(f),
                  changed: answers.containsKey(f.id),
                  now: f.id == _now,
                  onTap: () => _tap(f, b),
                ),
        ],
      ),
    );
  }
}

class _FieldView extends StatelessWidget {
  const _FieldView({
    super.key,
    required this.field,
    required this.box,
    required this.size,
    required this.points,
    required this.value,
    required this.changed,
    required this.now,
    required this.onTap,
  });

  final FormField field;
  final FieldBox box;
  final Size size;

  /// How high the page is.
  final double points;
  final String value;

  /// Answered here: the page itself still shows what was in it before.
  final bool changed;
  final bool now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Clarity.light;
    final f = field;
    final h = box.height * size.height;
    final tick = f.kind == FieldKind.tick || f.kind == FieldKind.one;
    final on = tick && value.isNotEmpty && value == box.on;
    final scale = size.height / points;
    final letters = f.size > 0
        ? math.min(f.size * scale, h * .9)
        : math.min(h * .7, 12 * scale);
    final shown = f.choices
        .where((x) => x.$1 == value)
        .map((x) => x.$2)
        .firstOrNull;
    return Positioned(
      left: box.left * size.width,
      top: box.top * size.height,
      width: box.width * size.width,
      height: h,
      child: Semantics(
        button: !tick,
        checked: tick ? on : null,
        label: f.label.isEmpty ? 'Field' : f.label,
        value: tick ? null : value,
        child: Tooltip(
          message: f.label,
          waitDuration: const Duration(milliseconds: 500),
          excludeFromSemantics: true,
          child: Material(
            // What's under it shows until it's answered here.
            color: changed && (!tick || !on)
                ? const Color(0xfff3f6ff)
                : c.accent.withValues(alpha: .1),
            shape: RoundedRectangleBorder(
              side: BorderSide(
                color: c.accent.withValues(alpha: now ? 1 : .35),
                width: now ? 1.6 : 1,
              ),
            ),
            child: InkWell(
              onTap: onTap,
              child: !changed
                  ? null
                  : tick
                  ? (on
                        ? FittedBox(
                            child: Icon(
                              f.kind == FieldKind.one
                                  ? Icons.circle
                                  : Icons.check,
                              color: Colors.black,
                            ),
                          )
                        : null)
                  : Padding(
                      padding: EdgeInsets.symmetric(horizontal: 2 * scale),
                      child: Align(
                        alignment: f.lines
                            ? Alignment.topLeft
                            : switch (f.align) {
                                1 => Alignment.center,
                                2 => Alignment.centerRight,
                                _ => Alignment.centerLeft,
                              },
                        child: Text(
                          shown ?? value,
                          maxLines: f.lines ? null : 1,
                          overflow: f.lines
                              ? TextOverflow.clip
                              : TextOverflow.visible,
                          softWrap: f.lines,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontFamily: 'Arial',
                            fontSize: letters,
                            height: 1.15,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One answer: typed, or chosen. Gives the answer and whether to go on.
class _Answer extends StatefulWidget {
  const _Answer({
    required this.field,
    required this.value,
    required this.place,
    required this.last,
  });
  final FormField field;
  final String value;
  final String place;
  final bool last;

  @override
  State<_Answer> createState() => _AnswerState();
}

class _AnswerState extends State<_Answer> {
  late final _text = TextEditingController(text: widget.value);
  late String _picked = widget.value;

  FormField get _f => widget.field;
  bool get _list => _f.kind == FieldKind.choice && !_f.free;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _close({required bool next}) =>
      Navigator.of(context).pop((_list ? _picked : _text.text, next));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialog(
      title: Text(_f.label.isEmpty ? 'Fill in' : _f.label),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_list)
              Flexible(
                child: SingleChildScrollView(
                  child: RadioGroup<String>(
                    groupValue: _picked,
                    onChanged: (v) => setState(() => _picked = v ?? ''),
                    child: Column(
                      children: [
                        for (final (kept, shown) in [
                          ('', 'Nothing'),
                          for (final c in _f.choices)
                            if (c.$1.isNotEmpty) c,
                        ])
                          RadioListTile<String>(
                            value: kept,
                            title: Text(shown),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                      ],
                    ),
                  ),
                ),
              )
            else
              TextField(
                key: const ValueKey('fill-answer'),
                controller: _text,
                autofocus: true,
                minLines: 1,
                maxLines: _f.lines ? 6 : 1,
                maxLength: _f.most,
                maxLengthEnforcement: MaxLengthEnforcement.enforced,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: _f.lines
                    ? TextInputAction.newline
                    : widget.last
                    ? TextInputAction.done
                    : TextInputAction.next,
                onSubmitted: _f.lines ? null : (_) => _close(next: true),
              ),
            const SizedBox(height: 8),
            Text(widget.place, style: Dt.tab(theme.textTheme.bodySmall!)),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        if (!widget.last)
          OutlinedButton(
            key: const ValueKey('fill-save'),
            onPressed: () => _close(next: false),
            child: const TrText('Save'),
          ),
        FilledButton(
          key: const ValueKey('fill-save-next'),
          onPressed: () => _close(next: true),
          child: Text(widget.last ? 'Save' : 'Next'),
        ),
      ],
    );
  }
}
