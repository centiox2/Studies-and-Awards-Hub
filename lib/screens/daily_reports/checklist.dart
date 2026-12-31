import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../widgets/app_dialog.dart';
import 'chat/chat_style.dart' show ChatColors;
import '../../state/app_state.dart';
import '../../widgets/mentions.dart';
import '../../widgets/unmeasured.dart';
import '../../widgets/motion.dart';
import '../inbox/pick_things.dart' show PickIcon;
import 'checklist_links.dart';
import '../../services/spell_check.dart';
import '../../services/todo_model.dart' show cutText;
import '../../l10n/words.dart';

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
    this.inPanel = false,
    this.canTick,
    this.canAdd,
    this.canChange,
    this.people = const [],
    this.links,
    this.documents = false,
    this.title = 'Checklist',
  });

  /// A visa task's documents: new steps get match words from their name,
  /// and steps without words say they're ticked by hand.
  final bool documents;

  /// The heading ("Checklist", "Documents to check").
  final String title;

  /// What steps can be about: payments, records, files (and students linked
  /// before); null: nothing is offered.
  final ChecklistLinks? links;

  /// Who can be tagged in a step (@name); none: tags aren't offered.
  final List<MentionPerson> people;

  final List<CheckItem> items;
  final ValueChanged<List<CheckItem>> onChanged;

  /// False: shown, not changed (sent for review, or no right to).
  final bool enabled;

  /// Why it can't be changed, under it.
  final String? disabledNote;

  /// In the task's panel, often half its width: a line to write on in
  /// place of a box, and each step's actions in one menu.
  final bool inPanel;

  /// Finer than [enabled] (each defaults to it): the person doing a task
  /// ticks and adds steps; whoever gave it adds, changes and removes them.
  final bool? canTick;
  final bool? canAdd;
  final bool? canChange;

  @override
  State<ChecklistEditor> createState() => _ChecklistEditorState();
}

class _ChecklistEditorState extends State<ChecklistEditor> {
  final _add = MentionController();
  final _addFocus = FocusNode();

  /// What the step being typed is about: it's on it once it's added.
  CheckItem _next = const CheckItem(id: 'new', text: '');

  /// The item whose text is being changed.
  String? _editing;
  final _edit = MentionController();

  @override
  void dispose() {
    _add.dispose();
    _addFocus.dispose();
    _edit.dispose();
    super.dispose();
  }

  List<CheckItem> get _items => widget.items;

  /// [field] with @name suggestions, when there are people to tag.
  Widget _tags(
    String keyPrefix,
    TextEditingController controller,
    Widget field,
  ) => widget.people.isEmpty
      ? field
      : MentionAutocomplete(
          controller: controller,
          people: widget.people,
          keyPrefix: keyPrefix,
          child: field,
        );

  void _set(List<CheckItem> next) => widget.onChanged(List.unmodifiable(next));

