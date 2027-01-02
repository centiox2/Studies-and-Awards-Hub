import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../design/navy_panel.dart';
import '../../services/client_file.dart';
import '../../widgets/motion.dart';

String _day(DateTime d) =>
    DateFormat(d.year == DateTime.now().year ? 'd MMM' : 'd MMM yy').format(d);

/// How far a client is, from enquiry to departure, on the office's navy. A
/// press shows every step with its day and the table that says so.
class ClientPathCard extends StatefulWidget {
  const ClientPathCard(this.path, {super.key, this.contact = ''});

  final ClientPath path;

  /// Who looks after them.
  final String contact;

  @override
  State<ClientPathCard> createState() => _ClientPathCardState();
}

class _ClientPathCardState extends State<ClientPathCard> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final look = NavyPanel.of(context);
    final letters = Theme.of(context).textTheme;
    final p = widget.path;
    final next = p.next;
    final quiet = letters.bodySmall?.copyWith(color: look.muted);
    final earlier = p.attempts.length > 1
        ? p.attempts[p.attempts.length - 2]
        : null;
    final lodged = earlier?.steps
        .where((s) => s.step == ClientStep.lodged)
        .firstOrNull
        ?.on;
    final differ = [
      for (final a in p.attempts)
        for (final s in a.steps)
          if (s.differs) s.step.label,
    ].toSet();
    final facts = [
      if (p.country.isNotEmpty) p.country,
      if (p.others.isNotEmpty) 'also ${p.others.join(', ')}',
      if (widget.contact.isNotEmpty) 'looked after by ${widget.contact}',
    ].join(' · ');
    return Material(
      key: const ValueKey('client-path'),
      color: look.bg,
      borderRadius: BorderRadius.circular(Dt.rLg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('client-path-more'),
        onTap: () => setState(() => _all = !_all),
        child: Padding(
          padding: const EdgeInsets.all(Dt.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.headline,
                          style: letters.titleMedium?.copyWith(
                            color: look.text,
                          ),
                        ),
                        if (facts.isNotEmpty) ...[
                          const SizedBox(height: Dt.s2),
                          Text(facts, style: quiet),
                        ],
                      ],
                    ),
                  ),
                  if (p.besideWord.isNotEmpty) ...[
                    const SizedBox(width: Dt.s12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Dt.s8,
                        vertical: Dt.s2,
                      ),
                      decoration: BoxDecoration(
                        color: look.soft,
                        borderRadius: BorderRadius.circular(Dt.rTag),
                      ),
                      child: Text(
                        p.besideWord,
                        style: letters.labelMedium?.copyWith(color: look.text),
                      ),
                    ),
                  ],
                  const SizedBox(width: Dt.s8),
                  AnimatedRotation(
                    turns: _all ? 0.5 : 0,
                    duration: Motion.of(context, Motion.fast),
                    child: Icon(
                      Icons.expand_more,
                      size: 20,
                      color: look.muted,
                      semanticLabel: _all ? 'Show less' : 'Show every step',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dt.s16),
              LayoutBuilder(
                builder: (context, box) {
                  final room =
                      box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
                  // A second attempt has three steps: those fit anywhere.
                  return room / p.now.steps.length >= 62
                      ? _Steps(p.now)
                      : _Bar(p.now);
                },
              ),
              if (next != null) ...[
                const SizedBox(height: Dt.s12),
                Text(
                  'Next: ${next.step.label}',
                  style: letters.bodyMedium?.copyWith(color: look.text),
                ),
              ],
              if (earlier != null) ...[
                const SizedBox(height: Dt.s8),
                Text(
                  'Refused before${lodged == null ? '' : ', lodged ${_day(lodged)}'}',
                  style: quiet,
                ),
              ],
              if (differ.isNotEmpty && !_all) ...[
                const SizedBox(height: Dt.s8),
                Text(
                  'The tables have different days for ${differ.join(', ')}',
                  style: quiet,
                ),
              ],
              SmoothSize(
                child: !_all
                    ? const SizedBox(width: double.infinity)
                    : Column(
                        key: const ValueKey('client-path-all'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, a) in p.attempts.indexed) ...[
                            const SizedBox(height: Dt.s12),
                            if (p.attempts.length > 1)
                              Padding(
                                padding: const EdgeInsets.only(bottom: Dt.s4),
                                child: Text(
                                  i == 0 ? 'First attempt' : 'Attempt ${i + 1}',
                                  style: letters.labelMedium?.copyWith(
                                    color: look.gold,
                                  ),
                                ),
                              ),
                            for (final s in a.steps)
                              if (s.state == StepState.done)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: Dt.s4,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          s.step == ClientStep.decision &&
                                                  a.refused
                                              ? 'Visa refused'
                                              : s.step == ClientStep.decision &&
                                                    a.granted
                                              ? 'Visa granted'
                                              : s.step.label,
                                          style: letters.bodyMedium?.copyWith(
                                            color: look.text,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: Dt.s12),
                                      Expanded(
                                        flex: 3,
                                        child: Text(
                                          s.from.isEmpty
                                              ? 'No day in the tables'
                                              : [
                                                  for (final (table, on)
                                                      in s.from)
                                                    '${_day(on)} · $table',
                                                ].join('\n'),
                                          style: quiet,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A mark for each step, with its name and day.
class _Steps extends StatelessWidget {
  const _Steps(this.attempt);

  final ClientAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final look = NavyPanel.of(context);
    final letters = Theme.of(context).textTheme;
    final steps = attempt.steps;
    Widget line(bool on) => Expanded(
      child: ColoredBox(
        color: on ? look.gold : look.soft,
        child: const SizedBox(height: 2),
      ),
    );
    const none = Expanded(child: SizedBox(height: 2));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, s) in steps.indexed)
          Expanded(
            child: Semantics(
              label: switch (s.state) {
                StepState.done => 'done',
                StepState.now => 'next',
                StepState.next => 'later',
              },
              child: Column(
                children: [
                  Row(
                    children: [
                      if (i == 0) none else line(s.state == StepState.done),
                      _Mark(s, refused: attempt.refused),
                      if (i == steps.length - 1)
                        none
                      else
                        line(steps[i + 1].state == StepState.done),
                    ],
                  ),
                  const SizedBox(height: Dt.s6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(
                      s.step.label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: letters.labelSmall?.copyWith(
                        color: s.state == StepState.next
                            ? look.muted
                            : look.text,
                      ),
                    ),
                  ),
                  if (s.state == StepState.done && s.on != null)
                    Text(
                      _day(s.on!),
                      textAlign: TextAlign.center,
                      style: Dt.tab(letters.labelSmall!).copyWith(
                        color: look.muted,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark(this.s, {required this.refused});

  final PathStep s;
  final bool refused;

  @override
  Widget build(BuildContext context) {
    final look = NavyPanel.of(context);
    final done = s.state == StepState.done;
    final bad = done && refused && s.step == ClientStep.decision;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bad
            ? look.text
            : done
            ? look.gold
            : look.bg,
        border: Border.all(
          color: bad
              ? look.text
              : s.state == StepState.next
              ? look.soft
              : look.gold,
          width: 2,
        ),
      ),
      child: done
          ? Icon(bad ? Icons.close : Icons.check, size: 14, color: Dt.brandNavy)
          : null,
    );
  }
}

/// Where there's no room for names: a piece for each step.
class _Bar extends StatelessWidget {
  const _Bar(this.attempt);

  final ClientAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final look = NavyPanel.of(context);
    final done = attempt.steps.where((s) => s.state == StepState.done).length;
    return Semantics(
      label: '$done of ${attempt.steps.length} steps done',
      child: Row(
        children: [
          for (final (i, s) in attempt.steps.indexed) ...[
            if (i > 0) const SizedBox(width: Dt.s4),
            Expanded(
              child: Container(
                height: 6,
                decoration: BoxDecoration(
                  color: s.state == StepState.done ? look.gold : look.soft,
                  border: s.state == StepState.now
                      ? Border.all(color: look.gold)
                      : null,
                  borderRadius: BorderRadius.circular(Dt.rMark),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
