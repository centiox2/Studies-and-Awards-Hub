/// Days and times, read and written one way everywhere: as the database
/// keeps them ([dateKey], [readDay]) and as people see them ([Dates]).
/// (Thousands at once from the database: database/fast_dates.dart.)
library;

import 'package:intl/intl.dart';

/// "2026-12-05": a day as the databases and the files keep it.
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The day in an answer from the online database; anything else throws.
DateTime readDay(Object? v) {
  final d = DateTime.parse('$v');
  return DateTime(d.year, d.month, d.day);
}

/// [readDay], or null when there's none, or it isn't one.
DateTime? readDayOrNull(Object? v) {
  final d = DateTime.tryParse('${v ?? ''}');
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

/// "5 Dec", with the year when it isn't this one.
String shortDay(DateTime d) =>
    (d.year == DateTime.now().year ? Dates.dayMonth : Dates.dayMonthYear)
        .format(d);

/// "today, 2:30 PM", "yesterday, 9:05 AM", "3 Dec, 4:00 PM".
String whenSaid(DateTime t) {
  final now = DateTime.now();
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final time = Dates.time12.format(t);
  if (day == today) return 'today, $time';
  if (day == today.subtract(const Duration(days: 1))) return 'yesterday, $time';
  return '${shortDay(t)}, $time';
}

/// The same day a year earlier (29 Feb: 28 Feb).
DateTime yearEarlier(DateTime d) => DateTime(
  d.year - 1,
  d.month,
  d.day.clamp(1, DateTime(d.year - 1, d.month + 1, 0).day),
);

/// How dates are written in the app. Each is made once: making one reads
/// its pattern, and lists ask for hundreds.
abstract final class Dates {
  /// 5 Dec
  static final dayMonth = DateFormat('d MMM');

  /// 5 Dec 2026
  static final dayMonthYear = DateFormat('d MMM y');

  /// 5 Dec, 14:30
  static final dayMonthTime = DateFormat('d MMM, HH:mm');

  /// 5 Dec 2026, 14:30
  static final dayMonthYearTime = DateFormat('d MMM y, HH:mm');

  /// 5 December 2026
  static final dayLongMonthYear = DateFormat('d MMMM y');

  /// 14:30
  static final time = DateFormat('HH:mm');

  /// 2:30 PM
  static final time12 = DateFormat('h:mm a');

  /// Sat
  static final weekday = DateFormat('EEE');

  /// Sat 5
  static final weekdayDay = DateFormat('EEE d');

  /// Sat 5 Dec
  static final weekdayDayMonth = DateFormat('EEE d MMM');

  /// Sat 5 Dec 2026
  static final weekdayDayMonthYear = DateFormat('EEE d MMM y');

  /// Saturday
  static final longWeekday = DateFormat('EEEE');

  /// Saturday 5 Dec
  static final longWeekdayDayMonth = DateFormat('EEEE d MMM');

  /// Saturday 5 December
  static final longDay = DateFormat('EEEE d MMMM');

  /// Saturday 5 December 2026
  static final longDayYear = DateFormat('EEEE d MMMM y');

  /// Dec
  static final month = DateFormat('MMM');

  /// December
  static final longMonth = DateFormat('MMMM');

  /// December 2026
  static final longMonthYear = DateFormat('MMMM y');

  /// 05/12/2026
  static final slashed = DateFormat('dd/MM/yyyy');

  /// 20261205
  static final inFileName = DateFormat('yyyyMMdd');
}
