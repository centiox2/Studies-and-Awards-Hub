/// Files, and changes to tables, on their way online. They aren't kept on the
/// device until the connection is found to be gone, so restarting to update
/// waits for them.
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
