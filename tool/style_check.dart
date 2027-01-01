// Keeps the app's pages in the design system (docs/design-system.md): a
// page takes its colours, letters, corners, windows and loading signs from
// lib/design and lib/widgets, and doesn't make its own.
//
//   dart run tool/style_check.dart            fails on anything new (CI)
//   dart run tool/style_check.dart --update   records what there is now
//
// What was there before this check is counted per file in
// tool/style_baseline.json. A file may have fewer, never more; once it has
// fewer, the count is lowered with --update, so it can't grow back.
//
// A line that has to differ says why at its end:
//   color: const Color(0xFF25D366), // style: WhatsApp's own green
import 'dart:convert';
import 'dart:io';

const _baseline = 'tool/style_baseline.json';

/// Pages and parts. Not lib/design (where it's all made), nor lib/services
/// (what they draw is print: PDFs, receipts, Word files).
const _folders = ['lib/screens', 'lib/widgets'];
const _files = ['lib/app.dart', 'lib/main.dart'];

class StyleRule {
  const StyleRule(this.name, this.pattern, this.instead);
  final String name;
  final String pattern;

  /// What to use, as said to whoever broke it.
  final String instead;
}

const styleRules = [
  StyleRule(
    'colour',
    r'\bColor(\.fromARGB|\.fromRGBO)?\(\s*(0x|\d)|\bColors\.(?!transparent\b)\w+',
    'a colour of context.clarity (its text, border, accent, tone(…), person(…))',
  ),
  StyleRule(
    'letters',
    r'\bfontSize:\s*\d',
    'a style of the theme (textTheme.bodyMedium …) or AppText',
  ),
  StyleRule(
    'weight',
    r'\bFontWeight\.(w100|w200|w300|w700|w800|w900|bold)\b',
    'FontWeight.w400, w500 or w600',
  ),
  StyleRule(
    'corner',
    r'\b(BorderRadius|Radius)\.circular\(\s*\d',
    'Dt.rMark, rTag, rInner, rSm, rMd, rLg or rPill',
  ),
  StyleRule(
    'loading',
    r'\b(Circular|Linear)ProgressIndicator\b',
    'AppLoading, LogoLoading, Skeleton or whileWorking',
  ),
  StyleRule(
    'window',
    r'\b(showDialog|showGeneralDialog|AlertDialog)\b',
    'showAppDialog with an AppDialog',
  ),
];

final _patterns = {for (final r in styleRules) r.name: RegExp(r.pattern)};

class StyleFinding {
  const StyleFinding(this.rule, this.line, this.text);
  final StyleRule rule;
  final int line;
  final String text;
}

/// Everything in [source] a page should have taken from the design system.
List<StyleFinding> styleFindings(String source) {
  final said = const LineSplitter().convert(source);
  final code = const LineSplitter().convert(_bare(source));
  return [
    for (final (i, line) in code.indexed)
      if (!_excused.hasMatch(said[i]))
        for (final r in styleRules)
          for (final _ in _patterns[r.name]!.allMatches(line))
            StyleFinding(r, i + 1, said[i].trim()),
  ];
}

final _excused = RegExp(r'//\s*style:\s*\S');

/// [source] without its comments and words in quotes, line for line. (What
/// is put into a text, `'${…}'`, goes with it.)
String _bare(String source) => source.replaceAllMapped(
  RegExp(
    r"//[^\n]*"
    r'|/\*[\s\S]*?\*/'
    r"|r?'''[\s\S]*?'''"
    r'|r?"""[\s\S]*?"""'
    r"|r'[^'\n]*'"
    r'|r"[^"\n]*"'
    r"|'(?:\\.|[^'\\\n])*'"
    r'|"(?:\\.|[^"\\\n])*"',
  ),
  (m) => '\n' * '\n'.allMatches(m[0]!).length,
);

/// What's wrong, given what each file had before ([before]) and has [now]:
/// lines to print, empty when all is well. [fewer] tells which counts can
/// be lowered.
List<String> styleProblems(
  Map<String, Map<String, int>> before,
  Map<String, List<StyleFinding>> now, {
  List<String>? fewer,
}) {
  final out = <String>[];
  for (final MapEntry(key: file, value: found) in now.entries) {
    for (final r in styleRules) {
      final here = [
        for (final f in found)
          if (f.rule.name == r.name) f,
      ];
      final had = before[file]?[r.name] ?? 0;
      if (here.length > had) {
        out.add(
          '$file: ${here.length - had} new, ${r.name}. Use ${r.instead}.',
        );
        for (final f in here) {
          out.add('    $file:${f.line}  ${f.text}');
        }
      }
    }
  }
  for (final MapEntry(key: file, value: counts) in before.entries) {
    for (final MapEntry(key: rule, value: had) in counts.entries) {
      final has = (now[file] ?? const []).where((f) => f.rule.name == rule);
      if (has.length < had) fewer?.add('$file: $rule $had → ${has.length}');
    }
  }
  return out;
}

Map<String, List<StyleFinding>> _read() {
  final files = [
    for (final f in _files) File(f),
    for (final d in _folders)
      for (final f in Directory(d).listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) f,
  ];
  final out = <String, List<StyleFinding>>{};
  for (final f in files) {
    final found = styleFindings(f.readAsStringSync());
    if (found.isNotEmpty) out[f.path.replaceAll(r'\', '/')] = found;
  }
  return Map.fromEntries(
    out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

void main(List<String> args) {
  final now = _read();
  final file = File(_baseline);
  if (args.contains('--update')) {
    final counts = {
      for (final MapEntry(:key, :value) in now.entries)
        key: {
          for (final r in styleRules)
            if (value.where((f) => f.rule.name == r.name).length case final n
                when n > 0)
              r.name: n,
        },
    };
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(counts)}\n',
    );
    stdout.writeln('Wrote $_baseline.');
    return;
  }
  final before = {
    for (final MapEntry(:key, :value) in (jsonDecode(
      file.readAsStringSync(),
    ) as Map<String, Object?>).entries)
      key: (value! as Map).cast<String, int>(),
  };
  final fewer = <String>[];
  final problems = styleProblems(before, now, fewer: fewer);
  if (problems.isEmpty && fewer.isEmpty) {
    stdout.writeln('Every page keeps to the design system.');
    return;
  }
  if (problems.isNotEmpty) {
    stderr
      ..writeln('Not from the design system (docs/design-system.md):')
      ..writeln(problems.join('\n'))
      ..writeln('Really has to differ? End its line with `// style: why`.');
  }
  if (fewer.isNotEmpty) {
    stderr
      ..writeln('Better than before; keep it that way:')
      ..writeln(fewer.join('\n'))
      ..writeln('Run `dart run tool/style_check.dart --update` and commit it.');
  }
  exit(1);
}
