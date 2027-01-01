import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/form_previews.dart';
import '../../services/office_forms.dart';
import '../../widgets/motion.dart';

/// The top of a form's first page, as a sheet of paper coming up in the
/// card; [face], the kind of file it is, where that can't be shown.
class FormPicture extends ConsumerStatefulWidget {
  const FormPicture(this.form, {super.key, required this.face});

  final OfficeForm form;
  final Widget face;

  static const height = 176.0;

  @override
  ConsumerState<FormPicture> createState() => _FormPictureState();
}

class _FormPictureState extends ConsumerState<FormPicture> {
  Uint8List? _jpg;

  /// It's being made: blank paper until then.
  bool _coming = false;

  /// It was there as the card came: it doesn't fade in again.
  bool _had = false;

  late final _forgotten = ref.read(formPreviewsProvider).forgotten;

  @override
  void initState() {
    super.initState();
    _forgotten.addListener(_again);
    _load();
  }

  @override
  void dispose() {
    _forgotten.removeListener(_again);
    super.dispose();
  }

  /// Its file may be another one now, even of the same name and size.
  void _again() {
    final f = widget.form;
    if (_coming || !FormPreviews.has(f)) return;
    if (ref.read(formPreviewsProvider).knows(f)) return;
    setState(_load);
  }

  @override
  void didUpdateWidget(FormPicture old) {
    super.didUpdateWidget(old);
    if (!_same(old.form)) _load();
  }

  /// The same file as the one shown (the list may have been read again).
  bool _same(OfficeForm f) =>
      f.id == widget.form.id &&
      f.fileName == widget.form.fileName &&
      f.size == widget.form.size;

  void _load() {
    final f = widget.form;
    final previews = ref.read(formPreviewsProvider);
    _jpg = FormPreviews.has(f) ? previews.now(f) : null;
    _had = _jpg != null;
    _coming = _jpg == null && FormPreviews.has(f);
    if (!_coming) return;
    bool here() => mounted && _same(f);
    previews.get(f, wanted: here).then((jpg) {
      if (!here()) return;
      setState(() {
        _jpg = jpg;
        _coming = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final jpg = _jpg;
    return Container(
      height: FormPicture.height,
      width: double.infinity,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: c.chrome,
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: jpg == null && !_coming
          ? Center(child: widget.face)
          : Padding(
              padding: const EdgeInsets.fromLTRB(28, 18, 28, 0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  // Paper is white in the dark too.
                  color: Clarity.light.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(Dt.rInner),
                  ),
                  boxShadow: c.shadowCard,
                ),
                child: jpg == null
                    ? const SizedBox.expand()
                    : ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(Dt.rInner),
                        ),
                        child: Image.memory(
                          jpg,
                          fit: BoxFit.fitWidth,
                          alignment: Alignment.topCenter,
                          width: double.infinity,
                          height: double.infinity,
                          filterQuality: FilterQuality.medium,
                          gaplessPlayback: true,
                          excludeFromSemantics: true,
                          frameBuilder: (context, child, frame, sync) =>
                              _had || sync
                              ? child
                              : AnimatedOpacity(
                                  opacity: frame == null ? 0 : 1,
                                  duration: Motion.of(context, Motion.medium),
                                  child: child,
                                ),
                          errorBuilder: (_, _, _) => Center(child: widget.face),
                        ),
                      ),
              ),
            ),
    );
  }
}
