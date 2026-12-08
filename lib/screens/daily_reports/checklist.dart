import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';

/// A task's checklist: a progress line, each item with its box (tap the
/// text to change it, drag the handle to move it, × to remove it), and a
/// field to add the next. Every change goes to [onChanged] at once.
class ChecklistEditor extends StatefulWidget {
  const ChecklistEditor({
    super.key,
    required this.items,
    required this.onChanged,
    this.enabled = true,
    this.disabledNote,
    this.compactHeader = false,
  });

  final List<CheckItem> items;
  final ValueChanged<List<CheckItem>> onChanged;

  /// False: shown, not changed (sent for review, or no right to).
  final bool enabled;

  /// Why it can't be changed, under it.
  final String? disabledNote;

  /// The editor's own small heading instead of the task view's.
  final bool compactHeader;

  @override
  State<ChecklistEditor> createState() => _ChecklistEditorState();
}

class _ChecklistEditorState extends State<ChecklistEditor> {
  final _add = TextEditingController();
  final _addFocus = FocusNode();

  /// The item whose text is being changed.
  String? _editing;
  final _edit = TextEditingController();

  @override
  void dispose() {
    _add.dispose();
    _addFocus.dispose();
    _edit.dispose();
    super.dispose();
  }

  List<CheckItem> get _items => widget.items;

  void _set(List<CheckItem> next) => widget.onChanged(List.unmodifiable(next));

