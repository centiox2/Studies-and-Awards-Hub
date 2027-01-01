import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/converter/converter_problem.dart' show sizeInWords;
import '../../services/form_previews.dart';
import '../../services/office_forms.dart';
import '../../services/message_templates.dart' show topicMost;
import '../../services/risky_files.dart';
import '../../widgets/parts/parts.dart';
import '../../services/usage/usage.dart';
import 'tool_library.dart' show TopicField;

/// Chooses a file for a form; null when they changed their mind. Tests give
/// their own.
@visibleForTesting
Future<(String, Uint8List)?> Function() pickFormFile = _pick;

Future<(String, Uint8List)?> _pick() async {
  final picked = await FilePicker.platform.pickFiles(
    withData: true,
    dialogTitle: 'Choose the form',
  );
  final f = picked?.files.firstOrNull;
  final bytes = f?.bytes;
  return f == null || bytes == null ? null : (f.name, bytes);
}

/// Adds a form, or changes [now]. [topic]: the group to begin in.
Future<void> showFormEditor(
  BuildContext context, {
  OfficeForm? now,
  String? topic,
}) => Usage.form(
  'office-form',
  () => showAppWindow<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _FormEditor(now: now, topic: topic),
  ),
);

class _FormEditor extends ConsumerStatefulWidget {
  const _FormEditor({this.now, this.topic});

  final OfficeForm? now;
  final String? topic;

  @override
  ConsumerState<_FormEditor> createState() => _FormEditorState();
}

class _FormEditorState extends ConsumerState<_FormEditor> {
  late final _name = TextEditingController(text: widget.now?.name);
  late final _topic = TextEditingController(
    text: widget.now?.topic ?? widget.topic,
  );
  late final _note = TextEditingController(text: widget.now?.note);
  late final _link = TextEditingController(text: widget.now?.link);
  late bool _online = widget.now?.link != null;
  (String, Uint8List)? _file;
  bool _busy = false;
  String? _wrongName;
  String? _wrongTopic;
  String? _wrongNote;
  String? _wrongWhat;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    _note.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final (String, Uint8List)? file;
    try {
      file = await pickFormFile();
    } catch (_) {
      if (mounted) {
        setState(() => _wrongWhat = 'The file chooser didn’t open. Try again.');
      }
      return;
    }
    if (file == null || !mounted) return;
    final (name, bytes) = file;
    setState(() {
      _wrongWhat = riskyFileName(name)
          ? 'Programs and scripts can’t be added. Choose a document, photo or '
                'PDF.'
          : bytes.isEmpty
          ? 'That file is empty. Choose another.'
          : bytes.length > formBytesMost
          ? 'That file is ${sizeInWords(bytes.length)}. The most is 10 MB: '
                'make it smaller in the Converter first.'
          : null;
      if (_wrongWhat != null) return;
      _file = file;
      // Its own name, to begin with.
      if (_name.text.trim().isEmpty) {
        final dot = name.lastIndexOf('.');
        final own = (dot > 0 ? name.substring(0, dot) : name)
            .replaceAll(RegExp(r'[_\s]+'), ' ')
            .trim();
        _name.text = own.length > formNameMost
            ? own.substring(0, formNameMost).trim()
            : own;
      }
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim(), topic = _topic.text.trim();
    final note = _note.text.trim();
    final link = _online ? formLink(_link.text) : null;
    final hadFile = widget.now?.fileName != null;
    setState(() {
      _error = null;
      _wrongName = name.isEmpty
          ? 'Give it a name.'
          : name.length > formNameMost
          ? 'Keep the name under $formNameMost characters.'
          : null;
      _wrongTopic = topic.length > topicMost
          ? 'Keep the group under $topicMost characters.'
          : null;
      _wrongNote = note.length > formNoteMost
          ? 'Keep the note under $formNoteMost characters.'
          : null;
      _wrongWhat = _online
          ? link == null
                ? 'Write the whole link, like example.com/form.'
                : null
          : _file == null && !hadFile
          ? 'Choose the file.'
          : null;
    });
    if ((_wrongName ?? _wrongTopic ?? _wrongNote ?? _wrongWhat) != null) {
      return;
    }
    setState(() => _busy = true);
    final previews = ref.read(formPreviewsProvider);
    try {
      await ref
          .read(officeFormsProvider.notifier)
          .change(
            (s) => s.save(
              id: widget.now?.id,
              name: name,
              topic: topic,
              note: note,
              link: link,
              file: _online ? null : _file,
            ),
          );
      // (Once the new file is there, or the old one would be drawn again.)
      if (widget.now?.id case final id? when _file != null) {
        previews.forget(id);
      }
      Usage.saved('office-form');
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeFormError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = widget.now;
    // Kept alive under the window: what's saved goes back to the page.
    final all = ref.watch(officeFormsProvider).value;
    final file = _file?.$1 ?? (_online ? null : now?.fileName);
    return AppWindow(
      key: const ValueKey('form-editor'),
      title: now == null ? 'Add a form' : 'Change form',
      main: AppButton(
        'Save',
        key: const ValueKey('form-save-it'),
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
              key: const ValueKey('form-error'),
              title: error,
              tone: Tone.red,
            ),
            const SizedBox(height: Dt.s16),
          ],
          AppSegments<bool>(
            expand: true,
            selected: _online,
            onChanged: (online) => setState(() {
              _online = online;
              _wrongWhat = null;
            }),
            options: const [
              (false, 'A file', ValueKey('form-is-file')),
              (true, 'A link', ValueKey('form-is-link')),
            ],
          ),
          const SizedBox(height: Dt.s12),
          if (_online)
            AppTextField(
              'Link',
              key: const ValueKey('form-link'),
              controller: _link,
              action: TextInputAction.next,
              keyboard: TextInputType.url,
              icon: AppIcons.copyLink,
              example: 'example.com/form',
              hint: 'The page the client fills in, like a Google Form.',
              error: _wrongWhat,
            )
          else
            AppPickField(
              'File',
              key: const ValueKey('form-file'),
              value: file,
              example: 'Choose a PDF, Word file or photo',
              icon: AppIcons.attach,
              error: _wrongWhat,
              onPressed: _busy ? null : _choose,
            ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Name',
            key: const ValueKey('form-name'),
            controller: _name,
            action: TextInputAction.next,
            example: 'Client details form',
            error: _wrongName,
          ),
          const SizedBox(height: Dt.s16),
          TopicField(
            controller: _topic,
            topics: all?.topics ?? const [],
            example: 'New clients',
            error: _wrongTopic,
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Note',
            key: const ValueKey('form-note'),
            controller: _note,
            optional: true,
            lines: 2,
            keyboard: TextInputType.multiline,
            example: 'What it’s for, or how to fill it in',
            error: _wrongNote,
          ),
          const SizedBox(height: Dt.s12),
          TrText(
            'Everyone in the office can send it.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
