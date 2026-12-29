import 'dart:math' as math;

/// Number formats every Excel file has without saying them.
const _builtIn = {
  0: 'General',
  1: '0',
  2: '0.00',
  3: '#,##0',
  4: '#,##0.00',
  5: r'"$"#,##0;-"$"#,##0',
  6: r'"$"#,##0;-"$"#,##0',
  7: r'"$"#,##0.00;-"$"#,##0.00',
  8: r'"$"#,##0.00;-"$"#,##0.00',
  9: '0%',
  10: '0.00%',
  11: '0.00E+00',
  12: '# ?/?',
  13: '# ??/??',
  14: 'dd/mm/yyyy',
  15: 'd-mmm-yy',
  16: 'd-mmm',
  17: 'mmm-yy',
  18: 'h:mm AM/PM',
  19: 'h:mm:ss AM/PM',
  20: 'h:mm',
  21: 'h:mm:ss',
  22: 'dd/mm/yyyy h:mm',
  37: '#,##0;(#,##0)',
  38: '#,##0;(#,##0)',
  39: '#,##0.00;(#,##0.00)',
  40: '#,##0.00;(#,##0.00)',
  41: '#,##0;(#,##0);"-"',
  42: r'"$"#,##0;("$"#,##0);"-"',
  43: '#,##0.00;(#,##0.00);"-"',
  44: r'"$"#,##0.00;("$"#,##0.00);"-"',
  45: 'mm:ss',
  46: '[h]:mm:ss',
  47: 'mm:ss.0',
  48: '##0.0E+0',
  49: '@',
};

String builtInFormat(int id) => _builtIn[id] ?? 'General';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];
const _days = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
  'Sunday',
];

/// One piece of a format: a sign as it is, or a code.
typedef _Part = ({String text, bool plain});

List<String> _sections(String f) {
  final out = <String>[];
  final now = StringBuffer();
  var quoted = false;
  for (var i = 0; i < f.length; i++) {
    final c = f[i];
    if (c == r'\' && i + 1 < f.length) {
      now.write(f.substring(i, i + 2));
      i++;
      continue;
    }
    if (c == '"') quoted = !quoted;
    if (c == ';' && !quoted) {
      out.add('$now');
      now.clear();
    } else {
      now.write(c);
    }
  }
  return out..add('$now');
}

List<_Part> _parts(String f) {
  final out = <_Part>[];
  void plain(String s) => out.add((text: s, plain: true));
  for (var i = 0; i < f.length; i++) {
    final c = f[i];
    switch (c) {
      case '"':
        final end = f.indexOf('"', i + 1);
        plain(f.substring(i + 1, end < 0 ? f.length : end));
        i = end < 0 ? f.length : end;
      case r'\':
        if (++i < f.length) plain(f[i]);
      case '_':
        // As wide as the next sign.
        i++;
        plain(' ');
      case '*':
        i++;
      case '[':
        final end = f.indexOf(']', i);
        if (end < 0) break;
        final inside = f.substring(i + 1, end);
        if (inside.startsWith(r'$')) {
          plain(inside.substring(1).split('-').first);
        } else if (RegExp(
          r'^(h+|m+|s+)$',
          caseSensitive: false,
        ).hasMatch(inside)) {
          out.add((text: '[${inside.toLowerCase()}]', plain: false));
        }
        i = end;
      default:
        out.add((text: c, plain: false));
    }
  }
  return out;
}

/// [value] written the way [format] says, near enough to Excel for print.
String formatNumber(double value, String format, {bool from1904 = false}) {
  final sections = _sections(format);
  var f = sections.first;
  var v = value;
  if (sections.length > 1 && v < 0) {
    f = sections[1];
    v = -v;
  } else if (sections.length > 2 && v == 0) {
    f = sections[2];
  }
  if (f.trim().toLowerCase() == 'general' || f == '@' || f.isEmpty) {
    return f.isEmpty && sections.length > 1 ? '' : general(value);
  }
  final parts = _parts(f);
  final codes = [
    for (final p in parts)
      if (!p.plain) p.text,
  ].join().toLowerCase();
  if (RegExp(r'[ymdhs]').hasMatch(codes.replaceAll('general', ''))) {
    return _date(value, parts, from1904) ?? general(value);
  }
  if (codes.contains('general')) {
    final before = parts.takeWhile((p) => p.plain).map((p) => p.text).join();
    final after = parts.reversed
        .takeWhile((p) => p.plain)
        .toList()
        .reversed
        .map((p) => p.text)
        .join();
    return '$before${general(v)}$after';
  }
  return _number(v, parts, codes);
}

