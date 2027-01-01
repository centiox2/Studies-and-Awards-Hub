import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart' show MentionPerson;
import '../../services/app_links.dart';
import '../../services/drafts.dart';
import '../../services/grid_edits.dart' show gridNewRecord;
import '../../services/grid_social.dart';
import '../../services/grid_tables.dart';
import '../../services/spell_check.dart';
import '../../state/app_state.dart' show currentUserProvider;
import '../../widgets/app_dialog.dart';
import '../../widgets/draft_line.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/launch_or_copy.dart';
import '../../widgets/mentions.dart';
import '../../widgets/motion.dart';
import '../daily_reports/report_style.dart' show Initial;
import 'grid_editing.dart' show gridTouch;
import 'grid_import_dialog.dart' show gridWhen;
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';

/// What people do together in a table, as it's shown: a record's comments,
/// following it, its link, and the marks on records and tabs. How it is read
/// and kept: lib/services/grid_social.dart.

/// Said once a link to a record was copied.
const gridLinkCopied = 'Link copied. It opens this record in S&A Hub.';

/// Copies the link that opens [rec] of [table] in the app.
void copyGridLink(int table, String rec) =>
    unawaited(copyAppLink(AppLink.record(table, rec)));

/// "Comments", with how many there are.
String gridCommentsLabel(WidgetRef ref, int table, String rec) => switch (ref
    .watch(gridMarksProvider(table).select((m) => m.comments[rec] ?? 0))) {
  0 => 'Comments',
  final n => 'Comments $n',
};

// ---- Marks -------------------------------------------------------------------

/// On a tab, or a table's line in a list: others changed it since you last
/// had it open.
class GridNewsDot extends ConsumerWidget {
  const GridNewsDot(this.table, {super.key});
  final int table;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(gridNewsProvider.select((n) => n.contains(table)))
      ? Padding(
          key: ValueKey('grid-news-$table'),
          padding: const EdgeInsets.only(left: 6),
          child: const _Dot('Changed since you last looked'),
        )
      : const SizedBox.shrink();
}

class _Dot extends StatelessWidget {
  const _Dot(this.says);
  final String says;

  @override
  Widget build(BuildContext context) =>
      Tooltip(message: says, child: MeaningDot(context.clarity.accent));
}

/// A record's number in the sheet ([child]), with a dot before it when
/// someone else changed the record since you last looked at it.
class GridRowDot extends ConsumerWidget {
  const GridRowDot({
    super.key,
    required this.table,
    required this.rec,
    required this.padding,
    required this.alignment,
    this.long = false,
    required this.child,
  });

  /// The number is a long one: it makes a little room for the dot.
  final bool long;
  final int? table;
  final String rec;
  final EdgeInsets padding;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inner = Padding(padding: padding, child: child);
    final t = table;
    if (t == null) return inner;
    final on = ref.watch(
      gridMarksProvider(t).select((m) => m.changed.contains(rec)),
    );
    // The same shape with and without it: what is under the pointer stays.
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.only(left: on && long ? 6 : 0),
          child: inner,
        ),
        if (on)
          Padding(
            padding: padding + const EdgeInsets.only(left: 2),
            child: Align(
              alignment: Alignment(-1, alignment.y),
              child: SizedBox(
                key: ValueKey('grid-changed-$rec'),
                height: 16,
                width: 6,
                child: const Center(child: _Dot(_changedWords)),
              ),
            ),
          ),
      ],
    );
  }
}

const _changedWords = 'Changed since you last looked';

/// Where a record is opened from in the sheet: how many comments it has,
/// or else [child].
class GridRowCount extends ConsumerWidget {
  const GridRowCount({
    super.key,
    required this.table,
    required this.rec,
    this.child,
  });

  final int? table;
  final String rec;
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = table;
    final n = t == null
        ? 0
        : ref.watch(gridMarksProvider(t).select((m) => m.comments[rec] ?? 0));
    if (n == 0) return child ?? const SizedBox.shrink();
    return _CommentCount(n, key: ValueKey('grid-comments-$rec'));
  }
}

/// A speech bubble with a number.
class _CommentCount extends StatelessWidget {
  const _CommentCount(this.n, {super.key});
  final int n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Semantics(
      label: n == 1 ? '1 comment' : '$n comments',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mode_comment_outlined, size: 13, color: c.accent),
            const SizedBox(width: 2),
            Text(
              n > 99 ? '99+' : '$n',
              maxLines: 1,
              style: Dt.tab(theme.textTheme.bodySmall!)
                  .copyWith(fontSize: 11.5, height: 1.2, color: c.accent),
            ),
          ],
        ),
      ),
    );
  }
}

