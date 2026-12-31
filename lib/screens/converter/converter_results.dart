import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_files.dart';
import '../../services/converter/converter_jobs.dart';
import '../../services/converter/converter_problem.dart';
import '../../services/converter/converter_state.dart';
import '../../services/converter/pictures.dart';
import '../../widgets/clarity.dart';
import 'converter_preview.dart';
import 'converter_send.dart';
import '../../l10n/words.dart';

/// What was made this session, newest first. It's only kept here: nothing
/// is on the device until it's saved.
class ConverterResults extends StatelessWidget {
  const ConverterResults({super.key, required this.results, this.gone = 0});
  final List<ConverterResult> results;

  /// How many older ones went to save memory.
  final int gone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text.rich(
            TextSpan(
              text: 'Finished files',
              style: theme.textTheme.titleMedium,
              children: [
                TextSpan(
                  text: '  Save what you need: closing the app clears them',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (gone > 0)
          Padding(
            key: const ValueKey('converter-results-gone'),
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              gone == 1
                  ? 'The oldest result was taken away to save memory.'
                  : 'The $gone oldest results were taken away to save memory.',
              style: theme.textTheme.bodySmall?.copyWith(color: c.warningFg),
            ),
          ),
        if (results.isEmpty)
          ClarityCard(
            key: const ValueKey('converter-no-results'),
            child: Text(
              'What you make shows here. Then you can look at it, save it or '
              'send it.',
              style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
            ),
          ),
        for (final (i, r) in results.indexed) ...[
          if (i > 0) const SizedBox(height: Dt.s12),
          _ResultCard(key: ValueKey('converter-result-${r.id}'), result: r),
        ],
      ],
    );
  }
}

class _ResultCard extends ConsumerStatefulWidget {
  const _ResultCard({super.key, required this.result});
  final ConverterResult result;

  @override
  ConsumerState<_ResultCard> createState() => _ResultCardState();
}

class _ResultCardState extends ConsumerState<_ResultCard> {
  bool _all = false;
  bool _busy = false;

  ConverterResult get _r => widget.result;

