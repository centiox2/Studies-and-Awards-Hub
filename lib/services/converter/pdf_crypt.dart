import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'pdf_objects.dart';

/// The password typed isn't the file's.
class WrongPassword implements Exception {
  const WrongPassword();
}

/// AES on blocks of 16 bytes (FIPS 197), with keys of 128 or 256 bits.
class Aes {
  Aes(Uint8List key) : _rounds = key.length ~/ 4 + 6 {
    if (!_ready) _fill();
    final n = key.length ~/ 4;
    final total = 4 * (_rounds + 1);
    final w = _enc = Uint32List(total);
    final k = ByteData.sublistView(key);
    for (var i = 0; i < n; i++) {
      w[i] = k.getUint32(4 * i);
    }
    var round = 1;
    for (var i = n; i < total; i++) {
      var t = w[i - 1];
      if (i % n == 0) {
        t = _sub((t << 8 | t >> 24) & 0xffffffff) ^ (round << 24);
        round = _double(round);
      } else if (n > 6 && i % n == 4) {
        t = _sub(t);
      }
      w[i] = w[i - n] ^ t;
    }
    final d = _dec = Uint32List(total);
    for (var r = 0; r <= _rounds; r++) {
      for (var c = 0; c < 4; c++) {
        final v = w[4 * (_rounds - r) + c];
        d[4 * r + c] = r == 0 || r == _rounds
            ? v
            : _d0[_box[v >> 24]] ^
                  _d1[_box[v >> 16 & 255]] ^
                  _d2[_box[v >> 8 & 255]] ^
                  _d3[_box[v & 255]];
      }
    }
  }

  final int _rounds;
  late final Uint32List _enc;
  late final Uint32List _dec;

  static final _box = Uint8List(256);
  static final _back = Uint8List(256);
  static final _e0 = Uint32List(256);
  static final _e1 = Uint32List(256);
  static final _e2 = Uint32List(256);
  static final _e3 = Uint32List(256);
  static final _d0 = Uint32List(256);
  static final _d1 = Uint32List(256);
  static final _d2 = Uint32List(256);
  static final _d3 = Uint32List(256);
  static bool _ready = false;

  static int _double(int v) => (v << 1 ^ (v & 0x80 != 0 ? 0x11b : 0)) & 255;

  static int _times(int a, int b) {
    var out = 0;
    while (b > 0) {
      if (b & 1 != 0) out ^= a;
      a = _double(a);
      b >>= 1;
    }
    return out;
  }

  /// Works the tables out, once.
  static void _fill() {
    var p = 1, q = 1;
    do {
      p = p ^ _double(p);
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 255;
      if (q & 0x80 != 0) q ^= 0x09;
      int turn(int v, int by) => (v << by | v >> (8 - by)) & 255;
      final s = q ^ turn(q, 1) ^ turn(q, 2) ^ turn(q, 3) ^ turn(q, 4) ^ 0x63;
      _box[p] = s;
      _back[s] = p;
    } while (p != 1);
    _box[0] = 0x63;
    _back[0x63] = 0;
    int right(int v) => (v >> 8 | v << 24) & 0xffffffff;
    for (var i = 0; i < 256; i++) {
      final s = _box[i];
      var v = _double(s) << 24 | s << 16 | s << 8 | _times(s, 3);
      _e0[i] = v;
      _e1[i] = v = right(v);
      _e2[i] = v = right(v);
      _e3[i] = right(v);
      final b = _back[i];
      v =
          _times(b, 14) << 24 |
          _times(b, 9) << 16 |
          _times(b, 13) << 8 |
          _times(b, 11);
      _d0[i] = v;
      _d1[i] = v = right(v);
      _d2[i] = v = right(v);
      _d3[i] = right(v);
    }
    _ready = true;
  }

  static int _sub(int v) =>
      _box[v >> 24] << 24 |
      _box[v >> 16 & 255] << 16 |
      _box[v >> 8 & 255] << 8 |
      _box[v & 255];

