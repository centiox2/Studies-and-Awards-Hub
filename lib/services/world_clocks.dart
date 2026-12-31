/// The office's clients and universities are far apart: what time it is where
/// they are, and whether it's a good moment to ring. The rules for summer
/// time are written out here (four of them) rather than loading the world's
/// time zones, which would stay in the memory for eight clocks.
library;

/// When a place's clocks go forward by an hour.
enum SummerTime {
  none,

  /// The last Sunday of March to the last Sunday of October, at 01:00 UTC.
  europe,

  /// The second Sunday of March to the first of November, at 02:00 there.
  northAmerica,

  /// The first Sunday of October to the first of April, at 02:00 (03:00
  /// back) there.
  australia,

  /// The last Sunday of September to the first of April, as in Australia.
  newZealand,
}

/// How good a moment it is to ring an office there.
enum CallTime {
  good('Good time to call'),
  closed('Office closed'),
  asleep('Asleep'),
  weekend('Weekend');

  const CallTime(this.words);
  final String words;
}

class WorldClock {
  const WorldClock(this.city, this.offset, [this.summer = SummerTime.none]);

  final String city;

  /// Hours ahead of UTC in winter.
  final int offset;
  final SummerTime summer;

  /// The time there at [utc], as a plain date and time (its fields only).
  DateTime at(DateTime utc) {
    final local = utc.add(Duration(hours: offset + (isSummer(utc) ? 1 : 0)));
    return DateTime(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
    );
  }

  /// Whether the clocks there are an hour forward at [utc].
  bool isSummer(DateTime utc) {
    // (UTC, an hour o'clock in winter time there: "2 in the night".)
    DateTime there(DateTime day, int hour) =>
        day.add(Duration(hours: hour - offset));
    final y = utc.year;
    switch (summer) {
      case SummerTime.none:
        return false;
      case SummerTime.europe:
        final from = _lastSunday(y, 3).add(const Duration(hours: 1));
        final to = _lastSunday(y, 10).add(const Duration(hours: 1));
        return !utc.isBefore(from) && utc.isBefore(to);
      case SummerTime.northAmerica:
        final from = there(_sunday(y, 3, 2), 2);
        // 2 o'clock in summer time is 1 in winter time.
        final to = there(_sunday(y, 11, 1), 1);
        return !utc.isBefore(from) && utc.isBefore(to);
      case SummerTime.australia:
      case SummerTime.newZealand:
        // Over the new year: summer until April, and again from the spring.
        final to = there(_sunday(y, 4, 1), 2);
        final from = there(
          summer == SummerTime.australia
              ? _sunday(y, 10, 1)
              : _lastSunday(y, 9),
          2,
        );
        return utc.isBefore(to) || !utc.isBefore(from);
    }
  }

  static DateTime _sunday(int year, int month, int nth) {
    final first = DateTime.utc(year, month);
    return DateTime.utc(
      year,
      month,
      1 + (7 - first.weekday) % 7 + 7 * (nth - 1),
    );
  }

  static DateTime _lastSunday(int year, int month) {
    final last = DateTime.utc(year, month + 1, 0);
    return DateTime.utc(year, month, last.day - last.weekday % 7);
  }
}

/// Whether to ring at [local], the time there.
CallTime callTime(DateTime local) => switch (local) {
  DateTime(hour: < 7 || >= 22) => CallTime.asleep,
  DateTime(weekday: DateTime.saturday || DateTime.sunday) => CallTime.weekend,
  DateTime(hour: >= 9 && < 17) => CallTime.good,
  _ => CallTime.closed,
};

/// The office first, then where the students go.
const worldClocks = [
  WorldClock('Nairobi', 3),
  WorldClock('Sydney', 10, SummerTime.australia),
  WorldClock('Perth', 8),
  WorldClock('London', 0, SummerTime.europe),
  WorldClock('Berlin', 1, SummerTime.europe),
  WorldClock('Toronto', -5, SummerTime.northAmerica),
  WorldClock('New York', -5, SummerTime.northAmerica),
  WorldClock('Auckland', 12, SummerTime.newZealand),
];
