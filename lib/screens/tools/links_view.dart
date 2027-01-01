import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../../design/app_theme.dart';
import '../../services/office_links.dart';
import '../../widgets/launch_or_copy.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import '../news/country_flag.dart';
import '../templates/message_client.dart' show whatsAppUri;
import 'link_editor.dart';
import 'tool_library.dart';

/// Opens [l] in the browser (or copies it where there's none).
Future<void> openOfficeLink(BuildContext context, OfficeLink l) => openOrCopy(
  context,
  Uri.parse(l.link),
  l.link,
  mode: LaunchMode.externalApplication,
);

/// Tools › Links: the pages online the office needs again and again. A
/// press opens one; everyone adds to them.
class LinksView extends ConsumerStatefulWidget {
  const LinksView({super.key});

  @override
  ConsumerState<LinksView> createState() => _LinksViewState();
}

class _LinksViewState extends ConsumerState<LinksView> {
  final _query = TextEditingController();
  String? _topic;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _say(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copy(OfficeLink l) async {
    await Clipboard.setData(ClipboardData(text: l.link));
    if (mounted) _say('Copied the link');
  }

  Future<void> _send(OfficeLink l) async {
    final words = '${l.name}\n${l.link}';
    await openOrCopy(
      context,
      whatsAppUri(null, words),
      words,
      what: 'the link',
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _delete(OfficeLink l) async {
    final sure = await askToDelete(
      context,
      title: 'Delete “${l.name}”?',
      what: 'Nobody in the office will find it here any more. This can’t be undone.',
      action: 'Delete link',
      actionKey: const ValueKey('link-delete-sure'),
    );
    if (!sure || !mounted) return;
    try {
      await ref
          .read(officeLinksProvider.notifier)
          .change((s) => s.delete(l.id));
    } catch (e) {
      if (mounted) _say(describeLinkError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final read = ref.watch(officeLinksProvider);
    final all = read.value;
    final topics = all?.topics ?? const <String>[];
    final topic = topics.contains(_topic) ? _topic : null;
    final found = [
      for (final l in all?.find(_query.text) ?? const <OfficeLink>[])
        if (topic == null || l.topic == topic) l,
    ];
    return ToolLibrary(
      key: const ValueKey('links-view'),
      search: _query,
      hint: 'Find a link',
      onSearch: () => setState(() {}),
      topics: topics,
      topic: topic,
      onTopic: (t) => setState(() => _topic = t),
      actions: [
        if (all != null)
          AppButton(
            'Add a link',
            key: const ValueKey('links-new'),
            kind: ButtonKind.main,
            icon: AppIcons.add,
            onPressed: () => showLinkEditor(context, topic: topic),
          ),
      ],
      groups: [
        for (final (name, own) in inGroups(found, topics, (l) => l.topic))
          (name, [for (final l in own) _card(l)]),
      ],
      instead: all == null
          ? read.hasError
                ? LoadFailed(
                    describeLinkError(read.error!),
                    centered: true,
                    onRetry: () async {
                      ref.invalidate(officeLinksProvider);
                      try {
                        await ref.read(officeLinksProvider.future);
                      } catch (_) {}
                    },
                  )
                : const AppLoading()
          : found.isNotEmpty
          ? null
          : EmptyMessage(
              icon: AppIcons.copyLink,
              title: all.all.isEmpty ? 'No links yet' : 'Nothing found',
              text: all.all.isEmpty
                  ? 'Add the pages you look for again and again, like a visa '
                        'portal or where biometrics are booked.'
                  : 'Try fewer letters, or another group.',
            ),
    );
  }

  Widget _card(OfficeLink l) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final look = c.tone(Tone.blue);
    return ToolCard(
      key: ValueKey('link-card-${l.id}'),
      onTap: () => openOfficeLink(context, l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: Dt.s4, end: Dt.s8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: look.bg,
                    borderRadius: BorderRadius.circular(Dt.rSm),
                  ),
                  child: Center(
                    child: switch (l.country) {
                      final country? => CountryFlag(country, height: 16),
                      null => Icon(AppIcons.copyLink, size: 20, color: look.fg),
                    },
                  ),
                ),
                const SizedBox(width: Dt.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      // Where it goes, before it's pressed.
                      Text(
                        l.site,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Dt.s8),
                Icon(
                  AppIcons.opensElsewhere,
                  size: 16,
                  color: c.textMuted,
                  semanticLabel: 'Opens in the browser',
                ),
              ],
            ),
          ),
          if (l.note.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: Dt.s8, end: Dt.s8),
              child: Text(
                l.note,
                maxLines: 3,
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
                key: ValueKey('link-copy-${l.id}'),
                size: ButtonSize.small,
                icon: Icons.copy_outlined,
                onPressed: () => _copy(l),
              ),
              const SizedBox(width: Dt.s8),
              Expanded(
                child: l.by == null
                    ? const SizedBox.shrink()
                    : Text(
                        'Added by ${l.by}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
              ),
              PhoneMoreMenu(
                key: ValueKey('link-more-${l.id}'),
                items: [
                  (
                    key: const ValueKey('link-send'),
                    icon: Icons.chat_outlined,
                    label: 'Send on WhatsApp',
                    onTap: () => _send(l),
                  ),
                  if (l.mayEdit) ...[
                    (
                      key: const ValueKey('link-change'),
                      icon: AppIcons.change,
                      label: 'Change',
                      onTap: () => showLinkEditor(context, now: l),
                    ),
                    (
                      key: const ValueKey('link-remove'),
                      icon: AppIcons.delete,
                      label: 'Delete',
                      onTap: () => _delete(l),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
