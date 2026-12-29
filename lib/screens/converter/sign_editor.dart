import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_files.dart';
import '../../services/converter/converter_problem.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/marks.dart';
import '../../services/converter/pictures.dart';
import '../../widgets/motion.dart';
import 'page_editor.dart';
import 'take_drag.dart';

/// Puts signatures, words and ticks on the pages of [item].
Future<void> showSignEditor(BuildContext context, ConverterItem item) =>
    showAppDialog<void>(
      context: context,
      page: true,
      barrierDismissible: false,
      builder: (_) => _SignEditor(item),
    );

const _pens = [(0x1a1a1a, 'Black'), (0x1f3a93, 'Blue')];

class _SignEditor extends ConsumerStatefulWidget {
  const _SignEditor(this.item);
  final ConverterItem item;

  @override
  ConsumerState<_SignEditor> createState() => _SignEditorState();
}

class _SignEditorState extends ConsumerState<_SignEditor> {
  /// What a tap on the page puts there.
  MarkKind? _next;
  bool _date = false;
  Signature? _signature;
  int? _chosen;

  int get _id => widget.item.id;
  List<Mark> get _marks => ref.read(converterProvider).marks[_id] ?? const [];
  void _set(List<Mark> marks) =>
      ref.read(converterProvider.notifier).setMarks(_id, marks);

  (double, double) _paper(int page) => widget.item.kind == FileKind.pdf
      ? widget.item.pages[page]
      : () {
          // As the PDF made of it will be.
          final w = widget.item.width, h = widget.item.height;
          final s = 841.89 / math.max(w, h);
          return (w * s, h * s);
        }();

  int get _pages =>
      widget.item.kind == FileKind.pdf ? widget.item.pages.length : 1;

  void _arm(MarkKind kind, {bool date = false}) => setState(() {
    final same = _next == kind && _date == date;
    _next = same ? null : kind;
    _date = date;
    _chosen = null;
  });

  Future<void> _sign([Signature? s]) async {
    final own = ref.read(converterProvider).signatures;
    final use =
        s ??
        (own.isEmpty
            ? await showAppDialog<Signature>(
                context: context,
                builder: (_) => const SignatureDialog(),
              )
            : own.first);
    if (use == null || !mounted) return;
    setState(() {
      _signature = use;
      _next = MarkKind.signature;
      _chosen = null;
    });
  }

  Future<void> _newSignature() async {
    final s = await showAppDialog<Signature>(
      context: context,
      builder: (_) => const SignatureDialog(),
    );
    if (s != null) await _sign(s);
  }

  Future<String?> _ask(String text) =>
      showAppDialog<String>(context: context, builder: (_) => _MarkText(text));

  Future<void> _put(int page, Offset at, Size size) async {
    final kind = _next;
    if (kind == null) {
      setState(() => _chosen = null);
      return;
    }
    final (pw, ph) = _paper(page);
    var text = '';
    double w, h; // Points.
    switch (kind) {
      case MarkKind.signature:
        final s = _signature!;
        w = math.min(150, pw * .4);
        h = w * s.height / s.width;
        if (h > 70) {
          w *= 70 / h;
          h = 70;
        }
      case MarkKind.tick || MarkKind.cross:
        w = h = 13;
      case MarkKind.text:
        if (_date) {
          final d = DateTime.now();
          text = '${d.day} ${_months[d.month - 1]} ${d.year}';
        } else {
          text = (await _ask(''))?.trimRight() ?? '';
          if (text.trim().isEmpty || !mounted) return;
        }
        final lines = text.split('\n');
        h = 11 * markStep * lines.length;
        w = lines.fold(0, (a, l) => math.max(a, l.length)) * 11 * .56 + 4;
    }
    final x = (at.dx / size.width - (kind == MarkKind.text ? 0 : w / pw / 2))
        .clamp(0.0, math.max(0.0, 1 - w / pw));
    final y = (at.dy / size.height - h / ph / 2).clamp(
      0.0,
      math.max(0.0, 1 - h / ph),
    );
    final id = _marks.fold(0, (a, m) => math.max(a, m.id)) + 1;
    _set([
      ..._marks,
      Mark(
        id,
        kind,
        page,
        x,
        y,
        w / pw,
        h / ph,
        text: text,
        picture: kind == MarkKind.signature ? _signature!.png : null,
        color: 0x1a1a1a,
      ),
    ]);
    setState(() {
      _chosen = id;
      // Ticks go on one after the other.
      if (kind != MarkKind.tick && kind != MarkKind.cross) _next = null;
    });
  }

