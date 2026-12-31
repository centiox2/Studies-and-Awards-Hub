import '../../widgets/app_dialog.dart';
import '../../widgets/motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/auto_backup.dart';
import '../../services/backup_crypto.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/panels.dart';
import '../../widgets/dispose_with.dart';
import '../../l10n/words.dart';

/// Changes whenever the backup password is set, so the section redraws.
final backupPasswordVersionProvider = NotifierProvider<_Version, int>(
  _Version.new,
);

class _Version extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

/// What a backup error means, in plain words.
String backupErrorMessage(BackupCryptoException e) => switch (e.code) {
  'wrong_password' => 'That isn’t the backup password for this file.',
  'other_device' =>
    'This backup was made on another device before a backup password was '
        'set, so only that device can open it.',
  'password_too_short' =>
    'Use at least ${BackupCrypto.minPasswordLength} characters.',
  'unsupported_version' =>
    'This backup was made by a newer version of the app. Update the app '
        'and try again.',
  _ => 'This backup file is damaged or was changed, so it can’t be opened.',
};

/// Asks for a backup's password. Null when cancelled.
Future<String?> askBackupPassword(
  BuildContext context, {
  String title = 'Backup password',
  String message =
      'This backup is encrypted. Enter the backup password it '
      'was made with.',
  String? error,
}) {
  final controller = TextEditingController();
  return showAppDialog<String>(
    context: context,
    builder: (dialogContext) => DisposeWith(
      notifier: controller,
      child: AppDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(message),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('backup-password-field'),
              controller: controller,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Backup password',
                errorText: error,
              ),
              onSubmitted: (v) => Navigator.pop(dialogContext, v),
            ),
          ],
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(dialogContext),
          ),
          FilledButton(
            key: const ValueKey('backup-password-ok'),
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const TrText('Open'),
          ),
        ],
      ),
    ),
  );
}

/// Settings › Backups: the password that opens backups on any computer.
class BackupPasswordSection extends ConsumerStatefulWidget {
  const BackupPasswordSection({super.key});

  @override
  ConsumerState<BackupPasswordSection> createState() =>
      _BackupPasswordSectionState();
}

class _BackupPasswordSectionState extends ConsumerState<BackupPasswordSection> {
  bool _busy = false;
  String? _message;
  bool _error = false;

  Future<void> _setPassword({required bool change}) async {
    final result = await showAppDialog<(String, String?)>(
      context: context,
      builder: (_) => _PasswordDialog(change: change),
    );
    if (result == null || !mounted) return;
    final (password, current) = result;
    final service = ref.read(backupServiceProvider);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (change && !await service.checkPassword(current ?? '')) {
        if (!mounted) return;
        setState(() {
          _error = true;
          _message = 'The current backup password isn’t right.';
        });
        return;
      }
      await service.setPassword(password);
      final key = ref.read(databaseKeyProvider);
      if (key != null) await service.saveKeyRecovery(key);
      ref.read(backupPasswordVersionProvider.notifier).bump();
      // A backup that opens with the new password straight away.
      await ref.read(autoBackupProvider.notifier).backupNow();
      if (!mounted) return;
      setState(() {
        _error = false;
        _message = change
            ? 'Backup password changed. Backups made before need the old '
                  'password.'
            : 'Backup password set. Backups now open on any computer with '
                  'it.';
      });
    } on BackupCryptoException catch (e) {
      if (mounted) {
        setState(() {
          _error = true;
          _message = backupErrorMessage(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(backupPasswordVersionProvider);
    final theme = Theme.of(context);
    final c = context.clarity;
    final service = ref.watch(backupServiceProvider);
    final set = service.hasPassword;
    final device = ref.watch(databaseKeyProvider) != null;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    return AppPanel(
      key: const ValueKey('backup-password-section'),
      title: 'Backup encryption',
      icon: Icons.lock_outline,
      subtitle:
          'Backups are encrypted with ML-KEM-768 and AES-256-GCM. The '
          'backup password opens them on any computer; the app never keeps '
          'the password itself.',
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Backup password', style: theme.textTheme.titleSmall),
                StatusPill(
                  set ? 'Set' : 'Not set',
                  tone: set ? PillTone.positive : PillTone.warning,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              set
                  ? 'Every backup can be restored on any computer with the '
                        'backup password. If it’s forgotten, those backups '
                        'can’t be opened by anyone: keep it somewhere safe.'
                  : device
                  ? 'Until a backup password is set, backups are encrypted '
                        'with this device’s key and can only be restored on '
                        'this device.'
                  : 'Until a backup password is set, backups saved from '
                        'the browser aren’t encrypted.',
              key: const ValueKey('backup-password-status'),
              style: muted,
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                key: const ValueKey('backup-password-set'),
                onPressed: _busy ? null : () => _setPassword(change: set),
                child: Text(
                  _busy
                      ? 'Encrypting…'
                      : set
                      ? 'Change backup password'
                      : 'Set backup password',
                ),
              ),
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _message!,
                    style: TextStyle(
                      color: _error ? c.negativeFg : c.positiveFg,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.change});
  final bool change;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  void _submit() {
    if (_new.text.length < BackupCrypto.minPasswordLength) {
      setState(
        () => _error =
            'Use at least ${BackupCrypto.minPasswordLength} characters.',
      );
      return;
    }
    if (_new.text != _again.text) {
      setState(() => _error = 'The two passwords don’t match.');
      return;
    }
    Navigator.pop(context, (_new.text, widget.change ? _current.text : null));
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration field(String label, {String? error}) =>
        InputDecoration(labelText: label, errorText: error);
    return AppDialog(
      title: Text(
        widget.change ? 'Change backup password' : 'Set backup password',
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.change
                  ? 'New backups will need the new password. Backups made '
                        'before keep needing the old one.'
                  : 'Backups will open on any computer with this password. '
                        'If it’s forgotten, they can’t be opened by anyone.',
            ),
            const SizedBox(height: 12),
            if (widget.change)
              TextField(
                key: const ValueKey('backup-password-current'),
                controller: _current,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: field('Current backup password'),
              ),
            TextField(
              key: const ValueKey('backup-password-new'),
              controller: _new,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: field('New backup password'),
            ),
            TextField(
              key: const ValueKey('backup-password-again'),
              controller: _again,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: field('Type it again', error: _error),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context)),
        FilledButton(
          key: const ValueKey('backup-password-save'),
          onPressed: _submit,
          child: const TrText('Save'),
        ),
      ],
    );
  }
}
