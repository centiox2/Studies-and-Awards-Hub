import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/app_theme.dart';
import '../../../design/tone.dart';
import '../../../models/daily_report.dart';
import '../../../services/camera_photo.dart';
import '../../../services/drafts.dart';
import '../../../services/handed_over.dart';
import '../../../services/message_templates.dart';
import '../../../services/photo_text.dart'
    show photoDropSupported, photoPasteSupported;
import '../../../services/risky_files.dart';
import '../../../services/small_photo.dart';
import '../../../services/spell_check.dart';
import '../../../services/voice.dart';
import '../../../state/app_state.dart' show currentUserProvider;
import '../../../widgets/draft_line.dart';
import '../../../widgets/emoji_sheet.dart';
import '../../../widgets/mentions.dart';
import '../../../widgets/motion.dart';
import '../../../widgets/parts/logo_loading.dart';
import '../../../widgets/suggest_box.dart';
import '../../inbox/pick_things.dart' show PickIcon;
import '../../revenue/scan_payments.dart' show ClipboardPhotos;
import '../../templates/template_list.dart' show pickTemplate;
import 'chat_controller.dart';
import 'chat_motion.dart';
import 'chat_poll.dart' show showPollMaker;
import 'chat_shared_card.dart' show sharedTitle;
import 'chat_source.dart';
import 'chat_style.dart';
import 'send_later.dart';

/// Whether Enter sends (a keyboard) rather than starting a new line.
bool get _keyboard => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => true,
  _ => false,
};

/// The things of the app a message can carry, for the + menu.
class ChatShare {
  const ChatShare(this.choices);

  final List<ShareChoice> choices;
}

/// One kind of thing in the + menu, and what asks which one (null:
/// cancelled).
class ShareChoice {
  const ShareChoice({
    required this.id,
    required this.icon,
    required this.tone,
    required this.label,
    required this.ask,
  });

  final String id;
  final IconData icon;
  final Tone tone;
  final String label;
  final Future<SharedCard?> Function(BuildContext context) ask;
}

/// The message box: words, photos and files to go with them, and voice
/// messages. What's being answered or changed shows over it.
class ChatComposer extends ConsumerStatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.meta,
    required this.nameOf,
    this.onSent,
    this.onEditLast,
    this.share,
  });

  final ChatController controller;
  final ReportsMeta meta;

  /// Who wrote a message ("You", "Grace").
  final String Function(ReportComment m) nameOf;

  /// A message is on its way: the conversation goes to its end.
  final VoidCallback? onSent;

  /// Up, with nothing in the box: their last message is changed.
  final VoidCallback? onEditLast;
  final ChatShare? share;

  @override
  ConsumerState<ChatComposer> createState() => ChatComposerState();
}

class ChatComposerState extends ConsumerState<ChatComposer> {
  final _text = MentionController();
  final _focus = FocusNode();
  late final DraftStore _drafts = ref.read(draftsProvider);
  late final DraftKeeper _draft = DraftKeeper(
    store: _drafts,
    key: _chat.source.draftKey,
    read: _asDraft,
  );
  int get _maxLetters => _chat.source.maxLetters;
  bool _restored = false;

  /// The message being answered.
  int? _reply;

  /// The message being changed, and what was in the box before.
  ReportComment? _editing;
  String _before = '';
  bool _saving = false;

  final _files = <ChatFile>[];

  /// What's shared with the message.
  SharedCard? _card;

  /// Files being read (and photos made smaller).
  int _reading = 0;
  String? _problem;

  // Recording a voice message.
  VoiceRecorder? _recorder;
  StreamSubscription<double>? _listening;
  bool _recording = false;
  bool _starting = false;
  final _clock = Stopwatch();
  final _levels = <double>[];
  Timer? _second;

  ChatController get _chat => widget.controller;

  Map<String, String> _asDraft() {
    final words = _editing == null ? _text.text : _before;
    return {
      'body': words,
      'to': words.trim().isEmpty || _reply == null ? '' : '$_reply',
    };
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(_draft.changed);
    unawaited(_restore().then((_) => _takeHanded()));
    ref.listenManual(handedOverProvider, (_, _) {
      if (_ready) _takeHanded();
    });
    if (cameraPhotoSupported) unawaited(_lostPhoto());
  }