  void _change(int id, Mark Function(Mark m) how) =>
      _set([for (final m in _marks) m.id == id ? how(m) : m]);

  void _remove(int id) {
    _set([
      for (final m in _marks)
        if (m.id != id) m,
    ]);
    setState(() => _chosen = null);
  }

  Future<void> _edit(Mark m) async {
    final text = (await _ask(m.text))?.trimRight();
    if (text == null || !mounted) return;
    if (text.trim().isEmpty) return _remove(m.id);
    final (pw, ph) = _paper(m.page);
    final size = markSize(m.height * ph, m.text.split('\n').length);
    final lines = text.split('\n');
    final long = lines.fold(0, (a, l) => math.max(a, l.length));
    _change(
      m.id,
      (m) => m.at(
        m.x,
        m.y,
        text: text,
        height: size * markStep * lines.length / ph,
        width: (long * size * .56 + 4) / pw,
      ),
    );
  }

  void _everywhere(Mark m) {
    var id = _marks.fold(0, (a, x) => math.max(a, x.id));
    _set([
      ..._marks,
      for (var p = 0; p < _pages; p++)
        if (p != m.page &&
            !_marks.any(
              (x) =>
                  x.page == p && x.x == m.x && x.y == m.y && x.kind == m.kind,
            ))
          Mark(
            ++id,
            m.kind,
            p,
            m.x,
            m.y,
            m.width,
            m.height,
            text: m.text,
            picture: m.picture,
            color: m.color,
          ),
    ]);
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('It’s on every page now.')));
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(converterProvider);
    final marks = s.marks[_id] ?? const <Mark>[];
    final chosen = marks.where((m) => m.id == _chosen).firstOrNull;
    return PageEditor(
      key: const ValueKey('sign-editor'),
      item: widget.item,
      title: 'Sign or write on it',
      hint: _next != null
          ? 'Tap the page where it goes.'
          : chosen != null
          ? 'Drag it into place. The corner makes it larger or smaller.'
          : marks.isEmpty
          ? 'Choose what to add.'
          : 'Tap something on the page to move or change it.',
      tools: [
        EditorTool(
          key: const ValueKey('sign-signature'),
          label: 'Signature',
          icon: Icons.draw_outlined,
          on: _next == MarkKind.signature,
          onPressed: _next == MarkKind.signature
              ? () => setState(() => _next = null)
              : _sign,
        ),
        EditorTool(
          key: const ValueKey('sign-text'),
          label: 'Text',
          icon: Icons.title,
          on: _next == MarkKind.text && !_date,
          onPressed: () => _arm(MarkKind.text),
        ),
        EditorTool(
          key: const ValueKey('sign-date'),
          label: 'Today’s date',
          icon: Icons.event_outlined,
          on: _next == MarkKind.text && _date,
          onPressed: () => _arm(MarkKind.text, date: true),
        ),
        EditorTool(
          key: const ValueKey('sign-tick'),
          label: 'Tick',
          icon: Icons.check,
          on: _next == MarkKind.tick,
          onPressed: () => _arm(MarkKind.tick),
        ),
        EditorTool(
          key: const ValueKey('sign-cross'),
          label: 'Cross',
          icon: Icons.close,
          on: _next == MarkKind.cross,
          onPressed: () => _arm(MarkKind.cross),
        ),
        if (_next == MarkKind.signature || s.signatures.length > 1) ...[
          for (final x in s.signatures)
            _SignatureChip(
              x,
              chosen: _next == MarkKind.signature && x == _signature,
              onTap: () => _sign(x),
              onRemove: () {
                ref.read(converterProvider.notifier).removeSignature(x);
                if (_signature == x) setState(() => _next = null);
              },
            ),
          TextButton(
            key: const ValueKey('sign-new'),
            onPressed: _newSignature,
            child: const Text('New signature'),
          ),
        ],
        if (chosen != null) ...[
          if (chosen.kind == MarkKind.text)
            TextButton(
              key: const ValueKey('sign-edit'),
              onPressed: () => _edit(chosen),
              child: const Text('Change text'),
            ),
          if (_pages > 1)
            TextButton(
              key: const ValueKey('sign-everywhere'),
              onPressed: () => _everywhere(chosen),
              child: const Text('On every page'),
            ),
          TextButton(
            key: const ValueKey('sign-remove'),
            onPressed: () => _remove(chosen.id),
            child: const Text('Remove'),
          ),
        ],
      ],
      over: (context, page, size) => Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: ValueKey('sign-page-$page'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _put(page, d.localPosition, size),
              child: MouseRegion(
                cursor: _next == null
                    ? MouseCursor.defer
                    : SystemMouseCursors.precise,
              ),
            ),
          ),
          for (final m in marks)
            if (m.page == page)
              _MarkView(
                key: ValueKey('sign-mark-${m.id}'),
                mark: m,
                size: size,
                chosen: m.id == _chosen,
                onChoose: () => setState(() {
                  _chosen = m.id;
                  _next = null;
                }),
                onMove: (by) => _change(
                  m.id,
                  (m) => m.at(
                    (m.x + by.dx / size.width).clamp(
                      0.0,
                      math.max(0.0, 1 - m.width),
                    ),
                    (m.y + by.dy / size.height).clamp(
                      0.0,
                      math.max(0.0, 1 - m.height),
                    ),
                  ),
                ),
                onSize: (by) => _change(m.id, (m) {
                  final f = math.max(
                    (m.width * size.width + by.dx) / (m.width * size.width),
                    (m.height * size.height + by.dy) / (m.height * size.height),
                  );
                  final least = 8 / (m.height * size.height);
                  final most = math.min(
                    (1 - m.x) / m.width,
                    (1 - m.y) / m.height,
                  );
                  final to = f.clamp(math.min(least, 1.0), math.max(1.0, most));
                  return m.at(
                    m.x,
                    m.y,
                    width: m.width * to,
                    height: m.height * to,
                  );
                }),
              ),
        ],
      ),
    );
  }
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

