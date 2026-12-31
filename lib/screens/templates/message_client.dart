import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../../design/app_theme.dart';
import '../../l10n/words.dart';
import '../../services/message_templates.dart';
import '../../services/spell_check.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../widgets/launch_or_copy.dart';
import '../../widgets/parts/parts.dart';
import '../tables/grid_contact.dart' show gridWhatsApp;
import 'fill_text.dart';
import 'template_list.dart';

/// Writes to a client from a template: their details filled in, then opened
/// in WhatsApp or an email, where it's sent.
Future<void> showMessageClient(
  BuildContext context, {
  required Student student,
  required StudentsData data,
}) => showAppWindow<void>(
  context: context,
  width: WindowWidth.large,
  // What's written there would go with a press beside it.
  barrierDismissible: false,
  builder: (_) => _MessageClient(student: student, data: data),
);

/// Uses [template] for someone who isn't chosen here: filled in, then copied
/// or opened in WhatsApp. The template itself stays as it is.
Future<void> showUseTemplate(BuildContext context, MessageTemplate template) =>
    showAppWindow<void>(
      context: context,
      width: WindowWidth.medium,
      barrierDismissible: false,
      builder: (_) => _MessageClient(template: template),
    );

/// The chat with [number] (WhatsApp's own form; null: they choose who) with
/// [words] in its box.
Uri whatsAppUri(String? number, String words) => Uri.parse(
  'https://wa.me/${number ?? ''}'
  '${words.isEmpty ? '' : '?text=${Uri.encodeComponent(words)}'}',
);

/// An email to [to] (null: they fill it in) with [words] in it.
Uri emailUri(String? to, String subject, String words) => Uri.parse(
  'mailto:${Uri.encodeComponent(to ?? '').replaceAll('%40', '@')}'
  '?subject=${Uri.encodeComponent(subject)}'
  '${words.isEmpty ? '' : '&body=${Uri.encodeComponent(words.replaceAll('\n', '\r\n'))}'}',
);

class _MessageClient extends ConsumerStatefulWidget {
  const _MessageClient({this.student, this.data, this.template})
    : assert((student == null) == (data == null)),
      assert((student == null) != (template == null));

  final Student? student;
  final StudentsData? data;

  /// The one being used, when there's no list to choose from.
  final MessageTemplate? template;

  @override
  ConsumerState<_MessageClient> createState() => _MessageClientState();
}

class _MessageClientState extends ConsumerState<_MessageClient> {
  final _text = FillController();
  final _focus = FocusNode();
  MessageTemplate? _chosen;

  /// What the template made of it, to know whether they changed it since.
  String _made = '';

  /// Tried to send with something still to be filled in.
  bool _unfinished = false;

  late final String? _phone = switch ((widget.data, widget.student)) {
    (final data?, final s?) => clientPhones(
      data,
      s,
    ).map(gridWhatsApp).nonNulls.firstOrNull,
    _ => null,
  };
  late final String? _email =
      switch ((widget.data, widget.student)) {
            (final data?, final s?) => clientEmails(data, s),
            _ => const <String>[],
          }
          .map(
            (e) =>
                RegExp(r'[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+').stringMatch(e),
          )
          .nonNulls
          .firstOrNull;

  @override
  void initState() {
    super.initState();
    if (widget.template case final t?) _use(t);
  }

