import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show uiPrefProvider;
import 'words.dart';

/// The language on this device.
final languageProvider = NotifierProvider<LanguageNotifier, AppLanguage>(
  LanguageNotifier.new,
);

class LanguageNotifier extends Notifier<AppLanguage> {
  static const _key = 'language';

  @override
  AppLanguage build() {
    final code = ref.read(uiPrefProvider).get(_key);
    final now =
        AppLanguage.values.where((l) => l.code == code).firstOrNull ??
        AppLanguage.english;
    useLanguage(now);
    return now;
  }

  void set(AppLanguage l) {
    if (l == state) return;
    ref.read(uiPrefProvider).set(_key, l.code);
    useLanguage(l);
    state = l;
    // Every page is drawn again where it is, also what never changes by
    // itself.
    void redraw(Element e) {
      e
        ..markNeedsBuild()
        ..visitChildren(redraw);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(redraw);
  }
}
