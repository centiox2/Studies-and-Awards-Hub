import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/daily_reports_service.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import 'report_style.dart';
import 'report_ui.dart';
import 'week_view.dart' show clockText;
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/search_field.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';

/// Task templates: pick one to fill in the task form ("Use a template"),
/// keep a filled form as one ("Save as template"), and rename, change,
/// share or delete them (Manage).

/// One line about what a template fills in: "Follow up · 3 steps · Due in
/// 2 days at 10:00".
String templateSummary(TemplateBody b) => [
  if (b.title.trim().isNotEmpty) b.title.trim(),
  if (b.checklist.isNotEmpty)
    '${b.checklist.length} step${b.checklist.length == 1 ? '' : 's'}',
  if (b.dueText.isNotEmpty) b.dueText,
  if (b.repeat != null) b.repeat!.label,
].join(' · ');

/// Opens the template list; the one picked comes back (null: closed).
Future<TaskTemplate?> showTemplatePicker(
  BuildContext context, {
  required ReportsMeta meta,
}) => showAppDialog<TaskTemplate>(
  page: true,
  context: context,
  builder: (_) => ReportTheme(child: _TemplatePicker(meta: meta)),
);

/// Saves [body] as a new template: asks for its name and who sees it.
/// The saved template comes back (null: cancelled).
Future<TaskTemplate?> showSaveTemplate(
  BuildContext context, {
  required ReportsMeta meta,
  required TemplateBody body,
}) => showAppDialog<TaskTemplate>(
  page: true,
  context: context,
  builder: (_) => ReportTheme(
    child: TemplateEditor(meta: meta, body: body),
  ),
);

class _TemplatePicker extends ConsumerStatefulWidget {
  const _TemplatePicker({required this.meta});

  final ReportsMeta meta;

  @override
  ConsumerState<_TemplatePicker> createState() => _TemplatePickerState();
}

class _TemplatePickerState extends ConsumerState<_TemplatePicker> {
  final _search = TextEditingController();
  TemplateList? _list;
  String? _error;