/// As Excel shows a number with no format: up to 11 signs.
String general(double v) {
  if (v == v.roundToDouble() && v.abs() < 1e15) return '${v.toInt()}';
  if (v.abs() >= 1e11 || v.abs() < 1e-9) {
    return v.toStringAsExponential(5).replaceFirst(RegExp(r'\.?0+e'), 'E');
  }
  final whole = '${v.abs().truncate()}'.length;
  return _short(v.toStringAsFixed((10 - whole).clamp(0, 10)));
}

String _short(String s) => s.contains('.')
    ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
    : s;

String _number(double v, List<_Part> parts, String codes) {
  if (codes.contains('/') && codes.contains('?')) {
    return _fraction(v, codes);
  }
  final hundred = '%'.allMatches(codes).length;
  v *= math.pow(100, hundred);
  final e = codes.indexOf('e');
  final mantissa = e >= 0 ? codes.substring(0, e) : codes;
  final dot = mantissa.indexOf('.');
  final wholeCodes = dot < 0 ? mantissa : mantissa.substring(0, dot);
  final after = dot < 0
      ? ''
      : mantissa.substring(dot).replaceAll(RegExp('[^0#?]'), '');
  final least = '0'.allMatches(wholeCodes).length;
  // Commas at the end: in thousands.
  final cut = RegExp(r'[0#?](,+)$').firstMatch(wholeCodes)?[1]?.length ?? 0;
  if (cut > 0) v /= math.pow(1000, cut);
  final grouped = RegExp('[0#?],+[0#?]').hasMatch(wholeCodes);
  String digits;
  var minus = '';
  if (e >= 0) {
    final s = v.toStringAsExponential(after.length.clamp(0, 20)).split('e');
    final power = int.parse(s[1]);
    final width = '0'.allMatches(codes.substring(e)).length;
    digits =
        '${s[0]}E${power < 0 ? '-' : '+'}'
        '${'${power.abs()}'.padLeft(width, '0')}';
  } else {
    final whole = v.abs().toStringAsFixed(after.length.clamp(0, 20));
    final [n, ...rest] = whole.split('.');
    var left = n == '0' && least == 0 ? '' : n.padLeft(least, '0');
    if (grouped) {
      left = left.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    }
    var right = rest.firstOrNull ?? '';
    // "#" after the point: no noughts at the end.
    while (right.isNotEmpty &&
        right.endsWith('0') &&
        after[right.length - 1] == '#') {
      right = right.substring(0, right.length - 1);
    }
    if (v < 0 && RegExp('[1-9]').hasMatch(whole)) minus = '-';
    digits = '$left${right.isEmpty ? '' : '.$right'}';
  }
  final out = StringBuffer();
  var done = false;
  for (final p in parts) {
    if (p.plain) {
      out.write(p.text);
    } else if ('0#?.,eE'.contains(p.text) ||
        (e >= 0 && '+-'.contains(p.text))) {
      if (!done && p.text != ',') {
        out.write(digits);
        done = true;
      }
    } else if (p.text != '@') {
      out.write(p.text);
    }
  }
  return '$minus${'$out'.trim()}';
}

