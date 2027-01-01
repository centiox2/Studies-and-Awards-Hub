import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/app_theme.dart';
import '../../../models/daily_report.dart' show ChatPerson;
import '../../../models/inbox.dart';
import '../../../widgets/motion.dart';
import '../../../widgets/parts/parts.dart';
import 'chat_motion.dart';
import 'chat_style.dart';
import 'send_later.dart' show pickTimeAhead, sendTimes, timeWords;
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
    this.onAnswer,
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

  /// Asks for one more answer, where the poll takes them.
  final VoidCallback? onAnswer;

  @override
  State<ChatPollCard> createState() => _ChatPollCardState();
}

class _ChatPollCardState extends State<ChatPollCard> {
  /// What was just pressed, until the online database has it.
  Set<int>? _chosen;
  int _turn = 0;

  Set<int> get _had => widget.poll.chosenBy(widget.me);

  /// Who had voted for what as it came in sight: only faces that come after
  /// that spring in.
  late final Set<(int, int)> _there = {
    for (final (i, o) in widget.poll.options.indexed)
      for (final id in o.userIds) (i, id),
  };

  /// Until it ends by itself, while it's looked at.
  Timer? _end;

  @override
  void initState() {
    super.initState();
    _there;
    _wait();
  }

  @override
  void didUpdateWidget(ChatPollCard old) {
    super.didUpdateWidget(old);
    if (old.poll.ends != widget.poll.ends ||
        old.poll.closed != widget.poll.closed) {
      _wait();
    }
  }

  @override
  void dispose() {
    _end?.cancel();
    super.dispose();
  }

  void _wait() {
    _end?.cancel();
    _end = null;
    final left = widget.poll.ends?.difference(DateTime.now());
    if (widget.poll.closed || left == null || left.isNegative) return;
    // (Nobody looks at one chat for longer than a day.)
    if (left > const Duration(days: 1)) return;
    // (A moment after it, so that it has surely passed.)
    _end = Timer(left + const Duration(seconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  Future<void> _press(int i) async {
    if (context.sizes.isTouch) unawaited(HapticFeedback.selectionClick());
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
    final now = DateTime.now();
    final over = w.poll.over(now);
    final can = !over && w.onVote != null;
    // Marks in gold on the navy of one's own, else in the app's accent.
    final mark = w.mine ? c.gold : context.clarity.accent;
    final link = w.mine ? c.gold : c.link;
    final counts = [for (var i = 0; i < w.poll.options.length; i++) count(i)];
    final top = counts.fold(0, (a, b) => a > b ? a : b);
    final ends = w.poll.ends;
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
              over
                  ? 'This poll has ended'
                  : [
                      w.poll.many ? 'Choose one or more' : 'Choose one',
                      if (ends != null) 'Ends ${timeWords(ends, now)}',
                    ].join(' · '),
              style: w.small,
            ),
            if (w.poll.hidden)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline, size: 13, color: w.small.color),
                    const SizedBox(width: Dt.s4),
                    Flexible(child: Text('Votes are secret', style: w.small)),
                  ],
                ),
              ),
            const SizedBox(height: Dt.s4),
            for (final (i, o) in w.poll.options.indexed)
              _Answer(
                key: ValueKey('poll-answer-row-$i'),
                place: i,
                text: o.text,
                count: counts[i],
                share: voters == 0 ? 0 : counts[i] / voters,
                on: chosen.contains(i),
                many: w.poll.many,
                // The one most chose, once it's over.
                won: over && top > 0 && counts[i] == top,
                faces: w.poll.hidden
                    ? const []
                    : [
                        for (final (n, id) in o.userIds.indexed)
                          if (id != w.me)
                            (id, o.names[n], !_there.contains((i, id))),
                      ],
                base: w.base,
                small: w.small,
                mark: mark,
                soft: w.soft,
                onTap: can ? () => _press(i) : null,
              ),
            if (can &&
                w.poll.open &&
                w.onAnswer != null &&
                w.poll.options.length < ChatPoll.most)
              _link(
                key: const ValueKey('poll-add-answer'),
                text: 'Add an answer',
                icon: AppIcons.add,
                color: link,
                onTap: w.onAnswer,
              ),
            const SizedBox(height: Dt.s4),
            _link(
              key: const ValueKey('poll-votes'),
              text: voters == 0
                  ? votesText(0)
                  : '${voters == 1 ? '1 person' : '$voters people'} '
                        'voted${w.poll.hidden ? '' : ' · See who'}',
              color: voters == 0 || w.poll.hidden ? null : link,
              onTap: w.poll.voters == 0 || w.poll.hidden ? null : w.onVotes,
            ),
          ],
        ),
      ),
    );
  }

  Widget _link({
    required Key key,
    required String text,
    required Color? color,
    required VoidCallback? onTap,
    IconData? icon,
  }) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: InkWell(
      key: key,
      borderRadius: BorderRadius.circular(Dt.rSm),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: context.sizes.isTouch ? 48 : 28),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              SizedBox(width: 20, child: Icon(icon, size: 18, color: color)),
              const SizedBox(width: Dt.s8),
            ],
            Flexible(
              child: Text(text, style: widget.small.copyWith(color: color)),
            ),
          ],
        ),
      ),
    ),
  );
}