class _MarkView extends StatelessWidget {
  const _MarkView({
    super.key,
    required this.mark,
    required this.size,
    required this.chosen,
    required this.onChoose,
    required this.onMove,
    required this.onSize,
  });

  final Mark mark;
  final Size size;
  final bool chosen;
  final VoidCallback onChoose;
  final void Function(Offset by) onMove;
  final void Function(Offset by) onSize;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final m = mark;
    final w = m.width * size.width, h = m.height * size.height;
    final ink = Color(0xff000000 | m.color);
    final Widget view = switch (m.kind) {
      MarkKind.signature => Image.memory(
        m.picture!,
        fit: BoxFit.fill,
        gaplessPlayback: true,
      ),
      MarkKind.tick => CustomPaint(painter: _TickPainter(ink, tick: true)),
      MarkKind.cross => CustomPaint(painter: _TickPainter(ink, tick: false)),
      MarkKind.text => FittedBox(
        fit: BoxFit.fitHeight,
        alignment: Alignment.topLeft,
        child: Text(
          m.text,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: ink,
            fontSize: 40,
            height: markStep,
            fontFamily: 'Arial',
          ),
        ),
      ),
    };
    // Easy to take hold of, however small it is.
    const pad = 10.0;
    return Positioned(
      left: m.x * size.width - pad,
      top: m.y * size.height - pad,
      width: w + 2 * pad,
      height: h + 2 * pad,
      child: Semantics(
        label: switch (m.kind) {
          MarkKind.signature => 'Signature',
          MarkKind.tick => 'Tick',
          MarkKind.cross => 'Cross',
          MarkKind.text => 'Text: ${m.text}',
        },
        selected: chosen,
        button: true,
        onTap: onChoose,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: DragBox(
                onStart: (_) => onChoose(),
                onMove: (by, _) => onMove(by),
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: Container(
                    margin: const EdgeInsets.all(pad - 3),
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: chosen ? c.accent : Colors.transparent,
                      ),
                    ),
                    child: view,
                  ),
                ),
              ),
            ),
            if (chosen)
              Positioned(
                right: -8,
                bottom: -8,
                child: DragBox(
                  key: const ValueKey('sign-size'),
                  onMove: (by, _) => onSize(by),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeDownRight,
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: c.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  const _TickPainter(this.color, {required this.tick});
  final Color color;
  final bool tick;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height) * 1.5;
    final o = Offset(size.width / 2 - s * .43, size.height / 2 + s * .28);
    Offset at(double x, double y) => o + Offset(x * s, -y * s);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = s * .09;
    if (tick) {
      canvas.drawPath(
        Path()
          ..moveTo(at(.2, .27).dx, at(.2, .27).dy)
          ..lineTo(at(.36, .08).dx, at(.36, .08).dy)
          ..lineTo(at(.66, .5).dx, at(.66, .5).dy),
        pen,
      );
    } else {
      canvas
        ..drawLine(at(.2, .05), at(.64, .49), pen)
        ..drawLine(at(.2, .49), at(.64, .05), pen);
    }
  }

  @override
  bool shouldRepaint(_TickPainter old) =>
      old.color != color || old.tick != tick;
}