  /// [data] (whole blocks) locked, each block mixed with the one before.
  Uint8List lock(Uint8List data, Uint8List start) {
    final from = ByteData.sublistView(data);
    final out = Uint8List(data.length);
    final to = ByteData.sublistView(out);
    final s = ByteData.sublistView(start);
    var a = s.getUint32(0), b = s.getUint32(4);
    var c = s.getUint32(8), d = s.getUint32(12);
    final k = _enc;
    for (var at = 0; at + 16 <= data.length; at += 16) {
      a ^= from.getUint32(at) ^ k[0];
      b ^= from.getUint32(at + 4) ^ k[1];
      c ^= from.getUint32(at + 8) ^ k[2];
      d ^= from.getUint32(at + 12) ^ k[3];
      var i = 4;
      for (var r = 1; r < _rounds; r++, i += 4) {
        final na =
            _e0[a >> 24] ^
            _e1[b >> 16 & 255] ^
            _e2[c >> 8 & 255] ^
            _e3[d & 255] ^
            k[i];
        final nb =
            _e0[b >> 24] ^
            _e1[c >> 16 & 255] ^
            _e2[d >> 8 & 255] ^
            _e3[a & 255] ^
            k[i + 1];
        final nc =
            _e0[c >> 24] ^
            _e1[d >> 16 & 255] ^
            _e2[a >> 8 & 255] ^
            _e3[b & 255] ^
            k[i + 2];
        d =
            _e0[d >> 24] ^
            _e1[a >> 16 & 255] ^
            _e2[b >> 8 & 255] ^
            _e3[c & 255] ^
            k[i + 3];
        a = na;
        b = nb;
        c = nc;
      }
      int last(int p, int q, int r, int s, int key) =>
          (_box[p >> 24] << 24 |
              _box[q >> 16 & 255] << 16 |
              _box[r >> 8 & 255] << 8 |
              _box[s & 255]) ^
          key;
      final na = last(a, b, c, d, k[i]), nb = last(b, c, d, a, k[i + 1]);
      final nc = last(c, d, a, b, k[i + 2]);
      d = last(d, a, b, c, k[i + 3]);
      a = na;
      b = nb;
      c = nc;
      to
        ..setUint32(at, a)
        ..setUint32(at + 4, b)
        ..setUint32(at + 8, c)
        ..setUint32(at + 12, d);
    }
    return out;
  }

  /// What [lock] made, opened again.
  Uint8List open(Uint8List data, Uint8List start) {
    final from = ByteData.sublistView(data);
    final whole = data.length ~/ 16 * 16;
    final out = Uint8List(whole);
    final to = ByteData.sublistView(out);
    final s = ByteData.sublistView(start);
    var pa = s.getUint32(0), pb = s.getUint32(4);
    var pc = s.getUint32(8), pd = s.getUint32(12);
    final k = _dec;
    for (var at = 0; at < whole; at += 16) {
      final ia = from.getUint32(at), ib = from.getUint32(at + 4);
      final ic = from.getUint32(at + 8), id = from.getUint32(at + 12);
      var a = ia ^ k[0], b = ib ^ k[1], c = ic ^ k[2], d = id ^ k[3];
      var i = 4;
      for (var r = 1; r < _rounds; r++, i += 4) {
        final na =
            _d0[a >> 24] ^
            _d1[d >> 16 & 255] ^
            _d2[c >> 8 & 255] ^
            _d3[b & 255] ^
            k[i];
        final nb =
            _d0[b >> 24] ^
            _d1[a >> 16 & 255] ^
            _d2[d >> 8 & 255] ^
            _d3[c & 255] ^
            k[i + 1];
        final nc =
            _d0[c >> 24] ^
            _d1[b >> 16 & 255] ^
            _d2[a >> 8 & 255] ^
            _d3[d & 255] ^
            k[i + 2];
        d =
            _d0[d >> 24] ^
            _d1[c >> 16 & 255] ^
            _d2[b >> 8 & 255] ^
            _d3[a & 255] ^
            k[i + 3];
        a = na;
        b = nb;
        c = nc;
      }
      int last(int p, int q, int r, int s, int key) =>
          (_back[p >> 24] << 24 |
              _back[q >> 16 & 255] << 16 |
              _back[r >> 8 & 255] << 8 |
              _back[s & 255]) ^
          key;
      to
        ..setUint32(at, last(a, d, c, b, k[i]) ^ pa)
        ..setUint32(at + 4, last(b, a, d, c, k[i + 1]) ^ pb)
        ..setUint32(at + 8, last(c, b, a, d, k[i + 2]) ^ pc)
        ..setUint32(at + 12, last(d, c, b, a, k[i + 3]) ^ pd);
      pa = ia;
      pb = ib;
      pc = ic;
      pd = id;
    }
    return out;
  }
}

