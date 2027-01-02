import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:pqcrypto/pqcrypto.dart';

/// Encrypted backups.
///
/// With a backup password, every backup is sealed with ML-KEM-768 (FIPS
/// 203): a fresh encapsulation to the backup public key gives a 32-byte
/// shared secret, HKDF-SHA256 turns it into an AES-256-GCM key, and the
/// data is encrypted with it. Making a backup needs only the public key, so
/// the daily backup runs without the password stored anywhere; opening one
/// needs the private key, which is kept locked by the password (Argon2id,
/// then AES-256-GCM). Each file carries the locked private key too, so it
/// opens on any computer with the password.
///
/// Without a backup password (or to lock this device's own copies), a
/// backup is sealed with AES-256-GCM under a key derived from this device's
/// database key: it opens only on this device.
class BackupCrypto {
  BackupCrypto._();

  static const format = 'sa_hub_backup';
  static const version = 1;
  static const kemScheme = 'ML-KEM-768+HKDF-SHA256+AES-256-GCM';
  static const deviceScheme = 'device+HKDF-SHA256+AES-256-GCM';

  /// Argon2id settings for new locks (RFC 9106's second recommended
  /// option: 64 MiB, 3 passes). Each lock keeps its own, so these can be
  /// raised later without making older backups unreadable.
  static const defaultKdf = (memoryKiB: 65536, iterations: 3, parallelism: 1);

  /// Shortest backup password accepted.
  static const minPasswordLength = 10;

  static final _rng = Random.secure();
  static final _aes = AesGcm.with256bits();

  static Uint8List _random(int n) =>
      Uint8List.fromList([for (var i = 0; i < n; i++) _rng.nextInt(256)]);

  /// A new backup key pair, its private key locked by [password].
  static Future<BackupLock> createLock(
    String password, {
    ({int memoryKiB, int iterations, int parallelism}) kdf = defaultKdf,
  }) async {
    if (password.length < minPasswordLength) {
      throw const BackupCryptoException('password_too_short');
    }
    final (publicKey, privateKey) = PqcKem.kyber768.generateKeyPair();
    final salt = _random(16);
    final wrap = await _passwordKey(password, salt, kdf);
    final nonce = _random(12);
    final box = await _aes.encrypt(
      privateKey,
      secretKey: wrap,
      nonce: nonce,
      aad: _lockAad(publicKey),
    );
    privateKey.fillRange(0, privateKey.length, 0);
    return BackupLock(
      publicKey: publicKey,
      salt: salt,
      memoryKiB: kdf.memoryKiB,
      iterations: kdf.iterations,
      parallelism: kdf.parallelism,
      nonce: nonce,
      lockedPrivateKey: Uint8List.fromList([
        ...box.cipherText,
        ...box.mac.bytes,
      ]),
    );
  }

  /// The private key of [lock], or [BackupCryptoException] `wrong_password`.
  static Future<Uint8List> unlock(BackupLock lock, String password) async {
    final wrap = await _passwordKey(password, lock.salt, (
      memoryKiB: lock.memoryKiB,
      iterations: lock.iterations,
      parallelism: lock.parallelism,
    ));
    final data = lock.lockedPrivateKey;
    if (data.length < 16) throw const BackupCryptoException('damaged');
    try {
      return Uint8List.fromList(
        await _aes.decrypt(
          SecretBox(
            data.sublist(0, data.length - 16),
            nonce: lock.nonce,
            mac: Mac(data.sublist(data.length - 16)),
          ),
          secretKey: wrap,
          aad: _lockAad(lock.publicKey),
        ),
      );
    } on SecretBoxAuthenticationError {
      throw const BackupCryptoException('wrong_password');
    }
  }

  /// [plain] sealed for anyone with [lock]'s password.
  static Future<String> sealWithLock(String plain, BackupLock lock) async {
    final (ciphertext, shared) = PqcKem.kyber768.encapsulate(lock.publicKey);
    final key = await _hkdf(shared, ciphertext, kemScheme);
    shared.fillRange(0, shared.length, 0);
    final header = {
      'format': format,
      'version': version,
      'scheme': kemScheme,
      'lock': lock.toJson(),
      'kem_ciphertext': base64.encode(ciphertext),
    };
    return _seal(plain, key, header);
  }

