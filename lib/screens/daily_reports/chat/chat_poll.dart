import 'package:flutter/material.dart';

import '../../../design/app_theme.dart';
import '../../../models/inbox.dart';
import '../../../widgets/parts/parts.dart';
import 'chat_style.dart';
import '../../../l10n/words.dart';

/// "3 votes", "No votes yet".
String votesText(int n) => n == 0
    ? 'No votes yet'
    : n == 1
    ? '1 vote'
    : '$n votes';

/// A poll in a message: its question, the answers with how many chose each,
/// and who did. A press votes; pressed again it's taken back.
class ChatPollCard extends StatefulWidget {
  const ChatPollCard({
    super.key,
    required this.question,
    required this.poll,
    required this.me,
    required this.mine,
    required this.width,
    required this.base,
    required this.small,
    required this.soft,
    this.onVote,
    this.onVotes,
  });

  final String question;
  final ChatPoll poll;
  final int me;

  /// In this person's own message (its colours).
  final bool mine;
  final double width;
  final TextStyle base;
  final TextStyle small;
  final Color soft;

  /// Chooses these answers, all of them. False: it didn't go through.
  final Future<bool> Function(Set<int> choices)? onVote;

  /// Shows who chose what.
  final VoidCallback? onVotes;

  @override
  State<ChatPollCard> createState() => _ChatPollCardState();
}

class _ChatPollCardState extends State<ChatPollCard> {
  /// What was just pressed, until the online database has it.
  Set<int>? _chosen;
  int _turn = 0;

  Set<int> get _had => widget.poll.chosenBy(widget.me);

  Future<void> _press(int i) async {
    final now = {...(_chosen ?? _had)};
    final next = now.contains(i)
        ? (now..remove(i))
        : widget.poll.many
        ? (now..add(i))
        : {i};
    final turn = ++_turn;
    setState(() => _chosen = next);
    await widget.onVote!(next);
    if (mounted && turn == _turn) setState(() => _chosen = null);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final c = ChatColors.of(context);
    final had = _had;
    final chosen = _chosen ?? had;
    int count(int i) =>
        w.poll.options[i].userIds.length +
        (chosen.contains(i) ? 1 : 0) -
        (had.contains(i) ? 1 : 0);
    final voters =
        w.poll.voters + (chosen.isNotEmpty ? 1 : 0) - (had.isNotEmpty ? 1 : 0);
    final can = !w.poll.closed && w.onVote != null;
    // Marks in gold on the navy of one's own, else in the app's accent.
    final mark = w.mine ? c.gold : context.clarity.accent;
    return SizedBox(
      width: w.width,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              w.question,
              style: w.base.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              w.poll.closed
                  ? 'This poll has ended'
                  : w.poll.many
                  ? 'Choose one or more'
                  : 'Choose one',
              style: w.small,
            ),
            const SizedBox(height: Dt.s4),
            for (final (i, o) in w.poll.options.indexed)
              Semantics(
                button: can,
                checked: chosen.contains(i),
                label: '${o.text}, ${votesText(count(i))}',
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('poll-option-$i'),
                  borderRadius: BorderRadius.circular(Dt.rSm),
                  onTap: can ? () => _press(i) : null,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: context.sizes.isTouch ? 48 : 40,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          chosen.contains(i)
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 20,
                          color: chosen.contains(i) ? mark : w.small.color,
                        ),
                        const SizedBox(width: Dt.s8),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: Text(o.text, style: w.base)),
                                  const SizedBox(width: Dt.s8),
                                  Text('${count(i)}', style: w.base),
                                ],
                              ),
                              const SizedBox(height: Dt.s4),
                              FilledBar(
                                share: voters == 0 ? 0 : count(i) / voters,
                                color: mark,
                                behind: w.soft,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: Dt.s4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: InkWell(
                key: const ValueKey('poll-votes'),
                borderRadius: BorderRadius.circular(Dt.rSm),
                onTap: w.poll.voters == 0 ? null : w.onVotes,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: context.sizes.isTouch ? 48 : 28,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      voters == 0
                          ? votesText(0)
                          : '${voters == 1 ? '1 person' : '$voters people'} '
                                'voted · See who',
                      style: w.small.copyWith(
                        color: voters == 0
                            ? null
                            : w.mine
                            ? c.gold
                            : c.link,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who chose what.
Future<void> showPollVotes(
  BuildContext context, {
  required String question,
  required ChatPoll poll,
  required int me,
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (context) => AppWindow(
    key: const ValueKey('poll-votes-window'),
    title: question,
    typed: true,
    width: WindowWidth.small,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, o) in poll.options.indexed) ...[
          if (i > 0) const SizedBox(height: Dt.s20),
          GroupHeading(o.text, typed: true, count: o.userIds.length),
          const SizedBox(height: Dt.s8),
          if (o.userIds.isEmpty)
            TrText(
              'Nobody chose this.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.textMuted),
            )
          else
            AppRows(
              children: [
                for (final (n, id) in o.userIds.indexed)
                  AppListRow(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    leading: PersonFace(o.names[n], size: 30),
                    title: id == me ? 'You' : o.names[n],
                  ),
              ],
            ),
        ],
      ],
    ),
  ),
);

