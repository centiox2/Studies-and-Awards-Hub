import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/message_templates.dart';
import '../../widgets/parts/parts.dart';
import '../tools/tool_library.dart' show TopicField;
import '../../services/usage/usage.dart';
import 'fill_text.dart';

/// Makes a message template, or changes [now]. [like]: one to begin from;
/// [topic]: the group to begin in.
Future<void> showTemplateEditor(
  BuildContext context, {
  MessageTemplate? now,
  MessageTemplate? like,
  String? topic,
}) => Usage.form(
  'template',
  () => showAppWindow<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TemplateEditor(now: now, like: like, topic: topic),
  ),
);

/// Whether they're sure [t] can go.
Future<bool> askToDeleteTemplate(BuildContext context, MessageTemplate t) =>
    askToDelete(
      context,
      title: 'Delete “${t.name}”?',
      what: t.office
          ? 'Nobody in the office can use it any more. This can’t be undone.'
          : 'This can’t be undone.',
      action: 'Delete template',
      actionKey: const ValueKey('template-delete-sure'),
    );

class _TemplateEditor extends ConsumerStatefulWidget {
  const _TemplateEditor({this.now, this.like, this.topic});

  final MessageTemplate? now;
  final MessageTemplate? like;
  final String? topic;

  @override
  ConsumerState<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends ConsumerState<_TemplateEditor> {
  late final MessageTemplate? _from = widget.now ?? widget.like;
  late final _name = TextEditingController(text: _from?.name);
  late final _topic = TextEditingController(text: _from?.topic ?? widget.topic);
  late final _body = FillController()..text = _from?.body ?? '';
  final _words = FocusNode();
  // (Someone who may gives a new one to everyone, unless they say.)
  late bool _office =
      widget.now?.office ??
      ref.read(messageTemplatesProvider).value?.mayShare ??
      false;
  bool _busy = false;
  String? _wrongName;
  String? _wrongBody;
  String? _wrongTopic;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _body.dispose();
    _topic.dispose();
    _words.dispose();
    super.dispose();
  }

  /// Puts "[first name]" where the cursor is.
  void _put(String what) {
    final v = _body.value;
    final at = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    final words = '[$what]';
    _body.value = TextEditingValue(
      text: v.text.replaceRange(at.start, at.end, words),
      selection: TextSelection.collapsed(offset: at.start + words.length),
    );
    _words.requestFocus();
  }

  Future<void> _do(
    Future<void> Function(MessageTemplatesNotifier n) run,
  ) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await run(ref.read(messageTemplatesProvider.notifier));
      Usage.saved('template');
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeTemplateError(e);
        });
      }
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim(), body = _body.text.trim();
    final topic = _topic.text.trim();
    setState(() {
      _wrongName = name.isEmpty
          ? 'Give it a name.'
          : name.length > templateNameMost
          ? 'Keep the name under $templateNameMost characters.'
          : null;
      _wrongBody = body.isEmpty
          ? 'Write the message.'
          : body.length > templateBodyMost
          ? 'Keep the message under $templateBodyMost characters.'
          : null;
      _wrongTopic = topic.length > topicMost
          ? 'Keep the group under $topicMost characters.'
          : null;
    });
    if ((_wrongName ?? _wrongBody ?? _wrongTopic) != null) return;
    await _do(
      (n) => n.save(
        id: widget.now?.id,
        name: name,
        body: body,
        topic: topic,
        office: _office,
      ),
    );
  }

  Future<void> _delete(MessageTemplate t) async {
    final sure = await askToDeleteTemplate(context, t);
    if (sure && mounted) await _do((n) => n.delete(t.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = widget.now;
    final all = ref.watch(messageTemplatesProvider).value;
    final mayShare = all?.mayShare ?? false;
    return AppWindow(
      key: const ValueKey('template-editor'),
      title: now == null ? 'New template' : 'Change template',
      extra: now == null
          ? null
          : AppButton(
              'Delete',
              key: const ValueKey('template-delete'),
              kind: ButtonKind.delete,
              onPressed: _busy ? null : () => _delete(now),
            ),
      main: AppButton(
        'Save',
        key: const ValueKey('template-save'),
        kind: ButtonKind.main,
        working: _busy,
        onPressed: _save,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            AppNote(
              key: const ValueKey('template-error'),
              title: _error!,
              tone: Tone.red,
            ),
            const SizedBox(height: Dt.s16),
          ],
          AppTextField(
            'Name',
            key: const ValueKey('template-name'),
            controller: _name,
            action: TextInputAction.next,
            example: 'Documents we still need',
            error: _wrongName,
            autofocus: now == null && !context.sizes.isTouch,
          ),
          const SizedBox(height: Dt.s16),
          TopicField(
            controller: _topic,
            topics: all?.topics ?? const [],
            error: _wrongTopic,
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Message',
            key: const ValueKey('template-body'),
            controller: _body,
            focusNode: _words,
            lines: 7,
            keyboard: TextInputType.multiline,
            example: 'Hello [first name], …',
            error: _wrongBody,
          ),
          const SizedBox(height: Dt.s16),
          TrText('Filled in for you', style: theme.textTheme.titleSmall),
          const SizedBox(height: Dt.s8),
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              for (final (what, label) in const [
                (TemplateFill.firstName, 'First name'),
                (TemplateFill.name, 'Full name'),
                (TemplateFill.country, 'Country'),
                (TemplateFill.contact, 'Contact person'),
                (TemplateFill.me, 'My name'),
              ])
                AppChip(
                  label,
                  key: ValueKey('template-put-$what'),
                  selected: false,
                  onTap: () => _put(what),
                ),
            ],
          ),
          const SizedBox(height: Dt.s8),
          TrText(
            'Anything else in square brackets, like [day], is for whoever '
            'sends it to fill in.',
            style: theme.textTheme.bodySmall,
          ),
          if (mayShare || (now?.office ?? false)) ...[
            const SizedBox(height: Dt.s16),
            TickLine(
              'Everyone in the office can use it',
              key: const ValueKey('template-office'),
              on: _office,
              onChanged: (on) => setState(() => _office = on),
            ),
          ],
        ],
      ),
    );
  }
}