  /// [plain] sealed with this device's [deviceKey] (32 bytes).
  static Future<String> sealForDevice(String plain, List<int> deviceKey) async {
    final salt = _random(16);
    final key = await _hkdf(deviceKey, salt, deviceScheme);
    final header = {
      'format': format,
      'version': version,
      'scheme': deviceScheme,
      'salt': base64.encode(salt),
    };
    return _seal(plain, key, header);
  }

  static Future<String> _seal(
    String plain,
    SecretKey key,
    Map<String, Object?> header,
  ) async {
    final nonce = _random(12);
    final headerJson = jsonEncode(header);
    final box = await _aes.encrypt(
      utf8.encode(plain),
      secretKey: key,
      nonce: nonce,
      aad: utf8.encode(headerJson),
    );
    return jsonEncode({
      'header': headerJson,
      'nonce': base64.encode(nonce),
      'data': base64.encode(
        // (In one piece of bytes: a list of numbers takes eight times that.)
        (BytesBuilder(copy: false)
              ..add(box.cipherText)
              ..add(box.mac.bytes))
            .takeBytes(),
      ),
    });
  }

  /// Whether [text], or only its first characters, is that of a sealed
  /// backup.
  static bool looksSealed(String text) =>
      text.trimLeft().startsWith('{"header"');

  /// The parsed envelope when [text] is a sealed backup, else null (a plain
  /// backup from before encryption, or not a backup at all).
  static SealedBackup? parse(String text) {
    if (!looksSealed(text)) return null;
    final trimmed = text.trimLeft();
    try {
      final outer = jsonDecode(trimmed) as Map<String, Object?>;
      final headerJson = outer['header'] as String;
      final header = jsonDecode(headerJson) as Map<String, Object?>;
      if (header['format'] != format) return null;
      if (header['version'] != version) {
        throw const BackupCryptoException('unsupported_version');
      }
      return SealedBackup._(
        headerJson: headerJson,
        header: header,
        nonce: base64.decode(outer['nonce'] as String),
        data: base64.decode(outer['data'] as String),
      );
    } on BackupCryptoException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// Opens a backup sealed with a lock, with its password.
  static Future<String> openWithPassword(
    SealedBackup sealed,
    String password,
  ) async {
    if (sealed.scheme != kemScheme) {
      throw const BackupCryptoException('not_password_backup');
    }
    final lock = sealed.lock!;
    final privateKey = await unlock(lock, password);
    try {
      return await openWithPrivateKey(sealed, privateKey);
    } finally {
      privateKey.fillRange(0, privateKey.length, 0);
    }
  }

  /// Opens a backup sealed with a lock whose private key is already known.
  static Future<String> openWithPrivateKey(
    SealedBackup sealed,
    Uint8List privateKey,
  ) async {
    final ciphertext = base64.decode(sealed.header['kem_ciphertext'] as String);
    final Uint8List shared;
    try {
      shared = PqcKem.kyber768.decapsulate(privateKey, ciphertext);
    } catch (_) {
      throw const BackupCryptoException('damaged');
    }
    final key = await _hkdf(shared, ciphertext, kemScheme);
    shared.fillRange(0, shared.length, 0);
    return _open(sealed, key);
  }

  /// Opens a backup sealed for this device.
  static Future<String> openForDevice(
    SealedBackup sealed,
    List<int> deviceKey,
  ) async {
    if (sealed.scheme != deviceScheme) {
      throw const BackupCryptoException('not_device_backup');
    }
    final salt = base64.decode(sealed.header['salt'] as String);
    return _open(sealed, await _hkdf(deviceKey, salt, deviceScheme));
  }

  static Future<String> _open(SealedBackup sealed, SecretKey key) async {
    final data = sealed.data;
    if (data.length < 16) throw const BackupCryptoException('damaged');
    try {
      final plain = await _aes.decrypt(
        SecretBox(
          data.sublist(0, data.length - 16),
          nonce: sealed.nonce,
          mac: Mac(data.sublist(data.length - 16)),
        ),
        secretKey: key,
        aad: utf8.encode(sealed.headerJson),
      );
      return utf8.decode(plain);
    } on SecretBoxAuthenticationError {
      // Wrong device, or the file was changed.
      throw BackupCryptoException(
        sealed.scheme == deviceScheme ? 'other_device' : 'damaged',
      );
    }
  }

  static Future<SecretKey> _passwordKey(
    String password,
    List<int> salt,
    ({int memoryKiB, int iterations, int parallelism}) kdf,
  ) {
    if (kdf.memoryKiB < 8 * kdf.parallelism ||
        kdf.memoryKiB > 1 << 20 ||
        kdf.iterations < 1 ||
        kdf.iterations > 20 ||
        kdf.parallelism < 1 ||
        kdf.parallelism > 8) {
      throw const BackupCryptoException('damaged');
    }
    return Argon2id(
      parallelism: kdf.parallelism,
      memory: kdf.memoryKiB,
      iterations: kdf.iterations,
      hashLength: 32,
    ).deriveKeyFromPassword(password: password, nonce: salt);
  }

  static Future<SecretKey> _hkdf(
    List<int> secret,
    List<int> salt,
    String info,
  ) => Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: SecretKey(secret),
    nonce: salt,
    info: utf8.encode('sa-hub backup v$version $info'),
  );

