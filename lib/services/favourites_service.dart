import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';

/// What a favourite is. The online database knows these four by [code].
enum FavouriteKind {
  /// A Student tracker client: their Airtable record id.
  client,

  /// An application: its key ([Application.key]), the same on every
  /// device.
  application,

  /// A page of the menu: the tab's name (AppTab.name).
  page,

  /// A saved report: its name.
  report;

  String get code => name;

  static FavouriteKind? fromCode(Object? code) =>
      values.where((k) => k.code == code).firstOrNull;
}

/// One starred thing.
typedef Favourite = ({FavouriteKind kind, String ref});

/// How many each person may star (the online database refuses more).
const maxFavourites = 500;

/// The longest [Favourite.ref] the online database takes.
const maxFavouriteRef = 256;

/// The signed-in person's favourites online (they follow them to every
/// device).
class FavouritesService {
  FavouritesService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  /// Theirs, oldest first.
  Future<Set<Favourite>> list() async => {
    for (final f in (await _call('favourites_list') as List? ?? const []))
      if (f is Map)
        if (FavouriteKind.fromCode(f['kind']) case final k?)
          (kind: k, ref: '${f['ref']}'),
  };

  /// Stars ([on]) or unstars one.
  Future<void> set(FavouriteKind kind, String ref, bool on) =>
      _call('favourite_set', {'p_kind': kind.code, 'p_ref': ref, 'p_on': on});
}

final favouritesServiceProvider = Provider<FavouritesService>(
  (ref) => FavouritesService(
    ref.read(cloudSyncProvider.notifier).callAsUserWhenReady,
  ),
);

/// Stars can be used: someone is signed in with a personal account (the
/// shared profiles have nobody to keep them for).
final favouritesAvailableProvider = Provider<bool>(
  (ref) =>
      ref.watch(accountsEnabledProvider) &&
      ref.watch(currentUserProvider.select((u) => u?.id)) != null,
);

/// The signed-in person's favourites.
///
/// For any page that stars things:
/// * `ref.watch(favouritesProvider)`: an AsyncValue of the whole set
///   (empty when nobody is signed in);
/// * `ref.watch(favouriteRefsProvider(FavouriteKind.client))`: just the
///   refs of one kind (empty while loading), the quickest to check rows
///   against;
/// * `ref.read(favouritesProvider.notifier).toggle(kind, ref)`: stars or
///   unstars at once; the server follows, and if it refuses (offline, the
///   500 limit) the star goes back and the error is thrown
///   ([describeFavouriteError] has words for it).
///
/// The last list read is kept on this device too, so stars show straight
/// away (and offline) before the online list arrives.
final favouritesProvider =
    AsyncNotifierProvider<FavouritesNotifier, Set<Favourite>>(
      FavouritesNotifier.new,
      // Read again on the next sign-in or toggle, not in the background.
      retry: (_, _) => null,
    );

class FavouritesNotifier extends AsyncNotifier<Set<Favourite>> {
  int? _me;

  /// Counts stars changed here, so a list read online before one of them
  /// doesn't put the old stars back.
  int _changes = 0;

  static String _cacheKey(int me) => 'favourites.user.$me';

  @override
  FutureOr<Set<Favourite>> build() {
    final available = ref.watch(favouritesAvailableProvider);
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    _me = me;
    if (!available || me == null) return const {};
    final cached = _readCache(me);
    if (cached == null) return _fetch(me);
    // Shown at once; the online list replaces it when it comes.
    unawaited(_refresh(me));
    return cached;
  }

  Future<Set<Favourite>> _fetch(int me) async {
    final list = await ref.read(favouritesServiceProvider).list();
    _writeCache(me, list);
    return list;
  }

  Future<void> _refresh(int me) async {
    final changes = _changes;
    try {
      final list = await ref.read(favouritesServiceProvider).list();
      // A star changed meanwhile: what's shown is newer than this list.
      if (!ref.mounted || _me != me || _changes != changes) return;
      _writeCache(me, list);
      state = AsyncData(list);
    } catch (_) {
      // Offline: the copy on this device stays.
    }
  }

