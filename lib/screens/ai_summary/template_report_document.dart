import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../widgets/app_layout.dart';
import '../../design/app_theme.dart';
import '../../repositories/application_repository.dart';
import '../../widgets/clarity.dart';
import '../../widgets/app_select.dart';

/// A responsive report with a persistent index when the viewport has room.
class ReportReader extends StatefulWidget {
  const ReportReader({
    super.key,
    required this.template,
    required this.reportDate,
    required this.detailed,
    required this.header,
    this.fallback,
    this.brief,
    this.highlights = const [],
  });

  /// The day in a sentence or two, and its wins, above the sections.
  final String? brief;
  final List<String> highlights;

  final Map? template;
  final String? reportDate;
  final bool detailed;
  final Widget header;
  final Widget? fallback;

  @override
  State<ReportReader> createState() => _ReportReaderState();
}

class _ReportReaderState extends State<ReportReader> {
  final _scroll = ScrollController(keepScrollOffset: false);
  Map<String, GlobalKey> _anchors = {};
  String? _active;
  String? _jumpTarget;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateIndex);
  }

  @override
  void didUpdateWidget(ReportReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detailed != widget.detailed ||
        oldWidget.reportDate != widget.reportDate) {
      _active = null;
      _jumpTarget = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double? _offset(String title) {
    final render = _anchors[title]?.currentContext?.findRenderObject();
    if (render == null || !render.attached) return null;
    return RenderAbstractViewport.maybeOf(render)
        ?.getOffsetToReveal(render, 0)
        .offset;
  }

  void _updateIndex() {
    if (_scroll.positions.length != 1 ||
        _anchors.isEmpty ||
        _jumpTarget != null) {
      return;
    }
    String? next;
    final position = _scroll.position;
    for (final title in _anchors.keys) {
      final offset = _offset(title);
      if (offset == null) continue;
      if (next == null || offset <= position.pixels + 24) next = title;
      if (position.maxScrollExtent > 0 && position.extentAfter < 2) {
        next = title;
      }
    }
    if (next != _active && mounted) setState(() => _active = next);
  }

  Future<void> _jump(String title) async {
    final offset = _offset(title);
    if (offset == null || !_scroll.hasClients) return;
    final target = (offset - 10).clamp(0.0, _scroll.position.maxScrollExtent);
    setState(() {
      _active = title;
      _jumpTarget = title;
    });
    await _scrollTo(target);
    if (mounted && _jumpTarget == title) {
      _jumpTarget = null;
      if (_scroll.hasClients && (_scroll.offset - target).abs() > 2) {
        _updateIndex();
      }
    }
  }

  Future<void> _scrollTo(double target) async {
    if (!_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      await _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 270),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final template = widget.template;
    final quick = _blocks(template?['quick']);
    final sections = widget.detailed && template != null
        ? _sections(template)
        : <String, List<Map>>{};
    _anchors = {
      for (final title in sections.keys) title: _anchors[title] ?? GlobalKey(),
    };
    final active = sections.containsKey(_active)
        ? _active
        : sections.keys.firstOrNull;

    return LayoutBuilder(
      builder: (context, viewport) {
        final scaler = MediaQuery.textScalerOf(context);
        final wide =
            viewport.maxWidth >= scaler.scale(760) &&
            viewport.maxHeight >= scaler.scale(460);
        final pad = viewport.maxWidth >= 1080 ? 36.0 : clarityHPad(context);
        final colors = context.clarity;
        final header = Padding(
          padding: EdgeInsets.fromLTRB(
            pad,
            // Phones: right under the page's large title.
            !AppLayout.sidebar(context)
                ? 4
                : viewport.maxHeight < 460
                ? 14
                : 24,
            pad,
            16,
          ),
          child: widget.header,
        );
        final cards = [
          for (final entry in sections.entries)
            Padding(
              key: _anchors[entry.key],
              padding: const EdgeInsets.only(bottom: 18),
              child: _SectionCard(title: entry.key, blocks: entry.value),
            ),
        ];
        final brief = widget.brief?.trim() ?? '';
        final document = switch (widget.fallback) {
          final fallback? => fallback,
          null when active != null => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (brief.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: _BriefCard(
                    brief: brief,
                    highlights: widget.highlights,
                  ),
                ),
              ...cards,
            ],
          ),
          null when widget.detailed => const Text(
            'No detailed sections were recorded for this date.',
          ),
          null when quick.isEmpty => const Text(
            'No quick-view figures were recorded for this date.',
          ),
          null => ClarityCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final block in quick)
                  _ReportBlock(block: _quickBlock(block), compact: true),
              ],
            ),
          ),
        };
        if (wide) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: pad),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (active != null) ...[
                            SizedBox(
                              width: 222,
                              child: _DesktopIndex(
                                titles: sections.keys,
                                active: active,
                                onSelect: _jump,
                              ),
                            ),
                            const SizedBox(width: 22),
                          ],
                          Expanded(
                            key: const ValueKey('report-reader-viewport'),
                            child: SingleChildScrollView(
                              key: const ValueKey('report-reading-column'),
                              controller: _scroll,
                              padding: const EdgeInsets.only(bottom: 16),
                              child: active == null
                                  ? Align(
                                      alignment: AlignmentDirectional.topStart,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 960,
                                        ),
                                        child: document,
                                      ),
                                    )
                                  : document,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        Widget centered(Widget child) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: child,
          ),
        );
        return CustomScrollView(
          key: const ValueKey('report-reading-column'),
          controller: _scroll,
          slivers: [
            // The header from the left edge (not centred on its width).
            SliverToBoxAdapter(
              child: centered(SizedBox(width: double.infinity, child: header)),
            ),
            if (active != null)
              PinnedHeaderSliver(
                child: ColoredBox(
                  color: colors.bg,
                  child: centered(
                    Padding(
                      padding: EdgeInsets.fromLTRB(pad, 0, pad, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: AppSelect<String>(
                              bare: true,
                              key: const ValueKey('report-section-index'),
                              isExpanded: true,
                              value: active,
                              menuMaxHeight: 360,
                              selectedItemBuilder: (context) => [
                                for (final title in sections.keys)
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Text(
                                      viewport.maxWidth < scaler.scale(460)
                                          ? title
                                          : 'On this page · $title',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              items: [
                                for (final title in sections.keys)
                                  DropdownMenuItem(
                                    value: title,
                                    child: Text(title),
                                  ),
                              ],
                              onChanged: (title) {
                                if (title != null) _jump(title);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Back to report controls',
                            icon: const Icon(Icons.vertical_align_top),
                            onPressed: () => _scrollTo(0),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: centered(
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 5, pad, 16),
                  child: SizedBox(width: double.infinity, child: document),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The day in brief: what the report found, then the day's wins.
class _BriefCard extends StatelessWidget {
  const _BriefCard({required this.brief, required this.highlights});
  final String brief;
  final List<String> highlights;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.clarity;
    return Container(
      key: const ValueKey('report-brief'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.noticeBg,
        border: Border.all(color: colors.noticeBorder),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'IN BRIEF',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.noticeFg,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 8),
          Text(brief, style: theme.textTheme.bodyLarge),
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final h in highlights.take(4))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.check_circle_outline,
                        size: 16,
                        color: colors.positiveFg,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(h, style: theme.textTheme.bodyMedium)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _DesktopIndex extends StatelessWidget {
  const _DesktopIndex({
    required this.titles,
    required this.active,
    required this.onSelect,
  });

  final Iterable<String> titles;
  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.clarity;
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.only(bottom: 18),
      child: ClarityCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 5, 10, 8),
              child: _SectionLabel('On this page', small: true),
            ),
            for (final title in titles)
              TextButton(
                key: ValueKey('report-jump-$title'),
                style: TextButton.styleFrom(
                  alignment: AlignmentDirectional.centerStart,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  foregroundColor: title == active
                      ? colors.accent
                      : colors.textSecondary,
                  backgroundColor: title == active ? colors.accentSoft : null,
                ),
                onPressed: () => onSelect(title),
                child: Semantics(
                  selected: title == active,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: title == active
                          ? FontWeight.w700
                          : FontWeight.w500,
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

List<Map> _blocks(Object? value) =>
    value is List ? value.whereType<Map>().toList() : [];

String _title(Map block) =>
    '${block['text'] ?? ''}'.replaceFirst(RegExp(r'^\d+\.\s*'), '');

/// The report's sections, in reading order. Saved reports used several
/// names over time; each maps onto one of these.
const reportSections = [
  'Summary',
  'Needs attention',
  'Application moves today',
  'New application dates',
  'Where applications stand',
  'Who handles applications',
  'Staff activity',
  // Admins and managers only: the server leaves these out for everyone else.
  'Daily reports',
  'Student tracker',
  'Data notes',
];

Map<String, List<Map>> _sections(Map template) {
  final sections = <String, List<Map>>{};
  String? section;
  for (final block in _blocks(template['detailed'])) {
    if (block['kind'] == 'heading') {
      section = switch (_title(block).toLowerCase()) {
        'summary' => 'Summary',
        'needs attention' => 'Needs attention',
        'status changes today' ||
        'application activity today' => 'Application moves today',
        'milestones and dates' => 'New application dates',
        'pipeline overview' => 'Where applications stand',
        'who is handling applications' => 'Who handles applications',
        'staff activity' => 'Staff activity',
        'daily reports' => 'Daily reports',
        'student tracker' => 'Student tracker',
        'data notes' => 'Data notes',
        _ => null,
      };
      if (section != null) sections.putIfAbsent(section, () => []);
      continue;
    }
    if (section == 'Application moves today' &&
        _title(block) == 'Milestones and dates') {
      section = 'New application dates';
      sections.putIfAbsent(section, () => []);
      continue;
    }
    if (section == null) continue;
    if (section == 'Summary' && block['kind'] == 'text') continue;
    if (section == 'Staff activity' &&
        block['kind'] == 'text' &&
        '${block['text']}'.contains('daily report activity')) {
      sections[section]!.add({
        ...block,
        'text': 'Activity is based on recorded client counts and work updates.',
      });
    } else {
      sections[section]!.add(block);
    }
  }
  return {
    for (final title in reportSections)
      if (sections.containsKey(title)) title: sections[title]!,
  };
}

/// Plainer names for the report's figures.
const _figureNames = {
  'Applications with logged updates': 'Applications edited (any change)',
  'Staff with recorded activity': 'Staff active',
  'COE dates newly logged': 'New COE dates entered',
  'COE issued (dated today)': 'COEs dated today',
  'New offer dates logged': 'New offer dates entered',
  'Any logged update': 'Applications edited',
  'To-do or follow-up updates': 'Notes or follow-ups edited',
  'Follow-up updates': 'Notes or follow-ups edited',
  'Status changed': 'Status changed',
};

String _figure(Object? label) =>
    _figureNames['$label'] ??
    '$label'.replaceFirst('To-do or follow-up', 'Follow-up');

bool _keepAlert(String line) =>
    !line.contains('overdue ·') && !line.startsWith('0 daily reports');

Map _quickBlock(Map block) {
  if (block['kind'] == 'text' &&
      '${block['text']}'.contains('daily reports submitted')) {
    return {...block, 'text': '${block['text']}'.split(' · ').first};
  }
  if (block['kind'] != 'bullets') return block;
  final items = (block['items'] as List? ?? [])
      .whereType<String>()
      .where(_keepAlert)
      .toList();
  if (items.isEmpty) {
    return {'kind': 'text', 'text': 'Nothing needs attention.'};
  }
  return {
    ...block,
    'items': items
        .map((line) => line.replaceAll('to-do or follow-up', 'follow-up'))
        .toList(),
  };
}

/// A section's title, styled like every other panel title in the app;
/// [small] for the muted "On this page" label over the index.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {this.small = false});
  final String text;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: small
          ? theme.textTheme.labelMedium?.copyWith(
              color: context.clarity.textMuted,
              fontWeight: FontWeight.w600,
            )
          : theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.blocks});
  final String title;
  final List<Map> blocks;

  @override
  Widget build(BuildContext context) => ClarityCard(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: _SectionLabel(title)),
        const SizedBox(height: 10),
        for (final block in blocks) _block(block),
      ],
    ),
  );

  Widget _block(Map block) {
    final headers = (block['columns'] as List? ?? [])
        .whereType<String>()
        .toList();
    final rows = (block['rows'] as List? ?? []).whereType<List>().toList();
    if (headers.firstOrNull == 'Status' &&
        title == 'Where applications stand') {
      return _Pipeline(rows: rows);
    }
    if (headers.firstOrNull == 'Time (EAT)') {
      return _StatusTimeline(headers: headers, rows: rows);
    }
    if (title == 'Summary' && headers.firstOrNull == 'Measure') {
      final attention = rows
          .where((r) => r.length > 1 && r[0] == 'Revenue details')
          .firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MetricTiles(
            items: [
              for (final row in rows)
                if (row.length > 1 &&
                    !const {
                      'Daily reports submitted',
                      'Team to-do items completed',
                      'Revenue details',
                    }.contains(row[0]))
                  (_figure(row[0]), '${row[1]}'),
            ],
          ),
          if (attention != null)
            _ReportBlock(
              block: {'kind': 'text', 'text': attention[1]},
              compact: false,
            ),
        ],
      );
    }
    if (title == 'New application dates' && headers.length == 2) {
      return _MetricTiles(
        items: [
          for (final row in rows)
            if (row.length > 1) (_figure(row[0]), '${row[1]}'),
        ],
      );
    }
    if (title == 'Needs attention' && block['kind'] == 'bullets') {
      final items = [
        for (final item in (block['items'] as List? ?? []).whereType<String>())
          for (final line in item.split('\n'))
            if (_keepAlert(line))
              line.replaceAll('to-do or follow-up', 'follow-up'),
      ];
      final numeric = RegExp(r'^(\d[\d,]*) (.+)$');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MetricTiles(
            warning: true,
            items: [
              for (final item in items)
                if (numeric.firstMatch(item) case final match?)
                  if (!item.contains('follow-up updates'))
                    (match[2]!, match[1]!),
            ],
          ),
          _ReportBlock(
            block: {
              'kind': items.isEmpty ? 'text' : 'bullets',
              'text': 'Nothing needs attention.',
              'items': items
                  .where(
                    (item) =>
                        !numeric.hasMatch(item) ||
                        item.contains('follow-up updates'),
                  )
                  .toList(),
            },
            compact: false,
          ),
        ],
      );
    }
    if (headers.firstOrNull == 'Staff member') {
      final shown = [
        for (final (i, header) in headers.indexed)
          if (header != 'Reports submitted') i,
      ];
      return _ReportTable(
        block: {
          ...block,
          'columns': [for (final i in shown) headers[i]],
          'rows': [
            for (final row in rows)
              [
                for (final i in shown)
                  if (i < row.length) row[i],
              ],
          ],
        },
        compact: false,
      );
    }
    return _ReportBlock(block: block, compact: false);
  }
}

class _MetricTiles extends StatelessWidget {
  const _MetricTiles({required this.items, this.warning = false});
  final List<(String, String)> items;
  final bool warning;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final ideal = MediaQuery.textScalerOf(context).scale(148);
      const gap = Dt.s16;
      final capacity = ((box.maxWidth + gap) / (ideal + gap)).floor().clamp(
        1,
        items.length.clamp(1, 4),
      );
      final cols = items.length == 4 && capacity == 3 ? 2 : capacity;
      final width = (box.maxWidth - (cols - 1) * gap) / cols;
      final theme = Theme.of(context);
      final colors = context.clarity;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final (label, value) in items)
            SizedBox(
              width: width,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: warning ? colors.noticeBorder : colors.border,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(top: Dt.s8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: warning
                              ? colors.negativeFg
                              : label == 'Net revenue'
                              ? colors.accent
                              : colors.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _StatusTimeline extends StatelessWidget {
  const _StatusTimeline({required this.headers, required this.rows});
  final List<String> headers;
  final List<List> rows;

  @override
  Widget build(BuildContext context) {
    final from = headers.indexOf('From');
    final to = headers.indexOf('To');
    final changes = [
      for (final row in rows)
        if (from >= 0 &&
            to >= 0 &&
            row.length >= headers.length &&
            row.any((cell) => cell != '—'))
          ('${row[0]}', '${row[1]}', '${row[from]} → ${row[to]}'),
    ];
    if (changes.isEmpty) return const Text('No status changes recorded.');
    final theme = Theme.of(context);
    final colors = context.clarity;
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= MediaQuery.textScalerOf(context).scale(540)) {
          return _ReportTable(
            block: {
              'columns': ['Time (EAT)', 'Client', 'From → To'],
              'rows': [
                for (final (time, client, change) in changes)
                  [time, client, change],
              ],
            },
            compact: false,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (time, client, change) in changes)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: colors.borderSubtle),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          time,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.accent,
                          ),
                        ),
                        Text(client, style: theme.textTheme.titleSmall),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      change,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Where an application is: still moving, done, paused or stopped.
enum _PipelineStage {
  inProgress('In progress', 'still moving through the steps'),
  completed('Done', 'COE or CAS issued, or visa granted'),
  onHold('On hold', 'paused'),
  closed('Stopped', 'withdrawn, dropped out or refunded');

  const _PipelineStage(this.label, this.meaning);
  final String label;
  final String meaning;

  static _PipelineStage of(String status) {
    final value = status.toLowerCase().trim();
    if (value.startsWith('coe issued') ||
        value.startsWith('cas issued') ||
        value == 'visa granted') {
      return completed;
    }
    if (value == 'on hold') return onHold;
    if (const {
      'withdrawn',
      'drop out',
      'dropped out',
      'refunded',
    }.contains(value)) {
      return closed;
    }
    return inProgress;
  }

  Color color(BuildContext context) => switch (this) {
    completed => context.clarity.positiveFg,
    onHold => context.clarity.warningFg,
    closed => context.clarity.textMuted,
    inProgress => context.clarity.accent,
  };
}

/// The order a student goes through the steps (unknown ones last).
int _stepRank(String status) {
  final i = ApplicationRepository.statusOrder.indexWhere(
    (s) => s.toLowerCase() == status.toLowerCase().trim(),
  );
  return i < 0 ? 999 : i;
}

class _Pipeline extends StatelessWidget {
  const _Pipeline({required this.rows});
  final List<List> rows;

  @override
  Widget build(BuildContext context) {
    final counts = <(String, int)>[
      for (final row in rows)
        if (row.length >= 2)
          if (int.tryParse('${row[1]}'.replaceAll(',', '')) case final count?
              when count > 0)
            ('${row[0]}', count),
    ];
    if (counts.isEmpty) return const Text('No applications in the tracker.');
    final total = counts.fold(0, (sum, row) => sum + row.$2);
    final colors = context.clarity;
    final theme = Theme.of(context);
    final groups = {
      for (final stage in _PipelineStage.values)
        stage:
            [
              for (final row in counts)
                if (_PipelineStage.of(row.$1) == stage) row,
            ]..sort((a, b) {
              final r = _stepRank(a.$1).compareTo(_stepRank(b.$1));
              return r != 0 ? r : b.$2.compareTo(a.$2);
            }),
    };
    int sum(_PipelineStage s) => groups[s]!.fold(0, (t, r) => t + r.$2);
    final most = counts.fold(0, (m, r) => r.$2 > m ? r.$2 : m);

    // One bar for the whole tracker, split by group.
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 10,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final stage in _PipelineStage.values)
              if (sum(stage) > 0)
                Expanded(
                  flex: sum(stage),
                  child: ColoredBox(color: stage.color(context)),
                ),
          ],
        ),
      ),
    );

    Widget group(_PipelineStage stage) {
      final rows = groups[stage]!;
      if (rows.isEmpty) return const SizedBox.shrink();
      return Padding(
        key: ValueKey('pipeline-${stage.name}'),
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.circle, size: 9, color: stage.color(context)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    stage.label,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${sum(stage)} · ${(sum(stage) * 100 / total).round()}%',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 17, top: 2),
              child: Text(
                stage.meaning,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ),
            // A group of one status needs no breakdown.
            if (rows.length > 1)
              for (final (status, count) in rows)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 17),
                  child: Meter(
                    label: status,
                    value: count,
                    max: most,
                    color: stage.color(context),
                  ),
                ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        key: const ValueKey('report-pipeline'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(child: bar),
          for (final stage in _PipelineStage.values) group(stage),
        ],
      ),
    );
  }
}