  static List<int> _lockAad(List<int> publicKey) =>
      utf8.encode('sa-hub backup lock v$version ${BackupLock.idOf(publicKey)}');
}

/// The backup public key and its private key locked by the password.
/// Nothing here is secret on its own: it's kept in the synced settings and
/// inside every backup.
class BackupLock {
  BackupLock({
    required this.publicKey,
    required this.salt,
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
    required this.nonce,
    required this.lockedPrivateKey,
  });

  final Uint8List publicKey;
  final Uint8List salt;
  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final Uint8List nonce;

  /// AES-256-GCM ciphertext and tag of the ML-KEM-768 private key.
  final Uint8List lockedPrivateKey;

  /// Short name of the key pair (the first bytes of its public key's
  /// SHA-256), to tell which password a backup needs.
  String get id => idOf(publicKey);

  static String idOf(List<int> publicKey) =>
      hash.sha256.convert(publicKey).toString().substring(0, 16);

  Map<String, Object?> toJson() => {
    'kem': 'ML-KEM-768',
    'public_key': base64.encode(publicKey),
    'kdf': 'argon2id',
    'salt': base64.encode(salt),
    'memory_kib': memoryKiB,
    'iterations': iterations,
    'parallelism': parallelism,
    'nonce': base64.encode(nonce),
    'locked_private_key': base64.encode(lockedPrivateKey),
  };

  String encode() => jsonEncode(toJson());

  static BackupLock? decode(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      return fromJson(jsonDecode(text) as Map<String, Object?>);
    } catch (_) {
      return null;
    }
  }

  static BackupLock fromJson(Map<String, Object?> j) {
    if (j['kem'] != 'ML-KEM-768' || j['kdf'] != 'argon2id') {
      throw const BackupCryptoException('unsupported_version');
    }
    return BackupLock(
      publicKey: base64.decode(j['public_key'] as String),
      salt: base64.decode(j['salt'] as String),
      memoryKiB: j['memory_kib'] as int,
      iterations: j['iterations'] as int,
      parallelism: j['parallelism'] as int,
      nonce: base64.decode(j['nonce'] as String),
      lockedPrivateKey: base64.decode(j['locked_private_key'] as String),
    );
  }
}

/// A sealed backup file, before it's opened.
class SealedBackup {
  SealedBackup._({
    required this.headerJson,
    required this.header,
    required this.nonce,
    required this.data,
  });

  final String headerJson;
  final Map<String, Object?> header;
  final Uint8List nonce;
  final Uint8List data;

  String? get scheme => header['scheme'] as String?;

  /// Needs the backup password (rather than this device).
  bool get needsPassword => scheme == BackupCrypto.kemScheme;

  BackupLock? get lock => header['lock'] is Map
      ? BackupLock.fromJson((header['lock']! as Map).cast<String, Object?>())
      : null;
}

class BackupCryptoException implements Exception {
  const BackupCryptoException(this.code);

  /// `wrong_password`, `other_device`, `damaged`, `password_too_short`,
  /// `unsupported_version`, `not_password_backup`, `not_device_backup`.
  final String code;

  @override
  String toString() => 'BackupCryptoException($code)';
}
