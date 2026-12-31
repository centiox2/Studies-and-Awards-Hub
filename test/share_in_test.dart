import 'package:client_tracker/screens/share_in.dart';
import 'package:client_tracker/services/app_links.dart';
import 'package:client_tracker/services/shared_items.dart';
import 'package:client_tracker/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const everything = {...AppTab.values};
  SharedItems files(List<String> names) =>
      SharedItems(files: [for (final n in names) (path: '/x/$n', name: n)]);

  test('what Android hands over is read, also with nothing usable in it', () {
    final items = SharedItems.of({
      'files': [
        {'path': '/cache/shared_1.pdf', 'name': 'Offer letter.pdf'},
      ],
      'text': null,
      'left_out': 2,
    })!;
    expect(items.files.single.name, 'Offer letter.pdf');
    expect(items.leftOut, 2);
    expect(SharedItems.of({'files': <Object?>[], 'text': '  '}), isNull);
    // All too big: that's said.
    expect(SharedItems.of({'files': <Object?>[], 'left_out': 1}), isNotNull);
    expect(SharedItems.of(null), isNull);
  });

  test('only places it can go, and that are theirs, are offered', () {
    expect(sharePlaces(files(['Offer.pdf']), tabs: everything, revenue: true), [
      ShareGoes.chat,
      ShareGoes.task,
      ShareGoes.converter,
    ]);
    expect(
      sharePlaces(files(['a.jpg', 'b.PNG']), tabs: everything, revenue: true),
      [ShareGoes.chat, ShareGoes.task, ShareGoes.converter, ShareGoes.revenue],
    );
    expect(sharePlaces(files(['clip.zip']), tabs: everything, revenue: false), [
      ShareGoes.chat,
      ShareGoes.task,
    ]);
    const text = SharedItems(text: 'Call the bank');
    expect(sharePlaces(text, tabs: everything, revenue: true), [
      ShareGoes.chat,
      ShareGoes.task,
      ShareGoes.todo,
      ShareGoes.revenue,
    ]);
    expect(sharePlaces(text, tabs: {AppTab.week}, revenue: false), isEmpty);
  });

  test('text becomes a title and details', () {
    expect(sharedAsTask('Call the bank'), ('Call the bank', ''));
    expect(sharedAsTask('Call the bank\nAsk for a letter'), (
      'Call the bank',
      'Call the bank\nAsk for a letter',
    ));
    final (title, details) = sharedAsTask('x' * 300);
    expect(title.length, 118);
    expect(details.length, 300);
  });

  test('the menu of the app’s icon opens a scan', () {
    final link = AppLink.parse('sahub://new/scan')!;
    expect(link.kind, LinkKind.newScan);
    expect(link.url, 'sahub://new/scan');
    expect(linkTab(link), AppTab.converter);
    expect(AppLink.parse('sahub://page/inbox')!.tab, AppTab.inbox);
  });
}
