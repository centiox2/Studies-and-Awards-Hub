import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// How hard a password is to guess, as shown while one is chosen.
enum PasswordStrength {
  weak('Easy to guess'),
  fair('Good'),
  strong('Strong');

  const PasswordStrength(this.label);

  final String label;
}

const _rows = [
  'abcdefghijklmnopqrstuvwxyz',
  '01234567890',
  'qwertyuiop',
  'asdfghjkl',
  'zxcvbnm',
];

/// The part of [password] that isn't a run ("abcd", "4321") or the same
/// character over and over, counted in characters: "aaaaaaaa1" is two.
int _realLength(String password) {
  final p = password.toLowerCase();
  if (p.isEmpty) return 0;
  var n = 1;
  for (var i = 1; i < p.length; i++) {
    final pair = p.substring(i - 1, i + 1);
    final back = pair[1] + pair[0];
    if (pair[0] == pair[1] ||
        _rows.any((r) => r.contains(pair) || r.contains(back))) {
      continue;
    }
    n++;
  }
  return n;
}

/// How strong [password] is: its length counts most, then a mix of
/// letters, numbers and signs. [about]: the person's own names, which
/// add nothing.
PasswordStrength passwordStrength(
  String password, {
  Iterable<String> about = const [],
}) {
  var rest = password.toLowerCase();
  for (final word in about.expand((a) => a.toLowerCase().split(' '))) {
    if (word.length >= 3) rest = rest.replaceAll(word, '');
  }
  final length = _realLength(rest);
  final kinds = [
    RegExp('[a-z]'),
    RegExp('[A-Z]'),
    RegExp('[0-9]'),
    RegExp('[^a-zA-Z0-9]'),
  ].where((k) => k.hasMatch(password)).length;
  if (length < 5) return PasswordStrength.weak;
  final points = length + (kinds - 1) * 2;
  if (points < 9) return PasswordStrength.weak;
  return points < 15 ? PasswordStrength.fair : PasswordStrength.strong;
}

/// The list of leaked passwords whose SHA-1 starts with the five letters
/// given: one "rest-of-the-SHA-1:times" a line.
typedef LeakLookup = Future<String> Function(String firstFive);

/// Have I Been Pwned's list of leaked passwords.
final leakLookupProvider = Provider<LeakLookup>((ref) => _askPwned);

Future<String> _askPwned(String firstFive) async {
  final answer = await http
      .get(
        Uri.https('api.pwnedpasswords.com', '/range/$firstFive'),
        // The answer is filled up to a usual size, so that its length says
        // nothing about what was asked.
        headers: const {'Add-Padding': 'true'},
      )
      .timeout(const Duration(seconds: 5));
  if (answer.statusCode != 200) {
    throw http.ClientException('status ${answer.statusCode}');
  }
  return answer.body;
}

/// Whether [password] is in a known leak. Only the first five letters of
/// its SHA-1 leave the device, which hundreds of passwords share; the
/// comparing happens here. False when the list can't be reached: nobody is
/// kept from setting a password by someone else's website.
Future<bool> passwordLeaked(String password, LeakLookup lookup) async {
  final hash = sha1.convert(utf8.encode(password)).toString().toUpperCase();
  final rest = hash.substring(5);
  try {
    final lines = const LineSplitter().convert(
      await lookup(hash.substring(0, 5)),
    );
    for (final line in lines) {
      final parts = line.trim().split(':');
      if (parts.length == 2 && parts.first.toUpperCase() == rest) {
        // Filling-up lines come with a 0.
        return (int.tryParse(parts.last) ?? 0) > 0;
      }
    }
  } catch (_) {
    // No answer: see above.
  }
  return false;
}

const passwordLeakedText =
    'This password is in a list of leaked passwords, so others may try it. '
    'Choose a different one.';

const passwordWeakText =
    'This is easy to guess. Make it longer, or mix in numbers and signs.';