  void _use(MessageTemplate t) {
    _text.fill(
      t.body,
      templateFills(
        s: widget.student,
        data: widget.data,
        me: ref.read(currentUserProvider)?.fullName,
      ),
    );
    _chosen = t;
    _made = _text.text;
    _unfinished = false;
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _choose(MessageTemplate t) async {
    if (_text.text != _made && _text.text.trim().isNotEmpty) {
      final sure = await showAppWindow<bool>(
        context: context,
        width: WindowWidth.small,
        builder: (context) => AppWindow(
          title: 'Use this template instead?',
          width: WindowWidth.small,
          main: AppButton(
            'Use it',
            key: const ValueKey('message-replace'),
            kind: ButtonKind.main,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          child: const TrText('What you wrote in this message goes.'),
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _use(t));
  }

  /// Without a template: an empty message to write.
  void _own() {
    setState(() => _use(const MessageTemplate(id: 0, name: '', body: '')));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  /// The templates, and writing one's own above them.
  Widget _choices() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: AppButton(
          'Write your own',
          key: const ValueKey('message-own'),
          kind: ButtonKind.quiet,
          icon: AppIcons.change,
          onPressed: _chosen?.id == 0
              ? null
              : () async {
                  if (_text.text == _made || _text.text.trim().isEmpty) {
                    return _own();
                  }
                  // What's written already stays: it's theirs now.
                  setState(() {
                    _chosen = const MessageTemplate(id: 0, name: '', body: '');
                  });
                  _focus.requestFocus();
                },
        ),
      ),
      const SizedBox(height: Dt.s8),
      MessageTemplateList(chosen: _chosen?.id, onChoose: _choose),
    ],
  );

  void _next() {
    if (_text.toNextBlank()) _focus.requestFocus();
  }

  Future<void> _send({required bool email}) async {
    if (_text.blanks.isNotEmpty) {
      setState(() => _unfinished = true);
      return _next();
    }
    final words = _text.text.trim();
    Uri uri(String words) => email
        ? emailUri(_email, _chosen?.name ?? '', words)
        : whatsAppUri(_phone, words);
    var to = uri(words);
    // Windows cuts long links short: then it's copied, to be pasted there.
    if (defaultTargetPlatform == TargetPlatform.windows &&
        '$to'.length > 2000) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      await Clipboard.setData(ClipboardData(text: words));
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('The message is long, so it’s copied: paste it there.'),
        ),
      );
      if (!mounted) return;
      to = uri('');
    }
    await openOrCopy(
      context,
      to,
      words,
      what: 'the message',
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: _text.text.trim()));
    messenger?.showSnackBar(
      const SnackBar(content: Text('Copied the message')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final alone = widget.template;
    final wide =
        alone == null &&
        MediaQuery.sizeOf(context).width >= 720 &&
        MediaQuery.textScalerOf(context).scale(14) <= 20;
    final writing = _chosen != null;
    return AppWindow(
      key: const ValueKey('message-client'),
      title: alone?.name ?? 'Message ${widget.student!.name}',
      typed: true,
      width: alone == null ? WindowWidth.large : WindowWidth.medium,
      cancel: 'Close',
      extra: writing
          ? AppButton(
              'Email',
              key: const ValueKey('message-email'),
              icon: Icons.mail_outline,
              onPressed: () => _send(email: true),
            )
          : null,
      main: writing
          ? AppButton(
              'Open in WhatsApp',
              key: const ValueKey('message-whatsapp'),
              kind: ButtonKind.main,
              icon: Icons.chat_outlined,
              onPressed: () => _send(email: false),
            )
          : null,
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 264, child: _choices()),
                const SizedBox(width: Dt.s24),
                Expanded(child: writing ? _message() : const _ChooseOne()),
              ],
            )
          : writing
          ? _message(others: alone == null)
          : _choices(),
    );
  }

  Widget _message({bool others = false}) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) {
      final theme = Theme.of(context);
      final c = context.clarity;
      final blanks = {
        for (final m in _text.blanks) m[0]!.substring(1, m[0]!.length - 1),
      };
      final phone = _phone;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (others)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                'Other templates',
                key: const ValueKey('message-others'),
                kind: ButtonKind.quiet,
                icon: AppIcons.back,
                onPressed: () => setState(() => _chosen = null),
              ),
            ),
          AppField(
            'Message',
            child: TextField(
              key: const ValueKey('message-words'),
              controller: _text,
              focusNode: _focus,
              minLines: 8,
              maxLines: 14,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              spellCheckConfiguration: AppSpellCheck.configuration,
              contextMenuBuilder: spellCheckMenu,
              onTap: _text.chooseBlankHere,
              style: theme.textTheme.bodyLarge,
            ),
          ),
          const SizedBox(height: Dt.s12),
          if (blanks.isNotEmpty)
            AppNote(
              key: const ValueKey('message-blanks'),
              title: _unfinished
                  ? 'Fill in the yellow parts first'
                  : 'Still to fill in',
              text: blanks.join(', '),
              tone: Tone.amber,
              action: AppButton(
                'Next one',
                key: const ValueKey('message-next'),
                kind: ButtonKind.quiet,
                size: ButtonSize.small,
                onPressed: _next,
              ),
            ),
          const SizedBox(height: Dt.s8),
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.student == null
                      ? tr('You choose who it goes to in WhatsApp.')
                      : phone == null
                      ? tr(
                          'No phone number on their record: you choose them '
                          'in WhatsApp.',
                        )
                      : '${tr('WhatsApp to')} +$phone',
                  key: const ValueKey('message-to'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: Dt.s8),
              AppButton(
                'Copy',
                key: const ValueKey('message-copy'),
                kind: ButtonKind.quiet,
                size: ButtonSize.small,
                icon: Icons.copy_outlined,
                onPressed: _copy,
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _ChooseOne extends StatelessWidget {
  const _ChooseOne();

  @override
  Widget build(BuildContext context) => const EmptyMessage(
    icon: AppIcons.template,
    title: 'Choose a template',
    text: 'Their name and the rest of what’s known goes in by itself.',
  );
}
