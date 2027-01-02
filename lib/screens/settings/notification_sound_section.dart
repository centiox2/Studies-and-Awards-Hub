import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/alert_check.dart';
import '../../services/alert_sound.dart';
import '../../services/desktop_alerts.dart';
import '../../services/windows_notifier.dart';
import '../../state/app_state.dart';
import '../daily_reports/report_ui.dart' show FilterPills;
import '../../l10n/words.dart';

/// Settings › Notifications › Sound: which one (kept on this device), with
/// a preview, and a test which says what stops notifications here.
class NotificationSoundSection extends ConsumerStatefulWidget {
  const NotificationSoundSection({super.key});

  @override
  ConsumerState<NotificationSoundSection> createState() =>
      _NotificationSoundSectionState();
}

class _NotificationSoundSectionState
    extends ConsumerState<NotificationSoundSection> {
  AlertCheck? _checked;
  bool _checking = false;
  bool _silent = false;

  Future<void> _preview(AlertSound sound) async {
    final heard = await ref.read(alertSoundsProvider).preview(sound);
    if (mounted) setState(() => _silent = !heard && sound != AlertSound.off);
  }

  void _choose(AlertSound sound) {
    final prefs = ref.read(uiPrefProvider);
    setState(
      () => sound == AlertSound.system
          ? prefs.remove(alertSoundPref)
          : prefs.set(alertSoundPref, sound.name),
    );
    // Android: its channel, and the server's messages to this phone.
    ref.read(phoneAlertsProvider.notifier).apply();
    // Windows: what plays with the app closed.
    ref.read(windowsNotifierProvider.notifier).apply();
    _preview(sound);
  }

  Future<void> _test() async {
    setState(() {
      _checking = true;
      _checked = null;
    });
    final checked = await ref.read(alertCheckProvider)();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _checked = checked;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final prefs = ref.watch(uiPrefProvider);
    final sound = alertSoundOf(prefs);
    final checked = _checked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Sound',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Once when something pops up, however many come together. Not in '
          'quiet hours, or while this device is on silent or Do not disturb. '
          'On this device.',
          style: muted,
        ),
        const SizedBox(height: 10),
        FilterPills<AlertSound>(
          keyPrefix: 'notify-sound',
          options: [for (final s in AlertSound.values) (s, s.label)],
          selected: sound,
          onChanged: _choose,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('notify-sound-preview'),
              onPressed: sound == AlertSound.off ? null : () => _preview(sound),
              icon: const Icon(Icons.volume_up_outlined, size: 18),
              label: const TrText('Preview'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('notify-test'),
              onPressed: _checking ? null : _test,
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: Text(_checking ? 'Checking…' : 'Send a test'),
            ),
          ],
        ),
        if (_silent) ...[
          const SizedBox(height: 8),
          Text(
            'It couldn’t be played here. Check this device’s volume.',
            key: const ValueKey('notify-sound-silent'),
            style: muted,
          ),
        ],
        if (checked != null) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: _Result(checked, key: const ValueKey('notify-test-result')),
          ),
        ],
        SwitchListTile(
          key: const ValueKey('notify-sound-front'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Also while S&A Hub is open'),
          subtitle: Text(
            'Softer, when you’re already looking at it.',
            style: muted,
          ),
          value: sound != AlertSound.off && alertSoundInFront(prefs),
          onChanged: sound == AlertSound.off
              ? null
              : (v) => setState(
                  () => v
                      ? prefs.remove(alertSoundInFrontPref)
                      : prefs.set(alertSoundInFrontPref, 'off'),
                ),
        ),
      ],
    );
  }
}

class _Result extends StatelessWidget {
  const _Result(this.check, {super.key});
  final AlertCheck check;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    Widget line(IconData icon, Color color, String text, AlertFix? fix) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 16, color: color),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text, style: theme.textTheme.bodySmall),
                    if (fix != null)
                      TextButton(
                        key: ValueKey('notify-fix-${fix.name}'),
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                        onPressed: fix.open,
                        child: Text(fix.label),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.chrome,
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (check.sent)
            line(
              Icons.check_circle_outline,
              c.textMuted,
              'Test sent. Didn’t see or hear it? Look at this device’s own '
              'notification settings.',
              null,
            )
          else if (check.problems.every((p) => !p.stops))
            line(
              Icons.check_circle_outline,
              c.textMuted,
              'Notifications show in S&A Hub itself on this device.',
              null,
            ),
          for (final p in check.problems)
            line(
              p.stops ? Icons.notifications_off_outlined : Icons.info_outline,
              p.stops ? theme.colorScheme.error : c.textMuted,
              p.text,
              p.fix,
            ),
        ],
      ),
    );
  }
}
