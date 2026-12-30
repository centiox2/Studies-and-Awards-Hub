import 'package:client_tracker/services/password_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('how strong: length first, runs and own names add nothing', () {
    PasswordStrength of(String p, [List<String> about = const []]) =>
        passwordStrength(p, about: about);
    for (final p in [
      '12345678',
      'aaaaaaaaaaaa',
      'qwertyuiop',
      'abcdefgh1',
      'password',
    ]) {
      expect(of(p), PasswordStrength.weak, reason: p);
    }
    expect(of('ellisndegwa1', ['Ellis Ndegwa']), PasswordStrength.weak);
    expect(of('ellis-own-pass', ['Ellis Ndegwa']), PasswordStrength.fair);
    expect(of('Mango-river7'), isNot(PasswordStrength.weak));
    expect(of('mango river lantern tuesday'), PasswordStrength.strong);
    // Whatever is typed, it never fails.
    expect(of(''), PasswordStrength.weak);
    expect(of('🙂🙂🙂🙂'), PasswordStrength.weak);
  });

  test('leaked: only five letters of its SHA-1 are asked about', () async {
    // SHA-1 of "password": 5BAA6 1E4C9B93F3F0682250B6CF8331B7EE68FD8.
    const rest = '1E4C9B93F3F0682250B6CF8331B7EE68FD8';
    final asked = <String>[];
    Future<bool> leaked(String list) =>
        passwordLeaked('password', (five) async {
          asked.add(five);
          return list;
        });
    expect(
      await leaked('0018A45C4D1DEF81644B54AB7F969B88D65:3\r\n$rest:99'),
      true,
    );
    expect(await leaked('0018A45C4D1DEF81644B54AB7F969B88D65:3'), false);
    // A line that only fills the answer up.
    expect(await leaked('$rest:0'), false);
    expect(asked.toSet(), {'5BAA6'});
    // The list can't be reached: nobody is held up by it.
    expect(
      await passwordLeaked('password', (_) async => throw Exception('no')),
      false,
    );
  });
}
