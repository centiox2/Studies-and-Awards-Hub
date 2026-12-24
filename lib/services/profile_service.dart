import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/staff_profile.dart';
import '../state/app_state.dart';
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';

export '../models/staff_profile.dart';

/// Staff profiles, photos and the welcome checklist, read and changed
/// online as the signed-in person. The online database checks who may
/// change what (their own; anyone's as an admin) and which tasks the
/// viewer may see.
class ProfileService {
  ProfileService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  static Map<String, Object?> _map(Object? j) =>
      (j as Map).cast<String, Object?>();

  /// Everyone active, by name.
  Future<List<StaffPerson>> directory() async => [
    for (final p in (await _call('staff_directory') as List? ?? const []))
      if (p is Map) StaffPerson.fromJson(p.cast<String, Object?>()),
  ];

  Future<StaffProfile> profile(int userId) async => StaffProfile.fromJson(
    _map(await _call('staff_profile', {'p_user': userId})),
  );

  /// Changes the work basics; the profile back. Only an admin may change
  /// [startDate]; others send it as it was.
  Future<StaffProfile> save(
    int userId, {
    required String jobTitle,
    required String phone,
    required String workEmail,
    DateTime? startDate,
  }) async => StaffProfile.fromJson(
    _map(
      await _call('staff_profile_save', {
        'p_user': userId,
        'p_job_title': jobTitle.trim(),
        'p_phone': phone.trim(),
        'p_work_email': workEmail.trim(),
        'p_start_date': startDate == null ? null : isoDay(startDate),
      }),
    ),
  );

  /// The photo (JPEG) and its version; null without one.
  Future<({int version, Uint8List bytes})?> photo(int userId) async {
    final j = await _call('staff_photo', {'p_user': userId});
    if (j is! Map) return null;
    final data = j['photo'];
    final version = j['version'];
    if (data is! String || version is! num) return null;
    return (version: version.toInt(), bytes: base64Decode(data));
  }

  /// Sets the photo ([jpeg] null removes it); its new version back (null
  /// once removed).
  Future<int?> setPhoto(int userId, Uint8List? jpeg) async {
    final j = await _call('staff_photo_set', {
      'p_user': userId,
      'p_photo': jpeg == null ? null : base64Encode(jpeg),
    });
    return j is Map ? (j['version'] as num?)?.toInt() : null;
  }

  Future<OnboardingStatus> onboarding() async =>
      OnboardingStatus.fromJson(_map(await _call('onboarding_status')));

  /// Ticks [step] (or with [step] null and [dismiss], puts it away; with
  /// neither, starts it).
  Future<OnboardingStatus> markOnboarding(
    OnboardingStep? step, {
    bool dismiss = false,
  }) async => OnboardingStatus.fromJson(
    _map(
      await _call('onboarding_mark', {
        'p_step': dismiss ? 'dismiss' : (step?.code ?? 'start'),
      }),
    ),
  );

  /// Admin: every account's progress.
  Future<Map<int, OnboardingStatus>> onboardingProgress() async => {
    for (final o
        in (await _call('admin_onboarding_progress') as List? ?? const []))
      if (o is Map)
        if (OnboardingStatus.fromJson(o.cast<String, Object?>()) case final s
            when s.userId != 0)
          s.userId: s,
  };

  static String isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

final profileServiceProvider = Provider<ProfileService>(
  (ref) =>
      ProfileService(ref.read(cloudSyncProvider.notifier).callAsUserWhenReady),
);

/// Whether there's an online account to read profiles with.
bool _signedIn(Ref ref) =>
    ref.watch(accountsEnabledProvider) &&
    ref.watch(currentUserProvider.select((u) => u?.id)) != null;

/// A server answer (signed out, not allowed, not there yet) isn't tried
/// again; a lost connection is, twice.
Duration? _retry(int count, Object error) =>
    error is CloudException || count >= 2
    ? null
    : Duration(seconds: 5 << count);

/// Everyone active, by name; empty when nobody is signed in. Read once
/// per sign-in, and again after a profile or photo changes.
final staffDirectoryProvider = FutureProvider<List<StaffPerson>>((ref) async {
  if (!_signedIn(ref)) return const [];
  return ref.watch(profileServiceProvider).directory();
}, retry: _retry);

/// Someone from the team list (null until it's read, or for someone not
/// in it).
final staffPersonProvider = Provider.family<StaffPerson?, int>((ref, id) {
  final people = ref.watch(staffDirectoryProvider).value;
  return people?.where((p) => p.id == id).firstOrNull;
});

/// The person called [name] in the team list (names in activity feeds
/// come as text). Null when none or more than one has it.
final staffPersonNamedProvider = Provider.family<StaffPerson?, String>((
  ref,
  name,
) {
  final key = name.trim().toLowerCase();
  if (key.isEmpty) return null;
  final people = ref.watch(staffDirectoryProvider).value ?? const [];
  final found = [
    for (final p in people)
      if (p.fullName.trim().toLowerCase() == key) p,
  ];
  return found.length == 1 ? found.single : null;
});

/// Photos kept on this device: "version:base64", so a list doesn't read
/// them again until they change.
class PhotoCache {
  PhotoCache(this._prefs);
  final UiPrefs? _prefs;

