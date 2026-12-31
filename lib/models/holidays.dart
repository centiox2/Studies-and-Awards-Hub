/// The days the office is closed: Kenya's public holidays, kept online and
/// looked after by the admins. What counts working days (leave, the
/// tracker's averages, "the next working day") asks here.
abstract final class HolidayBook {
  static Map<String, String> _days = const {};

  static String _key(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// "Good Friday", or null on an ordinary day.
  static String? nameOf(DateTime day) => _days[_key(day)];

  static bool has(DateTime day) => _days.containsKey(_key(day));

  /// Monday to Friday, and not a holiday.
  static bool isWorkday(DateTime day) =>
      day.weekday <= DateTime.friday && !has(day);

  /// The names by day ("yyyy-mm-dd"), as they are kept.
  static Map<String, String> get all => _days;
  static set all(Map<String, String> days) => _days = Map.unmodifiable(days);

  /// The first working day after [day], or before it with [step] -1.
  static DateTime nextWorkday(DateTime day, {int step = 1}) {
    var d = DateTime(day.year, day.month, day.day + step);
    // (Never far: no run of days off is longer than a few weeks.)
    for (var i = 0; i < 60 && !isWorkday(d); i++) {
      d = DateTime(d.year, d.month, d.day + step);
    }
    return d;
  }
}
