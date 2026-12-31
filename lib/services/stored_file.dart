import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'cloud/cloud_api.dart';

/// The contents of a file as the server sends them. Postgres breaks long
/// base64 into lines, which [base64Decode] refuses.
Uint8List sentBytes(String data) =>
    base64Decode(data.replaceAll(RegExp(r'\s'), ''));

/// For `files_away`.
const filesAwayWords =
    'The file storage can’t be reached right now. Try again in a moment. If '
    'it keeps happening, tell an admin.';

/// A file the online database answered with ([answer]; it's asked for with
/// `p_links`): its contents, or, for one kept in the office's file storage,
/// a link that works for a few minutes and the key it's locked with.
///
/// Throws `files_away` when the storage doesn't have it whole, and what the
/// connection throws when there's none.
Future<Uint8List> openSentFile(
  Map<String, Object?> answer, {
  http.Client? client,
}) async {
  final link = answer['link'];
  if (link == null) return sentBytes('${answer['data']}');
  final at = Uri.parse('$link');
  if (!at.isScheme('https')) throw CloudException('files_away');
  final using = client ?? http.Client();
  final Uint8List locked;
  try {
    final reply = await using.get(at).timeout(const Duration(seconds: 60));
    if (reply.statusCode != 200) {
      throw CloudException('files_away', 'storage: ${reply.statusCode}');
    }
    locked = reply.bodyBytes;
  } on http.ClientException catch (e) {
    // Without the link, which would end up in the error report.
    throw http.ClientException(e.message);
  } finally {
    if (client == null) using.close();
  }
  final opened = await (kIsWeb ? _unlock : _unlockApart)((
    locked: locked,
    key: '${answer['key']}',
    iv: '${answer['iv']}',
    sum: '${answer['sum']}',
  ));
  if (opened == null) throw CloudException('files_away', 'not whole');
  return opened;
}

typedef _Locked = ({Uint8List locked, String key, String iv, String sum});

/// Off the screen's thread: a photo takes a moment.
Future<Uint8List?> _unlockApart(_Locked f) => compute(_unlock, f);

/// The file, or null when it isn't the one that was stored.
Future<Uint8List?> _unlock(_Locked f) async {
  try {
    final plain = await AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty)
        .decrypt(
          SecretBox(f.locked, nonce: _hex(f.iv), mac: Mac.empty),
          secretKey: SecretKey(_hex(f.key)),
        );
    if ('${hash.sha256.convert(plain)}' != f.sum) return null;
    return plain is Uint8List ? plain : Uint8List.fromList(plain);
  } catch (_) {
    // Cut short or changed: it doesn't come open.
    return null;
  }
}

Uint8List _hex(String text) => Uint8List.fromList([
  for (var i = 0; i + 1 < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);