/// An answer that can be chosen: its mark springs in, its bar runs to its
/// new length and its number changes, whoever votes.
class _Answer extends StatelessWidget {
  const _Answer({
    super.key,
    required this.place,
    required this.text,
    required this.count,
    required this.share,
    required this.on,
    required this.many,
    required this.won,
    required this.faces,
    required this.base,
    required this.small,
    required this.mark,
    required this.soft,
    required this.onTap,
  });

  final int place;
  final String text;
  final int count;
  final double share;
  final bool on;
  final bool many;
  final bool won;

  /// Who else chose it, and whether they did just now.
  final List<(int, String, bool)> faces;
  final TextStyle base;
  final TextStyle small;
  final Color mark;
  final Color soft;
  final VoidCallback? onTap;

  static const _faces = 3;

  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    checked: on,
    label: '$text, ${votesText(count)}',
    excludeSemantics: true,
    child: InkWell(
      key: ValueKey('poll-option-$place'),
      borderRadius: BorderRadius.circular(Dt.rSm),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: context.sizes.isTouch ? 48 : 40),
        child: Row(
          children: [
            SwapPop(
              child: Icon(
                // Square where several can be chosen, as ticks are.
                many
                    ? (on
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded)
                    : (on ? Icons.check_circle : Icons.radio_button_unchecked),
                key: ValueKey(on),
                size: 20,
                color: on ? mark : small.color,
              ),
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
                      Expanded(
                        child: Text(
                          text,
                          style: won
                              ? base.copyWith(fontWeight: FontWeight.w600)
                              : base,
                        ),
                      ),
                      const SizedBox(width: Dt.s8),
                      for (final (i, (id, name, fresh))
                          in faces.take(_faces).indexed)
                        Align(
                          // One over the edge of the next.
                          widthFactor: i == 0 ? 1 : .72,
                          alignment: AlignmentDirectional.centerEnd,
                          child: PopIn(
                            key: ValueKey('face-$id'),
                            play: fresh,
                            child: PersonFace(name, size: 18),
                          ),
                        ),
                      if (faces.isNotEmpty) const SizedBox(width: Dt.s6),
                      SwapPop(
                        child: Text(
                          '$count',
                          key: ValueKey(count),
                          style: Dt.tab(
                            won
                                ? base.copyWith(fontWeight: FontWeight.w600)
                                : base,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Dt.s4),
                  TweenAnimationBuilder<double>(
                    // (It starts where it is: only a change moves.)
                    tween: Tween(end: share),
                    duration: Motion.of(
                      context,
                      const Duration(milliseconds: 420),
                    ),
                    curve: Curves.easeOutCubic,
                    builder: (_, share, _) => FilledBar(
                      share: share,
                      color: mark.withValues(
                        // What one didn't choose is a little quieter.
                        alpha: mark.a * (on || won ? 1 : .6),
                      ),
                      behind: soft,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Who chose what, who hasn't yet, and how it goes while it's open.
Future<void> showPollVotes(
  BuildContext context, {
  required String question,
  required ChatPoll Function() poll,
  required int me,
  Listenable? changes,
  List<ChatPerson> people = const [],
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (context) => ListenableBuilder(
    listenable: changes ?? const AlwaysStoppedAnimation<double>(0),
    builder: (context, _) {
      final now = poll();
      final voters = now.voters;
      final voted = {for (final o in now.options) ...o.userIds};
      final waiting = [
        for (final p in people)
          if (p.active && !voted.contains(p.id)) (p.id, p.name),
        if (!voted.contains(me)) (me, 'You'),
      ];
      final muted = Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: context.clarity.textMuted);
      Widget rows(List<(int, String)> who) => AppRows(
        children: [
          for (final (id, name) in who)
            AppListRow(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              leading: PersonFace(name, size: 30),
              title: id == me ? 'You' : name,
            ),
        ],
      );
      return AppWindow(
        key: const ValueKey('poll-votes-window'),
        title: question,
        typed: true,
        width: WindowWidth.small,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, o) in now.options.indexed) ...[
              if (i > 0) const SizedBox(height: Dt.s20),
              Row(
                children: [
                  Expanded(
                    child: GroupHeading(
                      o.text,
                      typed: true,
                      count: o.userIds.length,
                    ),
                  ),
                  if (voters > 0) ...[
                    const SizedBox(width: Dt.s8),
                    Text(
                      '${(o.userIds.length / voters * 100).round()}%',
                      style: muted == null ? null : Dt.tab(muted),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: Dt.s8),
              if (o.userIds.isEmpty)
                TrText('Nobody chose this.', style: muted)
              else
                rows([
                  for (final (n, id) in o.userIds.indexed) (id, o.names[n]),
                ]),
            ],
            if (waiting.isNotEmpty && !now.over(DateTime.now())) ...[
              const SizedBox(height: Dt.s20),
              GroupHeading('Not voted yet', count: waiting.length),
              const SizedBox(height: Dt.s8),
              rows(waiting),
            ],
          ],
        ),
      );
    },
  ),
);

/// Asks for one more answer to [question], and does [send] with it.
Future<void> showAddAnswer(
  BuildContext context, {
  required String question,
  required Future<void> Function(String text) send,
  required String Function(Object e) describe,
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (_) =>
      _AddAnswer(question: question, send: send, describe: describe),
);

class _AddAnswer extends StatefulWidget {
  const _AddAnswer({
    required this.question,
    required this.send,
    required this.describe,
  });

  final String question;
  final Future<void> Function(String text) send;
  final String Function(Object e) describe;

  @override
  State<_AddAnswer> createState() => _AddAnswerState();
}

class _AddAnswerState extends State<_AddAnswer> {
  final _text = TextEditingController();
  bool _sending = false;
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final text = _text.text.trim();
    final wrong = text.isEmpty
        ? 'Write the answer.'
        : text.length > 100
        ? 'An answer takes 100 letters at most.'
        : null;
    setState(() {
      _problem = wrong;
      _sending = wrong == null;
    });
    if (wrong != null) return;
    try {
      await widget.send(text);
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
    key: const ValueKey('poll-add-window'),
    title: 'Add an answer',
    width: WindowWidth.small,
    main: AppButton(
      'Add',
      key: const ValueKey('poll-add-send'),
      kind: ButtonKind.main,
      working: _sending,
      onPressed: _send,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.question,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: context.clarity.textSecondary),
        ),
        const SizedBox(height: Dt.s12),
        AppTextField(
          'Answer',
          key: const ValueKey('poll-add-text'),
          controller: _text,
          error: _problem,
          autofocus: true,
          onSubmitted: (_) => _send(),
        ),
      ],
    ),
  );
}

/// A poll that was made.
typedef NewPoll = ({
  String question,
  List<String> options,
  bool many,
  DateTime? ends,
  bool hidden,
  bool open,
});

/// Asks for a new poll's question and answers, and does [send] with them
/// (it throws what [describe] puts in words).
Future<void> showPollMaker(
  BuildContext context, {
  required Future<void> Function(NewPoll poll) send,
  required String Function(Object e) describe,
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  builder: (_) => _PollMaker(send: send, describe: describe),
);

class _PollMaker extends StatefulWidget {
  const _PollMaker({required this.send, required this.describe});

  final Future<void> Function(NewPoll poll) send;
  final String Function(Object e) describe;

  @override
  State<_PollMaker> createState() => _PollMakerState();
}

class _PollMakerState extends State<_PollMaker> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  bool _many = false;
  bool _hidden = false;
  bool _open = false;
  DateTime? _ends;
  bool _sending = false;
  String? _noQuestion;
  String? _problem;

  /// What's wrong with an answer, by its place.
  var _wrong = const <int, String>{};

  @override
  void initState() {
    super.initState();
    for (final o in _options) {
      o.addListener(_grow);
    }
  }

  /// There's always room for one more answer.
  void _grow() {
    if (_options.length >= ChatPoll.most || _options.last.text.trim().isEmpty) {
      return setState(() {});
    }
    setState(() => _options.add(TextEditingController()..addListener(_grow)));
  }

  /// Puts ready answers in.
  void _put(List<String> answers) {
    for (final (i, a) in answers.indexed) {
      _options[i].text = tr(a);
    }
  }

  Future<void> _when() async {
    final now = DateTime.now();
    final at = await pickTimeAhead(
      context,
      title: 'When does it end?',
      times: sendTimes(now),
    );
    if (at != null && mounted) setState(() => _ends = at);
  }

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
      _problem = _ends != null && !_ends!.isAfter(DateTime.now())
          ? 'Pick an end that’s still to come.'
          : null;
    });
    if (_noQuestion != null || _problem != null || wrong.isNotEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.send((
        question: question,
        options: options,
        many: _many,
        ends: _ends,
        hidden: _hidden,
        open: _open,
      ));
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
        if (_options.every((o) => o.text.trim().isEmpty)) ...[
          const SizedBox(height: Dt.s8),
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              AppButton(
                'Yes or no',
                key: const ValueKey('poll-yes-no'),
                size: ButtonSize.small,
                onPressed: () => _put(const ['Yes', 'No']),
              ),
              AppButton(
                'Monday to Friday',
                key: const ValueKey('poll-days'),
                size: ButtonSize.small,
                onPressed: () => _put(const [
                  'Monday',
                  'Tuesday',
                  'Wednesday',
                  'Thursday',
                  'Friday',
                ]),
              ),
            ],
          ),
        ],
        const SizedBox(height: Dt.s16),
        TickLine(
          'More than one answer can be chosen',
          key: const ValueKey('poll-many'),
          on: _many,
          onChanged: (on) => setState(() => _many = on),
        ),
        TickLine(
          'Others can add answers',
          key: const ValueKey('poll-open'),
          on: _open,
          onChanged: (on) => setState(() => _open = on),
        ),
        TickLine(
          'Keep votes secret',
          key: const ValueKey('poll-hidden'),
          on: _hidden,
          onChanged: (on) => setState(() => _hidden = on),
        ),
        const SizedBox(height: Dt.s8),
        Row(
          children: [
            Icon(
              AppIcons.time,
              size: context.sizes.icon,
              color: context.clarity.textSecondary,
            ),
            const SizedBox(width: Dt.s8),
            Expanded(
              child: Text(
                _ends == null
                    ? tr('Open until you end it')
                    : 'Ends ${timeWords(_ends!)}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (_ends != null)
              AppButton(
                'Remove',
                key: const ValueKey('poll-end-off'),
                kind: ButtonKind.quiet,
                size: ButtonSize.small,
                onPressed: () => setState(() => _ends = null),
              ),
            AppButton(
              _ends == null ? 'Set an end' : 'Change',
              key: const ValueKey('poll-end'),
              kind: ButtonKind.quiet,
              size: ButtonSize.small,
              onPressed: _when,
            ),
          ],
        ),
        if (_problem case final problem?) ...[
          const SizedBox(height: Dt.s12),
          AppNote(title: problem, tone: Tone.red),
        ],
        const SizedBox(height: Dt.s12),
        TrText(
          _hidden
              ? 'Everyone sees how many chose each answer, but nobody is told '
                    'who. Not even you.'
              : 'Everyone in the chat sees who chose what.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: context.clarity.textMuted),
        ),
      ],
    ),
  );
}
