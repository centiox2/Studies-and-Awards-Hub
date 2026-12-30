import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/device_unlock.dart';
import '../../state/app_lock.dart';
import '../../state/app_state.dart';
import '../../state/app_visibility.dart';
import '../../widgets/parts/parts.dart';

/// Covers the whole app, windows and menus too, while it's locked. What's
/// under it stays as it was, out of sight and out of reach.
class AppLockCover extends ConsumerWidget {
  const AppLockCover({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locked = ref.watch(appLockProvider.select((s) => s.locked));
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: locked,
          child: Offstage(offstage: locked, child: child),
        ),
        // (Its own overlay: buttons in it may have tooltips.)
        if (locked) const _Lock(),
      ],
    );
  }
}

class _Lock extends ConsumerStatefulWidget {
  const _Lock();

  @override
  ConsumerState<_Lock> createState() => _LockState();
}

class _LockState extends ConsumerState<_Lock> {
  bool _asking = false;

  /// It was asked by itself once; closed, it waits for the button.
  bool _asked = false;
  bool _cannot = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _askOnce());
  }

  void _askOnce() {
    if (!mounted || _asked || !ref.read(appInFrontProvider)) return;
    _asked = true;
    _ask();
  }

  Future<void> _ask() async {
    if (_asking) return;
    setState(() => _asking = true);
    final said = await ref.read(appLockProvider.notifier).unlock();
    if (!mounted) return;
    setState(() {
      _asking = false;
      _cannot = said == UnlockAnswer.cannot;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Opened behind another window: asked once it's in front.
    ref.listen(appInFrontProvider, (_, front) {
      if (front) _askOnce();
    });
    final theme = Theme.of(context);
    final c = context.clarity;
    final name = ref.watch(currentUserProvider.select((u) => u?.fullName));
    return Material(
      key: const ValueKey('app-lock'),
      color: c.bg,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Dt.s24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: _asking
                        ? const LogoLoading(size: 48, label: 'Waiting for you')
                        : ClipRRect(
                            borderRadius: BorderRadius.circular(Dt.rMd),
                            child: Image.asset(
                              'assets/branding/logo-mark.png',
                              height: 48,
                              excludeFromSemantics: true,
                            ),
                          ),
                  ),
                  const SizedBox(height: Dt.s20),
                  Text(
                    '${Dt.appName} is locked',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: Dt.s4),
                  Text(
                    _cannot
                        ? 'This device can’t ask who you are any more. Sign '
                              'out, and in again with your password.'
                        : name == null
                        ? 'Unlock it to go on.'
                        : 'Signed in as $name.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                  const SizedBox(height: Dt.s24),
                  AppButton(
                    'Unlock',
                    key: const ValueKey('app-lock-open'),
                    kind: ButtonKind.main,
                    size: ButtonSize.large,
                    wide: true,
                    onPressed: _asking ? null : _ask,
                  ),
                  const SizedBox(height: Dt.s8),
                  AppButton(
                    'Sign out',
                    key: const ValueKey('app-lock-out'),
                    kind: ButtonKind.quiet,
                    wide: true,
                    onPressed: () =>
                        ref.read(appLockProvider.notifier).giveUp(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings › Your account: the switch. Nothing where the device has no
/// way to ask.
class AppLockSwitch extends ConsumerStatefulWidget {
  const AppLockSwitch({super.key});

  @override
  ConsumerState<AppLockSwitch> createState() => _AppLockSwitchState();
}

class _AppLockSwitchState extends ConsumerState<AppLockSwitch> {
  bool _busy = false;

  Future<void> _set(bool on) async {
    setState(() => _busy = true);
    final said = await ref.read(appLockProvider.notifier).set(on: on);
    if (!mounted) return;
    setState(() => _busy = false);
    if (said == UnlockAnswer.cannot) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Set up a PIN, fingerprint or Windows Hello on this device first.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(deviceUnlockProvider).here) return const SizedBox.shrink();
    final on = ref.watch(appLockProvider.select((s) => s.on));
    return Padding(
      padding: const EdgeInsets.only(top: Dt.s12),
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          key: const ValueKey('app-lock-switch'),
          contentPadding: EdgeInsets.zero,
          value: on,
          onChanged: _busy ? null : _set,
          title: const Text('Ask who it is when the app opens'),
          subtitle: const Text(
            'With this device’s fingerprint, face or PIN. It also asks after '
            'five minutes away.',
          ),
        ),
      ),
    );
  }
}
