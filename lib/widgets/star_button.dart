import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/app_theme.dart';
import '../services/favourites_service.dart';

/// The star that keeps a client, an application (or a page) first, as on
/// To-do's rows: filled and amber when starred. Nothing shows when stars
/// can't be kept (nobody signed in with a personal account).
class StarButton extends ConsumerWidget {
  const StarButton({
    super.key,
    required this.kind,
    required this.id,
    this.what = 'this',
    this.size = 18,
    this.compact = true,
  });

  final FavouriteKind kind;

  /// What's starred: a client's record id, an application's key…
  final String id;

  /// For the tooltip: "Star Doreen Kiptoo".
  final String what;
  final double size;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(favouritesAvailableProvider)) return const SizedBox();
    final on = ref.watch(favouriteRefsProvider(kind)).contains(id);
    final c = context.clarity;
    return IconButton(
      key: ValueKey('star-${kind.code}-$id'),
      tooltip: on ? 'Starred: tap to unstar' : 'Star $what (keeps it first)',
      visualDensity: compact ? VisualDensity.compact : null,
      padding: compact ? EdgeInsets.zero : null,
      constraints: compact
          ? const BoxConstraints.tightFor(width: 32, height: 32)
          : null,
      isSelected: on,
      onPressed: () => toggleStar(context, ref, kind, id),
      icon: Icon(
        on ? Icons.star : Icons.star_border,
        size: size,
        color: on ? c.warningFg : c.textMuted.withValues(alpha: 0.6),
      ),
    );
  }
}

/// Stars or unstars [id] at once; says so when it didn't stick (the star
/// goes back by itself).
Future<void> toggleStar(
  BuildContext context,
  WidgetRef ref,
  FavouriteKind kind,
  String id,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await ref.read(favouritesProvider.notifier).toggle(kind, id);
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(describeFavouriteError(e))));
  }
}