  /// Does [what], one thing at a time, and says how it went.
  Future<void> _do(Future<String?> Function() what) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String? said;
    try {
      said = await what();
    } on ConverterProblem catch (e) {
      said = e.message;
    } catch (_) {
      said = 'That didn’t work. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (said != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(said)));
    }
  }

  void _save(ConvertedFile f) => _do(
    () async => await saveConverted(f, originals: _r.originals) == null
        ? null
        : 'Saved ${f.name}.',
  );

  void _saveAll() => _do(() async {
    if (savesToFolder) {
      final n = await saveAllToFolder(_r.files);
      return n == null ? null : 'Saved $n files.';
    }
    final zip = ConvertedFile(
      '${baseNameOf(_r.files.first.name)}.zip',
      zipOf([for (final f in _r.files) (f.name, f.bytes)]),
    );
    return await saveConverted(zip) == null
        ? null
        : 'Saved ${_r.files.length} files in one zip.';
  });

  void _open(ConvertedFile f) => _do(
    () async =>
        await openConverted(f) ? null : 'It couldn’t be opened. Save it first.',
  );

  void _share(List<ConvertedFile> files) => _do(
    () async =>
        await shareConverted(files) ? null : 'Nothing here can take the file.',
  );

  void _copy(ConvertedFile f) => _do(() async {
    await Clipboard.setData(ClipboardData(text: f.text!));
    return 'Copied.';
  });

  void _goOn(ConvertedFile f) =>
      _do(() => ref.read(converterProvider.notifier).goOn(f).then((_) => null));

  void _look(ConvertedFile f) => showConverterPreview(
    context,
    f,
    actions: (context) => [
      if (f.text != null)
        OutlinedButton(
          key: const ValueKey('converter-preview-copy'),
          onPressed: () => _copy(f),
          child: const Text('Copy text'),
        ),
      if (opensFiles)
        OutlinedButton(onPressed: () => _open(f), child: const TrText('Open')),
      if (sharesFiles)
        OutlinedButton(
          onPressed: () => _share([f]),
          child: const TrText('Share'),
        ),
      FilledButton(
        key: const ValueKey('converter-preview-save'),
        onPressed: () => _save(f),
        child: const Text('Save as'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final files = _r.files;
    final one = files.length == 1;
    final shown = _all ? files : files.take(4).toList();
    // Of several files, which one it's about, unless it's all of them.
    Set<String> lines(List<String> Function(ConvertedFile f) of) => {
      for (final f in files)
        for (final t in of(f))
          files.every((x) => of(x).contains(t)) ? t : '${f.name}: $t',
    };
    final said = lines((f) => f.notes);
    final warned = lines((f) => f.warnings);
    final targets = ref.watch(converterTargetsProvider);
    return ClarityCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  one
                      ? files.single.name
                      : '${files.length} files, ${sizeInWords(_r.size)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                key: ValueKey('converter-result-remove-${_r.id}'),
                tooltip: 'Remove from this list',
                onPressed: () =>
                    ref.read(converterProvider.notifier).removeResult(_r.id),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          if (one)
            Text(
              convertedFacts(files.single),
              key: const ValueKey('converter-result-facts'),
              style: Dt.tab(theme.textTheme.bodyMedium!)
                  .copyWith(color: c.textSecondary),
            )
          else
            for (final f in shown)
              InkWell(
                key: ValueKey('converter-look-${f.name}'),
                onTap: () => _look(f),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(
                    children: [
                      Icon(
                        f.isPdf
                            ? Icons.picture_as_pdf_outlined
                            : f.text != null || f.name.endsWith('.docx')
                            ? Icons.description_outlined
                            : Icons.image_outlined,
                        size: 16,
                        color: c.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        // The size goes under the name where it's narrow.
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Text(
                              f.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                            Text(
                              f.before > 0 && f.before != f.bytes.length
                                  ? '${sizeInWords(f.before)} → '
                                        '${sizeInWords(f.bytes.length)}'
                                  : sizeInWords(f.bytes.length),
                              style: Dt.tab(theme.textTheme.bodySmall!),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Save ${f.name}',
                        onPressed: _busy ? null : () => _save(f),
                        icon: const Icon(Icons.download_outlined, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
          if (!_all &&
              (files.length > 4 || warned.length > 6 || said.length > 4))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _all = true),
                child: const Text('Show all'),
              ),
            ),
          for (final w in _all ? warned : warned.take(6))
            _Line(w, icon: Icons.warning_amber_rounded, color: c.warningFg),
          for (final n in _all ? said : said.take(4)) _Line(n),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                key: ValueKey('converter-save-${_r.id}'),
                onPressed: _busy
                    ? null
                    : one
                    ? () => _save(files.single)
                    : _saveAll,
                child: Text(
                  one
                      ? 'Save as'
                      : savesToFolder
                      ? 'Save all'
                      : 'Save all as zip',
                ),
              ),
              if (one && files.single.text != null)
                OutlinedButton(
                  key: ValueKey('converter-copy-${_r.id}'),
                  onPressed: _busy ? null : () => _copy(files.single),
                  child: const Text('Copy text'),
                ),
              if (one)
                OutlinedButton(
                  key: ValueKey('converter-preview-${_r.id}'),
                  onPressed: () => _look(files.single),
                  child: const TrText('Preview'),
                ),
              if (one && opensFiles)
                OutlinedButton(
                  key: ValueKey('converter-open-${_r.id}'),
                  onPressed: _busy ? null : () => _open(files.single),
                  child: const TrText('Open'),
                ),
              if (sharesFiles)
                OutlinedButton(
                  key: ValueKey('converter-share-${_r.id}'),
                  onPressed: _busy ? null : () => _share(files),
                  child: const TrText('Share'),
                ),
              if (one && files.single.isPdf && files.single.password == null)
                Tooltip(
                  message: 'Sign, stamp or shrink this one next',
                  child: OutlinedButton(
                    key: ValueKey('converter-go-on-${_r.id}'),
                    onPressed: _busy ? null : () => _goOn(files.single),
                    child: const Text('Use this one'),
                  ),
                ),
              if (targets.task || targets.client)
                PopupMenuButton<bool>(
                  key: ValueKey('converter-send-${_r.id}'),
                  tooltip: 'Put it in a task or a client’s folder',
                  onSelected: (task) =>
                      showConverterSend(context, files: files, toTask: task),
                  itemBuilder: (_) => [
                    if (targets.task)
                      const PopupMenuItem(
                        value: true,
                        child: Text('Attach to a task'),
                      ),
                    if (targets.client)
                      const PopupMenuItem(
                        value: false,
                        child: Text('Client’s Google Drive folder'),
                      ),
                  ],
                  child: const _MenuFace('Add to'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A [PopupMenuButton]'s face, like the outlined buttons beside it.
class _MenuFace extends StatelessWidget {
  const _MenuFace(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeFocus(
      child: OutlinedButton.icon(
        onPressed: () {},
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.expand_more, size: 16),
        label: Text(label),
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.icon, this.color});
  final String text;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: color),
          ),
        ),
      ],
    ),
  );
}
