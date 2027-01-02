import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../design/app_theme.dart';

/// Someone's letters: "Morgan" is MO, "Jane Doe" is JD, and one letter
/// where two would be too small to read.
String personLetters(String name, {bool one = false}) {
  final words = name
      .split(RegExp(r'[\s/]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  if (one) return words.first.characters.first.toUpperCase();
  if (words.length == 1) {
    return words.first.characters.take(2).toString().toUpperCase();
  }
  return (words.first.characters.first + words.last.characters.first)
      .toUpperCase();
}

/// A person: their photo, or their letters on a disc whose colour follows
/// the person from page to page. The name is always beside it, so it isn't
/// read out.
class PersonFace extends StatelessWidget {
  const PersonFace(this.name, {super.key, this.size = 28, this.photo});

  final String name;

  /// 20 in fields and cards, 28 in lists, 36 on phones, 56 on a profile.
  final double size;
  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final bytes = photo;
    if (bytes != null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          image: DecorationImage(
            // No larger in memory than it shows.
            image: ResizeImage(
              MemoryImage(bytes),
              width: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
            ),
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        ),
      );
    }
    final look = c.person(name);
    final one = size < 28;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: look.disc, shape: BoxShape.circle),
        child: Text(
          personLetters(name, one: one),
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: AppText.smallest.copyWith(
            fontSize: one ? size * .55 : size * .38,
            height: 1,
            fontWeight: FontWeight.w600,
            color: look.letters,
          ),
        ),
      ),
    );
  }
}

/// Several people, overlapping, with how many more there are.
class PeopleStack extends StatelessWidget {
  const PeopleStack(
    this.names, {
    super.key,
    this.size = 28,
    this.show = 3,
    this.behind,
  });

  final List<String> names;
  final double size;
  final int show;

  /// The colour they lie on, for the ring between them (a card's).
  final Color? behind;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final more = names.length - show;
    final faces = [
      for (final n in names.take(show)) PersonFace(n, size: size),
      if (more > 0)
        Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.neutralBg, shape: BoxShape.circle),
          child: Text(
            '+$more',
            textScaler: TextScaler.noScaling,
            style: AppText.smallest.copyWith(
              fontWeight: FontWeight.w600,
              color: c.neutralFg,
            ),
          ),
        ),
    ];
    final step = size - 6;
    return Semantics(
      label: names.join(', '),
      excludeSemantics: true,
      child: SizedBox(
        width: faces.isEmpty ? 0 : size + step * (faces.length - 1) + 4,
        height: size + 4,
        child: Stack(
          children: [
            for (final (i, face) in faces.indexed)
              PositionedDirectional(
                start: step * i,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: behind ?? c.surface,
                    shape: BoxShape.circle,
                  ),
                  child: face,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
