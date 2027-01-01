import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/account_services.dart' show describeAccountError;
import '../../services/insights_service.dart';
import '../../services/usage/feature_names.dart';
import '../../state/app_state.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/report_editor.dart' show reportSnack;

/// "What could be better?": a few words to the admins about the page that
/// is open. Anyone with an account; they're read in App insights › Notes.
Future<void> showNoteWindow(BuildContext context) => showAppWindow<void>(
  context: context,
  width: WindowWidth.small,
  barrierDismissible: false,
  builder: (_) => const _NoteWindow(),
);

class _NoteWindow extends ConsumerStatefulWidget {
  const _NoteWindow();

  @override
  ConsumerState<_NoteWindow> createState() => _NoteWindowState();
}

class _NoteWindowState extends ConsumerState<_NoteWindow> {
  final _text = TextEditingController();
  late final _page = ref.read(navTabProvider).name;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    final error = text.isEmpty
        ? 'Write what could be better.'
        : text.length > 1000
        ? 'Keep it under 1,000 letters.'
        : null;
    setState(() => _error = error);
    if (error != null) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(insightsServiceProvider).sendNote(_page, text);
      if (!mounted) return;
      Navigator.of(context).pop();
      reportSnack(messenger, 'Sent. Thank you.');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e'.contains('too_many_notes')
            ? 'That’s 20 today. Try again tomorrow.'
            : describeAccountError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppWindow(
    key: const ValueKey('note-window'),
    title: 'What could be better?',
    width: WindowWidth.small,
    main: AppButton(
      'Send',
      key: const ValueKey('note-send'),
      kind: ButtonKind.main,
      working: _busy,
      onPressed: _busy ? null : _send,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppTextField(
          'Something slow, confusing or missing',
          key: const ValueKey('note-text'),
          controller: _text,
          autofocus: true,
          lines: 5,
          error: _error,
          example: 'The list jumps back to the top when I…',
        ),
        const SizedBox(height: Dt.s12),
        TrText(
          'The admins see it with your name and the page you’re on '
          '(${pageName(_page)}).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}
