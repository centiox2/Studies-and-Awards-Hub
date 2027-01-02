import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/file_delivery.dart' show pickWithData, readPicked;
import '../../../design/app_theme.dart';
import '../../../design/tone.dart';
import '../../../models/daily_report.dart';
import '../../../services/camera_photo.dart';
import '../../../services/drafts.dart';
import '../../../services/handed_over.dart';
import '../../../services/photo_text.dart'
    show photoDropSupported, photoPasteSupported;
import '../../../services/risky_files.dart';
import '../../../services/small_photo.dart';
import '../../../services/spell_check.dart';
import '../../../services/voice.dart';
import '../../../widgets/draft_line.dart';
import '../../../widgets/emoji_sheet.dart';
import '../../../widgets/mentions.dart';
import '../../../widgets/motion.dart';
import '../../../widgets/parts/logo_loading.dart';
import '../../inbox/pick_things.dart' show PickIcon;
import '../../revenue/scan_payments.dart' show ClipboardPhotos;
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
    final (words, to, files, card) = (_text.text, _reply, [..._files], _card);
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await inbox.service.sendLater(
        inbox.id,
        words.trim(),
        at,
        reply: to,
        files: await _chat.filesOnline(files),
        key: _laterKey,
        card: card?.link,
      );
      _laterKey = Outgoing.newKey();
      _chat.say('It goes ${timeWords(at)}');
      if (!mounted) {
        // Closed meanwhile: it isn't there to be sent again.
        unawaited(_draft.done());
        return;
      }
      // What was added while it went stays in the box.
      final now = _editing == null ? _text.text : _before;
      final rest = now.startsWith(words) ? now.substring(words.length) : now;
      setState(() {
        if (_editing == null) {
          _text.text = rest.trimLeft();
        } else {
          _before = rest.trimLeft();
        }
        _files.removeWhere(files.contains);
        if (_card == card) _card = null;
        if (_reply == to) _reply = null;
        _restored = false;
      });
      if (rest.trim().isEmpty) unawaited(_draft.done());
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
      send: (p) async {
        try {
          _chat.show(
            await inbox.service.poll(
              inbox.id,
              p.question,
              p.options,
              many: p.many,
              ends: p.ends,
              hidden: p.hidden,
              open: p.open,
              key: key.of('$p'),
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
  Future<void> addFiles(List<(String, Uint8List)> picked) =>
      _add([for (final (name, bytes) in picked) (name, () async => bytes)]);

  /// Each is read when it's its turn: a photo is made smaller before the
  /// next one is read.
  Future<void> _add(
    List<(String, Future<Uint8List?> Function())> picked,
  ) async {
    if (picked.isEmpty || _editing != null) return;
    final problems = <String>[];
    setState(() {
      _reading++;
      _problem = null;
    });
    for (final (name, read) in picked) {
      if (riskyFileName(name)) {
        problems.add('$name is a program or script, so it can’t be sent.');
        continue;
      }
      if (_files.length >= _most) {
        problems.add('A message takes $_most files at most.');
        break;
      }
      Uint8List? bytes;
      try {
        bytes = await read();
      } catch (_) {
        // Said below.
      }
      if (!mounted) return;
      if (bytes == null) {
        problems.add('$name couldn’t be read.');
        continue;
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
        withData: pickWithData,
        dialogTitle: 'Send photos or files',
      );
    } catch (_) {
      if (mounted) {
        setState(() => _problem = 'The file chooser didn’t open. Try again.');
      }
      return;
    }
    if (picked == null || !mounted) return;
    await _add([for (final f in picked.files) (f.name, () => readPicked(f))]);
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
    final files = <(String, Future<Uint8List?> Function())>[];
    final problems = <String>[];
    for (final f in details.files) {
      try {
        if (f is DropItemDirectory) {
          problems.add('Only files can be sent, not folders.');
        } else if (await f.length() > ReportFile.maxDriveBytes) {
          problems.add('${f.name} is over 10 MB, too big to send.');
        } else {
          files.add((f.name, f.readAsBytes));
        }
      } catch (_) {
        problems.add('${f.name} couldn’t be read.');
      }
    }
    if (!mounted) return;
    await _add(files);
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
      color: clarity.surface,
      padding: context.sizes.isTouch
          ? const EdgeInsets.fromLTRB(8, 6, 8, 8)
          : const EdgeInsets.fromLTRB(12, 6, 12, 12),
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
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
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
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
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
          if (_recording)
            _recordingBar(theme, c, clarity)
          else
            _box(theme, clarity),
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
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(10, 5, 2, 6),
    decoration: BoxDecoration(
      color: c.theirsSoft,
      border: Border(left: BorderSide(color: c.link, width: 3)),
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
                  color: c.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (words.isNotEmpty)
                Text(
                  words,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
                ),
            ],
          ),
        ),
        IconButton(
          key: closeKey,
          tooltip: 'Cancel',
          visualDensity: VisualDensity.compact,
          onPressed: onClose,
          icon: Icon(Icons.close, size: 18, color: c.muted),
        ),
      ],
    ),
  );

  /// The files going with the message.
  Widget _chosen(ThemeData theme, Clarity c) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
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
              visualDensity: VisualDensity.compact,
              deleteButtonTooltipMessage: 'Take it off',
              onDeleted: () => setState(() => _files.removeAt(i)),
            ),
        if (_reading > 0)
          const Padding(padding: EdgeInsets.all(8), child: LogoLoading()),
      ],
    ),
  );

  /// Puts [what] where the cursor is.
  void _put(String what) {
    final v = _text.value;
    if (v.text.length + what.length > _maxLetters) return;
    final at = v.selection.isValid
        ? v.selection
        : TextSelection.collapsed(offset: v.text.length);
    setState(
      () => _text.value = TextEditingValue(
        text: v.text.replaceRange(at.start, at.end, what),
        selection: TextSelection.collapsed(offset: at.start + what.length),
      ),
    );
  }

  /// Names someone: the list of people opens, as when @ is typed.
  void _name() {
    final v = _text.value;
    final at = v.selection.isValid ? v.selection.start : v.text.length;
    final before = v.text.substring(0, at);
    _put(before.isEmpty || before.trimRight() != before ? '@' : ' @');
    _focus.requestFocus();
  }

  /// A small button in the message box.
  static BoxConstraints _tool(BuildContext context) => context.sizes.isTouch
      ? const BoxConstraints.tightFor(width: 44, height: 44)
      : const BoxConstraints.tightFor(width: 32, height: 32);

  /// The message box: with a mouse the words have their own line over the
  /// buttons; with a finger all of it is one line, to leave the messages
  /// their room over the keyboard.
  Widget _box(ThemeData theme, Clarity clarity) {
    final touch = context.sizes.isTouch;
    final editing = _editing != null;
    final talk = _empty && !editing && _reading == 0 && voiceSupported;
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
      style: theme.textTheme.bodyMedium?.copyWith(color: clarity.text),
      decoration: InputDecoration(
        counterText: '',
        isDense: true,
        // (The box round it has the edge.)
        filled: false,
        hoverColor: Colors.transparent,
        hintText: touch ? 'Message' : 'Write a message',
        hintMaxLines: 1,
        contentPadding: touch
            ? const EdgeInsets.fromLTRB(4, 12, 4, 12)
            : const EdgeInsets.fromLTRB(14, 12, 14, 6),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );
    final words = CallbackShortcuts(
      bindings: {
        if (_keyboard) ...{
          const SingleActivator(LogicalKeyboardKey.enter): _send,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): _send,
          if (_empty && !editing && widget.onEditLast != null)
            const SingleActivator(LogicalKeyboardKey.arrowUp):
                widget.onEditLast!,
        },
        if (photoPasteSupported && _keyboard && !editing)
          const SingleActivator(LogicalKeyboardKey.keyV, control: true): _paste,
        if (editing)
          const SingleActivator(LogicalKeyboardKey.escape): stopEditing
        else if (_reply != null)
          const SingleActivator(LogicalKeyboardKey.escape): _stopReply,
      },
      child: MentionAutocomplete(
        controller: _text,
        people: widget.meta.mentionable,
        // Another line, or a long message gone: not in one jump.
        child: SmoothSize(alignment: Alignment.bottomCenter, child: field),
      ),
    );
    final plus = editing ? null : _plus(clarity);
    final emoji = _EmojiButton(
      color: clarity.textMuted,
      room: _tool(context),
      onPick: _put,
    );
    final go = _go(
      clarity,
      key: ValueKey(talk ? 'chat-record' : 'comment-send'),
      quiet: talk,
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
    );
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, box) => Container(
        decoration: BoxDecoration(
          color: clarity.sunk,
          border: Border.all(
            color: _focus.hasFocus ? clarity.textMuted : clarity.borderStrong,
          ),
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        child: box,
      ),
      child: touch
          ? Padding(
              padding: const EdgeInsets.all(2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  plus ?? const SizedBox(width: 10),
                  Expanded(child: words),
                  emoji,
                  go,
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                words,
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                  child: Row(
                    children: [
                      ?plus,
                      emoji,
                      if (widget.meta.mentionable.isNotEmpty)
                        IconButton(
                          key: const ValueKey('chat-mention'),
                          tooltip: 'Name someone',
                          constraints: _tool(context),
                          padding: EdgeInsets.zero,
                          onPressed: _name,
                          icon: Icon(
                            Icons.alternate_email_rounded,
                            size: 19,
                            color: clarity.textMuted,
                          ),
                        ),
                      const Spacer(),
                      go,
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  /// Sends, or records where there's nothing to send yet ([quiet]).
  Widget _go(
    Clarity c, {
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    VoidCallback? onLater,
    bool quiet = false,
  }) => GestureDetector(
    onSecondaryTap: onLater,
    // One button for another (record, send): it springs up in its place.
    child: SwapPop(
      child: Pressed(
        key: ValueKey(key),
        to: .88,
        child: IconButton.filled(
          key: key,
          tooltip: tooltip,
          style: IconButton.styleFrom(
            backgroundColor: quiet ? Colors.transparent : c.accent,
            foregroundColor: quiet ? c.textMuted : c.onAccent,
            disabledBackgroundColor: quiet ? Colors.transparent : c.neutralBg,
            disabledForegroundColor: c.faint,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
            fixedSize: _tool(context).biggest,
            minimumSize: _tool(context).biggest,
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.standard,
          ),
          onPressed: onPressed,
          onLongPress: onLater,
          icon: SwapPop(child: Icon(icon, key: ValueKey(icon), size: 20)),
        ),
      ),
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
    Widget button(VoidCallback onPressed, {bool open = false}) => IconButton(
      key: const ValueKey('chat-attach'),
      tooltip: share.isEmpty ? 'Photos and files' : 'Photos, files and more',
      constraints: _tool(context),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      // (Turned, it's a cross: pressed again, the menu closes.)
      icon: AnimatedRotation(
        turns: open ? .125 : 0,
        duration: Motion.of(context, Motion.medium),
        curve: Motion.curve,
        child: Icon(Icons.add_rounded, size: 22, color: c.textMuted),
      ),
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
      builder: (_, menu, _) => button(
        () => menu.isOpen ? menu.close() : menu.open(),
        open: menu.isOpen,
      ),
    );
  }

  Widget _recordingBar(ThemeData theme, ChatColors c, Clarity clarity) =>
      SideIn(
        child: Row(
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
                  borderRadius: BorderRadius.circular(Dt.rMd),
                  border: Border.all(color: clarity.borderStrong),
                ),
                child: Row(
                  children: [
                    // On and off, a second each.
                    AnimatedOpacity(
                      opacity: _clock.elapsed.inSeconds.isEven ? 1 : .3,
                      duration: Motion.of(
                        context,
                        const Duration(milliseconds: 600),
                      ),
                      child: Icon(
                        Icons.circle,
                        size: 11,
                        color: clarity.negativeFg,
                      ),
                    ),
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
            _go(
              clarity,
              key: const ValueKey('chat-record-send'),
              tooltip: 'Send the voice message',
              icon: Icons.arrow_upward_rounded,
              onPressed: () => _stopRecording(send: true),
            ),
          ],
        ),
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
  const _EmojiButton({
    required this.color,
    required this.room,
    required this.onPick,
  });

  final Color color;
  final BoxConstraints room;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 6),
    menuChildren: [EmojiSheet(onPick: onPick)],
    builder: (_, menu, _) => IconButton(
      key: const ValueKey('chat-emoji'),
      tooltip: 'Emoji',
      constraints: room,
      padding: EdgeInsets.zero,
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: Icon(Icons.sentiment_satisfied_alt_rounded, size: 20, color: color),
    ),
  );
}

/// Whether photos and files can be dropped on the conversation.
bool get chatTakesDrops => photoDropSupported;
