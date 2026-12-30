import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_state.dart';
import 'menu_pages.dart';

// How this person has the sidebar. All of it is kept on this device only.

/// The open sidebar's width, dragged at its edge.
final sidebarWidthProvider = NotifierProvider<SidebarWidth, double>(
  SidebarWidth.new,
);

class SidebarWidth extends Notifier<double> {
  static const _key = 'sidebar_width';
  static const usual = 248.0;
  static const least = 208.0;
  static const most = 360.0;

  @override
  double build() {
    final saved = double.tryParse(ref.read(uiPrefProvider).get(_key) ?? '');
    return saved == null || !saved.isFinite
        ? usual
        : saved.clamp(least, most).toDouble();
  }

  /// While it's dragged; [keep] once it's let go.
  void drag(double width) => state = width.clamp(least, most).toDouble();

  void keep() => ref.read(uiPrefProvider).set(_key, state.toStringAsFixed(0));

  void reset() {
    state = usual;
    keep();
  }
}

/// The menu's headings folded shut.
final foldedGroupsProvider = NotifierProvider<FoldedGroups, Set<MenuGroup>>(
  FoldedGroups.new,
);

class FoldedGroups extends Notifier<Set<MenuGroup>> {
  static const _key = 'sidebar_folded';

  @override
  Set<MenuGroup> build() {
    final names = (ref.read(uiPrefProvider).get(_key) ?? '').split(',');
    return {
      for (final g in MenuGroup.values)
        if (g.label.isNotEmpty && names.contains(g.name)) g,
    };
  }

  void toggle(MenuGroup g) {
    state = state.contains(g) ? ({...state}..remove(g)) : {...state, g};
    ref.read(uiPrefProvider).set(_key, state.map((g) => g.name).join(','));
  }
}

/// What was opened last, at the foot of the menu (Settings › Appearance).
/// Off to begin with, so the menu stays calm.
final menuRecentProvider = NotifierProvider<MenuRecent, bool>(MenuRecent.new);

class MenuRecent extends Notifier<bool> {
  static const _key = 'sidebar_recent';

  @override
  bool build() => ref.read(uiPrefProvider).get(_key) == '1';

  void set(bool on) {
    state = on;
    ref.read(uiPrefProvider).set(_key, on ? '1' : '0');
  }
}

/// The order the starred things were dragged into, by their ids. Ones not
/// in it (starred since) come after, in their usual order.
final starOrderProvider = NotifierProvider<StarOrder, List<String>>(
  StarOrder.new,
);

class StarOrder extends Notifier<List<String>> {
  static const _key = 'star_order';

  @override
  List<String> build() {
    final saved = ref.read(uiPrefProvider).get(_key) ?? '';
    return saved.isEmpty ? const [] : saved.split('\n');
  }

  void set(List<String> ids) {
    state = List.unmodifiable(ids);
    ref.read(uiPrefProvider).set(_key, ids.join('\n'));
  }
}

/// [items] in the order of [ids], the rest after them as they came.
List<T> inOrder<T>(List<T> items, List<String> ids, String Function(T) idOf) {
  if (ids.isEmpty) return items;
  final place = {for (final (i, id) in ids.indexed) id: i};
  final at = {for (final (i, x) in items.indexed) x: i};
  return [...items]..sort((a, b) {
    final by = (place[idOf(a)] ?? ids.length) - (place[idOf(b)] ?? ids.length);
    return by != 0 ? by : at[a]! - at[b]!;
  });
}

/// The sidebar opening or closing: the page keeps its width until it ends.
final sidebarMovingProvider = NotifierProvider<SidebarMoving, bool>(
  SidebarMoving.new,
);

class SidebarMoving extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

/// Its edge is being dragged: it follows the pointer, with no animation.
final sidebarDraggedProvider = NotifierProvider<SidebarMoving, bool>(
  SidebarMoving.new,
);