class _SignatureChip extends StatelessWidget {
  const _SignatureChip(
    this.signature, {
    required this.chosen,
    required this.onTap,
    required this.onRemove,
  });
  final Signature signature;
  final bool chosen;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => InputChip(
    label: SizedBox(
      width: 64,
      height: 22,
      child: ColoredBox(
        color: Colors.white,
        child: Image.memory(signature.png, semanticLabel: 'A signature'),
      ),
    ),
    showCheckmark: false,
    selected: chosen,
    onPressed: onTap,
    onDeleted: onRemove,
    deleteButtonTooltipMessage: 'Forget this signature',
  );
}

class _MarkText extends StatefulWidget {
  const _MarkText(this.text);
  final String text;

  @override
  State<_MarkText> createState() => _MarkTextState();
}

class _MarkTextState extends State<_MarkText> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.text.isEmpty ? 'Text on the page' : 'Change the text'),
    content: SizedBox(
      width: 360,
      child: TextField(
        key: const ValueKey('sign-text-field'),
        controller: _text,
        autofocus: true,
        minLines: 1,
        maxLines: 5,
        maxLength: 500,
        textCapitalization: TextCapitalization.sentences,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('sign-text-save'),
        onPressed: () => Navigator.of(context).pop(_text.text),
        child: Text(widget.text.isEmpty ? 'Add' : 'Save'),
      ),
    ],
  );
}

/// Draws a signature, or takes it from a photo. It's kept until the app is
/// closed, and nowhere else.
class SignatureDialog extends ConsumerStatefulWidget {
  const SignatureDialog({super.key});

  @override
  ConsumerState<SignatureDialog> createState() => _SignatureDialogState();
}

class _SignatureDialogState extends ConsumerState<SignatureDialog> {
  final _strokes = <List<Offset>>[];
  int _pen = _pens.first.$1;
  bool _busy = false;
  String? _problem;

  void _use(Signature s) {
    ref.read(converterProvider.notifier).addSignature(s);
    Navigator.of(context).pop(s);
  }

  Future<void> _drawn() async {
    final all = _strokes.expand((s) => s);
    var l = double.infinity, t = double.infinity, r = 0.0, b = 0.0;
    for (final p in all) {
      l = math.min(l, p.dx);
      t = math.min(t, p.dy);
      r = math.max(r, p.dx);
      b = math.max(b, p.dy);
    }
    const scale = 4.0, pad = 3.0;
    final w = ((r - l + 2 * pad) * scale).ceil().clamp(8, 4000);
    final h = ((b - t + 2 * pad) * scale).ceil().clamp(8, 2000);
    setState(() => _busy = true);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(scale)
      ..translate(pad - l, pad - t);
    _SignaturePainter(_strokes, Color(0xff000000 | _pen)).draw(canvas);
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    image.dispose();
    if (!mounted) return;
    if (png == null) {
      setState(() {
        _busy = false;
        _problem = 'It couldn’t be made. Try again.';
      });
      return;
    }
    _use(Signature(png.buffer.asUint8List(), w, h));
  }

