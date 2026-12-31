import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/message_templates.dart';
import '../../widgets/parts/parts.dart';
import 'template_editor.dart';

/// The templates this person may use, found as they type; a press chooses
/// one. The pencil changes those they may change.
class MessageTemplateList extends ConsumerStatefulWidget {
  const MessageTemplateList({super.key, required this.onChoose, this.chosen});

  final ValueChanged<MessageTemplate> onChoose;

  /// The id of the one being used.
  final int? chosen;

  @override
  ConsumerState<MessageTemplateList> createState() =>
      _MessageTemplateListState();
}

class _MessageTemplateListState extends ConsumerState<MessageTemplateList> {
  final _query = TextEditingController();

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

  @override
  Widget build(BuildContext context) {
    final templates = ref.watch(messageTemplatesProvider);
    final all = templates.value;
    final found = all?.find(_query.text) ?? const <MessageTemplate>[];
    return Column(
      key: const ValueKey('template-list'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('template-search'),
          controller: _query,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: Icon(AppIcons.search, size: context.sizes.icon),
            hintText: tr('Find a template'),
          ),
        ),
        const SizedBox(height: Dt.s8),
        if (all == null)
          templates.hasError
              ? LoadFailed(
                  describeTemplateError(templates.error!),
                  key: const ValueKey('template-failed'),
                  onRetry: () async {
                    ref.invalidate(messageTemplatesProvider);
                    try {
                      await ref.read(messageTemplatesProvider.future);
                    } catch (_) {}
                  },
                )
              : const Padding(
                  padding: EdgeInsets.symmetric(vertical: Dt.s16),
                  child: AppLoading(),
                )
        else if (found.isEmpty)
          EmptyMessage(
            title: all.all.isEmpty ? 'No templates yet' : 'Nothing found',
            text: all.all.isEmpty
                ? 'Keep the words you send often, and send them in two presses.'
                : 'Try fewer letters.',
            icon: AppIcons.template,
            compact: true,
          )
        else
          AppRows(
            children: [
              for (final t in found)
                AppListRow(
                  key: ValueKey('template-${t.id}'),
                  title: t.name,
                  second: t.office ? tr('Office') : tr('Only you'),
                  selected: t.id == widget.chosen,
                  onTap: () => widget.onChoose(t),
                  actions: [
                    if (t.mayEdit)
                      AppIconButton(
                        AppIcons.change,
                        key: ValueKey('template-edit-${t.id}'),
                        name: 'Change template',
                        small: true,
                        onPressed: () => showTemplateEditor(context, now: t),
                      ),
                  ],
                ),
            ],
          ),
        const SizedBox(height: Dt.s8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppButton(
            'New template',
            key: const ValueKey('template-new'),
            kind: ButtonKind.quiet,
            icon: AppIcons.add,
            onPressed: all == null ? null : () => showTemplateEditor(context),
          ),
        ),
      ],
    );
  }
}

/// Asks which template to put in a message. Null: cancelled.
Future<MessageTemplate?> pickTemplate(BuildContext context) =>
    showAppWindow<MessageTemplate>(
      context: context,
      builder: (context) => AppWindow(
        key: const ValueKey('template-picker'),
        title: 'Message templates',
        child: MessageTemplateList(
          onChoose: (t) => Navigator.of(context).pop(t),
        ),
      ),
    );
