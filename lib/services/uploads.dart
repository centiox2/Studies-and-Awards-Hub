/// Files on their way online. Unlike other changes they aren't kept on the
/// device to send again, so restarting to update waits for them.
abstract final class Uploads {
  static int _busy = 0;

  static bool get busy => _busy > 0;

  static Future<T> track<T>(Future<T> Function() send) async {
    _busy++;
    try {
      return await send();
    } finally {
      _busy--;
    }
  }
}
