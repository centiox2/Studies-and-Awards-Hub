import 'package:flutter_test/flutter_test.dart';

import '../tool/style_check.dart';

/// The check that keeps pages in the design system (tool/style_check.dart).
void main() {
  List<String> rules(String source) => [
    for (final f in styleFindings(source)) f.rule.name,
  ];

  test('finds what a page made up itself', () {
    expect(rules('color: const Color(0xFF123456),'), ['colour']);
    expect(rules('color: Colors.red.shade100,'), ['colour']);
    expect(rules('style: TextStyle(fontSize: 13),'), ['letters']);
    expect(rules('fontWeight: FontWeight.bold,'), ['weight']);
    expect(rules('BorderRadius.circular(7)'), ['corner']);
    expect(rules('child: CircularProgressIndicator(),'), ['loading']);
    expect(rules('await showDialog<bool>('), ['window']);
  });

  test('leaves what comes from the design system', () {
    expect(
      rules('''
color: context.clarity.accent,
color: Colors.transparent,
style: theme.textTheme.bodyMedium,
fontWeight: FontWeight.w600,
borderRadius: BorderRadius.circular(Dt.rMd),
await showAppDialog<bool>(
'''),
      isEmpty,
    );
  });

  test('not in comments or texts; a line may say why it differs', () {
    expect(
      rules("// Colors.red\nText('Colors.red and AlertDialog'),"),
      isEmpty,
    );
    expect(rules('/// [AlertDialog]\n/* fontSize: 3 */'), isEmpty);
    expect(rules('Color(0xFF25D366), // style: their own green'), isEmpty);
    expect(rules('Color(0xFF25D366), // style:'), ['colour']);
    // The lines still count right after a text over several.
    expect(styleFindings("'''a\nb\n'''\nColors.red").single.line, 4);
  });

  test('a file may have what it had, not more; fewer is kept', () {
    final now = {'a.dart': styleFindings('Colors.red\nColors.blue')};
    expect(
      styleProblems({
        'a.dart': {'colour': 2},
      }, now),
      isEmpty,
    );
    expect(
      styleProblems({
        'a.dart': {'colour': 1},
      }, now).first,
      startsWith('a.dart: 1 new, colour. Use a colour of context.clarity'),
    );
    expect(styleProblems({}, now), isNotEmpty);
    final fewer = <String>[];
    expect(
      styleProblems(
        {
          'a.dart': {'colour': 3},
          'gone.dart': {'corner': 1},
        },
        now,
        fewer: fewer,
      ),
      isEmpty,
    );
    expect(fewer, ['a.dart: colour 3 → 2', 'gone.dart: corner 1 → 0']);
  });
}