  void _addItem() {
    // Several lines pasted at once: an item each.
    final lines = [
      for (final l in _add.text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    if (lines.isEmpty) return;
    final room = CheckItem.max - _items.length;
    if (room <= 0) return;
    _set([
      ..._items,
      for (final l in lines.take(room))
        CheckItem(
          id: CheckItem.newId(),
          text: l.length > 300 ? l.substring(0, 300) : l,
        ),
    ]);
    _add.clear();
    _addFocus.requestFocus();
  }

  void _toggle(CheckItem i) => _set([
    for (final x in _items) x.id == i.id ? x.copyWith(done: !x.done) : x,
  ]);

  void _remove(CheckItem i) => _set([
    for (final x in _items)
      if (x.id != i.id) x,
  ]);

  void _startEdit(CheckItem i) => setState(() {
    _editing = i.id;
    _edit.text = i.text;
  });

  void _finishEdit() {
    final id = _editing;
    if (id == null) return;
    final text = _edit.text.trim();
    setState(() => _editing = null);
    final i = _items.where((x) => x.id == id).firstOrNull;
    if (i == null || text == i.text) return;
    if (text.isEmpty) {
      _remove(i);
    } else {
      _set([for (final x in _items) x.id == id ? x.copyWith(text: text) : x]);
    }
  }

  /// [to] is where it ends up, the moved item already taken out.
  void _move(int from, int to) {
    final next = [..._items];
    final i = next.removeAt(from);
    next.insert(to.clamp(0, next.length), i);
    _set(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final done = _items.where((i) => i.done).length;
    final total = _items.length;
    final enabled = widget.enabled;
    final heading = theme.textTheme.titleSmall?.copyWith(
      fontSize: widget.compactHeader ? 12 : 14,
      fontWeight: FontWeight.w700,
      letterSpacing: widget.compactHeader ? .4 : null,
      color: widget.compactHeader ? c.textMuted : null,
    );
    return Column(
      key: const ValueKey('checklist'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              widget.compactHeader ? 'CHECKLIST' : 'Checklist',
              style: heading,
            ),
            if (total > 0) ...[
              const SizedBox(width: 8),
              Text(
                '$done of $total',
                key: const ValueKey('checklist-count'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: done == total ? c.positiveFg : c.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
        if (total > 0) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: done / total),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => LinearProgressIndicator(
                key: const ValueKey('checklist-progress'),
                value: v,
                minHeight: 4,
                backgroundColor: c.track,
                color: done == total ? c.positiveFg : c.accent,
              ),
            ),
          ),
          const SizedBox(height: 6),
          // Dialogs (the new-task editor) measure their content first; a
          // list can't be measured without building every row, so it
          // answers from its real layout instead.
          _Unmeasured(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _items.length,
              onReorderItem: enabled ? _move : (_, _) {},
              proxyDecorator: (child, _, _) => Material(
                color: c.surfaceRaised,
                elevation: 3,
                borderRadius: BorderRadius.circular(Dt.rSm),
                child: child,
              ),
              itemBuilder: (context, i) =>
                  _row(context, theme, c, _items[i], i, enabled),
            ),
          ),
        ],
        if (enabled && total < CheckItem.max)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            // Several lines pasted at once each become an item, so the
            // field keeps line breaks; Enter adds what's typed.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): _addItem,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _addItem,
              },
              child: TextField(
                key: const ValueKey('checklist-add'),
                controller: _add,
                focusNode: _addFocus,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _addItem(),
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: total == 0
                      ? 'Add a step (Enter adds the next)'
                      : 'Add an item',
                  prefixIcon: Icon(Icons.add, size: 18, color: c.textMuted),
                  suffixIcon: ValueListenableBuilder(
                    valueListenable: _add,
                    builder: (context, v, _) => v.text.trim().isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            key: const ValueKey('checklist-add-button'),
                            tooltip: 'Add',
                            onPressed: _addItem,
                            icon: const Icon(Icons.keyboard_return, size: 16),
                          ),
                  ),
                ),
              ),
            ),
          ),
        if (!enabled && widget.disabledNote != null && total > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              widget.disabledNote!,
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    ThemeData theme,
    Clarity c,
    CheckItem item,
    int index,
    bool enabled,
  ) {
    final editing = _editing == item.id;
    final text = Text(
      item.text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: item.done ? c.textMuted : c.text,
        decoration: item.done ? TextDecoration.lineThrough : null,
        decorationColor: c.textMuted,
      ),
    );
    return Padding(
      key: ValueKey('checklist-item-${item.id}'),
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: _Hover(
        builder: (hover) => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 18,
              child: enabled && (hover || editing)
                  ? ReorderableDragStartListener(
                      index: index,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Icon(
                          Icons.drag_indicator,
                          size: 16,
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : null,
            ),
            SizedBox.square(
              dimension: 32,
              child: Checkbox(
                key: ValueKey('checklist-tick-${item.id}'),
                value: item.done,
                onChanged: enabled ? (_) => _toggle(item) : null,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: editing
                  ? CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.escape): () =>
                            setState(() => _editing = null),
                      },
                      child: TextField(
                        key: ValueKey('checklist-edit-${item.id}'),
                        controller: _edit,
                        autofocus: true,
                        maxLength: 300,
                        onSubmitted: (_) => _finishEdit(),
                        onTapOutside: (_) => _finishEdit(),
                        decoration: const InputDecoration(
                          isDense: true,
                          counterText: '',
                        ),
                      ),
                    )
                  : enabled
                  ? InkWell(
                      key: ValueKey('checklist-text-${item.id}'),
                      borderRadius: BorderRadius.circular(Dt.rSm),
                      onTap: () => _startEdit(item),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 2,
                        ),
                        child: text,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: text,
                    ),
            ),
            if (enabled)
              AnimatedOpacity(
                duration: const Duration(milliseconds: 100),
                opacity: hover ? 1 : 0,
                child: IconButton(
                  key: ValueKey('checklist-remove-${item.id}'),
                  tooltip: 'Remove',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _remove(item),
                  icon: Icon(Icons.close, size: 16, color: c.textMuted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether the pointer is over it (always true on touch screens, so what
/// shows on hover is still reachable).
class _Hover extends StatefulWidget {
  const _Hover({required this.builder});
  final Widget Function(bool hover) builder;

  @override
  State<_Hover> createState() => _HoverState();
}

class _HoverState extends State<_Hover> {
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    final touch = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    if (touch) return widget.builder(true);
    return MouseRegion(
      onEnter: (_) => setState(() => _on = true),
      onExit: (_) => setState(() => _on = false),
      child: widget.builder(_on),
    );
  }
}

/// Lets a shrink-wrapped list sit inside a dialog that measures its content
/// before laying it out: asked for a size it hasn't got, it says nothing
/// (zero) rather than failing, and its parent's real constraints decide.
class _Unmeasured extends SingleChildRenderObjectWidget {
  const _Unmeasured({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderUnmeasured();
}

class _RenderUnmeasured extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.smallest;
}
