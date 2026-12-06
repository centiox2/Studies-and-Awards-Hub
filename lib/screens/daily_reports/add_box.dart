import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import 'quick_entry.dart';
import 'report_editor.dart';
import 'report_ui.dart';
import '../../services/app_diagnostic_log.dart';

/// The one place work is added: type a task and press Enter or Add task.
/// Words at the end are understood ("Call embassy tomorrow urgent",
/// "Lodged visas 3 done"); "done" sends it for review straight away.
/// More details opens the full form. A pasted list adds one task a line.
class AddBox extends ConsumerStatefulWidget {
  const AddBox({
    super.key,
    required this.meta,
    required this.focusNode,
    required this.onMore,
    this.onDown,
    this.onEscape,
    this.trailing,
  });

  final ReportsMeta meta;

  /// The line (the N key and the 4 pm reminder come here).
  final FocusNode focusNode;

  /// Opens the full form, starting with what was typed.
  final ValueChanged<String> onMore;

  /// Down arrow from the line.
  final VoidCallback? onDown;

  /// Esc: leaves the line (so N, / and the arrow keys work).
  final VoidCallback? onEscape;

  /// One more button at the end of the box, after a divider (wide
  /// screens: "Wrap up my day").
  final Widget? trailing;

  @override
  ConsumerState<AddBox> createState() => _AddBoxState();
}

class _AddBoxState extends ConsumerState<AddBox> {
  final _text = TextEditingController();
  bool _busy = false;

  /// Lines left from the list the earlier version kept on this device.
  List<String> _leftover = const [];

  ReportsMeta get meta => widget.meta;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _loadLeftover();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  // The earlier version held typed lines on this device until "Submit";
  // they're offered here once so nothing typed is lost.
  String? get _leftoverKey {
    final me = ref.read(currentUserProvider)?.id;
    return me == null ? null : 'daily_reports_draft_$me';
  }