  static String key(int userId) => 'people.photo.$userId';

  Uint8List? read(int userId, int version) {
    try {
      final v = _prefs?.get(key(userId));
      if (v == null) return null;
      final at = v.indexOf(':');
      if (at < 0 || int.tryParse(v.substring(0, at)) != version) return null;
      return base64Decode(v.substring(at + 1));
    } catch (_) {
      return null;
    }
  }

  void write(int userId, int version, Uint8List bytes) {
    try {
      _prefs?.set(key(userId), '$version:${base64Encode(bytes)}');
    } catch (_) {
      // Read online again next time.
    }
  }

  void forget(int userId) {
    try {
      _prefs?.remove(key(userId));
    } catch (_) {
      // Its version no longer matches anyway.
    }
  }
}

final photoCacheProvider = Provider<PhotoCache>((ref) {
  UiPrefs? prefs;
  try {
    prefs = ref.watch(uiPrefProvider);
  } catch (_) {
    prefs = null; // No database (some tests): in memory only.
  }
  return PhotoCache(prefs);
});

/// A person's photo at a version: from this device when it has it,
/// otherwise read online and kept.
final staffPhotoProvider = FutureProvider.family<Uint8List?, (int, int)>((
  ref,
  key,
) async {
  final (userId, version) = key;
  final cache = ref.read(photoCacheProvider);
  if (cache.read(userId, version) case final kept?) return kept;
  final got = await ref.read(profileServiceProvider).photo(userId);
  if (got == null) {
    cache.forget(userId);
    return null;
  }
  cache.write(userId, got.version, got.bytes);
  return got.bytes;
}, retry: _retry);

/// A person's profile, read when it's opened.
final staffProfileProvider = FutureProvider.autoDispose
    .family<StaffProfile, int>(
      (ref, id) => ref.watch(profileServiceProvider).profile(id),
      retry: _retry,
    );

/// The signed-in person's welcome checklist; null when nobody is signed
/// in or it can't be read (the online database may not have it yet).
final onboardingProvider =
    AsyncNotifierProvider<OnboardingNotifier, OnboardingStatus?>(
      OnboardingNotifier.new,
      // Read once as the app opens: not tried again in the background.
      retry: (_, _) => null,
    );

class OnboardingNotifier extends AsyncNotifier<OnboardingStatus?> {
  @override
  Future<OnboardingStatus?> build() async {
    if (!_signedIn(ref)) return null;
    return ref.watch(profileServiceProvider).onboarding();
  }

  /// Ticks [step] (shown at once); the server's answer follows.
  Future<void> mark(OnboardingStep step) async {
    final now = state.value;
    if (now != null && now.has(step)) return;
    if (now != null) state = AsyncData(now.withStep(step));
    await _send(() => ref.read(profileServiceProvider).markOnboarding(step));
  }

  /// "Finish later": it doesn't open by itself again.
  Future<void> dismiss() => _send(
    () => ref.read(profileServiceProvider).markOnboarding(null, dismiss: true),
  );

  /// Opened by someone who never had it: it's theirs from now on.
  Future<void> start() async {
    if (state.value?.started ?? false) return;
    await _send(() => ref.read(profileServiceProvider).markOnboarding(null));
  }

  /// After the profile changed (a photo or a phone ticks a step).
  Future<void> reload() async {
    if (!ref.mounted) return;
    await _send(() => ref.read(profileServiceProvider).onboarding());
  }

  Future<void> _send(Future<OnboardingStatus> Function() call) async {
    int? user() => ref.read(currentUserProvider)?.id;
    final me = user();
    try {
      final s = await call();
      // Someone else signed in meanwhile: it isn't theirs.
      if (ref.mounted && user() == me) state = AsyncData(s);
    } catch (_) {
      // Offline or not there yet: ticked again the next time it's done.
    }
  }
}

/// Admin: everyone's welcome checklist, by account. Empty for others.
final onboardingProgressProvider = FutureProvider<Map<int, OnboardingStatus>>((
  ref,
) async {
  if (!_signedIn(ref) || !ref.watch(isAdminProvider)) return const {};
  return ref.watch(profileServiceProvider).onboardingProgress();
}, retry: _retry);

/// A short, plain message for something that didn't work.
String describeProfileError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'title_too_long' => 'Keep the job title under 80 characters.',
    'bad_phone' =>
      'That phone number doesn’t look right. Use digits, spaces and an '
          'optional + at the start.',
    'bad_email' => 'That email address doesn’t look right.',
    'bad_start_date' => 'Choose a start date that’s not too far ahead.',
    'start_date_admin_only' => 'Only an admin can change the start date.',
    'photo_too_big' => 'That photo is too big. Try another one.',
    'bad_photo' => 'That file couldn’t be used as a photo. Try another one.',
    'not_allowed' => 'You can change only your own profile.',
    'not_found' => 'That account no longer exists.',
    'not_signed_in' => 'Sign in again to change your profile.',
    'needs_update' ||
    'PGRST202' => 'Profiles need the online database update. Ask an admin.',
    _ => 'That didn’t work. Check the internet and try again.',
  };
}
