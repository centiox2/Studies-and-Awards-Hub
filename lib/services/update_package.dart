/// What a release on GitHub offers this device, and the rules for running
/// it: the file's address, exact size and SHA-256. Plain Dart (no Flutter),
/// so the Windows update check in CI runs the same code.
library;

/// The repository whose releases the app updates from: a public one with the
/// installers only, as the app's own is private.
const updateRepo = 'centiox2/sa-hub-downloads';

/// The version in a release name ("… 3.0.1 (…)"), or null.
String? versionIn(String? name) =>
    name == null ? null : RegExp(r'\b(\d+\.\d+\.\d+)\b').firstMatch(name)?[1];

/// Whether [a] is a later version than [b] ("3.0.1" > "2.9.7").
bool isNewer(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

/// Where a release's [file] is downloaded: always this project's own
/// release, whatever an answer from GitHub says.
Uri releaseDownload(String tag, String file) =>
    Uri.https('github.com', '/$updateRepo/releases/download/$tag/$file');

/// What the build says about the release, beside the file itself, as GitHub's
/// own answer has it: name, and each file's name, size and SHA-256.
const releaseFacts = 'release.json';

/// A file of a release that can be checked once it's downloaded.
class UpdatePackage {
  const UpdatePackage({
    required this.version,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final String version;
  final Uri url;

  /// In bytes, as GitHub has it.
  final int size;

  /// The file's SHA-256 (lowercase hex), worked out by GitHub when the
  /// build uploaded it.
  final String sha256;

  /// An installer is about 20 MB; anything near this isn't one.
  static const maxSize = 300 * 1024 * 1024;

  /// The release's [file], from GitHub's answer about the release with
  /// [tag]. Null unless its version, size and SHA-256 are all there.
  static UpdatePackage? from(
    Map<String, Object?> release, {
    required String tag,
    required String file,
  }) {
    final version = versionIn(release['name'] as String?);
    final assets = release['assets'];
    if (version == null || assets is! List) return null;
    for (final a in assets) {
      if (a is! Map || a['name'] != file) continue;
      if (a['state'] != 'uploaded') return null;
      final size = a['size'];
      final sha = RegExp(r'^sha256:([0-9a-f]{64})$')
          .firstMatch('${a['digest']}'.toLowerCase())?[1];
      if (sha == null || size is! int || size <= 0 || size > maxSize) {
        return null;
      }
      return UpdatePackage(
        version: version,
        url: releaseDownload(tag, file),
        size: size,
        sha256: sha,
      );
    }
    return null;
  }
}

/// GitHub sends a download on to its own file servers. Anything else, or
/// an address that isn't https, is refused.
bool isUpdateAddress(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    (!uri.hasPort || uri.port == 443) &&
    (uri.host == 'github.com' || uri.host.endsWith('.githubusercontent.com'));

/// How the installer is run: no windows and no questions, for this person
/// only (so Windows never asks for an administrator). [started] is the file
/// it writes once it's running, which is when the app closes; given that,
/// it waits for the app to close and opens it again afterwards
/// (installer/client_tracker.iss).
List<String> installerArguments({
  required String started,
  required String log,
}) => [
  '/VERYSILENT',
  '/SUPPRESSMSGBOXES',
  '/NORESTART',
  '/NOCANCEL',
  '/SP-',
  '/CURRENTUSER',
  '/LOG=$log',
  '/SAHUBUPDATE=$started',
];