/// The same marks on a phone's card.
class GridCardMarks extends ConsumerWidget {
  const GridCardMarks({super.key, required this.table, required this.rec});
  final int table;
  final String rec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (changed, n) = ref.watch(
      gridMarksProvider(table)
          .select((m) => (m.changed.contains(rec), m.comments[rec] ?? 0)),
    );
    if (!changed && n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 8, right: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (n > 0) _CommentCount(n, key: ValueKey('grid-comments-$rec')),
          if (changed)
            Padding(
              key: ValueKey('grid-changed-$rec'),
              padding: EdgeInsets.only(left: n > 0 ? 8 : 0),
              child: const _Dot(_changedWords),
            ),
        ],
      ),
    );
  }
}

// ---- In the record -------------------------------------------------------------

/// Beside a record's name: follow it, and (with room) copy its link.
/// While they show, the record is being looked at: its dot goes.
class GridRecordButtons extends ConsumerStatefulWidget {
  const GridRecordButtons({
    super.key,
    required this.table,
    required this.rec,
    required this.say,
  });

  final int table;
  final String rec;
  final ValueChanged<String> say;

  @override
  ConsumerState<GridRecordButtons> createState() => _GridRecordButtonsState();
}

class _GridRecordButtonsState extends ConsumerState<GridRecordButtons> {
  bool _busy = false;

  GridMarksNotifier get _marks =>
      ref.read(gridMarksProvider(widget.table).notifier);

  void _seen() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _marks.seen(widget.rec);
  });

  Future<void> _follow(bool on) async {
    if (_busy) return;
    final rec = widget.rec, say = widget.say;
    setState(() => _busy = true);
    String text;
    try {
      await _marks.follow(rec, on);
      text = on
          ? 'You follow this record. You’re told when someone changes it or '
                'comments on it.'
          : 'You don’t follow this record any more.';
    } catch (e) {
      text = describeGridSocialError(e);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (rec == widget.rec) say(text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final marks = gridMarksProvider(widget.table);
    final changed = ref.watch(
      marks.select((m) => m.changed.contains(widget.rec)),
    );
    if (changed) _seen();
    final on = ref.watch(marks.select((m) => m.follows.contains(widget.rec)));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (MediaQuery.sizeOf(context).width >= 600)
          IconButton(
            key: const ValueKey('grid-record-copy-link'),
            tooltip: 'Copy a link to this record',
            visualDensity: VisualDensity.compact,
            onPressed: () {
              copyGridLink(widget.table, widget.rec);
              widget.say(gridLinkCopied);
            },
            icon: const Icon(Icons.link_rounded, size: 20),
          ),
        IconButton(
          key: const ValueKey('grid-record-follow'),
          tooltip: on
              ? 'Stop following this record'
              : 'Follow: be told when this record changes',
          isSelected: on,
          visualDensity: VisualDensity.compact,
          onPressed: () => _follow(!on),
          icon: const Icon(Icons.notifications_none_rounded, size: 20),
          selectedIcon: Icon(
            Icons.notifications_active_rounded,
            size: 20,
            color: c.accent,
          ),
        ),
      ],
    );
  }
}

/// The comments on [rec]: a box to write one, and the newest first under it.
class GridTalkPanel extends ConsumerStatefulWidget {
  const GridTalkPanel({
    super.key,
    required this.table,
    required this.rec,
    this.inAirtable = false,
  });

  final int table;
  final String rec;

  /// The table is in Airtable too: said that these aren't.
  final bool inAirtable;

  @override
  ConsumerState<GridTalkPanel> createState() => _GridTalkPanelState();
}

class _GridTalkPanelState extends ConsumerState<GridTalkPanel> {
  final _box = MentionController();
  final _focus = FocusNode();
  late final DraftKeeper _draft = DraftKeeper(
    store: ref.read(draftsProvider),
    key: 'grid-comment-${widget.table}-${widget.rec}',
    read: () => {'body': _box.text},
  );

  GridTalk? _talk;

  /// Why they couldn't be read, or what went wrong with one.
  Object? _failed;
  String? _problem;
  bool _busy = false;

  /// The one being changed here.
  int? _editing;
  MentionController? _edit;

  /// Keeps it while it isn't saved, as the new comment's box does.
  DraftKeeper? _editDraft;

  /// Goes up with every call: a read that was overtaken isn't shown.
  int _turn = 0;

  /// The comment last tried, and its key: tried again, it's still the same
  /// one.
  (String, String)? _tried;

  GridMarksNotifier get _marks =>
      ref.read(gridMarksProvider(widget.table).notifier);

