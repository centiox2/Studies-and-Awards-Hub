import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';

/// The tabs of the Tools page. (The names are kept: which was open last.)
enum ToolsView {
  converter('Converter'),
  costs('Costs'),
  templates('Templates'),
  forms('Forms'),
  links('Links'),
  currencies('Currencies');

  const ToolsView(this.label);
  final String label;
}

/// The one that's open; the last one, the next time.
final toolsViewProvider = NotifierProvider<ToolsViewNotifier, ToolsView>(
  ToolsViewNotifier.new,
);

class ToolsViewNotifier extends Notifier<ToolsView> {
  @override
  ToolsView build() => ref
      .read(uiPrefProvider)
      .pick('tools.view', ToolsView.values, ToolsView.converter);

  void open(ToolsView view) {
    state = view;
    ref.read(uiPrefProvider).set('tools.view', view.name);
  }
}

/// Opens the Tools page on [view].
void openTool(WidgetRef ref, ToolsView view) {
  ref.read(toolsViewProvider.notifier).open(view);
  ref.read(appActionsProvider).selectTab(AppTab.converter);
}
