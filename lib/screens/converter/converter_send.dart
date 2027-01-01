import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/converter/converter_jobs.dart';
import '../../services/daily_reports_service.dart';
import '../../services/drive_service.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';

/// Where this person may put what was made: only what works for them is
/// offered (the online database checks again).
final converterTargetsProvider =
    Provider.autoDispose<({bool task, bool client})>((ref) {
      final tabs = ref.watch(availableAppTabsProvider);
      final reports =
          tabs.contains(AppTab.dailyReports) &&
          ref.watch(reportStartProvider) != null;
      final client =
          tabs.contains(AppTab.students) &&
          (ref.watch(driveStatusProvider).value?.ready ?? false);
      return (task: reports, client: client);
    });

/// Picks a task ([toTask]) or a client and puts [files] there.
Future<void> showConverterSend(
  BuildContext context, {
  required List<ConvertedFile> files,
  required bool toTask,
}) => showAppDialog<void>(
  page: true,
  context: context,
  builder: (_) =>
      _Send(files: files, toTask: toTask, page: ScaffoldMessenger.of(context)),
);

class _Send extends ConsumerStatefulWidget {
  const _Send({required this.files, required this.toTask, required this.page});
  final List<ConvertedFile> files;
  final bool toTask;

  /// Where the converter page says things.
  final ScaffoldMessengerState page;

  @override
  ConsumerState<_Send> createState() => _SendState();
}

class _SendState extends ConsumerState<_Send> {
  final _query = TextEditingController();

  /// Open tasks this person gave to others (theirs come from the page).
  List<ActivityReport> _given = const [];
  bool _loading = false;
  String? _error;

  /// Files on their way; null before.
  int? _sent;

