import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design/app_theme.dart';

/// A choice from a list, opening the app's own menu (raised, bordered,
/// compact rows, a tick by the chosen one) just under the field, the same
/// as every other menu, instead of Flutter's older dropdown list.
///
/// Takes [DropdownMenuItem]s, so it reads like the dropdowns it replaces.
/// [value] is what is chosen now; picking another calls [onChanged] (none:
/// shown but can't be changed). [bare] leaves out the field's outline: the
/// choice and an arrow, for a panel's corner or inside another decorator.
class AppSelect<T> extends StatefulWidget {
  const AppSelect({
    super.key,
    required this.items,
    required this.value,
    this.onChanged,
    this.decoration,
    this.isExpanded = false,
    this.isDense = false,
    this.style,
    this.menuMaxHeight,
    this.selectedItemBuilder,
    this.bare = false,
  });

  final List<DropdownMenuItem<T>> items;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final InputDecoration? decoration;
  final bool isExpanded;
  final bool isDense;
  final TextStyle? style;
  final double? menuMaxHeight;
  final List<Widget> Function(BuildContext context)? selectedItemBuilder;
  final bool bare;

  @override
  State<AppSelect<T>> createState() => _AppSelectState<T>();
}

/// The menu's answer: a choice (which may be null, e.g. "All"), or nothing
/// when it was closed without one.
class _Picked<T> {
  const _Picked(this.value);
  final T? value;
}

class _AppSelectState<T> extends State<AppSelect<T>> {
  late T? _value = widget.value;
  final _focus = FocusNode(debugLabel: 'AppSelect');
  bool _open = false;

  @override
  void didUpdateWidget(AppSelect<T> old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value) _value = widget.value;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  int get _index => widget.items.indexWhere((i) => i.value == _value);

  Future<void> _show() async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final below = box.localToGlobal(
      Offset(0, box.size.height + 4),
      ancestor: overlay,
    );
    final c = context.clarity;
    final width = math.max(box.size.width, 160.0);
    setState(() => _open = true);
    final picked = await showMenu<_Picked<T>>(
      context: context,
      position: RelativeRect.fromRect(
        below & Size(box.size.width, 0),
        Offset.zero & overlay.size,
      ),
      constraints: BoxConstraints(
        minWidth: width,
        maxWidth: math.max(width, 320),
        maxHeight: widget.menuMaxHeight ?? double.infinity,
      ),
      items: [
        for (final item in widget.items)
          PopupMenuItem<_Picked<T>>(
            value: _Picked(item.value),
            enabled: item.enabled,
            height: context.sizes.menuRow,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: DefaultTextStyle.merge(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: item.child,
                  ),
                ),
                // The tick at the end; its place is kept, so the words of
                // every row start and end alike.
                SizedBox(
                  width: 24,
                  child: item.value == _value
                      ? Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Icon(AppIcons.chosen, size: 16, color: c.text),
                        )
                      : null,
                ),
              ],
            ),
          ),
      ],
    );
    if (!mounted) return;
    setState(() => _open = false);
    _focus.requestFocus();
    if (picked == null || picked.value == _value) return;
    setState(() => _value = picked.value);
    widget.onChanged?.call(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final enabled = widget.onChanged != null && widget.items.isNotEmpty;
    final index = _index;
    Widget? shown;
    if (index >= 0) {
      shown = widget.selectedItemBuilder != null
          ? widget.selectedItemBuilder!(context)[index]
          : widget.items[index].child;
    }
    final style =
        (widget.style ??
                (context.sizes.isTouch && !widget.bare
                    ? AppText.fieldTouch.copyWith(color: c.text)
                    : theme.textTheme.bodyMedium!))
            .copyWith(color: enabled ? null : c.textMuted);
    final arrow = Icon(
      _open ? Icons.expand_less : Icons.expand_more,
      size: context.sizes.isTouch ? 20 : 18,
      color: enabled ? c.textMuted : c.faint,
    );
    final choice = DefaultTextStyle(
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      child: shown ?? const SizedBox.shrink(),
    );
    final Widget content;
    if (widget.bare) {
      content = Padding(
        padding: EdgeInsets.symmetric(vertical: widget.isDense ? 2 : 6),
        child: Row(
          mainAxisSize: widget.isExpanded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (widget.isExpanded)
              Expanded(child: choice)
            else
              Flexible(child: choice),
            const SizedBox(width: 4),
            arrow,
          ],
        ),
      );
    } else {
      final decoration = (widget.decoration ?? const InputDecoration())
          .applyDefaults(theme.inputDecorationTheme)
          .copyWith(
            // As tall as the text fields beside it.
            isDense:
                widget.decoration?.isDense ??
                (widget.isDense || theme.inputDecorationTheme.isDense),
            enabled: enabled,
            suffixIcon: arrow,
            suffixIconConstraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 20,
            ),
          );
      content = InputDecorator(
        decoration: decoration,
        isEmpty: shown == null,
        isFocused: _focus.hasFocus || _open,
        child: choice,
      );
    }
    return Semantics(
      button: true,
      enabled: enabled,
      expanded: _open,
      child: InkWell(
        focusNode: _focus,
        onTap: enabled ? _show : null,
        onFocusChange: (_) => setState(() {}),
        borderRadius: BorderRadius.circular(Dt.rSm),
        child: content,
      ),
    );
  }
}
