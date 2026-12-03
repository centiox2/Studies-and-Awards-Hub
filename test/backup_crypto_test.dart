import 'dart:convert';

import 'package:client_tracker/services/backup_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Light Argon2id settings keep the tests quick; real locks use the
  // defaults (checked once below).
  const fast = (memoryKiB: 64, iterations: 1, parallelism: 1);
  const json = '{"staff":[{"id":1,"name":"Alex"}],"note":"secret-text"}';

  test('a password backup opens with the password, and only with it', () async {
    final lock = await BackupCrypto.createLock('correct horse', kdf: fast);
    expect(lock.publicKey.length, 1184); // ML-KEM-768 encapsulation key
    final sealed = await BackupCrypto.sealWithLock(json, lock);
    expect(sealed.contains('secret-text'), isFalse);
    expect(sealed.contains('Alex'), isFalse);

    final parsed = BackupCrypto.parse(sealed)!;
    expect(parsed.needsPassword, isTrue);
    expect(parsed.lock!.id, lock.id);
    expect(await BackupCrypto.openWithPassword(parsed, 'correct horse'), json);
    await expectLater(
      BackupCrypto.openWithPassword(parsed, 'wrong horse!'),
      throwsA(
        isA<BackupCryptoException>().having(
          (e) => e.code,
          'code',
          'wrong_password',
        ),
      ),
    );
  });

  test('every backup has its own encapsulation and nonce', () async {
    final lock = await BackupCrypto.createLock('correct horse', kdf: fast);
    final a = BackupCrypto.parse(await BackupCrypto.sealWithLock(json, lock))!;
    final b = BackupCrypto.parse(await BackupCrypto.sealWithLock(json, lock))!;
    expect(a.header['kem_ciphertext'], isNot(b.header['kem_ciphertext']));
    expect(base64.encode(a.data), isNot(base64.encode(b.data)));
  });

  test('a changed file is refused', () async {
    final lock = await BackupCrypto.createLock('correct horse', kdf: fast);
    final outer = jsonDecode(
      await BackupCrypto.sealWithLock(json, lock),
    ) as Map<String, Object?>;
    final data = base64.decode(outer['data'] as String);
    data[3] ^= 1;
    outer['data'] = base64.encode(data);
    final parsed = BackupCrypto.parse(jsonEncode(outer))!;
    await expectLater(
      BackupCrypto.openWithPassword(parsed, 'correct horse'),
      throwsA(
        isA<BackupCryptoException>().having((e) => e.code, 'code', 'damaged'),
      ),
    );

    // The header (which names the scheme and lock) is authenticated too.
    final outer2 = jsonDecode(
      await BackupCrypto.sealWithLock(json, lock),
    ) as Map<String, Object?>;
    final header =
        jsonDecode(outer2['header'] as String) as Map<String, Object?>;
    header['extra'] = 1;
    outer2['header'] = jsonEncode(header);
    await expectLater(
      BackupCrypto.openWithPassword(
        BackupCrypto.parse(jsonEncode(outer2))!,
        'correct horse',
      ),
      throwsA(isA<BackupCryptoException>()),
    );
  });

  test('a device backup opens only with that device key', () async {
    final key = List.generate(32, (i) => i);
    final other = List.generate(32, (i) => 31 - i);
    final sealed = BackupCrypto.parse(
      await BackupCrypto.sealForDevice(json, key),
    )!;
    expect(sealed.needsPassword, isFalse);
    expect(await BackupCrypto.openForDevice(sealed, key), json);
    await expectLater(
      BackupCrypto.openForDevice(sealed, other),
      throwsA(
        isA<BackupCryptoException>().having(
          (e) => e.code,
          'code',
          'other_device',
        ),
      ),
    );
  });

  test('plain backups from before encryption are told apart', () {
    expect(BackupCrypto.parse('{"staff":[]}'), isNull);
    expect(BackupCrypto.parse('not json'), isNull);
  });

  test('the lock survives being saved and read back', () async {
    final lock = await BackupCrypto.createLock('correct horse', kdf: fast);
    final again = BackupLock.decode(lock.encode())!;
    expect(again.id, lock.id);
    final sealed = await BackupCrypto.sealWithLock(json, again);
    expect(
      await BackupCrypto.openWithPassword(
        BackupCrypto.parse(sealed)!,
        'correct horse',
      ),
      json,
    );
    expect(
      () => BackupCrypto.createLock('short', kdf: fast),
      throwsA(isA<BackupCryptoException>()),
    );
  });

  test('the real Argon2id settings work', () async {
    final watch = Stopwatch()..start();
    final lock = await BackupCrypto.createLock('correct horse');
    final created = watch.elapsedMilliseconds;
    final key = await BackupCrypto.unlock(lock, 'correct horse');
    expect(key.length, 2400); // ML-KEM-768 decapsulation key
    // ignore: avoid_print
    print(
      'Argon2id lock ${created}ms, unlock ${watch.elapsedMilliseconds - created}ms',
    );
  });
}
