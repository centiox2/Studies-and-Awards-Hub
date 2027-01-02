import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../l10n/words.dart';
import '../../services/desktop_alerts.dart';
import '../../services/windows_notifier.dart';
import '../../state/app_state.dart';

/// Settings › Notifications, on Windows: notifications with S&A Hub closed,
/// and how the small program that brings them is
/// (windows_notifier.dart).
class BackgroundNotifyTile extends ConsumerStatefulWidget {
  const BackgroundNotifyTile({super.key});

  @override
  ConsumerState<BackgroundNotifyTile> createState() =>
      _BackgroundNotifyTileState();
}

class _BackgroundNotifyTileState extends ConsumerState<BackgroundNotifyTile> {
  NotifierState? _state;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    final now = await WindowsNotifier.state();
    if (mounted) setState(() => _state = now);
  }

  Future<void> _set(bool on) async {
    final prefs = ref.read(uiPrefProvider);
    on
        ? prefs.remove(backgroundNotifyPref)
        : prefs.set(backgroundNotifyPref, 'off');
    await _run(() => ref.read(windowsNotifierProvider.notifier).apply());
  }

  /// A new key as well: that puts right whatever was wrong with the old one.
  Future<void> _restart() => _run(() async {
    await ref.read(windowsNotifierProvider.notifier).apply(again: true);
    await WindowsNotifier.restart();
    // It has a moment to start.
    await Future<void>.delayed(const Duration(milliseconds: 600));
  });

  Future<void> _run(Future<void> Function() what) async {
    setState(() => _busy = true);
    await what();
    await _ask();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final prefs = ref.watch(uiPrefProvider);
    // Signed in, set up or given up meanwhile.
    ref.listen(windowsNotifierProvider, (_, _) => _ask());
    final now = _state;
    final allowed = desktopAlertsOn(prefs);
    final on = backgroundNotifyOn(prefs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('notify-background'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('When S&A Hub is closed'),
          subtitle: Text(
            allowed
                ? 'A small program keeps notifications and to-do reminders '
                      'coming, without S&A Hub open. On this computer.'
                : 'Needs Windows notifications, above.',
            style: muted,
          ),
          value: on,
          onChanged: allowed && !_busy ? _set : null,
        ),
        if (on && now != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _Health(
              state: now,
              busy: _busy,
              onRestart: _restart,
              style: muted,
            ),
          ),
      ],
    );
  }
}

/// "Ready. Last connected today at 11:20" with Restart.
class _Health extends StatelessWidget {
  const _Health({
    required this.state,
    required this.busy,
    required this.onRestart,
    this.style,
  });

  final NotifierState state;
  final bool busy;
  final VoidCallback onRestart;
  final TextStyle? style;

  static String _when(DateTime t) {
    final now = DateTime.now();
    final time = DateFormat('HH:mm').format(t);
    return DateUtils.isSameDay(t, now)
        ? 'today at $time'
        : '${DateFormat('d MMM').format(t)} at $time';
  }

  @override
  Widget build(BuildContext context) {
    final c = Clarity.of(Theme.of(context));
    final lastOk = state.lastOk;
    final (icon, tone, words) = switch (state.health) {
      _ when !state.here => (
        Icons.info_outline,
        Tone.neutral,
        'Comes with the installed S&A Hub.',
      ),
      NotifierHealth.standingBy => (
        Icons.check_circle_outline,
        Tone.green,
        lastOk == null
            ? 'Ready: it takes over when you close S&A Hub.'
            : 'Ready. Last connected ${_when(lastOk)}.',
      ),
      NotifierHealth.stopped => (
        Icons.error_outline,
        Tone.amber,
        'It isn’t running.',
      ),
      NotifierHealth.off => (
        Icons.info_outline,
        Tone.amber,
        'Not set up yet: it needs the internet, and “Remember me” when you '
            'sign in.',
      ),
    };
    return Row(
      key: const ValueKey('notify-background-state'),
      children: [
        Icon(icon, size: 16, color: c.tone(tone).fg),
        const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(busy ? 'One moment…' : words, style: style),
          ),
        ),
        if (state.here)
          TextButton(
            key: const ValueKey('notify-background-restart'),
            onPressed: busy ? null : onRestart,
            child: TrText(state.running ? 'Restart' : 'Start again'),
          ),
      ],
    );
  }
}
