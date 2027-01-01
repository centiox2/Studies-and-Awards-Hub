import '../insights_service.dart';
import 'feature_names.dart';

/// What a [Finding] is about, so a press on it opens the right part.
enum FindingAbout { problems, forms, use }

/// Something in the figures worth a look, in a sentence.
class Finding {
  const Finding(this.about, this.title, this.why, {this.bad = false});

  final FindingAbout about;
  final String title;
  final String why;

  /// It stops people, rather than only being good to know.
  final bool bad;
}

/// The most telling things in [u] and [problems], at most [most]: problems
/// people meet, forms that are given up, pages used much less than before,
/// and how much isn't used at all. Nothing is said on too few uses to mean
/// something.
List<Finding> worthALook(
  UsageOverview u,
  List<AppProblem> problems, {
  int most = 5,
}) {
  final open = [
    for (final p in problems)
      if (!p.fixed && !p.ended) p,
  ]..sort((a, b) => b.people - a.people);
  final back = open.where((p) => p.back).length;
  final forms = [
    for (final f in u.forms)
      if (f.opened >= 8 && f.finishedShare < 0.6) f,
  ]..sort((a, b) => b.left - a.left);
  final fell = !u.comparable
      ? const <UsageItem>[]
      : ([
          for (final p in u.pages)
            if (p.before >= 20 && p.uses < p.before * 0.6) p,
        ]..sort((a, b) => (b.before - b.uses) - (a.before - a.uses)));
  final untouched = u.untouched;
  String people(int n) => n == 1 ? '1 person' : '$n people';
  return [
    if (back > 0)
      Finding(
        FindingAbout.problems,
        back == 1 ? 'A fixed problem is back' : '$back fixed problems are back',
        'Seen in a version newer than the one it was fixed in.',
        bad: true,
      ),
    if (open.length > back)
      Finding(
        FindingAbout.problems,
        open.length - back == 1
            ? '1 open problem'
            : '${open.length - back} open problems',
        'The widest has reached ${people(open.first.people)}.',
        bad: true,
      ),
    for (final f in forms.take(2))
      Finding(
        FindingAbout.forms,
        '${formName(f.code)}: often opened, not saved',
        '${f.left} of ${f.opened} were closed without saving.',
      ),
    for (final p in fell.take(2))
      Finding(
        FindingAbout.use,
        '${pageName(p.code)} is used less',
        'Opened ${p.uses} times, ${p.before} in the ${u.days} days before.',
      ),
    if (u.hasData && untouched.isNotEmpty)
      Finding(
        FindingAbout.use,
        '${untouched.length} of ${mainFeatures.length} main features weren’t used',
        'They could be hard to find, or not needed.',
      ),
  ].take(most).toList();
}