  Future<void> _loadLeftover() async {
    final key = _leftoverKey;
    if (key == null) return;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      if (raw == null || !mounted) return;
      final titles = [
        for (final j in (jsonDecode(raw) as List).cast<Map>())
          if ('${j['title'] ?? ''}'.trim().isNotEmpty) '${j['title']}'.trim(),
      ];
      setState(() => _leftover = titles);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('Unsent tasks not read', e, s);
    }
  }

  Future<void> _dropLeftover() async {
    final key = _leftoverKey;
    setState(() => _leftover = const []);
    if (key != null) {
      await (await SharedPreferences.getInstance()).remove(key);
    }
  }

  QuickEntry _parse(String line) => parseQuickEntry(
    line.replaceFirst(RegExp(r'^\s*([-*•]|\d+[.)])\s+'), ''),
    today: meta.today,
    department: meta.myDepartment,
  );

  ActivityReport _task(QuickEntry e) => ActivityReport(
    description: e.title,
    status: e.done ? ReportStatus.done : ReportStatus.toDo,
    urgency: e.urgency ?? TaskUrgency.normal,
    dueDate: e.done ? null : e.due,
    outputs: e.done ? e.outputs : const {},
  );

  Future<void> _add([List<String>? lines]) async {
    if (_busy) return;
    final entries = [
      for (final l in lines ?? [_text.text])
        if (l.trim().isNotEmpty) _parse(l.trim()),
    ].where((e) => e.title.trim().isNotEmpty).toList();
    if (entries.isEmpty) return;
    setState(() => _busy = true);
    final actions = TaskActions(context, ref);
    final saved = <SaveOutcome>[];
    Object? failed;
    for (final e in entries) {
      try {
        saved.add(await actions.save(_task(e), submit: e.done));
      } catch (err) {
        failed = err;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (lines == null && failed == null) _text.clear();
    widget.focusNode.requestFocus();
    if (failed != null) {
      actions.snack(
        saved.isEmpty
            ? describeReportError(failed)
            : 'Added ${saved.length} of ${entries.length}. '
                  '${describeReportError(failed)}',
      );
      return;
    }
    if (saved.length == 1) {
      final o = saved.single;
      o.task.isSubmitted
          ? actions.submitted(o, created: true)
          : actions.added(o);
      return;
    }
    final sent = saved.where((o) => o.task.isSubmitted).length;
    final listed = saved.length - sent;
    final queued = saved.where((o) => o.queued).length;
    actions.snack(
      [
            if (listed > 0) 'Added $listed to your list',
            if (sent > 0) '${listed > 0 ? 'sent' : 'Sent'} $sent for review',
          ].join(', ') +
          (queued == 0 ? '' : ' ($queued not sent yet)'),
      onUndo: () => actions.undoAll(saved, created: true),
    );
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _add();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
        widget.onDown != null) {
      widget.onDown!();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        widget.onEscape != null) {
      widget.onEscape!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// What the words at the end were read as ("Due tomorrow · Urgent").
  String _understood() {
    final line = _text.text.trim();
    if (line.isEmpty) return '';
    final e = _parse(line);
    if (!e.understood) return '';
    final dept = meta.myDepartment;
    return [
      if (e.done) 'Sends for review now',
      if (e.due != null && !e.done)
        dueText(ActivityReport(description: '', dueDate: e.due), meta.today),
      if (e.urgency != null) e.urgency!.label,
      for (final o in e.outputs.entries)
        '${dept?.outputLabel(o.key) ?? o.key}: ${o.value}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final understood = _understood();
    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < rowWide;
        final field = Focus(
          onKeyEvent: _key,
          canRequestFocus: false,
          skipTraversal: true,
          child: TextField(
            key: const ValueKey('quick-task'),
            controller: _text,
            focusNode: widget.focusNode,
            enabled: !_busy,
            // Not single-line, so a pasted list keeps its lines (each one
            // becomes a task); a newline is never kept.
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            inputFormatters: [
              LinesFormatter(onEnter: _add, onLines: (l) => _add(l)),
            ],
            onSubmitted: (_) => _add(),
            style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
            decoration: InputDecoration(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 12,
              ),
              hintText: phone
                  ? 'Add a task'
                  : 'What are you working on? Try “Call embassy tomorrow '
                        'urgent”',
              hintMaxLines: 1,
            ),
          ),
        );
        final more = OutlinedButton(
          key: const ValueKey('add-activity'),
          onPressed: _busy ? null : () => widget.onMore(_text.text.trim()),
          child: const Text('More details'),
        );
        final add = FilledButton(
          key: const ValueKey('quick-add'),
          // Always looks ready; with nothing typed it puts the cursor in
          // the line instead of seeming switched off.
          onPressed: _busy
              ? null
              : _text.text.trim().isEmpty
              ? widget.focusNode.requestFocus
              : () => _add(),
          child: Text(phone ? 'Add' : 'Add task'),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_leftover.isNotEmpty) ...[
              Container(
                key: const ValueKey('leftover-drafts'),
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                decoration: BoxDecoration(
                  color: c.warningBg,
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      'You typed ${_leftover.length} '
                      'task${_leftover.length == 1 ? '' : 's'} earlier that '
                      'weren’t added: ${_leftover.take(3).join('; ')}'
                      '${_leftover.length > 3 ? '…' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.warningFg,
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('leftover-add'),
                      onPressed: _busy
                          ? null
                          : () async {
                              final lines = _leftover;
                              await _dropLeftover();
                              await _add(lines);
                            },
                      child: Text(
                        'Add ${_leftover.length == 1 ? 'it' : 'them'} to my list',
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('leftover-discard'),
                      onPressed: _dropLeftover,
                      child: const Text('Discard'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            Container(
              key: const ValueKey('add-box'),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(Dt.rMd),
              ),
              child: Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 8),
                  if (!phone) ...[more, const SizedBox(width: 8)],
                  add,
                  if (!phone && widget.trailing != null) ...[
                    Container(
                      width: 1,
                      height: 24,
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      color: c.border,
                    ),
                    widget.trailing!,
                  ],
                ],
              ),
            ),
            if (understood.isNotEmpty || phone)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        understood,
                        key: const ValueKey('quick-understood'),
                        style: muted,
                      ),
                    ),
                    if (phone)
                      TextButton(
                        key: const ValueKey('add-activity'),
                        onPressed: _busy
                            ? null
                            : () => widget.onMore(_text.text.trim()),
                        child: const Text('More details'),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Enter (a newline typed) adds; a pasted list of lines adds one item per
/// line. The line never keeps a newline itself.
class LinesFormatter extends TextInputFormatter {
  LinesFormatter({required this.onEnter, required this.onLines});

  final VoidCallback onEnter;
  final ValueChanged<List<String>> onLines;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text.replaceAll('\r', '');
    if (!text.contains('\n')) return newValue;
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    final typedNewline =
        text.length == oldValue.text.length + 1 &&
        text.replaceFirst('\n', '') == oldValue.text;
    if (typedNewline) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onEnter());
      return oldValue;
    }
    if (lines.length <= 1) {
      final one = lines.isEmpty ? '' : lines.single;
      return TextEditingValue(
        text: one,
        selection: TextSelection.collapsed(offset: one.length),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => onLines(lines));
    return TextEditingValue.empty;
  }
}
