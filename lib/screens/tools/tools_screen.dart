import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/section_tabs.dart';
import '../converter/converter_screen.dart';
import '../revenue/currencies_view.dart';
import 'costs_view.dart';
import 'forms_view.dart';
import 'links_view.dart';
import 'templates_view.dart';
import 'tools_view.dart';

/// Tools: what helps with the work and belongs to no other page. Everyone
/// has it, whatever pages they were given.
class ToolsScreen extends ConsumerWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(toolsViewProvider);
    // What's kept online is there for people with an account.
    final online =
        ref.watch(accountsEnabledProvider) &&
        ref.watch(currentUserProvider.select((u) => u != null));
    final views = [
      for (final v in ToolsView.values)
        if (online || v == ToolsView.converter || v == ToolsView.currencies) v,
    ];
    final open = views.contains(view) ? view : views.first;
    final pad = clarityHPad(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, SectionTabs.top, pad, Dt.s12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
              child: UnderlineTabs<ToolsView>(
                key: const ValueKey('tools-view'),
                tabs: [for (final v in views) (v, tr(v.label))],
                selected: open,
                onChanged: ref.read(toolsViewProvider.notifier).open,
              ),
            ),
          ),
        ),
        Expanded(
          child: RiseSwitcher(
            child: KeyedSubtree(
              key: ValueKey(open),
              child: switch (open) {
                ToolsView.converter => const ConverterScreen(),
                ToolsView.costs => const CostsView(),
                ToolsView.templates => const TemplatesView(),
                ToolsView.forms => const FormsView(),
                ToolsView.links => const LinksView(),
                ToolsView.currencies => const _Currencies(),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Currencies extends StatelessWidget {
  const _Currencies();

  @override
  Widget build(BuildContext context) {
    final pad = clarityHPad(context);
    return ListView(
      key: const ValueKey('tools-currencies'),
      padding: EdgeInsets.fromLTRB(pad, Dt.s4, pad, 28),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
            child: const CurrenciesView(),
          ),
        ),
      ],
    );
  }
}
