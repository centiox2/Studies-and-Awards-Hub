import 'package:client_tracker/services/todo_service.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedIn extends CurrentUserNotifier {
  _SignedIn(this.user);
  final AppUser user;
  @override
  AppUser? build() => user;
}

AppUser _user({Set<String>? pages}) => AppUser(
  id: 6,
  username: 'amina',
  fullName: 'Amina',
  role: UserRole.values.first,
  pages: pages,
);

TodoSync _syncFor(AppUser user) {
  final container = ProviderContainer(
    overrides: [
      accountsEnabledProvider.overrideWithValue(true),
      currentUserProvider.overrideWith(() => _SignedIn(user)),
    ],
  );
  addTearDown(container.dispose);
  container.read(todoListProvider);
  return container.read(todoListProvider.notifier).sync;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('without the To-do page the list stays on the device', () {
    expect(_syncFor(_user(pages: {'dashboard', 'reports'})), TodoSync.device);
  });

  test('with the To-do page (or every page) the list goes online', () {
    expect(_syncFor(_user(pages: {'todo'})), TodoSync.saved);
    expect(_syncFor(_user()), TodoSync.saved);
  });
}
