import 'dart:convert';

import 'package:client_tracker/models/holidays.dart';
import 'package:client_tracker/screens/daily_reports/chat/chat_controller.dart';
import 'package:client_tracker/services/converter/converter_state.dart';
import 'package:client_tracker/services/converter/jpeg.dart';
import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'converter_fakes.dart';
import 'test_helpers.dart';

/// What the two bug hunts for 3.48 found.
class _Me extends CurrentUserNotifier {
  @override
  AppUser? build() => const AppUser(
    id: 5,
    username: 'amina',
    fullName: 'Amina Wanjiku',
    role: UserRole.team,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Every month', () {
    test('keeps to its day after a shorter month', () {
      final jan = DateTime(2027, 1, 31);
      final feb = TodoRepeat.monthly.next(jan);
      expect(feb, DateTime(2027, 2, 28));
      final kept = TodoRepeat.monthDay(jan, null);
      expect(
        TodoRepeat.monthly.next(feb, dayOfMonth: kept),
        DateTime(2027, 3, 31),
      );
      // Moved to another day by hand: that one from now on.
      expect(TodoRepeat.monthDay(DateTime(2027, 2, 20), 31), 20);
    });

    test('is saved with the item', () {
      final t = TodoItem(
        id: 1,
        title: 'Rent',
        repeat: TodoRepeat.monthly,
        monthDay: 31,
      );
      expect(TodoItem.fromJson(t.toJson()).monthDay, 31);
    });
  });

  test('done to-dos stay when they are never cleared', () async {
    final done = DateTime.now().subtract(const Duration(days: 9));
    SharedPreferences.setMockInitialValues({
      'todo_prefs_5': jsonEncode({'clear': null}),
      'todo_list_5': jsonEncode({
        'items': [
          TodoItem(id: 1, title: 'Old', done: true, doneAt: done).toJson(),
        ],
      }),
    });
    final c = ProviderContainer(
      overrides: [currentUserProvider.overrideWith(_Me.new)],
    );
    addTearDown(c.dispose);
    c.read(todoListProvider);
    while (!c.read(todoListProvider.notifier).loaded) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(c.read(todoListProvider).single.archived, isFalse);
  });

  test('something asked for once keeps its key until it changes', () {
    final key = OnceKey();
    final first = key.of('a');
    expect(key.of('a'), first);
    expect(key.of('b'), isNot(first));
    final again = key.of('b');
    key.done();
    expect(key.of('b'), isNot(again));
  });

  group('Messages that didn’t go', () {
    test('are there after the app closes, for whoever wrote them', () async {
      final box = ChatOutbox(5)
        ..add('chat-1', Outgoing(body: 'Hello', reply: 4))
        ..add('chat-1', Outgoing(body: ''))
        ..add('chat-2', Outgoing(body: 'Handed over')..handed = true);
      final key = box.of('chat-1').first.key;
      box.dispose();
      await pumpEventQueue();

      final back = ChatOutbox(5);
      await pumpEventQueue();
      final kept = back.of('chat-1').single;
      expect((kept.body, kept.reply, kept.key), ('Hello', 4, key));
      expect(kept.problem, isNotNull);
      expect(back.of('chat-2'), isEmpty);

      final other = ChatOutbox(6);
      await pumpEventQueue();
      expect(other.of('chat-1'), isEmpty);
      other.dispose();

      back.remove('chat-1', kept);
      back.dispose();
      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('chat_unsent_5'), isNull);
    });
  });

  test('the first working day is after the holidays', () {
    final before = HolidayBook.all;
    addTearDown(() => HolidayBook.all = before);
    HolidayBook.all = const {'2026-12-25': 'Christmas Day'};
    expect(
      HolidayBook.nextWorkday(DateTime(2026, 12, 24)),
      DateTime(2026, 12, 28),
    );
  });

  test('moving a file keeps what was done with the pages', () async {
    SharedPreferences.setMockInitialValues({});
    final db = openWorkspaceTestDatabase();
    addTearDown(db.close);
    final c = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWith(_Me.new),
        accountsEnabledProvider.overrideWithValue(true),
        databaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(c.dispose);
    final sub = c.listen(converterProvider, (_, _) {});
    addTearDown(sub.close);
    final n = c.read(converterProvider.notifier);
    final bytes = encodeJpeg(photo(80, 60));
    await n.add([
      for (final name in ['a.jpg', 'b.jpg', 'c.jpg'])
        (name: name, path: null, size: bytes.length, read: () async => bytes),
    ]);
    final slots = c.read(converterProvider).slots;
    expect(slots, hasLength(3));
    n
      ..turnPages({slots[1].id}, 90)
      ..removePages({slots[2].id})
      ..nudgeItem(slots[1].item, -1);
    final now = c.read(converterProvider).slots;
    expect([for (final s in now) s.id], [slots[1].id, slots[0].id]);
    expect(now.first.turn, 90);
  });
}
