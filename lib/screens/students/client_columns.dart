import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/client_file.dart';
import '../../services/students_service.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/report_editor.dart' show reportSnack;

/// Which column of which table says what about a client (admins): a new or a
/// renamed column is put right here, without a new version.
Future<void> showClientColumns(BuildContext context) => showAppWindow<void>(
  context: context,
  builder: (_) => const ClientColumnsWindow(),
);

class ClientColumnsWindow extends ConsumerStatefulWidget {
  const ClientColumnsWindow({super.key});

  @override
  ConsumerState<ClientColumnsWindow> createState() =>
      _ClientColumnsWindowState();
}

class _ClientColumnsWindowState extends ConsumerState<ClientColumnsWindow> {
  List<MeaningTable>? _tables;
  Object? _error;
  int? _shown;
  int? _saving;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final tables = await ref.read(clientFilesProvider).columns();
      if (!mounted) return;
      setState(() {
        _tables = tables;
        _error = null;
        // (The first one that is read for clients.)
        _shown ??=
            (tables.where((t) => t.known > 0).firstOrNull ?? tables.firstOrNull)
                ?.id;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _set(int column, String? means) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = column);
    try {
      await ref.read(clientFilesProvider).setMeaning(column, means);
      await _read();
    } catch (e) {
      reportSnack(messenger, describeStudentsError(e));
    }
    if (mounted) setState(() => _saving = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tables = _tables;
    final table = tables?.where((t) => t.id == _shown).firstOrNull;
    return AppWindow(
      key: const ValueKey('client-columns'),
      title: 'What the columns mean',
      cancel: 'Close',
      child: tables == null
          ? _error != null
                ? LoadFailed(describeStudentsError(_error!), onRetry: _read)
                : const Skeleton(lines: 6)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'A client’s path and records are put together from these. A '
                  'change is read within a few minutes. The tables stay as '
                  'they are.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: Dt.s16),
                AppField(
                  'Table',
                  child: AppSelect<int>(
                    key: const ValueKey('client-columns-table'),
                    isExpanded: true,
                    value: _shown,
                    items: [
                      for (final t in tables)
                        DropdownMenuItem(
                          value: t.id,
                          child: Text(
                            t.known == 0 ? '${t.name} (not read)' : t.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _saving == null
                        ? (id) => setState(() => _shown = id)
                        : null,
                  ),
                ),
                if (table != null) ...[
                  const SizedBox(height: Dt.s8),
                  for (final c in table.columns)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Dt.s6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              c.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          const SizedBox(width: Dt.s12),
                          Expanded(
                            child: AppSelect<String?>(
                              key: ValueKey('client-column-${c.id}'),
                              isExpanded: true,
                              isDense: true,
                              value: c.means,
                              items: [
                                const DropdownMenuItem(
                                  value: null,
                                  child: Text('Not used'),
                                ),
                                for (final MapEntry(:key, :value)
                                    in columnMeanings.entries)
                                  DropdownMenuItem(
                                    value: key,
                                    child: Text(
                                      value,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: _saving == null
                                  ? (means) => _set(c.id, means)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}
