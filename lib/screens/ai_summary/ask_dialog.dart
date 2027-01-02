import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/ai_summary_service.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/parts/messages.dart';
import '../../widgets/parts/fields.dart';
import '../../models/dates.dart';

/// AI summary › Ask (admins and managers): a question about the figures
/// (today, this and last week, month and year, per person), answered by
/// Gemini on the server. People reach Gemini only as codes; their names
/// are put back in the answer by the database.
/// The page shows the button only to admins and managers, once the server
/// says asking is switched on.
class AiAskButton extends StatelessWidget {
  const AiAskButton({super.key});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      key: const ValueKey('ai-ask-open'),
      onPressed: () => showAppDialog<void>(
        page: true,
        context: context,
        builder: (_) => const AiAskDialog(),
      ),
      icon: const Icon(Icons.question_answer_outlined, size: 18),
      label: const Text('Ask about the data'),
    );
  }
}

/// Questions to start from (tap one to put it in the box).
const askSuggestions = [
  'Who saw the most new clients this month?',
  'How do this month’s clients compare with last month’s?',
  'Who has the most open applications waiting for a COE?',
  'How many offers and COEs came in this year?',
];

class AiAskDialog extends ConsumerStatefulWidget {
  const AiAskDialog({super.key});

  @override
  ConsumerState<AiAskDialog> createState() => _AiAskDialogState();
}

class _AiAskDialogState extends ConsumerState<AiAskDialog> {
  final _question = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _question.text.trim();
    if (text.length < 5) {
      setState(() => _error = 'Write a question of 5 to 300 characters.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(aiSummaryServiceProvider).ask(text);
      if (!mounted) return;
      _question.clear();
      ref.invalidate(aiAskProvider);
    } catch (error) {
      if (mounted) setState(() => _error = askError(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final state = ref.watch(aiAskProvider);
    final data = state.value;
    final questions = (data?['questions'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final pending = questions.any(
      (q) => const {'queued', 'running'}.contains(q['status']),
    );
    final used = (data?['used_today'] as num?)?.toInt() ?? 0;
    final limit = (data?['limit'] as num?)?.toInt() ?? 20;
    final left = (limit - used).clamp(0, limit);
    final when = Dates.dayMonthTime;
    final canSend = !_sending && !pending && left > 0;

    return AppDialog(
      title: const Text('Ask about the data'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          key: const ValueKey('ai-ask-list'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Answers come from the figures: clients per person for '
                'this and last week, month and year; applications, offers '
                'and COEs; Tasks; Students; and revenue for '
                'admins and directors. Gemini sees people only as codes, '
                'never their names.',
                style: muted,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (i, s) in askSuggestions.indexed)
                    ActionChip(
                      key: ValueKey('ai-ask-suggestion-$i'),
                      label: Text(s),
                      visualDensity: VisualDensity.compact,
                      onPressed: canSend
                          ? () => setState(() {
                              _question.text = s;
                              _error = null;
                            })
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              AppField(
                'Your question',
                child: TextField(
                  key: const ValueKey('ai-ask-question'),
                  controller: _question,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 3,
                  enabled: canSend,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => canSend ? _send() : null,
                  decoration: InputDecoration(
                    hintText: 'e.g. Who saw the most clients last week?',
                    errorText: _error,
                    helperText: left == 0
                        ? 'You’ve asked $limit questions today.'
                        : '$left of $limit questions left today',
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  key: const ValueKey('ai-ask-send'),
                  onPressed: canSend ? _send : null,
                  icon: _sending || pending
                      ? const LogoLoading()
                      : const Icon(Icons.send_outlined, size: 18),
                  label: Text(pending ? 'Answering…' : 'Ask'),
                ),
              ),
              if (state.hasError && data == null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Couldn’t load your questions.',
                        style: muted,
                      ),
                    ),
                    TryAgainButton(
                      () => ref.refresh(aiAskProvider.future),
                      kind: ButtonKind.quiet,
                    ),
                  ],
                ),
              ],
              if (questions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Your recent questions',
                  style: theme.textTheme.titleSmall,
                ),
              ],
              for (final (i, q) in questions.indexed)
                _QuestionTile(
                  key: ValueKey('ai-ask-item-$i'),
                  question: q,
                  asked: DateTime.tryParse('${q['asked_at']}')?.toLocal(),
                  format: when,
                ),
            ],
          ),
        ),
      ),
      actions: [
        DismissButton('Close', onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

class _QuestionTile extends StatelessWidget {
  const _QuestionTile({
    super.key,
    required this.question,
    required this.asked,
    required this.format,
  });

  final Map question;
  final DateTime? asked;
  final DateFormat format;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final status = question['status'];
    final answer = question['answer'];
    final basis = answer is Map
        ? (answer['basis'] as List? ?? const []).whereType<String>().toList()
        : const <String>[];
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '${question['question'] ?? ''}',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (asked != null) ...[
                const SizedBox(width: 8),
                Text(format.format(asked!), style: muted),
              ],
            ],
          ),
          const SizedBox(height: 6),
          switch (status) {
            'ready' when answer is Map => SelectableText(
              '${answer['answer'] ?? ''}',
            ),
            'queued' || 'running' => Text('Answering…', style: muted),
            _ => Text(
              '${question['error_message'] ?? 'No answer could be made.'}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          },
          if (status == 'ready' && basis.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('Based on: ${basis.join(', ')}', style: muted),
          ],
        ],
      ),
    );
  }
}