  /// Managing them (each with Edit and Delete) rather than picking one.
  bool _manage = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await ref.read(dailyReportsProvider).templates();
      if (mounted) {
        setState(() {
          _list = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    }
  }

  bool _matches(TaskTemplate t) {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return t.name.toLowerCase().contains(q) ||
        t.body.title.toLowerCase().contains(q) ||
        t.ownerName.toLowerCase().contains(q);
  }

  Future<void> _edit(TaskTemplate t) async {
    final saved = await showAppDialog<TaskTemplate>(
      page: true,
      context: context,
      builder: (_) => ReportTheme(
        child: TemplateEditor(
          meta: widget.meta,
          body: t.body,
          existing: t,
          canShare: _list?.canShare ?? false,
          admin: _list?.admin ?? false,
        ),
      ),
    );
    if (saved != null) await _load();
  }

  Future<void> _delete(TaskTemplate t) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (context) => ReportTheme(
        child: AppDialog(
          title: const TrText('Delete template?'),
          content: Text(
            t.scope == TemplateScope.mine
                ? '“${t.name}” will be deleted. Tasks made from it stay.'
                : '“${t.name}” will be deleted for everyone it’s shared '
                      'with. Tasks made from it stay.',
          ),
          actions: [
            DismissButton(
              'Cancel',
              onPressed: () => Navigator.pop(context, false),
            ),
            FilledButton(
              key: const ValueKey('template-delete-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: const TrText('Delete'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(dailyReportsProvider).deleteTemplate(t.id);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = describeReportError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final list = _list;
    final groups = list == null
        ? const <(String, String, List<TaskTemplate>)>[]
        : [
            ('mine', 'Mine', list.mine.where(_matches).toList()),
            (
              'department',
              'Department',
              list.department.where(_matches).toList(),
            ),
            ('office', 'Office', list.office.where(_matches).toList()),
          ];
    final shown = [
      for (final g in groups)
        if (g.$3.isNotEmpty) g,
    ];
    final editable = list?.templates.any((t) => t.canEdit) ?? false;

    Widget body;
    if (list == null && _error == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: AppLoading(),
      );
    } else if (list == null) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            OutlinedButton(
              style: quietOutline(theme),
              onPressed: () {
                setState(() => _error = null);
                _load();
              },
              child: const TrText('Try again'),
            ),
          ],
        ),
      );
    } else if (list.templates.isEmpty) {
      body = Padding(
        key: const ValueKey('templates-empty'),
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 8),
        child: Column(
          children: [
            Icon(Icons.bookmarks_outlined, size: 32, color: c.textMuted),
            const SizedBox(height: 12),
            TrText(
              'No templates yet',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Fill in a task you give often, then press Save as template '
              'at the top of the form. It’s here next time.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
            ),
          ],
        ),
      );
    } else if (shown.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text(
          'No template matches “${_search.text.trim()}”.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: c.textMuted),
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (key, label, items) in shown) ...[
            Padding(
              key: ValueKey('templates-group-$key'),
              padding: const EdgeInsets.only(top: 14, bottom: 6, left: 4),
              child: Text('$label · ${items.length}', style: microLabel(theme)),
            ),
            for (final t in items)
              _TemplateRow(
                template: t,
                manage: _manage,
                onPick: () => Navigator.pop(context, t),
                onEdit: () => _edit(t),
                onDelete: () => _delete(t),
              ),
          ],
        ],
      );
    }

    return AppDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      titlePadding: EdgeInsets.fromLTRB(phone ? 20 : 28, 20, 14, 0),
      contentPadding: EdgeInsets.fromLTRB(
        phone ? 16 : 24,
        12,
        phone ? 16 : 24,
        18,
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              _manage ? 'Manage templates' : 'Use a template',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (editable)
            TextButton(
              key: const ValueKey('templates-manage'),
              onPressed: () => setState(() => _manage = !_manage),
              child: Text(_manage ? 'Done' : 'Manage'),
            ),
          IconButton(
            key: const ValueKey('templates-close'),
            tooltip: 'Close',
            visualDensity: VisualDensity.compact,
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (list != null && list.templates.length > 4)
              SearchField(
                key: const ValueKey('templates-search'),
                controller: _search,
                autofocus: !phone,
                onChanged: (_) => setState(() {}),
                hint: 'Search templates',
              ),
            if (_error != null && list != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const ValueKey('templates-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.negativeFg,
                  ),
                ),
              ),
            Flexible(child: SingleChildScrollView(child: body)),
          ],
        ),
      ),
    );
  }
}

class _TemplateRow extends StatelessWidget {
  const _TemplateRow({
    required this.template,
    required this.manage,
    required this.onPick,
    required this.onEdit,
    required this.onDelete,
  });

