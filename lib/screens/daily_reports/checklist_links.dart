import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../state/app_state.dart';
import '../../widgets/motion.dart';
import '../revenue/payment_links.dart' show paymentLabel, pickPayment;
import 'student_refs_field.dart';

/// What a checklist needs to link students and payments to its steps.
class ChecklistLinks {
  const ChecklistLinks({
    required this.pickStudent,
    this.pickPayment,
    this.paymentName,
    this.reference = '',
  });

  /// A student's name (from Student tracker or Applications, or typed).
  final Future<String?> Function(BuildContext context) pickStudent;

  /// A payment's id; null: this person doesn't see transactions.
  final Future<int?> Function(BuildContext context, Set<int> chosen)?
  pickPayment;

  /// How a payment reads ("KSh 1,500 · 12 Mar · Mary W"); null for those
  /// who don't see transactions, or when it isn't on this device.
  final String? Function(int id)? paymentName;

  /// The task's students, to start a payment search with.
  final String reference;

  bool get seesPayments => pickPayment != null;
}

/// The links for a checklist, for whoever is signed in here.
ChecklistLinks checklistLinks(WidgetRef ref, {String reference = ''}) {
  final sees = ref.read(seesTransactionsProvider);
  return ChecklistLinks(
    reference: reference,
    pickStudent: (context) => showAppDialog<String>(
      page: true,
      context: context,
      builder: (_) => const _PickStudentDialog(),
    ),
    pickPayment: !sees
        ? null
        : (context, chosen) async => (await pickPayment(
            context,
            chosen: chosen,
            reference: reference,
          ))?.id,
    paymentName: !sees
        ? null
        : (id) => switch (ref.read(revenueRepositoryProvider).entry(id)) {
            final e? => paymentLabel(e, ref.read(currencyProvider)),
            null => null,
          },
  );
}

/// A student for a step: type part of a name; pick a match, or press
/// Enter for the name as typed.
class _PickStudentDialog extends ConsumerStatefulWidget {
  const _PickStudentDialog();

  @override
  ConsumerState<_PickStudentDialog> createState() => _PickStudentDialogState();
}

class _PickStudentDialogState extends ConsumerState<_PickStudentDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done(String name) {
    final n = name.trim();
    if (n.isNotEmpty) Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final choices = ref.watch(studentChoicesProvider);
    final found = matchStudents(choices, _text.text, limit: 8);
    return AlertDialog(
      title: const Text('Add a student to this step'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('step-student-field'),
              controller: _text,
              autofocus: true,
              maxLength: 90,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                final typed = _text.text.trim().toLowerCase();
                final exact = found
                    .where((f) => f.name.toLowerCase() == typed)
                    .firstOrNull;
                _done(
                  exact?.name ??
                      (found.isNotEmpty ? found.first.name : _text.text),
                );
              },
              decoration: const InputDecoration(
                isDense: true,
                counterText: '',
                prefixIcon: Icon(Icons.person_search_outlined, size: 18),
                hintText: 'Type a student’s name',
              ),
            ),
            if (found.isNotEmpty) ...[
              const SizedBox(height: 6),
              for (final f in found)
                ListTile(
                  key: ValueKey('step-student-option-${f.name}'),
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Dt.rSm),
                  ),
                  leading: Icon(
                    f.tracker ? AppTab.students.icon : AppTab.applications.icon,
                    size: 18,
                    color: c.textSecondary,
                  ),
                  title: Text(f.name),
                  trailing: Text(
                    f.tracker ? 'Student tracker' : 'Applications',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                  onTap: () => _done(f.name),
                ),
            ] else if (_text.text.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Not on Student tracker or Applications: press Enter to '
                  'add it as typed.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('step-student-add'),
          onPressed: _text.text.trim().isEmpty ? null : () => _done(_text.text),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
