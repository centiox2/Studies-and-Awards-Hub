import 'dart:async';

import 'package:client_tracker/services/chat_book.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an answer that comes after signing out is not kept', () async {
    final book = ChatBook();
    final answer = Completer<Map<String, Object?>>();
    final asked = book.ask(
      4,
      () => answer.future,
      change: false,
      again: () => fail('Nothing to read again.'),
    );
    book.clear();
    answer.complete({'stamp': 'a', 'messages': <Object?>[]});
    await asked;
    expect(book[4], isNull);
  });
}
