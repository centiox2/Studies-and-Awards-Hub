import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/app_user.dart';
import '../../services/account_services.dart';
import '../../widgets/motion.dart';

/// Settings › Users › ⋯ › Sign-ins and devices: where an account is signed
/// in now, its recent sign-ins (wrong passwords too), and signing it out
/// everywhere. For the admin.
Future<void> showUserSignIns(BuildContext context, AppUser user) =>
    showAppDialog<void>(
      page: true,
      context: context,
      builder: (_) => _UserSignInsDialog(user: user),
    );

class _UserSignInsDialog extends ConsumerStatefulWidget {
  const _UserSignInsDialog({required this.user});

  final AppUser user;

  @override
  ConsumerState<_UserSignInsDialog> createState() => _UserSignInsDialogState();
}

class _UserSignInsDialogState extends ConsumerState<_UserSignInsDialog> {
  UserSignIns? _data;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final d = await ref.read(accountSignInsProvider).forUser(widget.user.id);
      if (mounted) setState(() => _data = d);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _signOutEverywhere() async {
    final messenger = ScaffoldMessenger.of(context);
    final go = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Sign ${widget.user.fullName} out everywhere?'),
        content: const Text(
          'Every device signed in to this account has to sign in again. '
          'Their saved work on those devices is kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('sign-out-everywhere-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign out everywhere'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final n = await ref
          .read(accountSignInsProvider)
          .signOutEverywhere(widget.user.id);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            n == 0
                ? '${widget.user.fullName} wasn’t signed in anywhere.'
                : 'Signed out on $n ${n == 1 ? 'device' : 'devices'}.',
          ),
        ),
      );
      await _load();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('That didn’t work. Check the internet and try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
    );
    final when = DateFormat('EEE d MMM, HH:mm');
    final d = _data;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(t, style: theme.textTheme.titleSmall),
    );
    final Widget body;
    if (_failed) {
      body = Row(
        children: [
          Expanded(child: Text('Couldn’t load their sign-ins.', style: muted)),
          TextButton(onPressed: _load, child: const Text('Try again')),
        ],
      );
    } else if (d == null) {
      body = const LinearProgressIndicator(minHeight: 2);
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          heading('Signed in now'),
          if (d.sessions.isEmpty)
            Text('Not signed in on any device.', style: muted),
          for (final (i, s) in d.sessions.indexed)
            Padding(
              key: ValueKey('user-session-$i'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  const Icon(Icons.devices_outlined, size: 18),
                  const SizedBox(width: 10),
                  Expanded(child: Text(s.device)),
                  Text(
                    s.lastSeen == null
                        ? ''
                        : 'last used ${when.format(s.lastSeen!)}',
                    style: muted,
                  ),
                ],
              ),
            ),
          heading('Recent sign-ins'),
          if (d.history.isEmpty)
            Text(
              'None noted yet (sign-ins are noted from version 2.9.6 and '
              'kept for 90 days).',
              style: muted,
            ),
          for (final (i, h) in d.history.indexed)
            Padding(
              key: ValueKey('user-sign-in-$i'),
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    h.ok ? Icons.check_circle_outline : Icons.block,
                    size: 16,
                    color: h.ok
                        ? context.clarity.positiveFg
                        : theme.colorScheme.error,
                  ),
                  const SizedBox(width: 10),
                  SizedBox(width: 150, child: Text(when.format(h.at))),
                  Expanded(
                    child: Text(
                      h.ok ? (h.device ?? 'Signed in') : 'Wrong password',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: h.ok
                          ? muted
                          : muted?.copyWith(color: theme.colorScheme.error),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    return AlertDialog(
      title: Text('${widget.user.fullName}: sign-ins'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          key: const ValueKey('user-sign-ins'),
          child: body,
        ),
      ),
      actions: [
        TextButton.icon(
          key: const ValueKey('sign-out-everywhere'),
          onPressed: _busy || d == null || d.sessions.isEmpty
              ? null
              : _signOutEverywhere,
          icon: const Icon(Icons.logout, size: 16),
          label: const Text('Sign out everywhere'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