  /// Reads the list online again.
  Future<void> reload() async {
    final me = _me;
    if (me != null) await _refresh(me);
  }

  /// Whether [ref] of [kind] is starred now.
  bool isStarred(FavouriteKind kind, String ref) =>
      state.value?.contains((kind: kind, ref: ref)) ?? false;

  /// Stars [id] of [kind], or unstars it when starred. Returns whether
  /// it's starred now.
  Future<bool> toggle(FavouriteKind kind, String id) =>
      set(kind, id, !isStarred(kind, id));

  /// Stars ([on]) or unstars [id] of [kind]: shown at once, put back as
  /// it was (and the error thrown) when the online database refuses.
  Future<bool> set(FavouriteKind kind, String id, bool on) async {
    final fav = (kind: kind, ref: id);
    final before = state.value ?? const <Favourite>{};
    if (before.contains(fav) == on) return on;
    if (on && id.trim().isEmpty) throw CloudException('bad_ref');
    if (on && id.length > maxFavouriteRef) throw CloudException('bad_ref');
    if (on && before.length >= maxFavourites) {
      throw CloudException('too_many');
    }
    _changes++;
    final me = _me;
    _put(on ? {...before, fav} : ({...before}..remove(fav)));
    try {
      await ref.read(favouritesServiceProvider).set(kind, id, on);
      // Someone else signed in meanwhile: their stars are theirs.
      if (me != null && _me == me && ref.mounted) {
        _writeCache(me, state.value ?? const {});
      }
      return on;
    } catch (_) {
      // Only this one goes back: others changed meanwhile stay.
      if (ref.mounted && _me == me) {
        final now = state.value ?? const <Favourite>{};
        _put(on ? ({...now}..remove(fav)) : {...now, fav});
      }
      rethrow;
    }
  }

  void _put(Set<Favourite> next) {
    if (ref.mounted) state = AsyncData(Set.unmodifiable(next));
  }

  Set<Favourite>? _readCache(int me) {
    try {
      final raw = ref.read(uiPrefProvider).get(_cacheKey(me));
      if (raw == null) return null;
      return {
        for (final f in jsonDecode(raw) as List)
          if (f is Map)
            if (FavouriteKind.fromCode(f['k']) case final k?)
              (kind: k, ref: '${f['r']}'),
      };
    } catch (_) {
      return null; // No database (some tests) or unreadable.
    }
  }

  void _writeCache(int me, Set<Favourite> list) {
    try {
      ref
          .read(uiPrefProvider)
          .set(
            _cacheKey(me),
            jsonEncode([
              for (final f in list) {'k': f.kind.code, 'r': f.ref},
            ]),
          );
    } catch (_) {
      // Kept in memory only.
    }
  }
}

/// The starred refs of one [FavouriteKind] (empty while loading or for
/// nobody signed in).
final favouriteRefsProvider = Provider.family<Set<String>, FavouriteKind>((
  ref,
  kind,
) {
  final all = ref.watch(favouritesProvider).value ?? const <Favourite>{};
  return {
    for (final f in all)
      if (f.kind == kind) f.ref,
  };
});

/// [items] with the starred ones first, each part keeping its order.
List<T> starredFirst<T>(
  Iterable<T> items,
  Set<String> starred,
  String Function(T) refOf,
) {
  if (starred.isEmpty) return [...items];
  final first = <T>[], rest = <T>[];
  for (final i in items) {
    (starred.contains(refOf(i)) ? first : rest).add(i);
  }
  return [...first, ...rest];
}

/// A short, plain message for a star that didn't stick.
String describeFavouriteError(Object e) {
  final code = e is CloudException ? e.code : '';
  return switch (code) {
    'too_many' =>
      'You can star up to $maxFavourites. Unstar some to make room.',
    'bad_ref' || 'bad_kind' || 'bad_value' => 'That can’t be starred.',
    'not_signed_in' => 'Sign in again to star things.',
    'needs_update' ||
    'PGRST202' => 'Stars need the online database update. Ask an admin.',
    _ => 'Couldn’t save the star. Check the internet and try again.',
  };
}