String _fraction(double v, String codes) {
  final most = RegExp(r'/\s*(\?+)').firstMatch(codes)?[1]?.length ?? 1;
  final whole = v.abs().floor(), rest = v.abs() - whole;
  var best = (0, 1), off = rest;
  for (var d = 1; d < math.pow(10, most.clamp(1, 3)); d++) {
    final n = (rest * d).round();
    if ((rest - n / d).abs() < off - 1e-9) {
      off = (rest - n / d).abs();
      best = (n, d);
    }
  }
  final minus = v < 0 ? '-' : '';
  if (best.$1 == 0) return '$minus$whole';
  if (best.$1 == best.$2) return '$minus${whole + 1}';
  return '$minus${whole == 0 ? '' : '$whole '}${best.$1}/${best.$2}';
}

/// The day Excel means by [value], or null when it's no date.
DateTime? sheetDate(double value, {bool from1904 = false}) {
  if (value < 0 || value > 2958466) return null;
  // Its 1900 has a 29 February that never was.
  final days = from1904
      ? value + 1462
      : value < 60
      ? value + 1
      : value;
  final ms = (days * 86400000).round();
  return DateTime.utc(1899, 12, 30).add(Duration(milliseconds: ms));
}

String? _date(double value, List<_Part> parts, bool from1904) {
  final d = sheetDate(value, from1904: from1904);
  if (d == null) return null;
  final codes = <_Part>[];
  // The same letter several times is one code: "yyyy".
  for (final p in parts) {
    final last = codes.lastOrNull;
    if (!p.plain &&
        last != null &&
        !last.plain &&
        p.text.length == 1 &&
        !last.text.startsWith('[') &&
        last.text[0].toLowerCase() == p.text.toLowerCase() &&
        RegExp('[ymdhsap0]', caseSensitive: false).hasMatch(p.text)) {
      codes.last = (text: last.text + p.text, plain: false);
    } else {
      codes.add(p);
    }
  }
  final all = codes.where((p) => !p.plain).map((p) => p.text).join();
  final noon = RegExp('am/pm|a/p', caseSensitive: false).hasMatch(all);
  String two(int n, int width) => width >= 2 ? '$n'.padLeft(2, '0') : '$n';
  final out = StringBuffer();
  var clock = false;
  for (var i = 0; i < codes.length; i++) {
    final p = codes[i];
    if (p.plain) {
      out.write(p.text);
      continue;
    }
    final c = p.text.toLowerCase(), n = c.length;
    if (c.startsWith('[')) {
      final total = value * 86400;
      out.write(switch (c[1]) {
        'h' => '${total ~/ 3600}',
        'm' => '${total ~/ 60}',
        _ => '${total.round()}',
      });
      clock = true;
      continue;
    }
    switch (c[0]) {
      case 'y':
        out.write(n <= 2 ? two(d.year % 100, 2) : '${d.year}');
        clock = false;
      case 'd':
        out.write(
          n <= 2
              ? two(d.day, n)
              : n == 3
              ? _days[d.weekday - 1].substring(0, 3)
              : _days[d.weekday - 1],
        );
        clock = false;
      case 'h':
        out.write(two(noon ? (d.hour + 11) % 12 + 1 : d.hour, n));
        clock = true;
      case 's':
        out.write(two(d.second, n));
      case 'm':
        final next = codes
            .skip(i + 1)
            .where((x) => !x.plain && RegExp('[ymdhs]').hasMatch(x.text))
            .firstOrNull
            ?.text;
        if (clock || (next != null && next.toLowerCase().startsWith('s'))) {
          out.write(two(d.minute, n));
        } else {
          out.write(
            n <= 2
                ? two(d.month, n)
                : n == 3
                ? _months[d.month - 1].substring(0, 3)
                : n == 5
                ? _months[d.month - 1][0]
                : _months[d.month - 1],
          );
        }
      case 'a' || 'p':
        // "AM/PM": its other signs are skipped.
        if (c[0] == 'a') out.write(d.hour < 12 ? 'AM' : 'PM');
        while (i + 1 < codes.length &&
            !codes[i + 1].plain &&
            RegExp(
              '^[amp/]+\$',
              caseSensitive: false,
            ).hasMatch(codes[i + 1].text)) {
          i++;
        }
      case '0':
        out.write('${d.millisecond ~/ 100}');
      case '@':
        break;
      default:
        out.write(p.text);
    }
  }
  return '$out'.trim();
}
