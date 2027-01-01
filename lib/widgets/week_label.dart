import 'package:intl/intl.dart';

/// A short range, Clarity style: "9 – 13 Nov 2026", "28 Sep – 2 Oct 2026",
/// "29 Dec – 2 Jan 2027".
String shortRangeLabel(DateTime start, DateTime end) {
  final m = DateFormat('MMM');
  if (start.year == end.year && start.month == end.month) {
    return '${start.day} – ${end.day} ${m.format(end)} ${end.year}';
  }
  return '${start.day} ${m.format(start)} – ${end.day} ${m.format(end)} '
      '${end.year}';
}
