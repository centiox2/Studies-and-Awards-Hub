import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:client_tracker/services/cloud/cloud_api.dart';
import 'package:client_tracker/services/inbox_service.dart';
import 'package:client_tracker/services/stored_file.dart';

/// Opening a file kept in the file storage (docs/file-storage.md).
void main() {
  final photo = Uint8List.fromList(utf8.encode('made-up photo ' * 300));
  final key = List.filled(32, 7);
  final iv = List.filled(16, 9);
  String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  late Uint8List locked;
  late Map<String, Object?> answer;

  setUp(() async {
    final box = await AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty)
        .encrypt(photo, secretKey: SecretKey(key), nonce: iv);
    locked = Uint8List.fromList(box.cipherText);
    answer = {
      'name': 'a.jpg',
      'link': 'https://storage.example.com/bucket/files/1?signed',
      'key': hex(key),
      'iv': hex(iv),
      'sum': '${hash.sha256.convert(photo)}',
    };
  });

  Future<Uint8List> open(
    Map<String, Object?> answer,
    http.Response Function(http.Request r) reply,
  ) => openSentFile(answer, client: MockClient((r) async => reply(r)));

  final away = throwsA(
    isA<CloudException>().having((e) => e.code, 'code', 'files_away'),
  );

  test('locks as the online database does (OpenSSL made this one)', () {
    expect(locked.length, 4208);
    expect(
      '${hash.sha256.convert(locked)}',
      '97d270049d2f44472e9eaa194a853c30fcccef05312056c96ec6da541aed1b07',
    );
  });

  test('one that is still in the database, line breaks or not', () async {
    final data = base64Encode(photo);
    expect(
      await openSentFile({
        'data': '${data.substring(0, 76)}\n${data.substring(76)}',
      }),
      photo,
    );
  });

  test('one in storage is fetched from its link and unlocked', () async {
    final asked = <Uri>[];
    final got = await open(answer, (r) {
      asked.add(r.url);
      return http.Response.bytes(locked, 200);
    });
    expect(got, photo);
    expect('${asked.single}', answer['link']);
  });

  test('one that is not whole, or not there, is never shown', () async {
    await expectLater(
      open(answer, (_) => http.Response.bytes(locked.sublist(16), 200)),
      away,
    );
    await expectLater(
      open(answer, (_) => http.Response.bytes(locked.sublist(0, 99), 200)),
      away,
    );
    await expectLater(open(answer, (_) => http.Response('no', 403)), away);
    await expectLater(
      open({
        ...answer,
        'link': 'http://storage.example.com/1',
      }, (_) => http.Response.bytes(locked, 200)),
      away,
    );
  });

  test('without a connection it is offline, not a refusal', () async {
    await expectLater(
      openSentFile(
        answer,
        client: MockClient(
          (r) async => throw http.ClientException('none', r.url),
        ),
      ),
      throwsA(
        isA<http.ClientException>().having(
          (e) => '$e',
          'words, without the link',
          isNot(contains('signed')),
        ),
      ),
    );
  });

  test('the trouble is said in plain words', () {
    expect(describeInboxError(CloudException('files_away')), filesAwayWords);
  });
}
