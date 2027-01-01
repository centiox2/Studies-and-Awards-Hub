import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/news_service.dart';
import '../../widgets/clarity.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/panels.dart';
import 'news_pictures.dart';
import '../../widgets/app_select.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/fields.dart';

Future<void> openNewsSources(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const NewsSourcesScreen()));

/// Admin: the official feeds the collector reads, how each one is doing,
/// and the latest collection runs.
class NewsSourcesScreen extends ConsumerWidget {
  const NewsSourcesScreen({super.key});

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(done)));
      // The collector reports back within a minute or so. (Nothing to read
      // again once the page was left.)
      if (context.mounted) ref.invalidate(newsSourcesProvider);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(newsErrorMessage(e))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final data = ref.watch(newsSourcesProvider);
    final service = ref.read(newsServiceProvider);
    final pad = clarityHPad(context);
    String when(DateTime? t) =>
        t == null ? 'never' : DateFormat('d MMM, HH:mm').format(t);

    void collect() => _run(
      context,
      ref,
      () => service.collectNow(),
      'Collecting from every source that is on. Refresh in a '
      'minute to see the results.',
    );
    // A phone: under each source, so its name keeps the room.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    List<Widget> tools(NewsSource s) => [
      IconButton(
        key: ValueKey('news-check-${s.id}'),
        tooltip: 'Check this source now',
        onPressed: () => _run(
          context,
          ref,
          () => service.collectNow(source: s.id),
          'Checking ${s.name}…',
        ),
        icon: const Icon(Icons.playlist_add_check),
      ),
      IconButton(
        key: ValueKey('news-edit-source-${s.id}'),
        tooltip: 'Edit',
        onPressed: () => _editSource(context, ref, s),
        icon: const Icon(Icons.edit_outlined),
      ),
      Tooltip(
        message: s.verifiedAt == null
            ? 'Check the source before turning it on'
            : s.enabled
            ? 'Collected every hour'
            : 'Off',
        child: Switch(
          key: ValueKey('news-enable-${s.id}'),
          value: s.enabled,
          onChanged: s.verifiedAt == null && !s.enabled
              ? null
              : (on) => _run(
                  context,
                  ref,
                  () => service.saveSource(
                    id: s.id,
                    name: s.name,
                    country: s.country!,
                    url: s.url,
                    language: s.language,
                    keywords: s.keywords,
                    enabled: on,
                    kind: s.kind,
                  ),
                  on ? '${s.name} is on.' : '${s.name} is off.',
                ),
        ),
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('News sources'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => ref.invalidate(newsSourcesProvider),
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 4),
          if (narrow)
            IconButton(
              key: const ValueKey('news-collect-now'),
              tooltip: 'Collect now',
              onPressed: collect,
              icon: const Icon(Icons.download),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                key: const ValueKey('news-collect-now'),
                onPressed: collect,
                icon: const Icon(Icons.download, size: 18),
                label: const Text('Collect now'),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('news-add-source'),
        onPressed: () => _editSource(context, ref, null),
        icon: const Icon(Icons.add),
        label: const Text('Add source'),
      ),
      body: data.when(
        loading: () => const AppLoading(),
        error: (e, _) => EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Sources couldn’t be loaded',
          message: newsErrorMessage(e),
          onRetry: () => ref.refresh(newsSourcesProvider.future),
        ),
        data: (value) {
          final (sources, runs) = value;
          final failing = sources.where((s) => s.lastError != null).toList();
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 96),
            children: [
              if (failing.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '${failing.length} '
                    '${failing.length == 1 ? 'source' : 'sources'} failed '
                    'on the last check. The others were still collected.',
                    key: const ValueKey('news-failing'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.warningFg,
                    ),
                  ),
                ),
              AppPanel(
                title: 'Sources',
                compactHeader: true,
                trailingWidget: Text(
                  '${sources.where((s) => s.enabled).length} on',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
                child: Column(
                  children: [
                    for (final s in sources)
                      Container(
                        key: ValueKey('news-source-${s.id}'),
                        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: c.borderSubtle),
                          ),
                        ),
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(right: 14),
                              child: SourceLogo(
                                url: s.logoUrl,
                                name: s.name,
                                size: 32,
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    s.name,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    [
                                      s.kind.label,
                                      s.country?.label ?? '',
                                      '${s.articles} articles',
                                      'last success ${when(s.lastSuccessAt)}',
                                    ].join(' · '),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: c.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (s.verifiedAt == null)
                                        const StatusPill(
                                          'Not checked yet',
                                          tone: PillTone.warning,
                                        ),
                                      if (s.lastError != null)
                                        StatusPill(
                                          '${sourceErrorLabel(s.lastError!)}'
                                          '${s.failures > 1 ? ' · ${s.failures}× in a row' : ''}',
                                          tone: PillTone.negative,
                                        )
                                      else if (s.lastSuccessAt != null)
                                        const StatusPill(
                                          'Working',
                                          tone: PillTone.positive,
                                        ),
                                      if (s.keywords.isNotEmpty)
                                        StatusPill(
                                          'Filtered by ${s.keywords.length} '
                                          'keywords',
                                        ),
                                    ],
                                  ),
                                  if (narrow)
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: tools(s),
                                    ),
                                ],
                              ),
                            ),
                            if (!narrow) ...tools(s),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: Dt.gap),
              AppPanel(
                title: 'Recent collections',
                compactHeader: true,
                child: runs.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'No collections yet.',
                          style: theme.textTheme.bodySmall,
                        ),
                      )
                    : Column(
                        children: [
                          for (final r in runs)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                border: Border(
                                  top: BorderSide(color: c.borderSubtle),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${when(r.startedAt)} · '
                                      '${r.trigger == 'manual' ? 'Manual' : 'Hourly'}',
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                  ),
                                  Text(
                                    r.finishedAt == null
                                        ? 'Running…'
                                        : '${r.added} new · ${r.ok} ok'
                                              '${r.failed > 0 ? ' · ${r.failed} failed' : ''}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: r.failed > 0
                                          ? c.warningFg
                                          : c.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _editSource(
    BuildContext context,
    WidgetRef ref,
    NewsSource? source,
  ) async {
    final saved = await showAppDialog<bool>(
      page: true,
      context: context,
      builder: (_) => _SourceEditor(source: source),
    );
    if (saved == true) ref.invalidate(newsSourcesProvider);
  }
}

class _SourceEditor extends ConsumerStatefulWidget {
  const _SourceEditor({required this.source});
  final NewsSource? source;

  @override
  ConsumerState<_SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends ConsumerState<_SourceEditor> {
  late final _name = TextEditingController(text: widget.source?.name);
  late final _url = TextEditingController(text: widget.source?.url);
  late final _keywords = TextEditingController(
    text: widget.source?.keywords.join(', '),
  );
  late NewsCountry? _country = widget.source?.country;
  late String _language = widget.source?.language ?? 'en';
  late SourceKind _kind = widget.source?.kind ?? SourceKind.official;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _keywords.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().length < 2 || _country == null) {
      setState(() => _error = 'Enter a name and choose a country.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final s = widget.source;
    try {
      await ref
          .read(newsServiceProvider)
          .saveSource(
            id: s?.id,
            name: _name.text,
            country: _country!,
            url: _url.text,
            language: _language,
            kind: _kind,
            keywords: [
              for (final k in _keywords.text.split(','))
                if (k.trim().isNotEmpty) k.trim(),
            ],
            // A changed address has to be checked again before it's on.
            enabled: (s?.enabled ?? false) && s!.url.trim() == _url.text.trim(),
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = newsErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialog(
      title: Text(widget.source == null ? 'Add source' : 'Edit source'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Official RSS or Atom feeds only. A new or changed address '
                'stays off until “Check” reads it successfully.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              AppField(
                'Name',
                child: TextField(
                  key: const ValueKey('news-source-name'),
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(),
                ),
              ),
              const SizedBox(height: 10),
              AppField(
                'Feed address',
                child: TextField(
                  key: const ValueKey('news-source-url'),
                  controller: _url,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(hintText: 'https://…'),
                ),
              ),
              const SizedBox(height: 10),
              AppField(
                'Country',
                child: AppSelect<NewsCountry>(
                  key: const ValueKey('news-source-country'),
                  value: _country,
                  decoration: const InputDecoration(),
                  items: [
                    for (final c in NewsCountry.values)
                      DropdownMenuItem(value: c, child: Text(c.label)),
                  ],
                  onChanged: (v) => setState(() => _country = v),
                ),
              ),
              const SizedBox(height: 10),
              AppField(
                'Publisher',
                child: AppSelect<SourceKind>(
                  key: const ValueKey('news-source-kind'),
                  value: _kind,
                  decoration: const InputDecoration(
                    helperText:
                        'News outlets are shown as news: no status and never '
                        'an important change.',
                  ),
                  items: [
                    for (final k in SourceKind.values)
                      DropdownMenuItem(
                        value: k,
                        child: Text(
                          k == SourceKind.official
                              ? 'Official (government or authority)'
                              : 'News outlet',
                        ),
                      ),
                  ],
                  onChanged: (v) =>
                      setState(() => _kind = v ?? SourceKind.official),
                ),
              ),
              const SizedBox(height: 10),
              AppField(
                'Language',
                child: AppSelect<String>(
                  value: _language,
                  decoration: const InputDecoration(),
                  items: const [
                    DropdownMenuItem(value: 'en', child: Text('English')),
                    DropdownMenuItem(value: 'de', child: Text('German')),
                  ],
                  onChanged: (v) => setState(() => _language = v ?? 'en'),
                ),
              ),
              const SizedBox(height: 10),
              AppField(
                'Only keep items mentioning',
                optional: true,
                child: TextField(
                  key: const ValueKey('news-source-keywords'),
                  controller: _keywords,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _saving ? null : _save(),
                  decoration: const InputDecoration(
                    hintText: 'visa, student, immigration',
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  key: const ValueKey('news-source-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.clarity.negativeFg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        ),
        FilledButton(
          key: const ValueKey('news-source-save'),
          onPressed: _saving ? null : _save,
          child: WorkingWords(_saving, const TrText('Save')),
        ),
      ],
    );
  }
}