  /// Files that are there already: Try again doesn't send them twice.
  final _done = <ConvertedFile>{};
  String? _doneFor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  /// [finished]: clients who are done with too.
  Future<void> _load({bool finished = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.toTask) {
        final given = await ref
            .read(dailyReportsProvider)
            .list(const ReportFilter(openOnly: true, assignedByMe: true));
        if (mounted) setState(() => _given = given);
      } else if (finished || ref.read(studentsCacheProvider) == null) {
        await ref
            .read(studentsCacheProvider.notifier)
            .load(ref.read(studentsProvider), withFinished: finished);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = widget.toTask
              ? describeReportError(e)
              : 'The students couldn’t be read. Check the connection.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<({String id, String title, String detail})> _choices() {
    final q = _query.text.trim().toLowerCase();
    final all = <({String id, String title, String detail})>[];
    if (widget.toTask) {
      final start = ref.watch(reportStartProvider);
      if (start == null) return const [];
      final blocked = ref.watch(blockedActionsProvider);
      final seen = <int>{};
      for (final t in [...start.tasks, ..._given]) {
        final id = t.id;
        if (id == null || t.pending || !t.isOpen || !seen.add(id)) continue;
        if (!TaskRights.of(t, start.meta, blocked: blocked).attachFiles) {
          continue;
        }
        all.add((
          id: '$id',
          title: t.description,
          detail: [
            '#$id',
            if (t.userId != start.meta.myId) t.userName,
          ].join(' · '),
        ));
      }
    } else {
      for (final s
          in ref.watch(studentsCacheProvider)?.students ?? const <Student>[]) {
        if (s.name.trim().isEmpty) continue;
        all.add((id: s.id, title: s.name.trim(), detail: s.department));
      }
      all.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    }
    return q.isEmpty
        ? all
        : [
            for (final x in all)
              if ('${x.title} ${x.detail}'.toLowerCase().contains(q)) x,
          ];
  }

  static String _tooBig(ConvertedFile f, int limit) =>
      '${f.name} is over ${limit ~/ (1024 * 1024)} MB. Compress it first.';

  Future<void> _send(({String id, String title, String detail}) to) async {
    if (_sent != null) return;
    if (_doneFor != to.id) _done.clear();
    _doneFor = to.id;
    final navigator = Navigator.of(context);
    final app = ScaffoldMessenger.of(context), page = widget.page;
    void say(String text) {
      // The page may be closed by now: then wherever the app is.
      final to = page.mounted ? page : app;
      if (to.mounted) to.showSnackBar(SnackBar(content: Text(text)));
    }

    final drive = ref.read(driveProvider);
    final reports = ref.read(dailyReportsProvider);
    setState(() {
      _sent = 0;
      _error = null;
    });
    try {
      final Future<void> Function(ConvertedFile f) put;
      var limit = ReportFile.maxDriveBytes;
      if (widget.toTask) {
        final id = int.parse(to.id);
        // The client's Drive folder when the task has one, like in the task.
        DriveFolder? folder;
        try {
          if ((await ref.read(driveStatusProvider.future)).ready) {
            folder = (await drive.taskFolder(id)).folder;
          }
        } catch (_) {
          // Kept with the task instead.
        }
        if (folder == null) limit = ReportFile.maxBytes;
        put = (f) async {
          if (folder != null) {
            await drive.taskUpload(id, name: f.name, bytes: f.bytes);
            reports.onChanged?.call();
          } else {
            await reports.addFile(id, name: f.name, bytes: f.bytes);
          }
        };
      } else {
        final folder = (await drive.student(to.id)).folder;
        if (folder == null) {
          throw _Said(
            '${to.title} has no Drive folder yet. Open them in Student '
            'tracker to choose or make one.',
          );
        }
        put = (f) => drive.upload(folder.id, name: f.name, bytes: f.bytes);
      }
      final big = widget.files.where((f) => f.bytes.length > limit);
      if (big.isNotEmpty) throw _Said(_tooBig(big.first, limit));
      for (final f in widget.files) {
        if (_done.contains(f)) continue;
        await put(f);
        _done.add(f);
        if (mounted) setState(() => _sent = _done.length);
      }
      final n = widget.files.length;
      say(
        '${n == 1 ? widget.files.single.name : '$n files'} added to '
        '${to.title}.',
      );
      if (mounted) navigator.pop();
    } catch (e) {
      final why = e is _Said
          ? e.text
          : widget.toTask
          ? describeReportError(e)
          : describeDriveError(e);
      final text = _done.isEmpty
          ? why
          : '${_done.length} of ${widget.files.length} were added. $why';
      if (mounted) {
        setState(() {
          _error = text;
          _sent = null;
        });
      } else {
        // Closed meanwhile: still said.
        say(text);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final list = _choices();
    final clients = widget.toTask ? null : ref.watch(studentsCacheProvider);
    final sending = _sent != null;
    final n = widget.files.length;
    return AppDialog(
      key: const ValueKey('converter-send'),
      title: Text(
        widget.toTask ? 'Attach to a task' : 'Client’s Google Drive folder',
      ),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              n == 1 ? widget.files.single.name : '$n files',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('converter-send-search'),
              controller: _query,
              enabled: !sending,
              autofocus: true,
              decoration: InputDecoration(
                isDense: true,
                hintText: widget.toTask ? 'Search tasks' : 'Search clients',
                prefixIcon: const Icon(Icons.search, size: 18),
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (_error != null)
              Padding(
                key: const ValueKey('converter-send-error'),
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.negativeFg,
                        ),
                      ),
                    ),
                    if (list.isEmpty && !_loading)
                      TextButton(
                        onPressed: _load,
                        child: const TrText('Try again'),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Expanded(
              child: sending
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const AppLoading(),
                        const SizedBox(height: 14),
                        Text(
                          n == 1 ? 'Sending' : 'Sending ${_sent! + 1} of $n',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    )
                  : list.isEmpty
                  ? Center(
                      child: _loading
                          ? const AppLoading()
                          : Text(
                              _query.text.trim().isNotEmpty
                                  ? 'Nothing by that name'
                                  : widget.toTask
                                  ? 'No open task you can add files to'
                                  : 'No clients to show',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) => ListTile(
                        key: ValueKey('converter-send-${list[i].id}'),
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        title: Text(
                          list[i].title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        subtitle: list[i].detail.isEmpty
                            ? null
                            : Text(
                                list[i].detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                        onTap: () => _send(list[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        // Those done with are only read when asked for.
        if (clients != null && !clients.withFinished && clients.finished > 0)
          TextButton(
            key: const ValueKey('converter-send-finished'),
            onPressed: sending || _loading ? null : () => _load(finished: true),
            child: const TrText('Look among finished students'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(sending ? 'Hide' : 'Cancel'),
        ),
      ],
    );
  }
}

class _Said implements Exception {
  const _Said(this.text);
  final String text;
}
