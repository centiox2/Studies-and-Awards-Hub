import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/message_templates.dart';
import '../../state/app_state.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import '../templates/message_client.dart';
import '../templates/template_editor.dart';
import '../templates/template_paste.dart';
import 'tool_library.dart';

/// Tools › Templates: the messages the office sends to clients again and
/// again, in groups. Copied with one press, or filled in first.
class TemplatesView extends ConsumerStatefulWidget {
  const TemplatesView({super.key});

  @override
  ConsumerState<TemplatesView> createState() => _TemplatesViewState();
}

class _TemplatesViewState extends ConsumerState<TemplatesView> {
  final _query = TextEditingController();
  String? _topic;

  @override
  void initState() {
    super.initState();
    // What was read before shows at once; anything new follows.
    Future.microtask(() {
      if (mounted) ref.read(messageTemplatesProvider.notifier).refresh();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _copy(MessageTemplate t) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final words = fillTemplate(
      t.body,
      templateFills(me: ref.read(currentUserProvider)?.fullName),
    ).text;
    await Clipboard.setData(ClipboardData(text: words));
    final blanks = templateBlank.allMatches(words).length;
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          blanks == 0
              ? 'Copied “${t.name}”'
              : 'Copied “${t.name}”. Fill in what’s in [brackets] before you '
                    'send it.',
        ),
      ),
    );
  }

  Future<void> _delete(MessageTemplate t) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!await askToDeleteTemplate(context, t) || !mounted) return;
    try {
      await ref.read(messageTemplatesProvider.notifier).delete(t.id);
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text(describeTemplateError(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final read = ref.watch(messageTemplatesProvider);
    final all = read.value;
    final topics = all?.topics ?? const <String>[];
    final topic = topics.contains(_topic) ? _topic : null;
    final found = [
      for (final t in all?.find(_query.text) ?? const <MessageTemplate>[])
        if (topic == null || t.topic == topic) t,
    ];
    return ToolLibrary(
      key: const ValueKey('templates-view'),
      search: _query,
      hint: 'Find a template',
      onSearch: () => setState(() {}),
      topics: topics,
      topic: topic,
      onTopic: (t) => setState(() => _topic = t),
      actions: all == null
          ? const []
          : [
              AppButton(
                'Paste several',
                key: const ValueKey('templates-paste'),
                icon: AppIcons.paste,
                onPressed: () => showTemplatePaste(context, topic: topic),
              ),
              AppButton(
                'New template',
                key: const ValueKey('templates-new'),
                kind: ButtonKind.main,
                icon: AppIcons.add,
                onPressed: () => showTemplateEditor(context, topic: topic),
              ),
            ],
      groups: [
        for (final (name, own) in inGroups(found, topics, (t) => t.topic))
          (name, [for (final t in own) _card(t)]),
      ],
      instead: all == null
          ? read.hasError
                ? LoadFailed(
                    describeTemplateError(read.error!),
                    centered: true,
                    onRetry: () async {
                      ref.invalidate(messageTemplatesProvider);
                      try {
                        await ref.read(messageTemplatesProvider.future);
                      } catch (_) {}
                    },
                  )
                : const AppLoading()
          : found.isNotEmpty
          ? null
          : EmptyMessage(
              icon: AppIcons.template,
              title: all.all.isEmpty ? 'No templates yet' : 'Nothing found',
              text: all.all.isEmpty
                  ? 'Keep the messages you send clients here. Paste several at '
                        'once from the document you have them in.'
                  : 'Try fewer letters, or another group.',
            ),
    );
  }

  Widget _card(MessageTemplate t) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return ToolCard(
      key: ValueKey('template-card-${t.id}'),
      onTap: () => showUseTemplate(context, t),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: Dt.s8, top: Dt.s4),
            child: Text(
              t.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: Dt.s6),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: Dt.s8),
            child: Text(
              t.body.replaceAll(RegExp(r'\n\s*\n'), '\n'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: Dt.s8),
          Row(
            children: [
              AppButton(
                'Copy',
                key: ValueKey('template-copy-${t.id}'),
                size: ButtonSize.small,
                icon: Icons.copy_outlined,
                onPressed: () => _copy(t),
              ),
              const SizedBox(width: Dt.s8),
              Expanded(
                child: t.office
                    ? const SizedBox.shrink()
                    : TrText(
                        'Only you',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
              ),
              PhoneMoreMenu(
                key: ValueKey('template-more-${t.id}'),
                items: [
                  if (t.mayEdit)
                    (
                      key: const ValueKey('template-change'),
                      icon: AppIcons.change,
                      label: 'Change',
                      onTap: () => showTemplateEditor(context, now: t),
                    ),
                  (
                    key: const ValueKey('template-duplicate'),
                    icon: Icons.copy_all_outlined,
                    label: 'Make a copy to change',
                    onTap: () => showTemplateEditor(context, like: t),
                  ),
                  if (t.mayEdit)
                    (
                      key: const ValueKey('template-remove'),
                      icon: AppIcons.delete,
                      label: 'Delete',
                      onTap: () => _delete(t),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
