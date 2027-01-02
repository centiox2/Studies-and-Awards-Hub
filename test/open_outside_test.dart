// What may be opened outside the app.
import 'package:client_tracker/services/open_outside.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('web pages, and someone to write to or call; nothing else', () {
    for (final ok in [
      'https://www.gov.uk/visas',
      'http://example.com',
      'mailto:ellis@example.com',
      'tel:+254700000000',
      'whatsapp://send?phone=1',
    ]) {
      expect(mayOpenOutside(Uri.parse(ok)), isTrue, reason: ok);
    }
    for (final no in [
      'file:///C:/notes.txt',
      'another-program:open',
      'https:',
      'notes.txt',
      '//server/share',
    ]) {
      expect(mayOpenOutside(Uri.parse(no)), isFalse, reason: no);
    }
  });
}
