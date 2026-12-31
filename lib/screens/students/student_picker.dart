import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/search_text.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart' show availableAppTabsProvider;
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';

/// Whether they can open the students, and so choose one.
final seesStudentsProvider = Provider<bool>(
  (ref) => ref.watch(availableAppTabsProvider).contains(AppTab.students),
);

/// A student chosen from the list, or null. [chosen] is marked.
Future<Student?> pickStudent(BuildContext context, {String chosen = ''}) =>
    showAppWindow<Student>(
      context: context,
      builder: (_) => _StudentPicker(chosen: chosen),
    );

class _StudentPicker extends ConsumerStatefulWidget {
  const _StudentPicker({required this.chosen});

  final String chosen;

  @override
  ConsumerState<_StudentPicker> createState() => _StudentPickerState();
}

class _StudentPickerState extends ConsumerState<_StudentPicker> {
  final _search = TextEditingController();
  String? _error;

  /// More would only be scrolled past: a letter or two finds them.
  static const _most = 40;

  @override
  void initState() {
    super.initState();
    if (ref.read(studentsCacheProvider) == null) _load();
  }

  /// The finished ones are being read.
  bool _looking = false;

  Future<void> _load() async {
    try {
      await ref
          .read(studentsCacheProvider.notifier)
          .load(ref.read(studentsProvider), withFinished: _looking);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = describeStudentsError(e));
    }
  }

  /// A payment or a refund may still come for one who is done with.
  Future<void> _finished() async {
    setState(() => _looking = true);
    await _load();
    if (mounted) setState(() => _looking = false);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(studentsCacheProvider);
    final search = TextSearch(_search.text);
    final found = [
      for (final s in data?.students ?? const <Student>[])
        if (search.matchesAny([s.name, s.contactName, s.status])) s,
    ];
    final Widget list;
    if (data == null) {
      list = _error == null
          ? const Skeleton(lines: 5)
          : LoadFailed(_error!, centered: true, onRetry: _load);
    } else if (found.isEmpty) {
      list = const EmptyMessage(
        title: 'No student matches',
        icon: AppIcons.student,
        text: 'Try part of the name.',
        compact: true,
      );
    } else {
      list = AppRows(
        children: [
          for (final s in found.take(_most))
            AppListRow(
              key: ValueKey('pick-student-${s.id}'),
              title: s.name,
              second: [
                if (s.status.isNotEmpty) s.status,
                if (s.finished) 'Finished' else if (s.poc.isNotEmpty) s.poc,
              ].join(' · '),
              selected: s.id == widget.chosen,
              trailing: [
                if (s.id == widget.chosen)
                  Icon(
                    AppIcons.chosen,
                    size: context.sizes.icon,
                    color: context.clarity.accent,
                  ),
              ],
              onTap: () => Navigator.pop(context, s),
            ),
        ],
      );
    }
    return AppWindow(
      title: 'Choose a student',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            'Search',
            key: const ValueKey('pick-student-search'),
            controller: _search,
            icon: AppIcons.search,
            example: 'Name, contact person or status',
            autofocus: true,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (found.length == 1) Navigator.pop(context, found.single);
            },
          ),
          const SizedBox(height: Dt.s12),
          list,
          if (found.length > _most) ...[
            const SizedBox(height: Dt.s8),
            Text(
              'The first $_most of ${found.length}. Type more of the name to '
              'see the rest.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (data != null && _error != null) ...[
            const SizedBox(height: Dt.s8),
            Text(
              _error!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.negativeFg),
            ),
          ],
          // Those done with are only read when asked for.
          if (data != null && !data.withFinished && data.finished > 0) ...[
            const SizedBox(height: Dt.s8),
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Look among finished students',
                key: const ValueKey('pick-student-finished'),
                kind: ButtonKind.quiet,
                icon: AppIcons.search,
                working: _looking,
                onPressed: _looking ? null : _finished,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