class _ReportBlock extends StatelessWidget {
  const _ReportBlock({required this.block, required this.compact});

  final Map block;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    final colors = context.clarity;
    final text = '${block['text'] ?? ''}';
    final kind = block['kind'];
    final child = switch (kind) {
      'heading' => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(height: 1, color: colors.borderSubtle),
          const SizedBox(height: 8),
          Text(
            text,
            style: styles.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      'label' => Text(text, style: styles.titleSmall),
      'text' => Text(text, style: styles.bodyMedium),
      'table' => _ReportTable(block: block, compact: compact),
      'bullets' => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item
              in (block['items'] as List? ?? []).whereType<String>())
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '•',
                    style: styles.bodyMedium?.copyWith(color: colors.accent),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(item, style: styles.bodyMedium)),
                ],
              ),
            ),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
    return Padding(
      padding: EdgeInsets.only(
        top: kind == 'heading' ? (compact ? 12 : 20) : 6,
      ),
      child: child,
    );
  }
}

class _ReportTable extends StatelessWidget {
  const _ReportTable({required this.block, required this.compact});

  final Map block;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final headers = (block['columns'] as List? ?? [])
        .whereType<String>()
        .toList();
    final rows = (block['rows'] as List? ?? []).whereType<List>().toList();
    if (headers.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = context.clarity;
    final lastIsTotal = block['total'] == true;
    final quickFigures = compact && headers.first == 'Clients';
    final statusChanges = const {'From', 'Time (EAT)'}.contains(headers.first);
    final staff = headers.first == 'Staff member';
    final timeline = headers.first == 'Time (EAT)';
    final scale = MediaQuery.textScalerOf(context);

    TableRow row(
      List values, {
      bool header = false,
      bool bold = false,
      bool headline = false,
    }) {
      return TableRow(
        decoration: header ? BoxDecoration(color: colors.accentSoft) : null,
        children: [
          for (var i = 0; i < headers.length; i++)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 6,
                vertical: compact ? 4 : 7,
              ),
              child: Text(
                i < values.length ? '${values[i]}' : '—',
                textAlign: quickFigures
                    ? TextAlign.center
                    : (i == 0 || statusChanges
                          ? TextAlign.start
                          : TextAlign.end),
                style:
                    Dt.tab(
                      (headline
                          ? theme.textTheme.titleSmall
                          : theme.textTheme.bodySmall)!,
                    ).copyWith(
                      color: !header && timeline && i == 0
                          ? colors.accent
                          : staff &&
                                !header &&
                                i > 0 &&
                                i < values.length &&
                                values[i] == '0'
                          ? colors.textMuted
                          : null,
                      fontWeight:
                          header || bold || headline || (timeline && i == 1)
                          ? FontWeight.w700
                          : null,
                    ),
              ),
            ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        // At large accessibility sizes, three numeric columns can become
        // narrower than a single currency amount. Keep each metric together.
        if (quickFigures &&
            rows.isNotEmpty &&
            box.maxWidth < scale.scale(260)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, header) in headers.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(header, style: theme.textTheme.labelMedium),
                      for (final (index, cells) in rows.indexed)
                        if (i < cells.length)
                          Text(
                            '${cells[i]}',
                            style: index == 0
                                ? theme.textTheme.titleMedium
                                : theme.textTheme.bodySmall,
                          ),
                    ],
                  ),
                ),
            ],
          );
        }
        final minWidth = headers.length < 3
            ? 0.0
            : scale.scale(76) * headers.length;
        if (staff && minWidth > box.maxWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final cells in rows)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: colors.borderSubtle),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${cells.firstOrNull ?? '—'}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 12,
                        runSpacing: 5,
                        children: [
                          for (
                            var i = 1;
                            i < headers.length && i < cells.length;
                            i++
                          )
                            Text.rich(
                              TextSpan(
                                text: '${headers[i]} ',
                                children: [
                                  TextSpan(
                                    text: '${cells[i]}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: cells[i] == '0'
                                          ? colors.textMuted
                                          : colors.text,
                                    ),
                                  ),
                                ],
                              ),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          );
        }
        final table = SizedBox(
          width: math.max(box.maxWidth, minWidth),
          child: Table(
            columnWidths: {
              0: FlexColumnWidth(quickFigures || statusChanges ? 1 : 1.65),
              if (timeline) 1: const FlexColumnWidth(1.25),
              if (timeline) 2: const FlexColumnWidth(2.3),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder(
              horizontalInside: BorderSide(color: colors.borderSubtle),
            ),
            children: [
              row(headers, header: true),
              for (final (index, cells) in rows.indexed)
                row(
                  cells,
                  bold: lastIsTotal && index == rows.length - 1,
                  headline: quickFigures && index == 0,
                ),
            ],
          ),
        );
        return minWidth > box.maxWidth
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: table,
              )
            : table;
      },
    );
  }
}