  @override
  void initState() {
    super.initState();
    _box.addListener(_draft.changed);
    unawaited(_restore());
    unawaited(_load());
  }

  @override
  void dispose() {
    _draft.dispose();
    _box.dispose();
    _editDraft?.dispose();
    _edit?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final kept = await _draft.load();
    if (!mounted || kept == null || _box.text.isNotEmpty) return;
    _box.text = kept['body'];
    _draft.filled();
    setState(() {});
  }

  Future<void> _load() async {
    final turn = ++_turn;
    if (_failed != null) setState(() => _failed = null);
    try {
      final talk = await _marks.comments(widget.rec);
      if (mounted && turn == _turn) setState(() => _talk = talk);
    } catch (e) {
      // Those already there stay.
      if (mounted && turn == _turn && _talk == null) {
        setState(() => _failed = e);
      }
    }
  }

  /// Runs one change. True when it's done.
  Future<bool> _change(
    Future<GridTalk> Function() run, {
    String kept = '',
  }) async {
    if (_busy) return false;
    _turn++;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final talk = await run();
      if (mounted) {
        setState(() {
          _talk = talk;
          _failed = null;
        });
      }
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _problem = '${describeGridSocialError(e)}$kept');
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final body = _box.text.trim();
    if (body.isEmpty || _busy) return;
    final key = switch (_tried) {
      (final text, final key) when text == body => key,
      _ => gridNewRecord(),
    };
    _tried = (body, key);
    final sent = await _change(
      () => _marks.comment(widget.rec, body, key: key),
      kept: ' What you wrote is still here.',
    );
    if (sent) {
      // Closed meanwhile: what was kept of it goes all the same.
      if (mounted) _box.clear();
      _tried = null;
      await _draft.done();
      if (mounted && !gridTouch) _focus.requestFocus();
    }
  }

  Future<void> _startEdit(GridComment m) async {
    // The one open before is kept for when it's edited again.
    _editDraft?.dispose();
    final edit = MentionController(text: m.body);
    final draft = DraftKeeper(
      store: ref.read(draftsProvider),
      key: 'grid-comment-edit-${m.id}',
      read: () => {'body': edit.text},
    );
    final before = _edit;
    setState(() {
      _problem = null;
      _edit = edit;
      _editDraft = draft;
      _editing = m.id;
    });
    before?.dispose();
    edit.addListener(draft.changed);
    final kept = (await draft.load())?['body'];
    if (!mounted || _edit != edit || kept == null || edit.text != m.body) {
      return;
    }
    edit.text = kept;
    draft.filled();
  }

  void _stopEdit() {
    unawaited(_editDraft?.done());
    setState(() {
      _editing = null;
      _problem = null;
    });
    // What came in while it was open.
    unawaited(_load());
  }

  Future<void> _saveEdit(GridComment m) async {
    final body = _edit!.text.trim(), draft = _editDraft;
    if (body.isEmpty || _busy) return;
    if (body == m.body) return _stopEdit();
    final done = await _change(
      () => _marks.editComment(widget.rec, m.id, body),
      kept: ' What you wrote is still here.',
    );
    if (!done) return;
    unawaited(draft?.done());
    if (mounted) setState(() => _editing = null);
  }

  Future<void> _delete(GridComment m) async {
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: const Text('Delete this comment?'),
        content: Text(
          m.mine
              ? 'It’s deleted for everyone. This can’t be undone.'
              : 'What ${m.who} wrote is deleted for everyone. This can’t be '
                    'undone.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('grid-comment-delete-go'),
            style: FilledButton.styleFrom(
              backgroundColor: context.clarity.negativeFg,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _change(() => _marks.deleteComment(widget.rec, m.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    // Something new in the table: it may be a comment.
    ref.listen(
      gridDataProvider(widget.table).select((v) => gridDataShown(v)?.version),
      (_, _) {
        if (!_busy && _editing == null) unawaited(_load());
      },
    );
    final talk = _talk;
    final people = talk?.people ?? const <MentionPerson>[];
    final me = ref.watch(currentUserProvider.select((u) => u?.username));
    final known = {
      for (final p in people) p.username.toLowerCase(),
      ?me?.toLowerCase(),
    };
    return Column(
      key: const ValueKey('grid-talk'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder(
          valueListenable: _draft.restored,
          builder: (context, restored, _) => restored
              ? Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 6),
                  child: DraftRestoredLine(
                    keyPrefix: 'grid-comment-draft',
                    onDiscard: () {
                      _box.clear();
                      _draft.discard();
                    },
                  ),
                )
              : const SizedBox.shrink(),
        ),
        _writer(
          theme,
          c,
          box: _box,
          people: people,
          fieldKey: 'grid-comment-field',
          hint: people.isEmpty
              ? 'Write a comment'
              : 'Write a comment. Type @ to tell someone.',
          focus: _focus,
          onSend: _send,
          trailing: ListenableBuilder(
            listenable: _box,
            builder: (context, _) => IconButton.filled(
              key: const ValueKey('grid-comment-send'),
              tooltip: gridTouch ? 'Send comment' : 'Send comment (Ctrl+Enter)',
              style: IconButton.styleFrom(
                backgroundColor: c.text,
                foregroundColor: c.surface,
                disabledBackgroundColor: c.text.withValues(alpha: 0.2),
                disabledForegroundColor: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                fixedSize: const Size(40, 40),
              ),
              onPressed: _busy || _box.text.trim().isEmpty ? null : _send,
              icon: const Icon(Icons.arrow_upward_rounded, size: 20),
            ),
          ),
        ),
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text(
              problem,
              key: const ValueKey('grid-comment-problem'),
              style: theme.textTheme.bodySmall?.copyWith(color: c.negativeFg),
            ),
          ),
        if (widget.inAirtable)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              'Comments stay in the app; they aren’t sent to Airtable.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textMuted,
                fontSize: 12,
              ),
            ),
          ),
        const SizedBox(height: 14),
        if (talk == null)
          _failed == null
              ? const Skeleton(lines: 3)
              : PanelEmpty(
                  icon: Icons.cloud_off_outlined,
                  title: 'Couldn’t read the comments',
                  message: describeGridSocialError(_failed!),
                  actions: [('Try again', _load)],
                )
        else if (talk.comments.isEmpty)
          const PanelEmpty(
            icon: Icons.mode_comment_outlined,
            title: 'No comments yet',
            message:
                'Everyone who can open this table can read and write them.',
          )
        else
          for (final m in talk.comments.reversed)
            _comment(theme, c, m, people, known),
      ],
    );
  }

  Widget _writer(
    ThemeData theme,
    Clarity c, {
    required MentionController box,
    required List<MentionPerson> people,
    required String fieldKey,
    required String hint,
    required VoidCallback onSend,
    FocusNode? focus,
    Widget? trailing,
    VoidCallback? onCancel,
  }) => Container(
    padding: EdgeInsets.fromLTRB(14, 4, trailing == null ? 14 : 6, 4),
    decoration: BoxDecoration(
      color: c.surface,
      border: Border.all(color: c.border),
      borderRadius: BorderRadius.circular(Dt.rLg),
    ),
    child: Row(
      children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  onSend,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                  onSend,
              const SingleActivator(LogicalKeyboardKey.escape): ?onCancel,
            },
            child: MentionAutocomplete(
              controller: box,
              people: people,
              keyPrefix: 'grid-mention',
              child: TextField(
                key: ValueKey(fieldKey),
                controller: box,
                focusNode: focus,
                autofocus: onCancel != null,
                readOnly: _busy,
                minLines: 1,
                maxLines: 6,
                maxLength: gridCommentMax,
                textCapitalization: TextCapitalization.sentences,
                spellCheckConfiguration: AppSpellCheck.configuration,
                contextMenuBuilder: spellCheckMenu,
                decoration: InputDecoration(
                  counterText: '',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  hintText: hint,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing],
      ],
    ),
  );

  Widget _comment(
    ThemeData theme,
    Clarity c,
    GridComment m,
    List<MentionPerson> people,
    Set<String> known,
  ) {
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      fontSize: 12,
    );
    Widget act(String key, String label, VoidCallback? onTap) => TextButton(
      key: ValueKey('$key-${m.id}'),
      style: TextButton.styleFrom(
        foregroundColor: c.textSecondary,
        textStyle: muted?.copyWith(fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: gridTouch ? const Size(48, 48) : const Size(0, 26),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: _busy ? null : onTap,
      child: Text(label),
    );

    if (_editing == m.id) {
      return Padding(
        key: ValueKey('grid-comment-${m.id}'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _writer(
              theme,
              c,
              box: _edit!,
              people: people,
              fieldKey: 'grid-comment-edit-field',
              hint: 'Write a comment',
              onSend: () => _saveEdit(m),
              onCancel: _stopEdit,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  key: const ValueKey('grid-comment-edit-cancel'),
                  onPressed: _busy ? null : _stopEdit,
                  child: const TrText('Cancel'),
                ),
                ListenableBuilder(
                  listenable: _edit!,
                  builder: (context, _) => FilledButton(
                    key: const ValueKey('grid-comment-edit-save'),
                    onPressed: _busy || _edit!.text.trim().isEmpty
                        ? null
                        : () => _saveEdit(m),
                    child: WorkingWords(_busy, const TrText('Save')),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final avatar = Initial(m.who, size: 30, dark: m.mine);
    return Padding(
      key: ValueKey('grid-comment-${m.id}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: m.mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!m.mine) ...[avatar, const SizedBox(width: 10)],
          Flexible(
            child: Column(
              crossAxisAlignment: m.mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Container(
                  constraints: const BoxConstraints(maxWidth: 440),
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
                  decoration: BoxDecoration(
                    color: m.mine ? c.text : c.chrome,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: GridCommentText(
                    m.body,
                    known: known,
                    inverse: m.mine,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.45,
                      fontSize: 14.5,
                      color: m.mine ? c.surface : c.text,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 2, right: 2),
                  child: Wrap(
                    alignment: m.mine ? WrapAlignment.end : WrapAlignment.start,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${m.mine ? 'You' : m.who} · ${gridWhen(m.at)}'
                        '${m.edited ? ' · edited' : ''}',
                        style: muted,
                      ),
                      if (m.mine)
                        act('grid-comment-edit', 'Edit', () => _startEdit(m)),
                      if (m.mayDelete)
                        act('grid-comment-delete', 'Delete', () => _delete(m)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // A phone has better use for the room; the dark bubble says it.
          if (m.mine && MediaQuery.sizeOf(context).width >= 600) ...[
            const SizedBox(width: 10),
            avatar,
          ],
        ],
      ),
    );
  }
}

/// A web address or a link of the app's own, in text.
final _links = RegExp(
  r'(?:https?://|sahub://|www\.)[^\s<>"]+',
  caseSensitive: false,
);

/// [text] cut into plain parts and links ('' for a plain part). A full stop
/// or bracket after a link isn't part of it.
List<({String text, String link})> gridCommentParts(String text) {
  final parts = <({String text, String link})>[];
  var at = 0;
  for (final m in _links.allMatches(text)) {
    var url = m[0]!;
    while (url.isNotEmpty && '.,;:!?\'’”»'.contains(url[url.length - 1]) ||
        url.endsWith(')') && !url.contains('(') ||
        url.endsWith(']') && !url.contains('[')) {
      url = url.substring(0, url.length - 1);
    }
    final to = Uri.tryParse(url.startsWith('www.') ? 'https://$url' : url);
    if (to == null || to.host.isEmpty) continue;
    if (m.start > at) parts.add((text: text.substring(at, m.start), link: ''));
    parts.add((text: url, link: '$to'));
    at = m.start + url.length;
  }
  if (at < text.length) parts.add((text: text.substring(at), link: ''));
  return parts;
}

/// What a comment says: its @mentions highlighted, and its links open.
class GridCommentText extends ConsumerStatefulWidget {
  const GridCommentText(
    this.text, {
    super.key,
    required this.known,
    this.inverse = false,
    this.style,
  });

  final String text;

  /// The usernames there are.
  final Set<String> known;

  /// On a surface of the opposite shade: your own comment.
  final bool inverse;
  final TextStyle? style;

  @override
  ConsumerState<GridCommentText> createState() => _GridCommentTextState();
}

class _GridCommentTextState extends ConsumerState<GridCommentText> {
  late List<(String, TapGestureRecognizer?)> _parts = _made();

  List<(String, TapGestureRecognizer?)> _made() => [
    for (final p in gridCommentParts(widget.text))
      (
        p.text,
        p.link.isEmpty
            ? null
            : (TapGestureRecognizer()..onTap = () => _open(p.link)),
      ),
  ];

  void _drop() {
    for (final (_, tap) in _parts) {
      tap?.dispose();
    }
  }

  @override
  void didUpdateWidget(GridCommentText old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    _drop();
    _parts = _made();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  void _open(String url) {
    final link = AppLink.parse(url);
    if (link == null) {
      openOrCopy(context, Uri.parse(url), url);
      return;
    }
    // One of the app's own pages: opened from the app itself, not over this.
    final pending = ref.read(pendingLinkProvider.notifier);
    Navigator.of(context).popUntil((r) => r.isFirst);
    pending.open(link);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectableText.rich(
      TextSpan(
        children: [
          for (final (text, tap) in _parts)
            if (tap == null)
              ...mentionSpans(
                text,
                theme,
                style: widget.style,
                known: widget.known,
                inverse: widget.inverse,
              )
            else
              TextSpan(
                text: text,
                recognizer: tap,
                mouseCursor: SystemMouseCursors.click,
                style: const TextStyle(decoration: TextDecoration.underline),
              ),
        ],
      ),
      style: widget.style,
    );
  }
}
