import 'package:flutter/material.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';

/// Things kept in groups, to be found and used: the search and what can be
/// added on top, a chip for each group, then the cards under their group's
/// name. Only the cards in sight are built.
class ToolLibrary extends StatelessWidget {
  const ToolLibrary({
    super.key,
    required this.search,
    required this.hint,
    required this.onSearch,
    required this.actions,
    required this.topics,
    required this.topic,
    required this.onTopic,
    required this.groups,
    this.instead,
  });

  final TextEditingController search;
  final String hint;
  final VoidCallback onSearch;

  /// Buttons beside the search.
  final List<Widget> actions;

  /// The groups there are, and the one shown (null: all).
  final List<String> topics;
  final String? topic;
  final ValueChanged<String?> onTopic;

  /// Each group's name (as it's shown) and its cards.
  final List<(String, List<Widget>)> groups;

  /// In place of the cards: nothing there yet, still reading, or why not.
  final Widget? instead;

  @override
  Widget build(BuildContext context) {
    final pad = clarityHPad(context);
    final sizes = context.sizes;
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth - 2 * pad).clamp(0.0, Dt.contentMaxWidth);
        final columns = (width / MediaQuery.textScalerOf(context).scale(340))
            .floor()
            .clamp(1, 4);
        final field = TextField(
          key: const ValueKey('tool-search'),
          controller: search,
          onChanged: (_) => onSearch(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: Icon(AppIcons.search, size: sizes.icon),
            hintText: tr(hint),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: Icon(AppIcons.close, size: sizes.icon),
                    onPressed: () {
                      search.clear();
                      onSearch();
                    },
                  ),
          ),
        );
        final lines = <Widget>[
          if (width >= 640)
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: field,
                    ),
                  ),
                ),
                for (final a in actions) ...[const SizedBox(width: Dt.s8), a],
              ],
            )
          else ...[
            field,
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Dt.s8),
                child: Wrap(
                  spacing: Dt.s8,
                  runSpacing: Dt.s8,
                  children: actions,
                ),
              ),
          ],
          if (topics.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Dt.s12),
              child: Wrap(
                spacing: Dt.s8,
                runSpacing: Dt.s8,
                children: [
                  AppChip(
                    'All',
                    key: const ValueKey('topic-all'),
                    selected: topic == null,
                    onTap: () => onTopic(null),
                  ),
                  for (final t in topics)
                    AppChip(
                      t,
                      key: ValueKey('topic-$t'),
                      selected: topic == t,
                      onTap: () => onTopic(topic == t ? null : t),
                    ),
                ],
              ),
            ),
          if (instead case final instead?)
            Padding(
              padding: const EdgeInsets.only(top: Dt.s32),
              child: instead,
            )
          else
            for (final (name, cards) in groups) ...[
              Padding(
                padding: const EdgeInsets.only(top: Dt.s24, bottom: Dt.s8),
                child: GroupHeading(name, typed: true, count: cards.length),
              ),
              for (var i = 0; i < cards.length; i += columns)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : Dt.s12),
                  child: columns == 1
                      ? cards[i]
                      : IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var j = i; j < i + columns; j++) ...[
                                if (j > i) const SizedBox(width: Dt.s12),
                                Expanded(
                                  child: j < cards.length
                                      ? cards[j]
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
            ],
        ];
        return ListView.builder(
          key: const ValueKey('tool-library'),
          padding: EdgeInsets.fromLTRB(pad, Dt.s4, pad, 28),
          itemCount: lines.length,
          itemBuilder: (_, i) => Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
              child: SizedBox(width: double.infinity, child: lines[i]),
            ),
          ),
        );
      },
    );
  }
}

/// One thing of a library: it lifts a little under the pointer, and opens
/// with a press.
class ToolCard extends StatefulWidget {
  const ToolCard({
    super.key,
    required this.child,
    required this.onTap,
    this.top,
  });

  final Widget child;

  /// Over it, from edge to edge: a picture of it.
  final Widget? top;
  final VoidCallback onTap;

  @override
  State<ToolCard> createState() => _ToolCardState();
}

class _ToolCardState extends State<ToolCard> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.fast),
      curve: Motion.curve,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: _over ? c.borderStrong : c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
        boxShadow: c.shadowCard,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (over) => setState(() => _over = over),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ?widget.top,
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: widget.child,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The group something is kept in: typed, or one there is already.
class TopicField extends StatelessWidget {
  const TopicField({
    super.key,
    required this.controller,
    required this.topics,
    this.example = 'Visa',
    this.error,
  });

  final TextEditingController controller;
  final List<String> topics;
  final String example;
  final String? error;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          'Group',
          key: const ValueKey('topic-field'),
          controller: controller,
          optional: true,
          example: example,
          error: error,
        ),
        if (topics.isNotEmpty) ...[
          const SizedBox(height: Dt.s8),
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              for (final t in topics)
                AppChip(
                  t,
                  key: ValueKey('topic-put-$t'),
                  selected: controller.text.trim() == t,
                  onTap: () => controller.text = t,
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

/// [all] under their groups, in the groups' order; those in none last.
List<(String, List<T>)> inGroups<T>(
  List<T> all,
  List<String> topics,
  String Function(T) topicOf,
) => [
  for (final t in [...topics, ''])
    if ([
          for (final x in all)
            if (topicOf(x) == t) x,
        ]
        case final own when own.isNotEmpty)
      (t.isEmpty ? tr(topics.isEmpty ? 'All' : 'In no group') : t, own),
];
