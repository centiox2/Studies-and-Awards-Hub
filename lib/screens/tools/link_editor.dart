import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/message_templates.dart' show topicMost;
import '../../services/office_links.dart';
import '../../widgets/parts/parts.dart';
import '../../services/usage/usage.dart';
import 'tool_library.dart' show TopicField;

/// Adds a link, or changes [now]. [topic]: the group to begin in.
Future<void> showLinkEditor(
  BuildContext context, {
  OfficeLink? now,
  String? topic,
}) => Usage.form(
  'link',
  () => showAppWindow<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _LinkEditor(now: now, topic: topic),
  ),
);

class _LinkEditor extends ConsumerStatefulWidget {
  const _LinkEditor({this.now, this.topic});

  final OfficeLink? now;
  final String? topic;

  @override
  ConsumerState<_LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends ConsumerState<_LinkEditor> {
  late final _link = TextEditingController(text: widget.now?.link);
  late final _name = TextEditingController(text: widget.now?.name);
  late final _topic = TextEditingController(
    text: widget.now?.topic ?? widget.topic,
  );
  late final _note = TextEditingController(text: widget.now?.note);
  bool _busy = false;
  String? _wrongLink;
  String? _wrongName;
  String? _wrongTopic;
  String? _wrongNote;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    _name.dispose();
    _topic.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final link = officeLink(_link.text);
    final name = _name.text.trim(), topic = _topic.text.trim();
    final note = _note.text.trim();
    setState(() {
      _error = null;
      _wrongLink = link == null
          ? 'Write the whole link, like example.com/visa.'
          : null;
      _wrongName = name.isEmpty
          ? 'Give it a name.'
          : name.length > linkNameMost
          ? 'Keep the name under $linkNameMost characters.'
          : null;
      _wrongTopic = topic.length > topicMost
          ? 'Keep the group under $topicMost characters.'
          : null;
      _wrongNote = note.length > linkNoteMost
          ? 'Keep the note under $linkNoteMost characters.'
          : null;
    });
    if (link == null || (_wrongName ?? _wrongTopic ?? _wrongNote) != null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(officeLinksProvider.notifier)
          .change(
            (s) => s.save(
              id: widget.now?.id,
              name: name,
              topic: topic,
              note: note,
              link: link,
            ),
          );
      Usage.saved('link');
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeLinkError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Kept alive under the window: what's saved goes back to the page.
    final all = ref.watch(officeLinksProvider).value;
    return AppWindow(
      key: const ValueKey('link-editor'),
      title: widget.now == null ? 'Add a link' : 'Change link',
      main: AppButton(
        'Save',
        key: const ValueKey('link-save-it'),
        kind: ButtonKind.main,
        working: _busy,
        onPressed: _save,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final error?) ...[
            AppNote(
              key: const ValueKey('link-error'),
              title: error,
              tone: Tone.red,
            ),
            const SizedBox(height: Dt.s16),
          ],
          AppTextField(
            'Link',
            key: const ValueKey('link-address'),
            controller: _link,
            keyboard: TextInputType.url,
            icon: AppIcons.copyLink,
            example: 'example.com/visa',
            autofocus: widget.now == null,
            action: TextInputAction.next,
            error: _wrongLink,
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Name',
            key: const ValueKey('link-name'),
            controller: _name,
            example: 'German visa portal',
            action: TextInputAction.next,
            error: _wrongName,
          ),
          const SizedBox(height: Dt.s16),
          TopicField(
            controller: _topic,
            topics: (all ?? const OfficeLinks([])).choices,
            example: 'Germany',
            error: _wrongTopic,
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Note',
            key: const ValueKey('link-note'),
            controller: _note,
            optional: true,
            lines: 2,
            keyboard: TextInputType.multiline,
            example: 'What it’s for, or what to have at hand',
            error: _wrongNote,
          ),
          const SizedBox(height: Dt.s12),
          TrText(
            'Everyone in the office sees it. Don’t write passwords here.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
