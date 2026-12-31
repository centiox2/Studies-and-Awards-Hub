import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/message_templates.dart';
import '../../widgets/parts/parts.dart';
import '../tools/tool_library.dart' show TopicField;

/// Adds several templates at once, pasted from the document they're in.
Future<void> showTemplatePaste(BuildContext context, {String? topic}) =>
    showAppWindow<void>(
      context: context,
      width: WindowWidth.large,
      barrierDismissible: false,
      builder: (_) => _TemplatePaste(topic: topic),
    );

class _TemplatePaste extends ConsumerStatefulWidget {
  const _TemplatePaste({this.topic});

  final String? topic;

  @override
  ConsumerState<_TemplatePaste> createState() => _TemplatePasteState();
}

class _TemplatePasteState extends ConsumerState<_TemplatePaste> {
  final _text = TextEditingController();
  late final _topic = TextEditingController(text: widget.topic);
  List<NewTemplate> _found = const [];
  bool? _office;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _topic.dispose();
    super.dispose();
  }

  Future<void> _add(bool office) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final long = _found.where((t) => t.body.length > templateBodyMost);
    setState(() {
      _error = _found.isEmpty
          ? 'Paste the messages first.'
          : _found.length > 100
          ? 'That’s ${_found.length}. Paste up to 100 at a time.'
          : long.isNotEmpty
          ? '“${long.first.name}” is over $templateBodyMost characters. Put a '
                'line of dashes between messages.'
          : _topic.text.trim().length > topicMost
          ? 'Keep the group under $topicMost characters.'
          : null;
      _busy = _error == null;
    });
    if (_error != null) return;
    final n = _found.length;
    try {
      await ref
          .read(messageTemplatesProvider.notifier)
          .add(_found, topic: _topic.text.trim(), office: office);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(n == 1 ? 'Added 1 template' : 'Added $n templates'),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeTemplateError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final all = ref.watch(messageTemplatesProvider).value;
    final mayShare = all?.mayShare ?? false;
    final office = mayShare && (_office ?? true);
    final n = _found.length;
    return AppWindow(
      key: const ValueKey('template-paste'),
      title: 'Paste several templates',
      width: WindowWidth.large,
      main: AppButton(
        switch (n) {
          0 => 'Add',
          1 => 'Add 1 template',
          _ => 'Add $n templates',
        },
        key: const ValueKey('paste-add'),
        kind: ButtonKind.main,
        working: _busy,
        onPressed: () => _add(office),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final error?) ...[
            AppNote(
              key: const ValueKey('paste-error'),
              title: error,
              tone: Tone.red,
            ),
            const SizedBox(height: Dt.s16),
          ],
          AppTextField(
            'Messages',
            key: const ValueKey('paste-words'),
            controller: _text,
            lines: 8,
            keyboard: TextInputType.multiline,
            hint:
                'Put a line of dashes (---) or two empty lines between them. '
                'A short first line becomes the name.',
            onChanged: (words) =>
                setState(() => _found = splitTemplates(words)),
          ),
          const SizedBox(height: Dt.s16),
          TopicField(controller: _topic, topics: all?.topics ?? const []),
          if (mayShare) ...[
            const SizedBox(height: Dt.s16),
            TickLine(
              'Everyone in the office can use them',
              key: const ValueKey('paste-office'),
              on: office,
              onChanged: (on) => setState(() => _office = on),
            ),
          ],
          if (n > 0) ...[
            const SizedBox(height: Dt.s20),
            GroupHeading('What will be added', count: n),
            const SizedBox(height: Dt.s8),
            AppRows(
              children: [
                for (final t in _found.take(20))
                  AppListRow(
                    title: t.name,
                    second: t.body.replaceAll(RegExp(r'\s+'), ' '),
                  ),
              ],
            ),
            if (n > 20)
              Padding(
                padding: const EdgeInsets.only(top: Dt.s8),
                child: Text(
                  'and ${n - 20} more',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