/// The old cipher of files made before about 2006. Works both ways.
Uint8List rc4(Uint8List key, Uint8List data) {
  final s = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    s[i] = i;
  }
  for (var i = 0, j = 0; i < 256; i++) {
    j = (j + s[i] + key[i % key.length]) & 255;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
  }
  final out = Uint8List(data.length);
  for (var n = 0, i = 0, j = 0; n < data.length; n++) {
    i = (i + 1) & 255;
    j = (j + s[i]) & 255;
    final t = s[i];
    s[i] = s[j];
    s[j] = t;
    out[n] = data[n] ^ s[(s[i] + s[j]) & 255];
  }
  return out;
}

final _nothing = Uint8List(16);

Uint8List _join(List<List<int>> parts) {
  final b = BytesBuilder();
  parts.forEach(b.add);
  return b.takeBytes();
}

Uint8List _md5(List<int> d) => Uint8List.fromList(md5.convert(d).bytes);

bool _same(List<int> a, List<int> b, int n) {
  if (a.length < n || b.length < n) return false;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// How a newer file (AES, 256 bits) hashes a password.
Uint8List _hash(int revision, List<int> password, List<int> salt, List<int> u) {
  var k = sha256.convert([...password, ...salt, ...u]).bytes;
  if (revision < 6) return Uint8List.fromList(k);
  for (var i = 0; ; i++) {
    final one = _join([password, k, u]);
    final many = Uint8List(one.length * 64);
    for (var n = 0; n < 64; n++) {
      many.setAll(n * one.length, one);
    }
    final e = Aes(Uint8List.fromList(k.sublist(0, 16)))
        .lock(many, Uint8List.fromList(k.sublist(16, 32)));
    var sum = 0;
    for (var n = 0; n < 16; n++) {
      sum += e[n];
    }
    k = switch (sum % 3) {
      0 => sha256.convert(e).bytes,
      1 => sha384.convert(e).bytes,
      _ => sha512.convert(e).bytes,
    };
    if (i >= 63 && e.last <= i - 31) break;
  }
  return Uint8List.fromList(k.sublist(0, 32));
}

enum _Way { plain, rc4, aes, aes256 }

/// Opens the insides of a locked PDF, once its password is known.
class PdfKey {
  PdfKey._(this._key, this._streams, this._strings, this._aboutToo);

  final Uint8List _key;
  final _Way _streams;
  final _Way _strings;

  /// Whether the notes about the file are locked as well.
  final bool _aboutToo;

  static final _pad = Uint8List.fromList(const [
    0x28, 0xbf, 0x4e, 0x5e, 0x4e, 0x75, 0x8a, 0x41, //
    0x64, 0x00, 0x4e, 0x56, 0xff, 0xfa, 0x01, 0x08,
    0x2e, 0x2e, 0x00, 0xb6, 0xd0, 0x68, 0x3e, 0x80,
    0x2f, 0x0c, 0xa9, 0xfe, 0x64, 0x53, 0x69, 0x7a,
  ]);

  static Uint8List _padded(List<int> password) =>
      Uint8List.fromList([...password, ..._pad].sublist(0, 32));

  /// The key for [password]; throws [WrongPassword], or a [FormatException]
  /// for a lock that isn't known here. [lock] is the file's Encrypt entry
  /// with every pointer in it followed.
  factory PdfKey.open(PdfDictMap lock, Uint8List id, String password) {
    if (lock['Filter'] != const PdfName('Standard')) {
      throw const FormatException('another kind of lock');
    }
    int number(String k, int missing) =>
        lock[k] is num ? (lock[k]! as num).toInt() : missing;
    Uint8List text(String k) =>
        lock[k] is PdfText ? (lock[k]! as PdfText).bytes : Uint8List(0);
    final v = number('V', 0), r = number('R', 2);
    final about = lock['EncryptMetadata'] != false;
    var length = number('Length', 40);
    if (length < 40) length *= 8; // Written in bytes by some.
    var streams = _Way.rc4, strings = _Way.rc4;
    if (v >= 4) {
      final filters = lock['CF'];
      _Way way(Object? name) {
        if (name is! PdfName || name.value == 'Identity') return _Way.plain;
        final f = filters is Map ? filters[name.value] : null;
        final how = f is Map ? f['CFM'] : null;
        return switch (how is PdfName ? how.value : 'None') {
          'V2' => _Way.rc4,
          'AESV2' => _Way.aes,
          'AESV3' => _Way.aes256,
          'None' => _Way.plain,
          _ => throw const FormatException('another cipher'),
        };
      }

      streams = way(lock['StmF']);
      strings = way(lock['StrF']);
      if (v == 4) length = 128;
    }
    final o = text('O'), u = text('U');
    if (v >= 5) {
      final given = utf8.encode(password);
      final p = given.length > 127 ? given.sublist(0, 127) : given;
      final Uint8List wrap, kept;
      if (u.length < 48 || o.length < 48) throw const FormatException();
      final own = u.sublist(0, 48);
      if (_same(_hash(r, p, u.sublist(32, 40), const []), u, 32)) {
        wrap = _hash(r, p, u.sublist(40, 48), const []);
        kept = text('UE');
      } else if (_same(_hash(r, p, o.sublist(32, 40), own), o, 32)) {
        wrap = _hash(r, p, o.sublist(40, 48), own);
        kept = text('OE');
      } else {
        throw const WrongPassword();
      }
      if (kept.length < 32) throw const FormatException();
      final key = Aes(wrap).open(kept.sublist(0, 32), _nothing);
      return PdfKey._(key, streams, strings, about);
    }
    if (v == 3 || v < 1) throw const FormatException('another cipher');
    final n = r == 2 ? 5 : (length ~/ 8).clamp(5, 16);
    final rights = number('P', 0);
    Uint8List keyFor(Uint8List padded) {
      var k = _md5([
        ...padded,
        ...o.take(32),
        for (var i = 0; i < 4; i++) rights >> (8 * i) & 255,
        ...id,
        if (r >= 4 && !about) ...const [255, 255, 255, 255],
      ]);
      if (r >= 3) {
        for (var i = 0; i < 50; i++) {
          k = _md5(k.sublist(0, n));
        }
      }
      return k.sublist(0, n);
    }

    Uint8List again(Uint8List key, Uint8List data, Iterable<int> rounds) {
      for (final i in rounds) {
        data = rc4(Uint8List.fromList([for (final b in key) b ^ i]), data);
      }
      return data;
    }

    bool fits(Uint8List key) => r == 2
        ? _same(rc4(key, _pad), u, 32)
        : _same(
            again(key, _md5([..._pad, ...id]), Iterable.generate(20, (i) => i)),
            u,
            16,
          );

    // Old files keep letters in different ways.
    final ways = <List<int>>[
      if (password.codeUnits.every((c) => c < 256)) password.codeUnits,
      if (password.codeUnits.any((c) => c > 127)) utf8.encode(password),
    ];
    for (final p in ways) {
      final key = keyFor(_padded(p));
      if (fits(key)) return PdfKey._(key, streams, strings, about);
      var k = _md5(_padded(p));
      if (r >= 3) {
        for (var i = 0; i < 50; i++) {
          k = _md5(k);
        }
      }
      k = k.sublist(0, n);
      final user = r == 2
          ? rc4(k, o.sublist(0, math.min(32, o.length)))
          : again(
              k,
              o.sublist(0, math.min(32, o.length)),
              Iterable.generate(20, (i) => 19 - i),
            );
      if (user.length < 32) continue;
      final other = keyFor(user);
      if (fits(other)) return PdfKey._(other, streams, strings, about);
    }
    throw const WrongPassword();
  }

  Uint8List _open(_Way way, Uint8List d, int number, int generation) {
    if (way == _Way.plain) return d;
    var key = _key;
    if (way != _Way.aes256) {
      key = _md5([
        ..._key,
        number & 255,
        number >> 8 & 255,
        number >> 16 & 255,
        generation & 255,
        generation >> 8 & 255,
        if (way == _Way.aes) ...'sAlT'.codeUnits,
      ]).sublist(0, math.min(16, _key.length + 5));
    }
    if (way == _Way.rc4) return rc4(key, d);
    if (d.length < 32) return Uint8List(0);
    final out = Aes(key)
        .open(Uint8List.sublistView(d, 16), Uint8List.sublistView(d, 0, 16));
    final extra = out.isEmpty ? 0 : out.last;
    return extra < 1 || extra > 16 || extra > out.length
        ? out
        : Uint8List.sublistView(out, 0, out.length - extra);
  }

  /// Object [number] as it was before it was locked.
  Object? object(Object? o, int number, int generation) {
    Object? walk(Object? x) => switch (x) {
      PdfText() => PdfText(_open(_strings, x.bytes, number, generation)),
      List() => [for (final v in x) walk(v)],
      Map() => <String, Object?>{
        for (final MapEntry(:key, :value) in x.entries)
          key as String: walk(value),
      },
      _ => x,
    };
    if (o is! PdfStreamObject) return walk(o);
    final type = o.dict['Type'];
    if (type == const PdfName('XRef')) return o;
    final dict = walk(o.dict)! as PdfDictMap;
    final filter = dict['Filter'];
    final first = filter is List ? filter.firstOrNull : filter;
    if (first == const PdfName('Crypt') ||
        (!_aboutToo && type == const PdfName('Metadata'))) {
      return PdfStreamObject(dict, o.raw);
    }
    return PdfStreamObject(dict, _open(_streams, o.raw, number, generation));
  }
}

/// A password put on a new PDF: AES with 256 bits, which Acrobat, Chrome,
/// Edge and phones open.
class PdfLock {
  factory PdfLock(String password, {math.Random? random}) {
    final rnd = random ?? math.Random.secure();
    Uint8List some(int n) =>
        Uint8List.fromList([for (var i = 0; i < n; i++) rnd.nextInt(256)]);
    final given = utf8.encode(password);
    final p = given.length > 127 ? given.sublist(0, 127) : given;
    final key = some(32);
    // One password for everything. The maker's own is random: nobody is
    // asked for it, and whoever opens the file may print and copy.
    final uCheck = some(8), uKey = some(8);
    final u = _join([_hash(6, p, uCheck, const []), uCheck, uKey]);
    final ue = Aes(_hash(6, p, uKey, const [])).lock(key, _nothing);
    final owner = some(32);
    final oCheck = some(8), oKey = some(8);
    final o = _join([_hash(6, owner, oCheck, u), oCheck, oKey]);
    final oe = Aes(_hash(6, owner, oKey, u)).lock(key, _nothing);
    const rights = -4;
    final perms = Uint8List(16);
    ByteData.sublistView(perms).setInt32(0, rights, Endian.little);
    perms
      ..fillRange(4, 8, 255)
      ..setAll(8, 'Tadb'.codeUnits)
      ..setAll(12, some(4));
    return PdfLock._(key, rnd, {
      'Filter': const PdfName('Standard'),
      'V': 5,
      'R': 6,
      'Length': 256,
      'P': rights,
      'CF': {
        'StdCF': {
          'CFM': const PdfName('AESV3'),
          'AuthEvent': const PdfName('DocOpen'),
          'Length': 32,
        },
      },
      'StmF': const PdfName('StdCF'),
      'StrF': const PdfName('StdCF'),
      'U': PdfText(u),
      'UE': PdfText(ue),
      'O': PdfText(o),
      'OE': PdfText(oe),
      'Perms': PdfText(Aes(key).lock(perms, _nothing)),
    }, some(16));
  }

  PdfLock._(this._key, this._random, this.dict, this.id);

  final Uint8List _key;
  final math.Random _random;

  /// The file's Encrypt entry, which isn't locked itself.
  final PdfDictMap dict;
  final Uint8List id;
  late final _aes = Aes(_key);

  Uint8List _seal(Uint8List d) {
    final start = Uint8List.fromList([
      for (var i = 0; i < 16; i++) _random.nextInt(256),
    ]);
    final extra = 16 - d.length % 16;
    final whole = Uint8List(d.length + extra)
      ..setAll(0, d)
      ..fillRange(d.length, d.length + extra, extra);
    return _join([start, _aes.lock(whole, start)]);
  }

  /// [o] locked.
  Object? object(Object? o) => switch (o) {
    PdfText() => PdfText(_seal(o.bytes)),
    List() => [for (final v in o) object(v)],
    Map() => <String, Object?>{
      for (final MapEntry(:key, :value) in o.entries)
        key as String: object(value),
    },
    PdfStreamObject() => PdfStreamObject(
      object(o.dict)! as PdfDictMap,
      _seal(o.raw),
    ),
    _ => o,
  };
}
