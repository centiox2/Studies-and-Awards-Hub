import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/holidays.dart';
import '../state/app_state.dart';
import 'error_reporter.dart';
import 'leave_service.dart';

export '../models/holidays.dart';

/// The public holidays, "yyyy-mm-dd" to their name: at once from what this
/// device kept, then as they are online. Watched by the app's frame, so
/// [HolidayBook] is filled before a page counts days.
final holidaysProvider =
    NotifierProvider<HolidaysNotifier, Map<String, String>>(
      HolidaysNotifier.new,
    );

class HolidaysNotifier extends Notifier<Map<String, String>> {
  static const _kept = 'holidays';

  @override
  Map<String, String> build() {
    final online = ref.watch(leaveAvailableProvider);
    final text = ref.read(uiPrefProvider).get(_kept);
    if (text != null) {
      try {
        HolidayBook.all = (jsonDecode(text) as Map).cast<String, String>();
      } catch (_) {
        // Not readable: read again online.
      }
    }
    if (online) Future(refresh);
    return HolidayBook.all;
  }

  /// Reads last year's, this year's and next year's again.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    final year = DateTime.now().year;
    try {
      final days = await ref
          .read(leaveServiceProvider)
          .holidays(DateTime(year - 1), DateTime(year + 1, 12, 31));
      if (ref.mounted) _set(days);
    } catch (e) {
      // The kept ones stay.
      ErrorReporter.shown('holidays', e);
    }
  }

  void _set(Map<String, String> days) {
    HolidayBook.all = days;
    ref.read(uiPrefProvider).set(_kept, jsonEncode(days));
    state = HolidayBook.all;
  }

  /// Adds a holiday, or renames the one on [day]. Admins.
  Future<void> save(DateTime day, String name) async {
    await ref.read(leaveServiceProvider).saveHoliday(day, name);
    await refresh();
  }

  /// Makes [day] an ordinary day again. Admins.
  Future<void> remove(DateTime day) async {
    await ref.read(leaveServiceProvider).removeHoliday(day);
    await refresh();
  }
}
