import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/converter/converter_state.dart' show converterProvider;
import '../services/uploads.dart';
import '../widgets/typed_text.dart';
import 'cost_work.dart' show costWorkProvider;

/// The app's own navigator: dialogs and pages opened over the home screen.
final rootNavigator = GlobalKey<NavigatorState>();

/// Whether closing the app now would lose something, or somebody's place in
/// it: words typed, something still being sent, files in the converter, costs
/// being worked out, or a window open (a form, or a task whose message is
/// being written or recorded). An update that goes in by itself waits for another time.
final unfinishedProvider = Provider<bool Function()>(
  (ref) =>
      () =>
          Uploads.busy ||
          TypedText.waiting ||
          (rootNavigator.currentState?.canPop() ?? false) ||
          (ref.exists(converterProvider) &&
              ref.read(converterProvider).items.isNotEmpty) ||
          (ref.exists(costWorkProvider) &&
              (ref.read(costWorkProvider)?.changed ?? false)),
);
