import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../services/holidays_service.dart';
import '../../services/leave_service.dart';
import '../../widgets/parts/parts.dart';
import '../../l10n/words.dart';

/// Admins: the public holidays, which nobody's leave counts and no report is
/// expected on. The usual ones are there already; the moon decides some, and
/// the government adds others.
Future<void> showHolidaysDialog(BuildContext context) => showAppWindow<void>(
  context: context,
  builder: (_) => const HolidaysDialog(),
);

class HolidaysDialog extends ConsumerStatefulWidget {
  const HolidaysDialog({super.key});

  @override
  ConsumerState<HolidaysDialog> createState() => _HolidaysDialogState();
}

class _HolidaysDialogState extends ConsumerState<HolidaysDialog> {
  late int _year = DateTime.now().year;
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() job) async {
    final leave = ref.read(leaveVersionProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
      // (Also when this was closed meanwhile.)
      leave.bump();
    } catch (e) {
      if (mounted) _error = describeLeaveError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change({DateTime? day, String name = ''}) async {
    final given = await showAppWindow<(DateTime, String)>(
      context: context,
      width: WindowWidth.small,
      builder: (_) => _HolidayWindow(day: day, name: name, year: _year),
    );
    if (given == null || !mounted) return;
    final (on, called) = given;
    await _run(() => ref.read(holidaysProvider.notifier).save(on, called));
    if (mounted && _error == null) setState(() => _year = on.year);
  }

  Future<void> _remove(DateTime day, String name) async {
    final sure = await askToDelete(
      context,
      title: 'Take off $name?',
      what:
          '${DateFormat('EEEE d MMMM y').format(day)} becomes an ordinary '
          'working day.',
      action: 'Take off',
    );
    if (!sure || !mounted) return;
    await _run(() => ref.read(holidaysProvider.notifier).remove(day));
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = [
      for (final h in ref.watch(holidaysProvider).entries)
        if (h.key.startsWith('$_year-')) (DateTime.parse(h.key), h.value),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return AppWindow(
      key: const ValueKey('holidays-window'),
      title: 'Public holidays',
      cancel: 'Close',
      main: AppButton(
        'Add holiday',
        key: const ValueKey('holiday-add'),
        kind: ButtonKind.main,
        icon: AppIcons.add,
        working: _busy,
        onPressed: _busy ? null : _change,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TrText(
            'Days nobody works. They don’t count as leave, no report is '
            'expected, and daily averages skip them. A holiday on a Sunday '
            'moves to the Monday.',
          ),
          const SizedBox(height: Dt.s16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppSegments<int>(
              options: [
                for (var y = now.year - 1; y <= now.year + 1; y++)
                  (y, '$y', ValueKey('holidays-$y')),
              ],
              selected: _year,
              onChanged: (y) => setState(() => _year = y),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: Dt.s12),
            AppNote(
              key: const ValueKey('holidays-error'),
              title: _error!,
              tone: Tone.red,
            ),
          ],
          const SizedBox(height: Dt.s12),
          if (days.isEmpty)
            const EmptyMessage(
              title: 'No holidays here yet',
              icon: AppIcons.date,
              text: 'They show once the app has been online.',
              compact: true,
            )
          else
            AppRows(
              children: [
                for (final (day, name) in days)
                  AppListRow(
                    key: ValueKey('holiday-${day.month}-${day.day}'),
                    title: name,
                    second: DateFormat('EEEE d MMMM').format(day),
                    onTap: _busy ? null : () => _change(day: day, name: name),
                    actions: [
                      AppIconButton(
                        AppIcons.delete,
                        name: 'Take off $name',
                        small: true,
                        onPressed: _busy ? null : () => _remove(day, name),
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One holiday's day and name.
class _HolidayWindow extends StatefulWidget {
  const _HolidayWindow({
    required this.day,
    required this.name,
    required this.year,
  });

  /// The one being renamed; null for a new one.
  final DateTime? day;
  final String name;
  final int year;

  @override
  State<_HolidayWindow> createState() => _HolidayWindowState();
}

class _HolidayWindowState extends State<_HolidayWindow> {
  late DateTime? _day = widget.day;
  late final _name = TextEditingController(text: widget.name);
  String? _wrongDay;
  String? _wrongName;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDate:
          _day ?? (widget.year == now.year ? now : DateTime(widget.year)),
      helpText: 'Holiday',
    );
    if (picked != null && mounted) {
      setState(() {
        _day = picked;
        _wrongDay = null;
      });
    }
  }

  void _done() {
    final day = _day;
    final name = _name.text.trim();
    setState(() {
      _wrongDay = day == null ? 'Choose the day' : null;
      _wrongName = name.isEmpty || name.length > 80
          ? 'Give it a name, up to 80 letters'
          : null;
    });
    if (day != null && _wrongName == null) Navigator.pop(context, (day, name));
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return AppWindow(
      title: widget.day == null ? 'Add a holiday' : 'Change this holiday',
      width: WindowWidth.small,
      main: AppButton(
        'Save',
        key: const ValueKey('holiday-save'),
        kind: ButtonKind.main,
        onPressed: _done,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPickField(
            'Day',
            key: const ValueKey('holiday-day'),
            value: day == null ? null : DateFormat('EEEE d MMMM y').format(day),
            example: 'Choose the day',
            icon: AppIcons.date,
            error: _wrongDay,
            // Another day is another holiday: take this one off instead.
            onPressed: widget.day == null ? _pick : null,
            whyLocked: 'For another day, take this one off and add it',
          ),
          const SizedBox(height: Dt.s16),
          AppTextField(
            'Name',
            key: const ValueKey('holiday-name'),
            controller: _name,
            example: 'Idd-ul-Fitr',
            error: _wrongName,
            autofocus: widget.day != null,
            onSubmitted: (_) => _done(),
          ),
        ],
      ),
    );
  }
}
