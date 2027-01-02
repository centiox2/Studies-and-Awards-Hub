/// Reading the dates the database stores, quickly.
///
/// [DateTime.parse] is general (any ISO 8601 form, time zones) and costs
/// tens of microseconds a call; a year's report reads over ten thousand
/// dates, which made it take most of a second. The database only ever
/// writes two shapes — a day ("2026-12-05") and a local time stamp
/// ("2026-12-05T14:03:22.123456", from [DateTime.toIso8601String]) — so
/// those are read by hand, and anything else still goes through
/// [DateTime.parse]: the result is always the same as [DateTime.parse].
library;

/// Days repeat (every staff member's entry on a day shares it): each is
/// read once. Bounded, so a long session can't grow it without limit.
final _days = <String, DateTime>{};
const _maxDays = 8192;

/// Local midnights by day number (days since 1970 in UTC terms).
final _midnights = <int, DateTime>{};

/// Local midnight on [y]-[m]-[d], the same as `DateTime(y, m, d)`
/// (overflowing days and months roll over the same way).
///
/// Making a local date asks the system for the time zone, which on Windows
/// costs some 30 µs; loops over a year of days made hundreds of them on
/// every refresh. Each day is made once and reused (dates can't change).
DateTime localDay(int y, int m, int d) {
  final key = DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 86400000;
  final hit = _midnights[key];
  if (hit != null) return hit;
  if (_midnights.length >= _maxDays) _midnights.clear();
  return _midnights[key] = DateTime(y, m, d);
}

/// Local midnight on the day of [t], as `DateTime(t.year, t.month, t.day)`.
DateTime midnightOf(DateTime t) => localDay(t.year, t.month, t.day);

/// "2026-12-05" → local midnight on that day, as [DateTime.parse] would.
DateTime parseDay(String s) {
  final hit = _days[s];
  if (hit != null) return hit;
  final d = _plainDay(s) ?? DateTime.parse(s);
  if (_days.length >= _maxDays) _days.clear();
  _days[s] = d;
  return d;
}

/// A stored time stamp ("2026-12-05T14:03:22.123456", local) as
/// [DateTime.parse] would read it. Stamps with a zone ("Z", "+03:00")
/// or any other shape go through [DateTime.parse].
DateTime parseStamp(String s) {
  if (s.length == 10) return parseDay(s);
  // yyyy-MM-ddTHH:mm:ss[.f…]
  if (s.length < 19 ||
      (s.codeUnitAt(10) != 0x54 && s.codeUnitAt(10) != 0x20) ||
      s.codeUnitAt(13) != 0x3A ||
      s.codeUnitAt(16) != 0x3A) {
    return DateTime.parse(s);
  }
  final y = _num(s, 0, 4);
  final mo = _num(s, 5, 7);
  final d = _num(s, 8, 10);
  final h = _num(s, 11, 13);
  final mi = _num(s, 14, 16);
  final sec = _num(s, 17, 19);
  if (y < 0 || mo < 0 || d < 0 || h < 0 || mi < 0 || sec < 0) {
    return DateTime.parse(s);
  }
  if (s.codeUnitAt(4) != 0x2D || s.codeUnitAt(7) != 0x2D) {
    return DateTime.parse(s);
  }
  var micros = 0;
  if (s.length > 19) {
    // Only a fraction may follow; a zone means DateTime.parse's rules.
    if (s.codeUnitAt(19) != 0x2E || s.length > 26 || s.length == 20) {
      return DateTime.parse(s);
    }
    final frac = _num(s, 20, s.length);
    if (frac < 0) return DateTime.parse(s);
    // Scale to six digits: ".1" is 100000 µs.
    micros = frac;
    for (var i = s.length - 20; i < 6; i++) {
      micros *= 10;
    }
  }
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || sec > 59) {
    return DateTime.parse(s);
  }
  // From the day's midnight when the day is a plain 24 hours (no clock
  // change in it), so the wall-clock time maps straight onto it.
  final day = localDay(y, mo, d);
  final next = localDay(y, mo, d + 1);
  if (next.microsecondsSinceEpoch - day.microsecondsSinceEpoch ==
      Duration.microsecondsPerDay) {
    return DateTime.fromMicrosecondsSinceEpoch(
      day.microsecondsSinceEpoch +
          ((h * 60 + mi) * 60 + sec) * Duration.microsecondsPerSecond +
          micros,
    );
  }
  return DateTime(y, mo, d, h, mi, sec, micros ~/ 1000, micros % 1000);
}

/// Same as [parseStamp], for a column that may be null.
DateTime? parseStampOrNull(Object? v) =>
    v == null ? null : parseStamp(v as String);

DateTime? _plainDay(String s) {
  if (s.length != 10 || s.codeUnitAt(4) != 0x2D || s.codeUnitAt(7) != 0x2D) {
    return null;
  }
  final y = _num(s, 0, 4);
  final m = _num(s, 5, 7);
  final d = _num(s, 8, 10);
  if (y < 0 || m < 1 || m > 12 || d < 1 || d > 31) return null;
  return localDay(y, m, d);
}

/// The digits in s[from, to) as a number, or -1 if any isn't a digit.
int _num(String s, int from, int to) {
  var v = 0;
  for (var i = from; i < to; i++) {
    final c = s.codeUnitAt(i) - 0x30;
    if (c < 0 || c > 9) return -1;
    v = v * 10 + c;
  }
  return v;
}

DateTime? _today;
int _tomorrowStarts = 0;
int _todayStarts = 0;

/// Local midnight today, as `DateTime(now.year, now.month, now.day)`.
///
/// Kept until the clock passes midnight (or is set back), so code asking
/// for every cell of a grid ("is this day in the future?") doesn't make
/// two new local dates per cell.
DateTime today() {
  final now = DateTime.now().microsecondsSinceEpoch;
  final t = _today;
  if (t != null && now >= _todayStarts && now < _tomorrowStarts) return t;
  final n = DateTime.now();
  final fresh = localDay(n.year, n.month, n.day);
  _today = fresh;
  _todayStarts = fresh.microsecondsSinceEpoch;
  _tomorrowStarts = localDay(n.year, n.month, n.day + 1).microsecondsSinceEpoch;
  return fresh;
}