  @override
  void dispose() {
    _second?.cancel();
    unawaited(_listening?.cancel());
    unawaited(_recorder?.dispose());
    _draft.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    var kept = await _draft.load();
    // An answer left unsent in an older version.
    final source = _chat.source;
    final old = 'reply-${source.id}';
    if (source is TaskChatSource &&
        (kept == null || kept['body'].trim().isEmpty)) {
      kept = await _drafts.read(old);
      if (kept != null) unawaited(_drafts.clear(old));
    }
    if (!mounted || kept == null || _text.text.isNotEmpty) return;
    final draft = kept;
    if (draft['body'].trim().isEmpty) return;
    setState(() {
      _reply = int.tryParse(draft['to']);
      _text.text = draft['body'];
      _restored = true;
    });
    _draft.filled();
  }

  /// The draft was read: what's handed over goes after it.
  bool _ready = false;

  /// What was shared from another app to this conversation.
  void _takeHanded() {
    _ready = true;
    final handed = mounted ? ref.read(handedOverProvider) : null;
    if (handed == null || handed.to != _chat.source.draftKey) return;
    ref.read(handedOverProvider.notifier).done();
    if (_editing != null) stopEditing();
    if (handed.text.isNotEmpty) {
      final words = [
        if (_text.text.trim().isNotEmpty) _text.text,
        handed.text,
      ].join('\n');
      setState(
        () => _text.text = words.characters
            .takeWhile(_within(_maxLetters))
            .string,
      );
    }
    unawaited(addFiles(handed.files));
  }

  void _discard() {
    setState(() {
      _text.clear();
      _reply = null;
      _restored = false;
    });
    unawaited(_draft.discard());
  }

  // ------------------------------------------------- From the messages ---

  /// Answers [m].
  void reply(ReportComment m) {
    if (_editing != null) stopEditing();
    setState(() => _reply = m.id);
    _draft.changed();
    _focus.requestFocus();
  }

  void _stopReply() {
    setState(() => _reply = null);
    _draft.changed();
  }

  /// Puts [m]'s words in the box to be changed.
  void edit(ReportComment m) {
    if (_recording) return;
    setState(() {
      if (_editing == null) _before = _text.text;
      _editing = m;
      _problem = null;
      _text.value = TextEditingValue(
        text: m.body,
        selection: TextSelection.collapsed(offset: m.body.length),
      );
    });
    _focus.requestFocus();
  }

  void stopEditing() {
    if (_editing == null) return;
    setState(() {
      _editing = null;
      _text.text = _before;
      _before = '';
    });
  }

  // ------------------------------------------------------------ Sending ---

  bool get _empty =>
      _text.text.trim().isEmpty && _files.isEmpty && _card == null;

  Future<void> _send() async {
    if (_saving || _reading > 0) return;
    final body = _text.text.trim();
    if (_editing case final m?) return _saveEdit(m, body);
    if (_empty) return;
    final (to, files, card) = (_reply, [..._files], _card);
    setState(() {
      _text.clear();
      _files.clear();
      _card = null;
      _reply = null;
      _restored = false;
      _problem = null;
    });
    unawaited(_draft.done());
    // (Refused, it stays in the conversation, to be tried again.)
    unawaited(_chat.send(body, reply: to, files: files, card: card));
    widget.onSent?.call();
    if (_keyboard) _focus.requestFocus();
  }

  /// The chat of the Inbox this is for (null: a task's conversation).
  InboxChatSource? get _inbox => switch (_chat.source) {
    final InboxChatSource s => s,
    _ => null,
  };

