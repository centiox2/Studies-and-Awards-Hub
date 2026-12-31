import '../../state/app_state.dart';

/// [comment] with [me]'s [emoji] added, or taken back if it was there
/// (shown at once while the online database is asked).
ReportComment toggledReaction(ReportComment comment, String emoji, int me) {
  final had = comment.reacted(emoji, me);
  final out = <CommentReaction>[];
  var found = false;
  for (final r in comment.reactions) {
    if (r.emoji != emoji) {
      out.add(r);
      continue;
    }
    found = true;
    final keep = [
      for (final (i, id) in r.userIds.indexed)
        if (id != me) (id, i < r.names.length ? r.names[i] : ''),
    ];
    final ids = [for (final k in keep) k.$1, if (!had) me];
    if (ids.isEmpty) continue;
    out.add(
      CommentReaction(
        emoji: emoji,
        userIds: ids,
        names: [for (final k in keep) k.$2, if (!had) ''],
      ),
    );
  }
  if (!found && !had) {
    out.add(CommentReaction(emoji: emoji, userIds: [me], names: const ['']));
  }
  // As the server puts them: the six first, then the others.
  int place(CommentReaction r) {
    final i = CommentReaction.set.indexOf(r.emoji);
    return i < 0 ? CommentReaction.set.length : i;
  }

  out.sort((a, b) => place(a).compareTo(place(b)));
  return comment.withReactions(out);
}

/// "You, Grace and Brian": who reacted, "you" first.
String reactedBy(CommentReaction r, ReportsMeta meta) {
  final names = <String>[];
  for (final (i, id) in r.userIds.indexed) {
    if (id == meta.myId) continue;
    final given = i < r.names.length ? r.names[i].trim() : '';
    final name = given.isNotEmpty ? given : meta.nameOf(id);
    names.add(name.isEmpty ? 'Someone' : name);
  }
  if (r.userIds.contains(meta.myId)) names.insert(0, 'You');
  if (names.length < 2) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}