  final TaskTemplate template;
  final bool manage;
  final VoidCallback onPick;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final t = template;
    final summary = templateSummary(t.body);
    final shared = t.scope != TemplateScope.mine;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rMd),
          side: BorderSide(color: c.borderSubtle),
        ),
        child: InkWell(
          key: ValueKey('template-${t.id}'),
          borderRadius: BorderRadius.circular(Dt.rMd),
          onTap: manage ? (t.canEdit ? onEdit : null) : onPick,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.chrome,
                    borderRadius: BorderRadius.circular(Dt.rSm),
                  ),
                  child: Icon(
                    shared ? Icons.groups_2_outlined : Icons.bookmark_outline,
                    size: 18,
                    color: c.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (summary.isNotEmpty)
                        Text(
                          summary,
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
                if (shared)
                  Flexible(
                    flex: 0,
                    child: ToneTag(
                      t.mine
                          ? t.sharedWith
                          : 'By ${t.ownerName.split(' ').first}',
                      tone: t.scope == TemplateScope.office
                          ? Tone.blue
                          : Tone.purple,
                    ),
                  ),
                if (manage && t.canEdit) ...[
                  IconButton(
                    key: ValueKey('template-edit-${t.id}'),
                    tooltip: 'Edit',
                    visualDensity: VisualDensity.compact,
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                  ),
                  IconButton(
                    key: ValueKey('template-delete-${t.id}'),
                    tooltip: 'Delete',
                    visualDensity: VisualDensity.compact,
                    onPressed: onDelete,
                    icon: Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: c.negativeFg,
                    ),
                  ),
                ] else if (!manage)
                  Icon(Icons.chevron_right, size: 18, color: c.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A template's name, who sees it and what it fills in: for a new one
/// (Save as template) or one being changed ([existing]).
class TemplateEditor extends ConsumerStatefulWidget {
  const TemplateEditor({
    super.key,
    required this.meta,
    required this.body,
    this.existing,
    this.canShare,
    this.admin,
  });

  final ReportsMeta meta;
  final TemplateBody body;
  final TaskTemplate? existing;

  /// Whether sharing is offered (null: asked online when it opens).
  final bool? canShare;
  final bool? admin;

  @override
  ConsumerState<TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends ConsumerState<TemplateEditor> {
  late final _name = TextEditingController(
    text: widget.existing?.name ?? _suggestedName(widget.body.title),
  );
  late final _title = TextEditingController(text: widget.body.title);
  late final _details = TextEditingController(text: widget.body.details);
  late final _steps = TextEditingController(
    text: widget.body.checklist.join('\n'),
  );
  late TemplateScope _scope = widget.existing?.scope ?? TemplateScope.mine;
  late int? _department =
      widget.existing?.departmentId ?? widget.meta.myDepartmentId;
  late TaskUrgency _urgency = widget.body.urgency;
  late int? _dueDays = widget.body.dueDays;
  late int? _dueMinute = widget.body.dueMinute;
  late TaskRepeat? _repeat = widget.body.repeat;
  late List<int> _people = [...widget.body.people];
  late List<int> _helpers = [...widget.body.helpers];
  late bool? _canShare = widget.canShare;
  late bool _admin = widget.admin ?? false;
  bool _busy = false;
  String? _error;

  static String _suggestedName(String title) {
    final t = title.trim();
    return t.length > TaskTemplate.maxName
        ? t.substring(0, TaskTemplate.maxName).trim()
        : t;
  }

  @override
  void initState() {
    super.initState();
    if (_canShare == null) _askShare();
  }

  Future<void> _askShare() async {
    try {
      final list = await ref.read(dailyReportsProvider).templates();
      if (mounted) {
        setState(() {
          _canShare = list.canShare;
          _admin = list.admin;
        });
      }
    } catch (_) {
      // Offline: kept to oneself; saving says what's wrong.
      if (mounted) setState(() => _canShare = false);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _title, _details, _steps]) {
      c.dispose();
    }
    super.dispose();
  }

  TemplateBody get _body => TemplateBody(
    title: _title.text,
    details: _details.text,
    checklist: [
      for (final l in _steps.text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ],
    urgency: _urgency,
    people: _people,
    helpers: _helpers,
    dueDays: _dueDays,
    dueMinute: _dueMinute,
    repeat: _repeat,
  );

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    String? error;
    if (name.isEmpty) {
      error = 'Give the template a name.';
    } else if (_body.checklist.length > TemplateBody.maxSteps) {
      error = 'A checklist holds ${TemplateBody.maxSteps} steps at most.';
    } else if (_scope == TemplateScope.department && _department == null) {
      error = 'Pick the department to share it with.';
    }
    setState(() => _error = error);
    if (error != null) return;
    setState(() => _busy = true);
    try {
      final saved = await ref
          .read(dailyReportsProvider)
          .saveTemplate(
            id: widget.existing?.id,
            name: name,
            scope: _scope,
            departmentId: _scope == TemplateScope.department
                ? _department
                : null,
            body: _body,
          );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = describeReportError(e);
        });
      }
    }
  }

  Future<void> _pickTime() async {
    final m = _dueMinute ?? ActivityReport.defaultDueMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
      helpText: 'Due by',
    );
    if (picked != null && mounted) {
      setState(() => _dueMinute = picked.hour * 60 + picked.minute);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(text, style: microLabel(theme)),
    );
    final meta = widget.meta;
    final everyone = {for (final p in meta.everyone()) p.id: p.fullName};
    String nameOf(int id) =>
        id == meta.myId ? meta.myName : everyone[id] ?? meta.nameOf(id);
    final share = _canShare ?? false;
    // Shared before by someone who may no longer share: it may stay as it
    // is, or become theirs only.
    final wasShared = widget.existing?.scope ?? TemplateScope.mine;
    final scopes = share
        ? TemplateScope.values
        : [TemplateScope.mine, if (wasShared != TemplateScope.mine) wasShared];
    final departments = [
      for (final d in meta.departments)
        if (d.active || d.id == _department) d,
    ];

    Widget people(String title, List<int> ids, ValueChanged<List<int>> set) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label(title),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final id in ids)
                  InputChip(
                    key: ValueKey('template-person-$id'),
                    label: Text(nameOf(id).isEmpty ? '#$id' : nameOf(id)),
                    onDeleted: _busy
                        ? null
                        : () => set([
                            for (final x in ids)
                              if (x != id) x,
                          ]),
                    deleteButtonTooltipMessage: 'Remove',
                  ),
              ],
            ),
          ],
        );

    return AppDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      titlePadding: EdgeInsets.fromLTRB(phone ? 20 : 28, 20, 14, 0),
      contentPadding: EdgeInsets.fromLTRB(
        phone ? 20 : 28,
        8,
        phone ? 20 : 28,
        8,
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              widget.existing == null ? 'Save as template' : 'Edit template',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Close',
            visualDensity: VisualDensity.compact,
            onPressed: _busy ? null : () => Navigator.pop(context),
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ),
      scrollable: true,
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppField(
              'Template name',
              child: TextField(
                key: const ValueKey('template-name'),
                controller: _name,
                autofocus: widget.existing == null,
                enabled: !_busy,
                maxLength: TaskTemplate.maxName,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(TaskTemplate.maxName),
                ],
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'e.g. Weekly follow-up',
                  counterText: '',
                ),
                onSubmitted: (_) => _save(),
              ),
            ),
            if (scopes.length > 1) ...[
              label('Shared with'),
              SoftSegments<TemplateScope>(
                key: const ValueKey('template-scope'),
                expand: true,
                options: [
                  for (final s in scopes)
                    (s, s.label, ValueKey('template-scope-${s.name}')),
                ],
                selected: _scope,
                onChanged: (v) {
                  if (!_busy) setState(() => _scope = v);
                },
              ),
              if (_scope == TemplateScope.department && _admin)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: AppField(
                    'Department',
                    child: AppSelect<int>(
                      key: const ValueKey('template-department'),
                      value: departments.any((d) => d.id == _department)
                          ? _department
                          : null,
                      isExpanded: true,
                      decoration: const InputDecoration(isDense: true),
                      items: [
                        for (final d in departments)
                          DropdownMenuItem(value: d.id, child: Text(d.name)),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _department = v),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(switch (_scope) {
                  TemplateScope.mine => 'Only you see it.',
                  TemplateScope.department =>
                    'Everyone in that department can use it. Only you '
                        'and admins can change it.',
                  TemplateScope.office =>
                    'Everyone can use it. Only you and admins can change '
                        'it.',
                }, style: muted),
              ),
            ],
            label('Task'),
            AppField(
              'Title',
              child: TextField(
                key: const ValueKey('template-title'),
                controller: _title,
                textInputAction: TextInputAction.next,
                enabled: !_busy,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(counterText: ''),
              ),
            ),
            const SizedBox(height: 10),
            AppField(
              'Details',
              child: TextField(
                key: const ValueKey('template-details'),
                controller: _details,
                enabled: !_busy,
                minLines: 2,
                maxLines: 5,
                maxLength: 4000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  counterText: '',
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const SizedBox(height: 10),
            AppField(
              'Checklist (one step per line)',
              child: TextField(
                key: const ValueKey('template-steps'),
                controller: _steps,
                enabled: !_busy,
                minLines: 2,
                maxLines: 8,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(alignLabelWithHint: true),
              ),
            ),
            label('Urgency'),
            FilterPills<TaskUrgency>(
              keyPrefix: 'template-urgency',
              options: [for (final u in TaskUrgency.values) (u, u.label)],
              avatarOf: (u) => UrgencyIcon(u, size: 13, labelled: false),
              selected: _urgency,
              onChanged: (u) => setState(() => _urgency = u),
            ),
            label('Due'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterPill(
                  key: const ValueKey('template-due-none'),
                  label: 'No due day',
                  selected: _dueDays == null,
                  onTap: () => setState(() => _dueDays = null),
                ),
                for (final (n, text) in const [
                  (0, 'Same day'),
                  (1, 'Next day'),
                  (7, 'In a week'),
                ])
                  FilterPill(
                    key: ValueKey('template-due-$n'),
                    label: text,
                    selected: _dueDays == n,
                    onTap: () => setState(() => _dueDays = n),
                  ),
                if (_dueDays != null) ...[
                  _DaysStepper(
                    value: _dueDays!,
                    onChanged: (v) => setState(() => _dueDays = v),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('template-due-time'),
                    style: quietOutline(theme),
                    onPressed: _busy ? null : _pickTime,
                    icon: const Icon(Icons.schedule, size: 16),
                    label: Text(
                      _dueMinute == null
                          ? 'Usual time'
                          : 'By ${clockText(_dueMinute!)}',
                    ),
                  ),
                ],
              ],
            ),
            if (_dueDays != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${_body.dueText}, counted from the day it’s used.',
                  style: muted,
                ),
              ),
            label('Repeats'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in <TaskRepeat?>[null, ...TaskRepeat.values])
                  FilterPill(
                    key: ValueKey('template-repeat-${r?.code ?? 'never'}'),
                    label: r?.label ?? 'Never',
                    selected: _repeat == r,
                    onTap: () => setState(() => _repeat = r),
                  ),
              ],
            ),
            if (_people.isNotEmpty)
              people('For', _people, (v) => setState(() => _people = v)),
            if (_helpers.isNotEmpty)
              people('Helpers', _helpers, (v) => setState(() => _helpers = v)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  key: const ValueKey('template-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
      actionsPadding: EdgeInsets.fromLTRB(
        phone ? 16 : 24,
        8,
        phone ? 16 : 24,
        18,
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _busy ? null : () => Navigator.pop(context),
        ),
        FilledButton(
          key: const ValueKey('template-save-confirm'),
          style: inkButton(theme),
          onPressed: _busy ? null : _save,
          child: WorkingWords(
            _busy,
            Text(widget.existing == null ? 'Save template' : 'Save'),
          ),
        ),
      ],
    );
  }
}

/// "In 3 days", with − and +.
class _DaysStepper extends StatelessWidget {
  const _DaysStepper({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    return Container(
      key: const ValueKey('template-due-days'),
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const ValueKey('template-due-less'),
            tooltip: 'A day sooner',
            visualDensity: VisualDensity.compact,
            onPressed: value > 0 ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove, size: 16),
          ),
          Text(switch (value) {
            0 => 'Same day',
            1 => 'In 1 day',
            _ => 'In $value days',
          }, style: theme.textTheme.labelLarge),
          IconButton(
            key: const ValueKey('template-due-more'),
            tooltip: 'A day later',
            visualDensity: VisualDensity.compact,
            onPressed: value < TemplateBody.maxDueDays
                ? () => onChanged(value + 1)
                : null,
            icon: const Icon(Icons.add, size: 16),
          ),
        ],
      ),
    );
  }
}