  Future<void> _picture() async {
    setState(() => _problem = null);
    Uint8List? bytes;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'heic'],
        withData: kIsWeb,
        dialogTitle: 'Choose a picture of the signature',
      );
      final f = picked?.files.singleOrNull;
      if (f == null) return;
      if (f.size > ConverterLimits.fileBytes) {
        throw const ConverterProblem('That picture is too big.');
      }
      if (!mounted) return;
      setState(() => _busy = true);
      bytes = f.bytes ?? await readFileAt(f.path!);
      if (picksCopies) await forgetPicked([?f.path]);
      final s = await ref.read(converterToolsProvider).signature(bytes);
      if (!mounted) return;
      if (s != null) return _use(s);
      _problem =
          'No signature was found on it. Write it with a dark pen on plain '
          'white paper, and take the photo from close by.';
    } on ConverterProblem catch (e) {
      _problem = e.message;
    } catch (_) {
      _problem = 'That picture couldn’t be read.';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return AlertDialog(
      title: const Text('Your signature'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 170,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: c.borderStrong),
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
              child: Semantics(
                label: 'Draw your signature here',
                child: DragBox(
                  key: const ValueKey('signature-pad'),
                  onStart: (at) => setState(() => _strokes.add([at])),
                  onMove: (_, at) => setState(() => _strokes.last.add(at)),
                  child: CustomPaint(
                    painter: _SignaturePainter(
                      _strokes,
                      Color(0xff000000 | _pen),
                    ),
                    child: _strokes.isEmpty
                        ? Center(
                            child: Text(
                              'Sign here with your finger, a pen or the mouse',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: Clarity.light.textMuted,
                              ),
                            ),
                          )
                        : const SizedBox.expand(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (color, name) in _pens)
                  ChoiceChip(
                    key: ValueKey('signature-pen-$name'),
                    label: Text(name),
                    showCheckmark: false,
                    selected: _pen == color,
                    onSelected: (_) => setState(() => _pen = color),
                  ),
                TextButton(
                  onPressed: _strokes.isEmpty
                      ? null
                      : () => setState(_strokes.clear),
                  child: const Text('Clear'),
                ),
                TextButton.icon(
                  key: const ValueKey('signature-picture'),
                  onPressed: _busy ? null : _picture,
                  icon: const Icon(Icons.image_outlined, size: 16),
                  label: const Text('Use a picture'),
                ),
              ],
            ),
            if (_problem != null) ...[
              const SizedBox(height: 8),
              Text(
                _problem!,
                style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'It’s kept until you close the app, and nowhere else. Only sign '
              'for someone who asked you to.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('signature-use'),
          onPressed: _busy || _strokes.every((s) => s.length < 2)
              ? null
              : _drawn,
          child: const Text('Use it'),
        ),
      ],
    );
  }
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.strokes, this.color)
    : points = strokes.fold(0, (n, s) => n + s.length);
  final List<List<Offset>> strokes;
  final Color color;
  final int points;

  void draw(Canvas canvas) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.6;
    for (final s in strokes) {
      if (s.length < 2) {
        canvas.drawCircle(s.first, 1.5, Paint()..color = color);
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      // Through the middles, so it bends instead of having corners.
      for (var i = 1; i < s.length - 1; i++) {
        final mid = (s[i] + s[i + 1]) / 2;
        path.quadraticBezierTo(s[i].dx, s[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(s.last.dx, s.last.dy);
      canvas.drawPath(path, pen);
    }
  }

  @override
  void paint(Canvas canvas, Size size) => draw(canvas);

  @override
  bool shouldRepaint(_SignaturePainter old) =>
      old.points != points || old.color != color;
}
