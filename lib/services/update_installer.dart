import 'update_package.dart';

export 'update_installer_stub.dart'
    if (dart.library.io) 'update_installer_io.dart';

/// Downloads a new version and installs it. Tests replace it.
abstract class UpdateInstaller {
  /// This copy can update itself: installed by S&A Hub's own installer, for
  /// this person. A copy run from another folder, or installed for everyone
  /// on the PC, is offered the download instead.
  Future<bool> supported();

  /// Installing closes the app and opens it again (Windows). If not, the
  /// system asks the person and closes the app itself (Android).
  bool get restarts;

  /// On a connection that's paid for by what it carries: a new version is
  /// downloaded only when it's asked for.
  Future<bool> costly();

  /// Downloads [package] (or finds it already here) and checks its size and
  /// SHA-256. Throws if it can't, keeping nothing.
  Future<void> download(
    UpdatePackage package, {
    void Function(double done)? onProgress,
  });

  /// Checks the downloaded file once more, starts it and waits until it's
  /// running (Android: hands it to the system's installer). Throws, with the
  /// app untouched, if that fails.
  Future<void> start(UpdatePackage package);

  /// Closes the app, so the installer can replace it.
  Future<void> closeApp();

  /// Deletes earlier downloads.
  Future<void> cleanUp();
}

/// The file isn't the one that was published, so it was deleted unopened.
class UpdateNotGenuine implements Exception {
  const UpdateNotGenuine(this.why);
  final String why;
  @override
  String toString() => 'Update not genuine: $why';
}

/// The installer didn't get going.
class UpdateNotStarted implements Exception {
  const UpdateNotStarted();
  @override
  String toString() => 'The installer didn’t start';
}
