import 'package:client_tracker/database/fast_dates.dart';
import 'package:flutter_test/flutter_test.dart';

/// The quick date readers must give exactly what DateTime.parse gives.
void main() {
  test('days read as DateTime.parse reads them', () {
    var d = DateTime(2023);
    while (d.year < 2028) {
      final s = d.toIso8601String().substring(0, 10);
      expect(parseDay(s), DateTime.parse(s), reason: s);
      expect(parseStamp(s), DateTime.parse(s), reason: s);
      d = d.add(const Duration(hours: 31));
    }
    // Read twice (the second from memory): still the same.
    expect(parseDay('2026-12-05'), DateTime.parse('2026-12-05'));
    expect(parseDay('2026-12-05'), DateTime.parse('2026-12-05'));
  });

  test('time stamps read as DateTime.parse reads them', () {
    final samples = <String>[
      '2026-12-05T14:03:22.123456',
      '2026-12-05T14:03:22.123',
      '2026-12-05T14:03:22.1',
      '2026-12-05T14:03:22',
      '2026-12-05 14:03:22',
      '2026-01-01T00:00:00.000001',
      '2026-12-31T23:59:59.999999',
      // Zones and other shapes go to DateTime.parse.
      '2026-12-05T14:03:22Z',
      '2026-12-05T14:03:22.123Z',
      '2026-12-05T14:03:22+03:00',
      '2026-12-05T14:03:22.1234567',
      '20261205',
      '2026-02-30',
      '2026-02-29T10:00:00',
    ];
    for (final s in samples) {
      expect(parseStamp(s), DateTime.parse(s), reason: s);
      expect(parseStamp(s).isUtc, DateTime.parse(s).isUtc, reason: s);
    }
    var t = DateTime(2026, 3, 1, 1, 2, 3, 4, 5);
    for (var i = 0; i < 2000; i++) {
      final s = t.toIso8601String();
      expect(parseStamp(s), DateTime.parse(s), reason: s);
      t = t.add(const Duration(minutes: 437, microseconds: 12345));
    }
    expect(parseStampOrNull(null), isNull);
  });

  test('bad text still fails as DateTime.parse fails', () {
    for (final s in ['', 'not a date', '2026-1x-05', '2026-12-05Tab:cd:ef']) {
      expect(() => parseStamp(s), throwsFormatException, reason: s);
    }
  });

  test('local days are DateTime(y, m, d), overflow included', () {
    for (final (y, m, d) in [
      (2026, 12, 5),
      (2026, 12, 32),
      (2026, 13, 1),
      (2026, 1, 0),
      (2024, 2, 29),
      (2025, 2, 29),
      (2026, 0, 15),
    ]) {
      expect(localDay(y, m, d), DateTime(y, m, d), reason: '$y-$m-$d');
    }
    var d = DateTime(2025, 12, 20);
    for (var i = 0; i < 800; i++) {
      expect(
        localDay(d.year, d.month, d.day + i),
        DateTime(d.year, d.month, d.day + i),
      );
    }
  });

  test('midnightOf is the start of that day, whatever the time', () {
    for (final t in [
      DateTime(2026, 12, 5),
      DateTime(2026, 12, 5, 23, 59, 59, 999, 999),
      DateTime(1969, 7, 20, 3),
      DateTime(2024, 2, 29, 12),
      DateTime.utc(2026, 12, 5, 22, 30),
    ]) {
      expect(midnightOf(t), DateTime(t.year, t.month, t.day), reason: '$t');
      expect(midnightOf(t).isUtc, isFalse);
    }
    expect(
      identical(
        midnightOf(DateTime(2026, 5, 4, 9)),
        midnightOf(DateTime(2026, 5, 4, 17)),
      ),
      isTrue,
    );
  });

  test('today is local midnight today', () {
    final n = DateTime.now();
    expect(today(), DateTime(n.year, n.month, n.day));
    expect(identical(today(), today()), isTrue);
  });
}