  /// What's in the box, sent at a time they choose: it waits online, so
  /// this device needn't be on then.
  Future<void> _sendLater() async {
    final inbox = _inbox;
    if (inbox == null || _saving || _reading > 0 || _editing != null) return;
    if (_empty) {
      setState(
        () => _problem = 'Write the message first, then choose when it goes.',
      );
      _focus.requestFocus();
      return;
    }
    final at = await pickTimeAhead(
      context,
      title: 'Send it when?',
      text: 'It goes by itself, also when your app is closed.',
      times: sendTimes(DateTime.now()),
    );
    if (at == null || !mounted) return;
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await inbox.service.sendLater(
        inbox.id,
        _text.text.trim(),
        at,
        reply: _reply,
        files: await _chat.filesOnline(_files),
        key: _laterKey,
        card: _card?.link,
      );
      _laterKey = Outgoing.newKey();
      _chat.say('It goes ${timeWords(at)}');
      if (!mounted) return;
      setState(() {
        _text.clear();
        _files.clear();
        _card = null;
        _reply = null;
        _restored = false;
      });
      unawaited(_draft.done());
      await _chat.refresh();
    } catch (e) {
      // It may be there all the same: then it's shown, and sending again
      // changes that one.
      unawaited(_chat.refresh());
      if (mounted) setState(() => _problem = inbox.describe(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Asked twice because the answer got lost, it's there once.
  String _laterKey = Outgoing.newKey();

  Future<void> _poll() async {
    final inbox = _inbox;
    if (inbox == null) return;
    final key = OnceKey();
    await showPollMaker(
      context,
      describe: inbox.describe,
      send: (question, options, many) async {
        try {
          _chat.show(
            await inbox.service.poll(
              inbox.id,
              question,
              options,
              many: many,
              key: key.of('$question $options $many'),
            ),
          );
        } catch (_) {
          unawaited(_chat.refresh());
          rethrow;
        }
      },
    );
    if (mounted) widget.onSent?.call();
  }

  /// Puts a message template where the cursor is, chosen from the list.
  Future<void> _template() async {
    final t = await pickTemplate(context);
    if (t == null || !mounted) return;
    final at = _text.selection;
    _putTemplate(
      t,
      at.isValid ? at : TextSelection.collapsed(offset: _text.text.length),
    );
    _focus.requestFocus();
  }

  /// [t] in place of [at], with their own name filled in; the first thing
  /// still to fill in is chosen, to be typed over.
  void _putTemplate(MessageTemplate t, TextSelection at) {
    final words = _text.text;
    final made = fillTemplate(
      t.body,
      templateFills(me: ref.read(currentUserProvider)?.fullName),
    ).text;
    if (words.length - (at.end - at.start) + made.length > _maxLetters) {
      setState(
        () => _problem = 'There’s no room for “${t.name}” in this message.',
      );
      return;
    }
    final blank = templateBlank.firstMatch(made);
    setState(() {
      _problem = null;
      _text.value = TextEditingValue(
        text: words.replaceRange(at.start, at.end, made),
        selection: blank == null
            ? TextSelection.collapsed(offset: at.start + made.length)
            : TextSelection(
                baseOffset: at.start + blank.start,
                extentOffset: at.start + blank.end,
              ),
      );
    });
    _draft.changed();
  }

  /// "/doc" and nothing else in the box: the templates it could be.
  static final _slash = RegExp(r'^/([^\n/]*)$');

  /// Words that didn't go, back in the box to be changed. False: something
  /// else is being written there.
  bool putBack(String words, {int? reply}) {
    if (!_empty || _editing != null || _recording) return false;
    setState(() {
      _text.value = TextEditingValue(
        text: words,
        selection: TextSelection.collapsed(offset: words.length),
      );
      _reply = reply;
    });
    _draft.changed();
    _focus.requestFocus();
    return true;
  }

  /// It has more than its words, so they may go.
  static bool _withMore(ReportComment m) =>
      m.files.isNotEmpty || m.card != null;

  Future<void> _saveEdit(ReportComment m, String body) async {
    if (body.isEmpty && !_withMore(m)) return;
    if (body == m.body) return stopEditing();
    setState(() => _saving = true);
    try {
      await _chat.edit(m, body);
      if (mounted) stopEditing();
    } catch (e) {
      if (mounted) setState(() => _problem = _chat.source.describe(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // -------------------------------------------------------------- Files ---

  static const _most = 10;

  /// Puts files with the message being written.
  Future<void> addFiles(List<(String, Uint8List)> picked) async {
    if (picked.isEmpty || _editing != null) return;
    final problems = <String>[];
    setState(() {
      _reading++;
      _problem = null;
    });
    for (final (name, bytes) in picked) {
      if (riskyFileName(name)) {
        problems.add('$name is a program or script, so it can’t be sent.');
        continue;
      }
      if (_files.length >= _most) {
        problems.add('A message takes $_most files at most.');
        break;
      }
      final (shownName, small) = await smallerPhoto(name, bytes);
      if (!mounted) return;
      if (small.isEmpty) {
        problems.add('$name is empty.');
      } else if (small.length > ReportFile.maxBytes) {
        problems.add('$name is over 10 MB, too big to send.');
      } else {
        setState(() => _files.add(ChatFile(shownName, small)));
      }
    }
    if (!mounted) return;
    setState(() {
      _reading--;
      if (problems.isNotEmpty) _problem = problems.join('\n');
    });
    if (_keyboard) _focus.requestFocus();
  }

  Future<void> _pick() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: true,
        dialogTitle: 'Send photos or files',
      );
    } catch (_) {
      if (mounted) {
        setState(() => _problem = 'The file chooser didn’t open. Try again.');
      }
      return;
    }
    if (picked == null || !mounted) return;
    await addFiles([
      for (final f in picked.files)
        if (f.bytes case final bytes?) (f.name, bytes),
    ]);
  }

  Future<void> _takePhoto() async {
    try {
      final photo = await ref.read(cameraPhotoProvider).take();
      if (photo != null && mounted) await addFiles([(_photoName(), photo)]);
    } catch (e) {
      if (mounted) setState(() => _problem = describeCameraError(e));
    }
  }

  /// One taken while Android had closed the app to make room.
  Future<void> _lostPhoto() async {
    try {
      final photo = await ref.read(cameraPhotoProvider).lost();
      if (photo != null && mounted) await addFiles([(_photoName(), photo)]);
    } catch (_) {
      // None.
    }
  }

  Future<void> _share(Future<SharedCard?> Function(BuildContext) ask) async {
    final card = await ask(context);
    if (card == null || !mounted) return;
    setState(() => _card = card);
    if (_keyboard) _focus.requestFocus();
  }

  static String _photoName() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'Photo ${n.year}-${two(n.month)}-${two(n.day)} '
        '${two(n.hour)}.${two(n.minute)}.${two(n.second)}.jpg';
  }

  /// Dropped on the conversation (Windows).
  Future<void> dropped(DropDoneDetails details) async {
    final files = <(String, Uint8List)>[];
    final problems = <String>[];
    for (final f in details.files) {
      try {
        if (f is DropItemDirectory) {
          problems.add('Only files can be sent, not folders.');
        } else if (await f.length() > ReportFile.maxDriveBytes) {
          problems.add('${f.name} is over 10 MB, too big to send.');
        } else {
          files.add((f.name, await f.readAsBytes()));
        }
      } catch (_) {
        problems.add('${f.name} couldn’t be read.');
      }
    }
    if (!mounted) return;
    await addFiles(files);
    if (mounted && problems.isNotEmpty) {
      setState(() => _problem = [?_problem, ...problems].join('\n'));
    }
  }

  /// Ctrl+V: words as usual, else a copied picture or files.
  Future<void> _paste() async {
    final words = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted) return;
    if (words != null && words.isNotEmpty) {
      final v = _text.value;
      final at = v.selection.isValid
          ? v.selection
          : TextSelection.collapsed(offset: v.text.length);
      final room = _maxLetters - (v.text.length - (at.end - at.start));
      final put = words.length <= room
          ? words
          : words.characters.takeWhile(_within(room)).string;
      _text.value = TextEditingValue(
        text: v.text.replaceRange(at.start, at.end, put),
        selection: TextSelection.collapsed(offset: at.start + put.length),
      );
      setState(() {});
      return;
    }
    const board = ClipboardPhotos();
    try {
      final paths = await board.files();
      if (paths.isNotEmpty) {
        await dropped(
          DropDoneDetails(
            files: [for (final p in paths) DropItemFile(p)],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        return;
      }
      final image = await board.image();
      if (image != null && image.isNotEmpty && mounted) {
        await addFiles([(_photoName().replaceFirst('.jpg', '.png'), image)]);
      }
    } catch (_) {
      // Nothing there that can be sent.
    }
  }

  static bool Function(String) _within(int room) {
    var used = 0;
    return (letter) => (used += letter.length) <= room;
  }

  // -------------------------------------------------------------- Voice ---

  Future<void> _record() async {
    if (_starting || _recording) return;
    setState(() {
      _starting = true;
      _problem = null;
    });
    await _chat.hushVoice();
    try {
      final recorder = _recorder ??= ref.read(voiceRecorderProvider)();
      await recorder.start();
      // Closed while the phone asked about the microphone.
      if (!mounted) {
        await recorder.dispose();
        return;
      }
      _levels.clear();
      _listening = recorder.levels.listen((level) {
        if (mounted && _recording) setState(() => _levels.add(level));
      });
      _clock
        ..reset()
        ..start();
      _second = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (_clock.elapsed >= maxVoice) {
          unawaited(_stopRecording(send: false));
        } else {
          setState(() {});
        }
      });
      setState(() => _recording = true);
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _problem = e == VoiceProblem.denied
            ? 'The microphone isn’t allowed. Turn it on for S&A Hub in '
                  '${defaultTargetPlatform == TargetPlatform.android ? 'Android’s Settings › Apps › S&A Hub › Permissions' : 'Windows Settings › Privacy & security › Microphone'}, '
                  'then try again.'
            : 'Nothing could be recorded. Check that a microphone is '
                  'connected and not in use.',
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _endRecording() {
    _clock.stop();
    _second?.cancel();
    unawaited(_listening?.cancel());
    _listening = null;
  }

  Future<void> _cancelRecording() async {
    _endRecording();
    setState(() => _recording = false);
    await _recorder?.cancel();
  }

  /// Ends it and sends it; at its longest it waits to be sent.
  Future<void> _stopRecording({required bool send}) async {
    if (!_recording) return;
    _endRecording();
    setState(() {
      _recording = false;
      // Not another one before this one is kept.
      _starting = true;
    });
    VoiceNote? note;
    try {
      note = await _recorder?.stop();
    } catch (_) {
      // Said below.
    }
    if (!mounted) return;
    setState(() => _starting = false);
    if (note == null || note.ms < 700) {
      setState(
        () => _problem = note == null
            ? 'Nothing was recorded. Try again.'
            : 'That was too short to send.',
      );
      return;
    }
    if (!send) {
      setState(() => _files.add(ChatFile.voice(note!)));
      return;
    }
    final to = _reply;
    setState(() => _reply = null);
    final sending = _chat.send('', reply: to, files: [ChatFile.voice(note)]);
    widget.onSent?.call();
    await sending;
  }

  // ------------------------------------------------------------- Layout ---

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = ChatColors.of(context);
    final clarity = Clarity.of(theme);
    return Container(
      key: const ValueKey('detail-composer'),
      color: c.bar,
      padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // What the message is about comes and goes smoothly.
          SmoothSize(
            alignment: Alignment.bottomCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_restored && _editing == null)
                  Padding(
                    padding: const EdgeInsets.only(left: 10, bottom: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: DraftRestoredLine(
                        keyPrefix: 'comment-draft',
                        onDiscard: _discard,
                      ),
                    ),
                  ),
                if (_editing case final m?)
                  _over(
                    theme,
                    c,
                    key: const ValueKey('chat-editing'),
                    title: 'Changing your message',
                    words: m.body,
                    closeKey: const ValueKey('chat-edit-cancel'),
                    onClose: stopEditing,
                  )
                else if (_reply case final id?)
                  _replyBar(theme, c, id),
                if (_card case final card? when _editing == null)
                  _over(
                    theme,
                    c,
                    key: const ValueKey('chat-sharing'),
                    title: sharedName(card),
                    words: sharedTitle(card),
                    closeKey: const ValueKey('chat-sharing-cancel'),
                    onClose: () => setState(() => _card = null),
                  ),
                if (_files.isNotEmpty || _reading > 0) _chosen(theme, clarity),
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 4, 6),
                    child: Text(
                      _problem!,
                      key: const ValueKey('chat-problem'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: clarity.negativeFg,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_recording) _recordingBar(theme, c, clarity) else _box(theme, c),
        ],
      ),
    );
  }

  Widget _replyBar(ThemeData theme, ChatColors c, int id) {
    final m = _chat.messages.where((m) => m.id == id).firstOrNull;
    return _over(
      theme,
      c,
      key: const ValueKey('reply-box'),
      title: m == null
          ? 'Reply'
          : 'Reply to ${m.userId == widget.meta.myId ? 'yourself' : widget.nameOf(m)}',
      words: m == null
          ? ''
          : shortMessage(
              body: m.body,
              deleted: m.deleted,
              files: [
                for (final f in m.files)
                  (name: f.name, photo: f.isPhoto, voiceMs: f.voiceMs),
              ],
              card: m.card,
            ),
      closeKey: const ValueKey('reply-cancel'),
      onClose: _stopReply,
    );
  }

  /// What the message is about, over the box.
  Widget _over(
    ThemeData theme,
    ChatColors c, {
    required Key key,
    required String title,
    required String words,
    required Key closeKey,
    required VoidCallback onClose,
  }) => Container(
    key: key,
    margin: const EdgeInsets.fromLTRB(6, 0, 0, 8),
    padding: const EdgeInsets.fromLTRB(10, 5, 2, 6),
    decoration: BoxDecoration(
      color: c.theirs,
      border: Border(left: BorderSide(color: c.gold, width: 3)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: c.theirsText,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (words.isNotEmpty)
                Text(
                  words,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.theirsMuted,
                    fontSize: 13,
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          key: closeKey,
          tooltip: 'Cancel',
          visualDensity: VisualDensity.compact,
          onPressed: onClose,
          icon: Icon(Icons.close, size: 18, color: c.theirsMuted),
        ),
      ],
    ),
  );

  /// The files going with the message.
  Widget _chosen(ThemeData theme, Clarity c) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 0, 0, 8),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (i, f) in _files.indexed)
          if (f.isPhoto)
            _ChosenPhoto(
              key: ValueKey('chat-chosen-$i'),
              file: f,
              onRemove: () => setState(() => _files.removeAt(i)),
            )
          else
            InputChip(
              key: ValueKey('chat-chosen-$i'),
              avatar: Icon(
                f.voice != null
                    ? Icons.mic_rounded
                    : Icons.insert_drive_file_outlined,
                size: 17,
                color: c.textSecondary,
              ),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  f.voice == null
                      ? f.name
                      : 'Voice message · ${clockText(Duration(milliseconds: f.voice!.ms))}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              backgroundColor: c.surface,
              side: BorderSide(color: c.border),
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
              deleteButtonTooltipMessage: 'Take it off',
              onDeleted: () => setState(() => _files.removeAt(i)),
            ),
        if (_reading > 0)
          const Padding(padding: EdgeInsets.all(8), child: LogoLoading()),
      ],
    ),
  );

  Widget _box(ThemeData theme, ChatColors c) {
    final clarity = Clarity.of(theme);
    final editing = _editing != null;
    final talk = _empty && !editing && _reading == 0 && voiceSupported;
    // (Read online only once somebody types a "/".)
    final templates = !editing && _slash.hasMatch(_text.text)
        ? ref.watch(messageTemplatesProvider).value
        : null;
    OutlineInputBorder edge(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(22),
      borderSide: BorderSide(color: color),
    );
    final field = TextField(
      key: const ValueKey('comment-field'),
      controller: _text,
      focusNode: _focus,
      minLines: 1,
      maxLines: 5,
      maxLength: _maxLetters,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      spellCheckConfiguration: AppSpellCheck.configuration,
      contextMenuBuilder: spellCheckMenu,
      onChanged: (words) {
        if (!editing) _chat.typing(words.trim().isNotEmpty);
        setState(() {});
      },
      style: theme.textTheme.bodyMedium?.copyWith(
        fontSize: 14.5,
        color: clarity.text,
      ),
      decoration: InputDecoration(
        counterText: '',
        isDense: true,
        filled: true,
        fillColor: clarity.surface,
        hintText: widget.meta.mentionable.isEmpty
            ? 'Message'
            : MediaQuery.textScalerOf(context).scale(14) > 17
            ? 'Message'
            : 'Message, @ to tag',
        hintMaxLines: 1,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: edge(clarity.border),
        enabledBorder: edge(clarity.border),
        focusedBorder: edge(clarity.textMuted),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!editing) _plus(clarity),
        _EmojiButton(
          color: clarity.textSecondary,
          onPick: (emoji) {
            final v = _text.value;
            if (v.text.length + emoji.length > _maxLetters) return;
            final at = v.selection.isValid
                ? v.selection
                : TextSelection.collapsed(offset: v.text.length);
            setState(
              () => _text.value = TextEditingValue(
                text: v.text.replaceRange(at.start, at.end, emoji),
                selection: TextSelection.collapsed(
                  offset: at.start + emoji.length,
                ),
              ),
            );
          },
        ),
        if (!editing && !context.sizes.isTouch)
          IconButton(
            key: const ValueKey('chat-template'),
            tooltip: 'Message templates, or type /',
            constraints: const BoxConstraints.tightFor(width: 40, height: 44),
            padding: EdgeInsets.zero,
            onPressed: _template,
            icon: Icon(
              AppIcons.template,
              size: 21,
              color: clarity.textSecondary,
            ),
          ),
        const SizedBox(width: 2),
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              if (_keyboard) ...{
                const SingleActivator(LogicalKeyboardKey.enter): _send,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _send,
                if (_empty && !editing && widget.onEditLast != null)
                  const SingleActivator(LogicalKeyboardKey.arrowUp):
                      widget.onEditLast!,
              },
              if (photoPasteSupported && _keyboard && !editing)
                const SingleActivator(LogicalKeyboardKey.keyV, control: true):
                    _paste,
              if (editing)
                const SingleActivator(LogicalKeyboardKey.escape): stopEditing
              else if (_reply != null)
                const SingleActivator(LogicalKeyboardKey.escape): _stopReply,
            },
            child: SuggestBox<MessageTemplate>(
              controller: _text,
              matches: (c) {
                final typed = _editing == null
                    ? _slash.firstMatch(c.text)
                    : null;
                return typed == null
                    ? const []
                    : ref
                              .read(messageTemplatesProvider)
                              .value
                              ?.find(typed[1]!) ??
                          const [];
              },
              insert: (c, t) => _putTemplate(
                t,
                TextSelection(baseOffset: 0, extentOffset: c.text.length),
              ),
              idOf: (t) => '${t.id}',
              keyPrefix: 'slash',
              version: templates,
              row: (context, t, _) => _TemplateRow(t),
              child: MentionAutocomplete(
                controller: _text,
                people: widget.meta.mentionable,
                child: field,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _round(
          c,
          key: ValueKey(talk ? 'chat-record' : 'comment-send'),
          tooltip: talk
              ? 'Record a voice message'
              : editing
              ? 'Save the change'
              : 'Send',
          icon: talk
              ? Icons.mic_rounded
              : editing
              ? Icons.check_rounded
              : Icons.arrow_upward_rounded,
          // Held, or the other button: later.
          onLater: talk || editing || _inbox == null ? null : _sendLater,
          onPressed: talk
              ? (_starting ? null : _record)
              : _saving ||
                    _reading > 0 ||
                    (editing
                        ? _text.text.trim().isEmpty && !_withMore(_editing!)
                        : _empty)
              ? null
              : _send,
        ),
      ],
    );
  }

  Widget _round(
    ChatColors c, {
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    VoidCallback? onLater,
  }) => GestureDetector(
    onSecondaryTap: onLater,
    child: IconButton.filled(
      key: key,
      tooltip: tooltip,
      style: IconButton.styleFrom(
        backgroundColor: c.gold,
        foregroundColor: Clarity.onGold,
        disabledBackgroundColor: c.gold.withValues(alpha: .4),
        disabledForegroundColor: Clarity.onGold.withValues(alpha: .6),
        shape: const CircleBorder(),
        fixedSize: const Size.square(44),
        minimumSize: const Size.square(44),
      ),
      onPressed: onPressed,
      onLongPress: onLater,
      icon: SwapPop(child: Icon(icon, key: ValueKey(icon), size: 22)),
    ),
  );

  /// Rows of the + menu: room round the coloured tile, also in a compact
  /// Windows menu, so the highlight goes round it.
  static const _row = ButtonStyle(
    visualDensity: VisualDensity.standard,
    minimumSize: WidgetStatePropertyAll(Size(216, 44)),
    padding: WidgetStatePropertyAll(EdgeInsets.fromLTRB(8, 8, 16, 8)),
  );

  Widget _plus(Clarity c) {
    final share = widget.share?.choices ?? const [];
    Widget button(VoidCallback onPressed) => IconButton(
      key: const ValueKey('chat-attach'),
      tooltip: share.isEmpty ? 'Photos and files' : 'Photos, files and more',
      constraints: const BoxConstraints.tightFor(width: 40, height: 44),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Icon(Icons.add_rounded, size: 25, color: c.textSecondary),
    );
    final all = [
      if (cameraPhotoSupported)
        (
          key: 'chat-attach-camera',
          icon: Icons.photo_camera_outlined,
          tone: Tone.red,
          label: 'Take a photo',
          short: 'Camera',
          run: _takePhoto,
        ),
      (
        key: 'chat-attach-file',
        icon: Icons.attach_file_rounded,
        tone: Tone.purple,
        label: 'Photos and files',
        short: 'Files',
        run: _pick,
      ),
      // (With a mouse it has a button of its own.)
      if (context.sizes.isTouch)
        (
          key: 'chat-attach-template',
          icon: AppIcons.template,
          tone: Tone.amber,
          label: 'Message template',
          short: 'Template',
          run: _template,
        ),
      if (_inbox != null) ...[
        (
          key: 'chat-attach-poll',
          icon: Icons.poll_outlined,
          tone: Tone.green,
          label: 'Poll',
          short: 'Poll',
          run: _poll,
        ),
        (
          key: 'chat-attach-later',
          icon: AppIcons.time,
          tone: Tone.blue,
          label: 'Send later',
          short: 'Later',
          run: _sendLater,
        ),
      ],
      for (final s in share)
        (
          key: 'chat-share-${s.id}',
          icon: s.icon,
          tone: s.tone,
          label: s.label,
          short: s.label,
          run: () => _share(s.ask),
        ),
    ];
    if (all.length == 1) return button(_pick);
    // A phone: big tiles from the bottom, where the thumb is.
    if (context.sizes.isTouch) {
      return button(() async {
        final run = await showModalBottomSheet<VoidCallback>(
          context: context,
          useRootNavigator: true,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (sheet) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final large =
                          MediaQuery.textScalerOf(context).scale(14) > 20;
                      final across = large ? 3 : 4;
                      return Wrap(
                        runSpacing: Dt.s8,
                        children: [
                          for (final a in all)
                            SizedBox(
                              width: box.maxWidth / across,
                              child: InkWell(
                                key: ValueKey(a.key),
                                borderRadius: BorderRadius.circular(Dt.rMd),
                                onTap: () => Navigator.of(sheet).pop(a.run),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: Dt.s12,
                                    horizontal: 4,
                                  ),
                                  child: Column(
                                    children: [
                                      PickIcon(a.icon, a.tone, size: 52),
                                      const SizedBox(height: Dt.s8),
                                      Text(
                                        a.short,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        if (mounted) run?.call();
      });
    }
    return MenuAnchor(
      alignmentOffset: const Offset(0, 6),
      menuChildren: [
        for (final (i, a) in all.indexed) ...[
          if (i == all.length - share.length) const Divider(height: 9),
          MenuItemButton(
            key: ValueKey(a.key),
            leadingIcon: PickIcon(a.icon, a.tone, size: 28),
            style: _row,
            onPressed: a.run,
            child: Text(a.label),
          ),
        ],
      ],
      builder: (_, menu, _) =>
          button(() => menu.isOpen ? menu.close() : menu.open()),
    );
  }

  Widget _recordingBar(ThemeData theme, ChatColors c, Clarity clarity) => Row(
    key: const ValueKey('chat-recording'),
    children: [
      IconButton(
        key: const ValueKey('chat-record-cancel'),
        tooltip: 'Throw it away',
        onPressed: _cancelRecording,
        icon: Icon(
          Icons.delete_outline_rounded,
          size: 22,
          color: clarity.negativeFg,
        ),
      ),
      Expanded(
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: clarity.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: clarity.border),
          ),
          child: Row(
            children: [
              Icon(Icons.circle, size: 11, color: clarity.negativeFg),
              const SizedBox(width: 8),
              Text(
                clockText(_clock.elapsed),
                semanticsLabel: 'Recording, ${clockText(_clock.elapsed)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: CustomPaint(
                  size: const Size(double.infinity, 26),
                  painter: _LivePainter(_levels, _levels.length, c.wave),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 8),
      _round(
        c,
        key: const ValueKey('chat-record-send'),
        tooltip: 'Send the voice message',
        icon: Icons.arrow_upward_rounded,
        onPressed: () => _stopRecording(send: true),
      ),
    ],
  );
}

/// The last few seconds of what's being recorded, newest on the right.
class _LivePainter extends CustomPainter {
  _LivePainter(this.levels, this.count, this.color);

  final List<double> levels;
  final int count;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 5.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < size.width ~/ step && i < count; i++) {
      final h = 3 + (size.height - 3) * levels[count - 1 - i];
      final x = size.width - i * step - step / 2;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.count != count || old.color != color;
}

/// A photo that goes with the message, small, with a way to take it off.
class _ChosenPhoto extends StatelessWidget {
  const _ChosenPhoto({super.key, required this.file, required this.onRemove});

  final ChatFile file;
  final VoidCallback onRemove;

  static const _side = 64.0;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Tooltip(
      message: file.name,
      child: SizedBox.square(
        dimension: _side + 8,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              bottom: 0,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Dt.rSm),
                child: Image.memory(
                  file.bytes,
                  width: _side,
                  height: _side,
                  // No larger in memory than it shows.
                  cacheWidth: (_side * MediaQuery.devicePixelRatioOf(context))
                      .round(),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  semanticLabel: 'Photo: ${file.name}',
                  errorBuilder: (_, _, _) => Container(
                    width: _side,
                    height: _side,
                    color: c.neutralBg,
                    child: Icon(Icons.image_outlined, color: c.textSecondary),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: Material(
                color: c.text,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onRemove,
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: c.surface,
                      semanticLabel: 'Take it off',
                    ),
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

/// The smiley: a small sheet of emoji put where the cursor is.
class _EmojiButton extends StatelessWidget {
  const _EmojiButton({required this.color, required this.onPick});

  final Color color;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 6),
    menuChildren: [EmojiSheet(onPick: onPick)],
    builder: (_, menu, _) => IconButton(
      key: const ValueKey('chat-emoji'),
      tooltip: 'Emoji',
      constraints: const BoxConstraints.tightFor(width: 40, height: 44),
      padding: EdgeInsets.zero,
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: Icon(Icons.sentiment_satisfied_alt_rounded, size: 23, color: color),
    ),
  );
}

/// Whether photos and files can be dropped on the conversation.
bool get chatTakesDrops => photoDropSupported;

/// A template in the list a "/" opens: its name, then how it begins.
class _TemplateRow extends StatelessWidget {
  const _TemplateRow(this.template);

  final MessageTemplate template;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Row(
      children: [
        Icon(AppIcons.template, size: 18, color: c.textMuted),
        const SizedBox(width: Dt.s8),
        Flexible(
          flex: 3,
          child: Text(
            template.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
        ),
        const SizedBox(width: Dt.s8),
        Flexible(
          flex: 2,
          child: Text(
            template.body.replaceAll(RegExp(r'\s+'), ' '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
          ),
        ),
      ],
    );
  }
}
