import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/sign_in_safety.dart';
import '../../services/update_check.dart';
import '../../state/app_state.dart';
import '../../state/cloud_sync.dart';
import '../../state/sign_in_gate.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/update_prompt.dart';
import 'authenticator_setup.dart';
import 'code_form.dart';
import 'front_door.dart';

/// Covers the whole app while the sign-in on this device waits: for the
/// week's code, an authenticator, an update, or the office's hours
/// (docs/safer-sign-in.md). What's under it stays as it was.
class SignInGateCover extends ConsumerWidget {
  const SignInGateCover({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final why = ref.watch(signInGateProvider);
    final shut = why != null && ref.watch(currentUserProvider) != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: shut,
          child: Offstage(offstage: shut, child: child),
        ),
        // (Its own overlay: fields and buttons in it need one.)
        if (shut)
          Overlay.wrap(
            key: ValueKey(why),
            child: FrontDoor(
              key: const ValueKey('sign-in-gate'),
              child: _Gate(why),
            ),
          ),
      ],
    );
  }
}

class _Gate extends ConsumerStatefulWidget {
  const _Gate(this.why);
  final String why;

  @override
  ConsumerState<_Gate> createState() => _GateState();
}

class _GateState extends ConsumerState<_Gate> {
  bool _busy = false;

  CloudSyncController get _sync => ref.read(cloudSyncProvider.notifier);

  void _out() => ref.read(sessionProvider.notifier).signOut();

  Future<void> _again() async {
    setState(() => _busy = true);
    await _sync.passedGate();
    if (mounted) setState(() => _busy = false);
  }

  Future<String?> _code(String code) async {
    try {
      final wrong = await ref.read(signInSafetyProvider).giveCode(code);
      if (wrong != null) return signInSafetyProblem(wrong);
      await _sync.passedGate();
      return null;
    } catch (e) {
      return signInSafetyProblem(e);
    }
  }

  Widget _plain({
    required String title,
    required String text,
    required Widget main,
  }) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrText(title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: Dt.s4),
        TrText(
          text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: context.clarity.textMuted,
          ),
        ),
        const SizedBox(height: Dt.s24),
        main,
        const SizedBox(height: Dt.s8),
        AppButton(
          'Sign out',
          key: const ValueKey('gate-out'),
          kind: ButtonKind.quiet,
          wide: true,
          onPressed: _busy ? null : _out,
        ),
      ],
    );
  }

  Widget _againButton() => AppButton(
    'Try again',
    key: const ValueKey('gate-again'),
    kind: ButtonKind.main,
    size: ButtonSize.large,
    wide: true,
    working: _busy,
    onPressed: _again,
  );

  /// The one thing to do about it: look for it, download it, install it.
  /// (A browser has the newest one after a reload, which "Try again" says.)
  Widget _update() {
    if (!updatesHere) return _againButton();
    final s = ref.watch(updateCheckProvider);
    final updates = ref.read(updateCheckProvider.notifier);
    final (
      String label,
      IconData icon,
      VoidCallback? press,
    ) = switch (s.phase) {
      UpdatePhase.ready || UpdatePhase.restarting => (
        s.restarts ? 'Restart to update' : 'Install update',
        s.restarts ? Icons.restart_alt : Icons.system_update,
        updates.install,
      ),
      UpdatePhase.available => (
        'Download it',
        Icons.download_outlined,
        () => downloadUpdate(ref),
      ),
      UpdatePhase.none || UpdatePhase.downloading => (
        'Look for the update',
        Icons.refresh,
        updates.check,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          label,
          key: const ValueKey('gate-update'),
          icon: icon,
          kind: ButtonKind.main,
          size: ButtonSize.large,
          wide: true,
          working:
              s.checking ||
              s.phase == UpdatePhase.downloading ||
              s.phase == UpdatePhase.restarting,
          onPressed: press,
        ),
        const SizedBox(height: Dt.s8),
        Text(
          updateStatusText(s, DateTime.now()),
          key: const ValueKey('gate-update-status'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: context.clarity.textMuted),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => switch (widget.why) {
    'code_needed' => CodeForm(
      title: 'This week’s code',
      text:
          'Once a week, type the six digits your authenticator app shows for '
          'S&A Hub.',
      onCode: _code,
      leave: 'Sign out',
      onLeave: _out,
    ),
    'code_setup_needed' => AuthenticatorSetup(
      onDone: _again,
      leave: 'Sign out',
      onLeave: _out,
    ),
    'update_needed' => _plain(
      title: 'Time to update',
      text:
          'This version is older than the office allows. Your changes are kept '
          'on this device and are sent after the update.',
      main: _update(),
    ),
    _ => _plain(
      title: 'Outside the office’s hours',
      text:
          '${Dt.appName} is open to staff at the hours the office has set. '
          'Anything not sent yet waits here.',
      main: _againButton(),
    ),
  };
}
