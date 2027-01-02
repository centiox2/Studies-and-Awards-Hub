import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/student_documents.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';
import '../../models/dates.dart';

final _day = Dates.dayMonthYear;

/// The pill's tone for how soon a document expires.
PillTone expiryTone(ExpiryLevel l) => switch (l) {
  ExpiryLevel.expired || ExpiryLevel.today => PillTone.negative,
  ExpiryLevel.week || ExpiryLevel.soon => PillTone.warning,
  ExpiryLevel.later => PillTone.neutral,
};

/// "Documents & expiry" on a client's record: their passport, visa, offer
/// letter, COE (or others) and when each expires. Their contact person is
/// reminded 30, 14 and 7 days before, and on the day.
class StudentDocumentsSection extends ConsumerWidget {
  const StudentDocumentsSection({
    super.key,
    required this.rec,
    required this.name,
    required this.docs,
    required this.onChanged,
    required this.onRetry,
    this.error,
  });

  final String rec;
  final String name;

  /// Null while they're read.
  final List<StudentDocument>? docs;
  final String? error;
  final ValueChanged<List<StudentDocument>> onChanged;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final today = midnightOf(DateTime.now());
    final list = docs;
    // Read only when an admin took client documents away from them.
    final may = ref.watch(mayDoProvider(ActionRight.studentDocs));

    Future<void> edit([StudentDocument? d]) async {
      final saved = await showStudentDocumentEditor(
        context,
        rec: rec,
        name: name,
        doc: d,
      );
      if (saved != null) onChanged(saved);
    }

    final soon = list?.where((d) => d.level(today) != ExpiryLevel.later).length;
    return Column(
      key: const ValueKey('student-documents'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TrText(
                      'Documents & expiry',
                      style: theme.textTheme.titleSmall,
                    ),
                    if (soon != null && soon > 0)
                      StatusPill('$soon to renew', tone: PillTone.warning),
                  ],
                ),
              ),
              if (list != null && error == null && may)
                TextButton.icon(
                  key: const ValueKey('student-document-add'),
                  onPressed: edit,
                  icon: const Icon(Icons.add, size: 16),
                  label: const TrText('Add'),
                ),
            ],
          ),
        ),
        if (error != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  error!,
                  key: const ValueKey('student-documents-error'),
                  style: muted,
                ),
              ),
              TextButton(onPressed: onRetry, child: const TrText('Try again')),
            ],
          )
        else if (list == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Skeleton(lines: 2),
          )
        else if (list.isEmpty)
          Text(
            may
                ? 'No expiry dates yet. Add their passport, visa, offer letter '
                      'or COE: their contact person is reminded 30, 14 and 7 '
                      'days before, and on the day.'
                : 'No expiry dates yet.',
            key: const ValueKey('student-documents-empty'),
            style: muted,
          )
        else
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: c.borderSubtle),
              borderRadius: BorderRadius.circular(Dt.rMd),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, d) in list.indexed) ...[
                  if (i > 0) Divider(height: 1, color: c.borderSubtle),
                  _DocumentRow(
                    doc: d,
                    today: today,
                    onTap: may ? () => edit(d) : null,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({
    required this.doc,
    required this.today,
    required this.onTap,
  });

  final StudentDocument doc;
  final DateTime today;

  /// Null: read only.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final level = doc.level(today);
    final tone = expiryTone(level);
    final (tint, fg) = switch (tone) {
      PillTone.negative => (c.negativeFg.withValues(alpha: 0.12), c.negativeFg),
      PillTone.warning => (c.warningBg, c.warningFg),
      _ => (c.neutralBg, c.textSecondary),
    };
    return InkWell(
      key: ValueKey('student-document-${doc.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: tint,
                borderRadius: BorderRadius.circular(Dt.rSm),
              ),
              child: Icon(doc.kind.icon, size: 17, color: fg),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    doc.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    [
                      _day.format(doc.expiresOn),
                      if (doc.note.isNotEmpty) doc.note,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            StatusPill(doc.when(today), tone: tone),
          ],
        ),
      ),
    );
  }
}

/// Adds a document for the client ([doc] null) or changes or removes one.
/// Returns the client's documents as saved, or null when nothing changed.
Future<List<StudentDocument>?> showStudentDocumentEditor(
  BuildContext context, {
  required String rec,
  required String name,
  StudentDocument? doc,
}) => showAppDialog<List<StudentDocument>>(
  page: true,
  context: context,
  builder: (_) => _DocumentEditor(rec: rec, name: name, doc: doc),
);