/// Asks for a new poll's question and answers, and does [send] with them
/// (it throws what [describe] puts in words).
Future<void> showPollMaker(
  BuildContext context, {
  required Future<void> Function(
    String question,
    List<String> options,
    bool many,
  )
  send,
  required String Function(Object e) describe,
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (_) => _PollMaker(send: send, describe: describe),
);

class _PollMaker extends StatefulWidget {
  const _PollMaker({required this.send, required this.describe});

  final Future<void> Function(String question, List<String> options, bool many)
  send;
  final String Function(Object e) describe;

  @override
  State<_PollMaker> createState() => _PollMakerState();
}

class _PollMakerState extends State<_PollMaker> {
  static const _most = 10;

  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  bool _many = false;
  bool _sending = false;
  String? _noQuestion;
  String? _problem;

  /// What's wrong with an answer, by its place.
  var _wrong = const <int, String>{};

  @override
  void dispose() {
    _question.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final question = _question.text.trim();
    final options = <String>[];
    final wrong = <int, String>{};
    for (final (i, o) in _options.indexed) {
      final t = o.text.trim();
      if (t.isEmpty) continue;
      if (options.any((x) => x.toLowerCase() == t.toLowerCase())) {
        wrong[i] = '“$t” is there twice.';
      } else if (t.length > 100) {
        wrong[i] = 'An answer takes 100 letters at most.';
      }
      options.add(t);
    }
    if (options.length < 2) {
      final empty = _options.indexWhere((o) => o.text.trim().isEmpty);
      wrong[empty] = 'Give at least two answers to choose from.';
    }
    setState(() {
      _noQuestion = question.isEmpty
          ? 'Write what you want to ask.'
          : question.length > 300
          ? 'A question takes 300 letters at most.'
          : null;
      _wrong = wrong;
      _problem = null;
    });
    if (_noQuestion != null || wrong.isNotEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.send(question, options, _many);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _problem = widget.describe(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppWindow(
    key: const ValueKey('poll-maker'),
    title: 'New poll',
    width: WindowWidth.small,
    main: AppButton(
      'Send the poll',
      key: const ValueKey('poll-send'),
      kind: ButtonKind.main,
      working: _sending,
      onPressed: _send,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          'Question',
          key: const ValueKey('poll-question'),
          controller: _question,
          example: 'When should we meet?',
          error: _noQuestion,
          autofocus: true,
          action: TextInputAction.next,
        ),
        for (final (i, o) in _options.indexed) ...[
          const SizedBox(height: Dt.s12),
          AppTextField(
            'Answer ${i + 1}',
            key: ValueKey('poll-answer-$i'),
            controller: o,
            optional: i > 1,
            error: _wrong[i],
            action: TextInputAction.next,
          ),
        ],
        const SizedBox(height: Dt.s8),
        if (_options.length < _most)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppButton(
              'Add an answer',
              key: const ValueKey('poll-more'),
              kind: ButtonKind.quiet,
              icon: AppIcons.add,
              onPressed: () =>
                  setState(() => _options.add(TextEditingController())),
            ),
          ),
        const SizedBox(height: Dt.s8),
        TickLine(
          'More than one answer can be chosen',
          key: const ValueKey('poll-many'),
          on: _many,
          onChanged: (on) => setState(() => _many = on),
        ),
        if (_problem case final problem?) ...[
          const SizedBox(height: Dt.s12),
          AppNote(title: problem, tone: Tone.red),
        ],
        const SizedBox(height: Dt.s12),
        TrText(
          'Everyone in the chat sees who chose what.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: context.clarity.textMuted),
        ),
      ],
    ),
  );
}