  void _addItem() {
    // Several lines pasted at once: an item each.
    final lines = [
      for (final l in _add.text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    // Only something attached: the step is called that.
    if (lines.isEmpty) {
      final name = _nameOfFirst(_next);
      if (name == null) return;
      lines.add(name);
    }
    final room = CheckItem.max - _items.length;
    if (room <= 0) return;
    _set([
      ..._items,
      for (final (n, l) in lines.take(room).indexed)
        CheckItem(
          id: CheckItem.newId(),
          text: cutText(l, 300),
          match: widget.documents ? defaultMatchWords(l) : const [],
          // Several pasted at once: it goes with the first.
          payments: n == 0 ? _next.payments : const [],
          records: n == 0 ? _next.records : const [],
          files: n == 0 ? _next.files : const [],
        ),
    ]);
    setState(() => _next = const CheckItem(id: 'new', text: ''));
    _add.clear();
    _addFocus.requestFocus();
  }

  void _replace(CheckItem i) =>
      _set([for (final x in _items) x.id == i.id ? i : x]);

  /// The step as it is now: the one being typed, or one of the list (its
  /// newest, as it may have changed while something was picked).
  CheckItem _now(CheckItem i) => i.id == _next.id
      ? _next
      : _items.where((x) => x.id == i.id).firstOrNull ?? i;

  void _put(CheckItem i) =>
      i.id == _next.id ? setState(() => _next = i) : _replace(i);

  Future<void> _linkPayment(CheckItem i) async {
    final id = await widget.links!.pickPayment!(context, i.payments.toSet());
    if (id == null || !mounted) return;
    final now = _now(i);
    if (now.payments.contains(id)) return;
    if (now.payments.length >= CheckItem.maxLinks) return;
    _put(now.copyWith(payments: [...now.payments, id]));
  }

  Future<void> _linkRecord(CheckItem i) async {
    final r = await widget.links!.pickRecord!(context, i.records);
    if (r == null || !mounted) return;
    final now = _now(i);
    if (now.records.contains(r)) return;
    if (now.records.length >= CheckItem.maxLinks) return;
    _put(now.copyWith(records: [...now.records, r]));
  }

  Future<void> _attachFiles(CheckItem i) async {
    final ids = await widget.links!.addFiles!();
    if (ids.isEmpty || !mounted) return;
    final now = _now(i);
    _put(
      now.copyWith(
        files: {...now.files, ...ids}.take(CheckItem.maxLinks).toList(),
      ),
    );
  }

  /// What a step with no words of its own is called.
  String? _nameOfFirst(CheckItem i) {
    final links = widget.links;
    if (links == null) return null;
    if (i.records.firstOrNull case final r?) {
      return links.recordName?.call(r) ?? 'From Airtable';
    }
    if (i.payments.firstOrNull case final p?) {
      return links.paymentName?.call(p) ?? 'A payment';
    }
    if (i.files.firstOrNull case final f?) {
      return links.fileName?.call(f) ?? 'A file';
    }
    return null;
  }

  /// "Link a payment", "Link a record", "Attach a file": those that can be.
  List<PopupMenuEntry<void>> _linkMenu(CheckItem i) {
    final links = widget.links;
    if (links == null) return const [];
    PopupMenuItem<void> row(
      String key,
      IconData icon,
      Tone tone,
      String label,
      void Function(CheckItem) run,
    ) => PopupMenuItem(
      key: ValueKey('checklist-link-$key-${i.id}'),
      height: 44,
      onTap: () => run(i),
      child: Row(
        children: [
          PickIcon(icon, tone, size: 28),
          const SizedBox(width: 12),
          Flexible(child: Text(label)),
        ],
      ),
    );
    return [
      if (links.pickRecord != null)
        row(
          'record',
          Icons.table_chart_outlined,
          Tone.green,
          'Link from Airtable',
          _linkRecord,
        ),
      if (links.pickPayment != null)
        row(
          'payment',
          Icons.payments_outlined,
          Tone.amber,
          'Link a payment',
          _linkPayment,
        ),
      if (links.addFiles != null)
        row(
          'file',
          Icons.attach_file_rounded,
          Tone.blue,
          'Attach a file',
          _attachFiles,
        ),
    ];
  }

  /// What the step is about, as small chips: press one to open it, ✕ takes
  /// it off.
  Widget? _linkChips(ThemeData theme, Clarity c, CheckItem item, bool enabled) {
    final links = widget.links;
    if (links == null || !item.linked) return null;
    Widget chip(
      String key,
      IconData icon,
      Tone tone,
      String label, {
      VoidCallback? open,
      VoidCallback? remove,
    }) {
      final look = c.tone(tone);
      final radius = BorderRadius.circular(Dt.rPill);
      return FadeSlideIn(
        key: ValueKey(key),
        child: Material(
          color: look.bg,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: open,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, 3, remove == null ? 9 : 3, 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: look.fg),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: look.fg,
                        ),
                      ),
                    ),
                    if (remove != null)
                      Tooltip(
                        message: 'Take it off',
                        child: InkWell(
                          borderRadius: radius,
                          onTap: remove,
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Icon(Icons.close, size: 13, color: look.fg),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    List<T> without<T>(List<T> all, T one) => [
      for (final x in all)
        if (x != one) x,
    ];
    VoidCallback? off(CheckItem Function(CheckItem now) to) =>
        enabled ? () => _put(to(_now(item))) : null;
    final paymentNames = links.paymentName;
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final s in item.students)
            chip(
              'checklist-student-${item.id}-$s',
              Icons.school_outlined,
              Tone.purple,
              s,
              remove: off((i) => i.copyWith(students: without(i.students, s))),
            ),
          for (final r in item.records)
            chip(
              'checklist-record-${item.id}-${r.rec}',
              Icons.table_chart_outlined,
              Tone.green,
              links.recordName?.call(r) ?? 'From Airtable',
              open: links.openRecord == null
                  ? null
                  : () => links.openRecord!(context, r),
              remove: off((i) => i.copyWith(records: without(i.records, r))),
            ),
          // Those who don't see transactions see how many there are.
          if (paymentNames == null && item.payments.isNotEmpty)
            chip(
              'checklist-payments-${item.id}',
              Icons.payments_outlined,
              Tone.amber,
              item.payments.length == 1
                  ? '1 payment'
                  : '${item.payments.length} payments',
            )
          else if (paymentNames != null)
            for (final id in item.payments)
              chip(
                'checklist-payment-${item.id}-$id',
                Icons.payments_outlined,
                Tone.amber,
                paymentNames(id) ?? 'Payment no longer on Revenue',
                open: links.openPayment == null || paymentNames(id) == null
                    ? null
                    : () => links.openPayment!(context, id),
                remove: off(
                  (i) => i.copyWith(payments: without(i.payments, id)),
                ),
              ),
          for (final id in item.files)
            chip(
              'checklist-file-${item.id}-$id',
              Icons.attach_file_rounded,
              Tone.blue,
              links.fileName?.call(id) ?? 'A file',
              open: links.openFile == null || links.fileName?.call(id) == null
                  ? null
                  : () => links.openFile!(id),
              remove: off((i) => i.copyWith(files: without(i.files, id))),
            ),
        ],
      ),
    );
  }

  void _toggle(CheckItem i) =>
      _set([for (final x in _items) x.id == i.id ? x.ticked(!x.done) : x]);

  /// Whoever gave a visa task changes the words a document is looked for
  /// by in Drive.
  Future<void> _editWords(CheckItem i) async {
    final words = await showMatchWordsDialog(context, i.text, i.match);
    if (words == null || !mounted) return;
    final now = _items.where((x) => x.id == i.id).firstOrNull ?? i;
    _replace(now.copyWith(match: words));
  }

  /// A visa document's line: the words it's looked for by in Drive, and
  /// whether the Drive check found it.
  Widget? _docLine(ThemeData theme, Clarity c, CheckItem item, bool change) {
    if (!item.isDocument) {
      if (!widget.documents) return null;
      // Something to confirm: a person ticks it (unless words are added).
      final hand = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.back_hand_outlined, size: 13, color: c.textMuted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              change
                  ? 'Ticked by hand · add words to find it in Drive'
                  : 'Ticked by hand',
              style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
            ),
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 4),
        child: change
            ? InkWell(
                key: ValueKey('checklist-words-${item.id}'),
                borderRadius: BorderRadius.circular(Dt.rSm),
                onTap: () => _editWords(item),
                child: hand,
              )
            : KeyedSubtree(
                key: ValueKey('checklist-words-${item.id}'),
                child: hand,
              ),
      );
    }
    final found = item.done && item.auto;
    final label = Text(
      'Looks for “${item.match.join('”, “')}”',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelSmall?.copyWith(color: c.textMuted),
    );
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (found)
            Container(
              key: ValueKey('checklist-found-${item.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: c.positiveBg,
                borderRadius: BorderRadius.circular(Dt.rPill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_done_outlined,
                    size: 13,
                    color: c.positiveFg,
                  ),
                  const SizedBox(width: 4),
                  TrText(
                    'Found in Drive',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: c.positiveFg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: change
                ? InkWell(
                    key: ValueKey('checklist-words-${item.id}'),
                    borderRadius: BorderRadius.circular(Dt.rSm),
                    onTap: () => _editWords(item),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.manage_search, size: 14, color: c.textMuted),
                        const SizedBox(width: 4),
                        Flexible(child: label),
                        const SizedBox(width: 4),
                        Icon(Icons.edit_outlined, size: 12, color: c.textMuted),
                      ],
                    ),
                  )
                : Row(
                    key: ValueKey('checklist-words-${item.id}'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.manage_search, size: 14, color: c.textMuted),
                      const SizedBox(width: 4),
                      Flexible(child: label),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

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
    final tick = widget.canTick ?? widget.enabled;
    final add = widget.canAdd ?? widget.enabled;
    final change = widget.canChange ?? widget.enabled;
    final links = widget.links;
    final heading = theme.textTheme.titleSmall?.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
    );
    return Column(
      key: const ValueKey('checklist'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Flexible(child: Text(widget.title, style: heading)),
            if (total > 0) ...[
              const SizedBox(width: 8),
              Text(
                '$done of $total',
                key: const ValueKey('checklist-count'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: total > 0 && done == total
                      ? c.positiveFg
                      : c.textMuted,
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
          Unmeasured(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _items.length,
              onReorderItem: change ? _move : (_, _) {},
              proxyDecorator: (child, _, _) => Material(
                color: c.surfaceRaised,
                elevation: 3,
                borderRadius: BorderRadius.circular(Dt.rSm),
                child: child,
              ),
              itemBuilder: (context, i) =>
                  _row(context, theme, c, _items[i], i, tick, change),
            ),
          ),
        ],
        if (add && total < CheckItem.max)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            // Several lines pasted at once each become an item, so the
            // field keeps line breaks; Enter adds what's typed.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): _addItem,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _addItem,
              },
              child: _afterPlus(
                c,
                _tags(
                  'checklist-mention',
                  _add,
                  TextField(
                    key: const ValueKey('checklist-add'),
                    controller: _add,
                    focusNode: _addFocus,
                    minLines: 1,
                    maxLines: 4,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    spellCheckConfiguration: AppSpellCheck.configuration,
                    contextMenuBuilder: spellCheckMenu,
                    onSubmitted: (_) => _addItem(),
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: widget.documents
                          ? 'Add a document, then press Enter'
                          : 'Add a step, then press Enter',
                      hintMaxLines: 2,
                      filled: widget.inPanel ? false : null,
                      contentPadding: widget.inPanel
                          ? const EdgeInsets.symmetric(vertical: 9)
                          : null,
                      border: widget.inPanel ? _under(c.border) : null,
                      enabledBorder: widget.inPanel ? _under(c.border) : null,
                      focusedBorder: widget.inPanel ? _under(c.text) : null,
                      prefixIcon: widget.inPanel
                          ? null
                          : Icon(Icons.add, size: 18, color: c.textMuted),
                      suffixIconConstraints: widget.inPanel
                          ? const BoxConstraints(minHeight: 34)
                          : null,
                      suffixIcon: ValueListenableBuilder(
                        valueListenable: _add,
                        builder: (context, v, _) => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (links?.any ?? false)
                              PopupMenuButton<void>(
                                key: const ValueKey('checklist-attach'),
                                tooltip: 'Link Airtable, a payment or a file',
                                padding: EdgeInsets.zero,
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(34, 34),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: Icon(
                                  Icons.add_link_rounded,
                                  size: 19,
                                  color: c.textSecondary,
                                ),
                                itemBuilder: (_) => _linkMenu(_next),
                              ),
                            if (v.text.trim().isNotEmpty || _next.linked)
                              IconButton(
                                key: const ValueKey('checklist-add-button'),
                                tooltip: 'Add',
                                onPressed: _addItem,
                                icon: const Icon(
                                  Icons.keyboard_return,
                                  size: 16,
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
          ),
        if (add && total < CheckItem.max)
          SmoothSize(
            child: switch (_linkChips(theme, c, _next, true)) {
              final chips? => Padding(
                key: const ValueKey('checklist-next-links'),
                padding: EdgeInsets.only(left: widget.inPanel ? 33 : 0, top: 8),
                child: chips,
              ),
              null => const SizedBox(width: double.infinity),
            },
          ),
        if (!tick &&
            !add &&
            !change &&
            widget.disabledNote != null &&
            total > 0)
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

  /// In a task: the field for a new step, its "+" where a step has its
  /// tick.
  Widget _afterPlus(Clarity c, Widget field) => !widget.inPanel
      ? field
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(Dt.rSm),
              onTap: _addFocus.requestFocus,
              // The field itself is where Tab goes.
              canRequestFocus: false,
              excludeFromSemantics: true,
              child: SizedBox(
                width: 26,
                // As tall as one line of the field.
                height: Theme.of(context).visualDensity == VisualDensity.compact
                    ? 32
                    : 36,
                child: Icon(
                  Icons.add,
                  size: 19,
                  color: ChatColors.of(context).link,
                ),
              ),
            ),
            const SizedBox(width: 7),
            Expanded(child: field),
          ],
        );

  static InputBorder _under(Color color) =>
      UnderlineInputBorder(borderSide: BorderSide(color: color));

  Widget _row(
    BuildContext context,
    ThemeData theme,
    Clarity c,
    CheckItem item,
    int index,
    bool tick,
    bool enabled,
  ) {
    final editing = _editing == item.id;
    // Whoever adds or changes steps can put something on them, or take it
    // off.
    final canUnlink =
        widget.links != null &&
        ((widget.canAdd ?? widget.enabled) ||
            (widget.canChange ?? widget.enabled));
    final canLink = canUnlink && widget.links!.any;
    final text = MentionText(
      item.text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: item.done ? c.textMuted : c.text,
        decoration: item.done ? TextDecoration.lineThrough : null,
        decorationColor: c.textMuted,
      ),
    );
    Widget handle(bool hover) => SizedBox(
      width: 18,
      child: enabled && (hover || editing)
          ? ReorderableDragStartListener(
              index: index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Icon(Icons.drag_indicator, size: 16, color: c.textMuted),
              ),
            )
          : null,
    );
    return Padding(
      key: ValueKey('checklist-item-${item.id}'),
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: _Hover(
        builder: (hover) => Row(
          // In a task, beside the first line of a long step.
          crossAxisAlignment: widget.inPanel
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            if (!widget.inPanel) handle(hover),
            SizedBox(
              width: widget.inPanel ? 26 : 32,
              height: 32,
              child: Checkbox(
                key: ValueKey('checklist-tick-${item.id}'),
                value: item.done,
                onChanged: tick ? (_) => _toggle(item) : null,
                // Ticked: a green box, paler when it can't be changed.
                fillColor: WidgetStateProperty.resolveWith((s) {
                  if (!s.contains(WidgetState.selected)) {
                    return Colors.transparent;
                  }
                  final green = Clarity.light.green.solid;
                  return s.contains(WidgetState.disabled)
                      ? Color.alphaBlend(green.withValues(alpha: .6), c.surface)
                      : green;
                }),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            SizedBox(width: widget.inPanel ? 7 : 4),
            Expanded(
              child: _withChips(
                _joined(
                  _docLine(theme, c, item, enabled),
                  _linkChips(theme, c, item, canUnlink),
                ),
                editing
                    ? CallbackShortcuts(
                        bindings: {
                          const SingleActivator(
                            LogicalKeyboardKey.escape,
                          ): () =>
                              setState(() => _editing = null),
                        },
                        child: _tags(
                          'checklist-edit-mention',
                          _edit,
                          TextField(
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
            ),
            if (widget.inPanel && enabled)
              SizedBox(height: 32, child: handle(hover)),
            if (canLink || (widget.inPanel && enabled))
              AnimatedOpacity(
                duration: const Duration(milliseconds: 100),
                opacity: hover ? 1 : 0,
                alwaysIncludeSemantics: true,
                child: PopupMenuButton<void>(
                  key: ValueKey('checklist-link-${item.id}'),
                  tooltip: widget.inPanel
                      ? 'More'
                      : 'Link Airtable, a payment or a file',
                  padding: widget.inPanel
                      ? EdgeInsets.zero
                      : const EdgeInsets.all(8),
                  style: widget.inPanel
                      ? IconButton.styleFrom(
                          minimumSize: const Size(26, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        )
                      : null,
                  icon: Icon(
                    widget.inPanel ? Icons.more_vert_rounded : Icons.add_link,
                    size: 17,
                    color: c.textMuted,
                  ),
                  itemBuilder: (_) => [
                    if (canLink) ..._linkMenu(item),
                    if (widget.inPanel && enabled) ...[
                      if (canLink) const PopupMenuDivider(),
                      PopupMenuItem(
                        key: ValueKey('checklist-remove-${item.id}'),
                        height: 44,
                        onTap: () => _remove(item),
                        child: Row(
                          children: [
                            const PickIcon(
                              Icons.delete_outline_rounded,
                              Tone.red,
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: TrText(
                                'Remove',
                                style: TextStyle(color: c.negativeFg),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (enabled && !widget.inPanel)
              AnimatedOpacity(
                duration: const Duration(milliseconds: 100),
                opacity: hover ? 1 : 0,
                alwaysIncludeSemantics: true,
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

/// Both lines under a step, or the one there is.
Widget? _joined(Widget? a, Widget? b) => a == null
    ? b
    : b == null
    ? a
    : Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [a, b],
      );

/// Asks for the words a visa document is looked for by in Drive file
/// names; null if cancelled, [] to make it something a person ticks.
Future<List<String>?> showMatchWordsDialog(
  BuildContext context,
  String document,
  List<String> words,
) => showAppDialog<List<String>>(
  context: context,
  builder: (_) => _MatchWordsDialog(document: document, words: words),
);

class _MatchWordsDialog extends StatefulWidget {
  const _MatchWordsDialog({required this.document, required this.words});

  final String document;
  final List<String> words;

  @override
  State<_MatchWordsDialog> createState() => _MatchWordsDialogState();
}

class _MatchWordsDialogState extends State<_MatchWordsDialog> {
  late final _text = TextEditingController(text: widget.words.join(', '));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(parseMatchWords(_text.text));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return AppDialog(
      title: Text(widget.document),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('match-words-field'),
              controller: _text,
              autofocus: true,
              maxLength: 300,
              onSubmitted: (_) => _done(),
              decoration: const InputDecoration(
                labelText: 'Words in the file’s name',
                hintText: 'passport, bio page',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Separate them with commas. The client’s Drive folder is '
              'checked every hour (8am–7pm, Monday to Saturday): a file '
              'whose name has one of these ticks it. Leave it empty to tick '
              'it by hand.',
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
        FilledButton(
          key: const ValueKey('match-words-save'),
          onPressed: _done,
          child: const TrText('Save'),
        ),
      ],
    );
  }
}

/// [child] with [chips] under it (a step's students and payments).
Widget _withChips(Widget? chips, Widget child) => chips == null
    ? child
    : Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [child, chips],
      );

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