class _DocumentEditor extends ConsumerStatefulWidget {
  const _DocumentEditor({required this.rec, required this.name, this.doc});

  final String rec;
  final String name;
  final StudentDocument? doc;

  @override
  ConsumerState<_DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends ConsumerState<_DocumentEditor> {
  late DocKind _kind = widget.doc?.kind ?? DocKind.passport;
  late final _label = TextEditingController(text: widget.doc?.label ?? '');
  late final _note = TextEditingController(text: widget.doc?.note ?? '');
  late DateTime? _expires = widget.doc?.expiresOn;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final now = midnightOf(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _expires ?? now.add(const Duration(days: 180)),
      // The days the online database accepts (an old document's date
      // stays in range, so the picker opens on it).
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      helpText: 'Expires on',
    );
    if (picked != null && mounted) setState(() => _expires = picked);
  }

  Future<void> _save() async {
    if (_kind == DocKind.other && _label.text.trim().isEmpty) {
      setState(() => _error = 'Give the document a name.');
      return;
    }
    final expires = _expires;
    if (expires == null) {
      setState(() => _error = 'Choose the day it expires.');
      return;
    }
    await _run(
      () => ref
          .read(studentDocumentsProvider)
          .save(
            widget.rec,
            id: widget.doc?.id,
            kind: _kind,
            label: _label.text,
            expiresOn: expires,
            note: _note.text,
          ),
    );
  }

  Future<void> _delete() async {
    final d = widget.doc;
    if (d == null) return;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('student-document-delete-confirm'),
        title: Text('Remove ${d.name}?'),
        content: Text(
          'Its expiry date and reminders for ${widget.name} are removed. '
          'Nothing changes in Airtable or Drive.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(context, false),
          ),
          FilledButton(
            key: const ValueKey('student-document-delete-go'),
            onPressed: () => Navigator.pop(context, true),
            child: const TrText('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => ref.read(studentDocumentsProvider).delete(d.id));
  }

  Future<void> _run(Future<List<StudentDocument>> Function() job) async {
    final expiring = ref.read(expiringDocumentsProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final docs = await job();
      // "Expiring soon" on the page follows.
      expiring.refresh().ignore();
      if (mounted) Navigator.pop(context, docs);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeDocumentError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final editing = widget.doc != null;
    return AppDialog(
      key: const ValueKey('student-document-editor'),
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      title: Text(editing ? 'Edit ${widget.doc!.name}' : 'Add a document'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'For ${widget.name}. Kept in the app: Airtable has no expiry '
                'dates.',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final k in DocKind.values)
                    ChoiceChip(
                      key: ValueKey('student-document-kind-${k.code}'),
                      avatar: Icon(k.icon, size: 16),
                      label: Text(k.label),
                      selected: _kind == k,
                      showCheckmark: false,
                      selectedColor: c.accentSoft,
                      side: BorderSide(color: _kind == k ? c.accent : c.border),
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _kind = k),
                    ),
                ],
              ),
              SmoothSize(
                duration: Motion.fast,
                alignment: Alignment.topCenter,
                child: _kind == DocKind.other
                    ? Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: AppField(
                          'Document',
                          child: TextField(
                            key: const ValueKey('student-document-label'),
                            controller: _label,
                            enabled: !_busy,
                            maxLength: 60,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: const InputDecoration(
                              hintText: 'Police clearance, medical report…',
                              isDense: true,
                              counterText: '',
                            ),
                          ),
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                key: const ValueKey('student-document-day'),
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  foregroundColor: _expires == null ? c.textMuted : c.text,
                  side: BorderSide(color: c.border),
                ),
                onPressed: _busy ? null : _pickDay,
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(
                  _expires == null
                      ? 'Expires on…'
                      : 'Expires ${Dates.longDayYear.format(_expires!)}',
                ),
              ),
              const SizedBox(height: 14),
              AppField(
                'Note',
                optional: true,
                child: TextField(
                  key: const ValueKey('student-document-note'),
                  controller: _note,
                  enabled: !_busy,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Renewal booked, number ends 4821…',
                    isDense: true,
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(
                  _error!,
                  key: const ValueKey('student-document-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (editing)
          TextButton(
            key: const ValueKey('student-document-delete'),
            style: TextButton.styleFrom(foregroundColor: c.negativeFg),
            onPressed: _busy ? null : _delete,
            child: const TrText('Remove'),
          ),
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton(
          key: const ValueKey('student-document-save'),
          onPressed: _busy ? null : _save,
          child: WorkingWords(_busy, Text(editing ? 'Save' : 'Add')),
        ),
      ],
    );
  }
}
