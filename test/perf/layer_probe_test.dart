// Layer probe (PERF=1): what each page asks the GPU to draw off-screen.
import 'dart:io';

import 'package:client_tracker/app.dart';
import 'package:client_tracker/database/app_database_io.dart';
import 'package:client_tracker/services/daily_reports_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart' show DebugCreator;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_fixtures.dart';
import '../test_helpers.dart';
import 'perf_data.dart';

final _on = Platform.environment['PERF'] == '1';

Map<String, int> _count(RenderObject root) {
  final c = <String, int>{};
  void add(String k) => c[k] = (c[k] ?? 0) + 1;
  void walk(RenderObject o) {
    if (o is RenderOffstage && o.offstage) return;
    if (o is RenderOpacity && o.opacity > 0 && o.opacity < 1) add('Opacity');
    if (o is RenderAnimatedOpacity) {
      final v = o.opacity.value;
      if (v > 0 && v < 1) add('AnimatedOpacity');
    }
    if (o is RenderShaderMask) add('ShaderMask');
    if (o is RenderBackdropFilter) add('BackdropFilter');
    if (o is RenderParagraph &&
        o.text.style?.foreground == null &&
        o.overflow == TextOverflow.fade &&
        o.didExceedMaxLines) {
      add('FadeText');
    }
    if (o is RenderClipRRect && o.clipBehavior == Clip.antiAliasWithSaveLayer) {
      add('ClipSaveLayer');
    }
    if (o is RenderPhysicalModel && o.elevation > 0) add('ElevShadow');
    if (o is RenderPhysicalShape && o.elevation > 0) add('ElevShadow');
    if (o is RenderDecoratedBox) {
      final d = o.decoration;
      if (d is BoxDecoration) {
        for (final b in d.boxShadow ?? const <BoxShadow>[]) {
          if (b.blurRadius > 0) add('BoxShadow');
        }
      }
    }
    if (o is RenderClipRRect || o is RenderClipRect || o is RenderClipPath) {
      add('Clip');
      final creator = o.debugCreator;
      if (creator is DebugCreator) {
        final chain = <String>[];
        creator.element.visitAncestorElements((e) {
          final n = e.widget.runtimeType.toString();
          if (!n.startsWith('_') && chain.length < 4) chain.add(n);
          return chain.length < 4;
        });
        add('clip<${o.runtimeType} ${chain.join("<")}>');
      }
    }
    if (o is RenderParagraph) add('paragraphs');
    if (o is RenderEditable) add('editables');
    add('renderObjects');
    o.visitChildren(walk);
  }

  walk(root);
  return c;
}

String _layers(Layer root) {
  final c = <String, int>{};
  void walk(Layer l) {
    c[l.runtimeType.toString()] = (c[l.runtimeType.toString()] ?? 0) + 1;
    if (l is ContainerLayer) {
      for (var child = l.firstChild; child != null; child = child.nextSibling) {
        walk(child);
      }
    }
  }

  walk(root);
  return '$c';
}

void main() {
  if (!_on) return;
  testWidgets('layers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = openInMemoryDatabase();
    addTearDown(db.close);
    seedBigOffice(db);
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          adminSessionProvider.overrideWith(SignedInSession.new),
          navTabProvider.overrideWith(() => InitialTab(AppTab.home)),
          accountsEnabledProvider.overrideWithValue(true),
          reportViewProvider.overrideWithValue(bigReportsStart()),
          dailyReportsProvider.overrideWithValue(
            DailyReportsService((name, [p]) async {
              if (name == 'report_comments' || name == 'report_history') {
                return <Object?>[];
              }
              return sampleReportCalls(name, p);
            }),
          ),
        ],
        child: const ClientTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ClientTrackerApp)),
    );
    final nav = container.read(navTabProvider.notifier);
    final out = <String>[];
    final root = tester.binding.renderViews.first;
    for (final tab in AppTab.values) {
      nav.set(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      out.add('${tab.name} mid: ${_count(root)}');
      await tester.pumpAndSettle();
      out.add('${tab.name} rest: ${_count(root)}');
      out.add('${tab.name} layers: ${_layers(root.debugLayer!)}');
    }
    File('tool/layers.txt').writeAsStringSync('${out.join('\n')}\n');
  });
}
