import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/inbox_service.dart';
import '../../widgets/parts/parts.dart';
import '../daily_reports/chat/chat_bubble.dart' show FileEnding;
import '../daily_reports/chat/chat_controller.dart';
import '../daily_reports/chat/chat_style.dart' show openWebPage;
import '../daily_reports/file_actions.dart';
import '../daily_reports/file_preview.dart';
import 'chat_face.dart';
import 'pick_things.dart';

final _when = DateFormat('d MMM y, HH:mm');

/// Looks for words in one chat. The message picked, or null.
Future<int?> findInChat(BuildContext context, int chat) async {
  final service = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(inboxServiceProvider);
  final picked = await pickThings<int>(
    context,
    title: 'Search in this chat',
    hint: 'Words of a message or a file’s name',
    keys: 'chat-find',
    describe: describeInboxError,
    none: 'Type at least two letters that are in the message.',
    load: (words) async => [
      (
        '',
        [
          if (words.trim().length > 1)
            for (final f in await service.search(words.trim(), chat: chat))
              PickRow(
                f.id,
                id: '${f.id}',
                title: f.words.replaceAll(RegExp(r'\s+'), ' ').trim(),
                second: '${f.userName} · ${_when.format(f.at)}',
                leading: ChatFace.person(f.userName, size: 32),
              ),
        ],
      ),
    ],
  );
  return picked?.firstOrNull;
}

enum _Kind {
  photos('Photos'),
  files('Files'),
  links('Links');

  const _Kind(this.label);
  final String label;
}

/// Everything sent in a chat that isn't words. The message to go to, or
/// null.
Future<int?> showChatThings(BuildContext context, ChatController chat) =>
    showAppWindow<int>(
      context: context,
      width: WindowWidth.medium,
      builder: (_) => _ThingsWindow(chat),
    );

class _ThingsWindow extends ConsumerStatefulWidget {
  const _ThingsWindow(this.chat);

  final ChatController chat;

  @override
  ConsumerState<_ThingsWindow> createState() => _ThingsWindowState();
}

class _ThingsWindowState extends ConsumerState<_ThingsWindow> {
  _Kind _kind = _Kind.photos;
  ChatThings? _all;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    setState(() => _error = null);
    try {
      final all = await ref
          .read(inboxServiceProvider)
          .things(widget.chat.source.id!);
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _error = describeInboxError(e));
    }
  }

  void _goTo(int message) => Navigator.of(context).pop(message);

  Future<void> _open(ReportFile f) async {
    if (previewKindOf(f.openName) == PreviewKind.none) {
      try {
        await openReportFile(f, await widget.chat.fileBytes(f));
      } catch (e) {
        if (mounted) setState(() => _error = describeInboxError(e));
      }
      return;
    }
    await showFilePreview(
      context,
      file: f,
      load: () => widget.chat.fileBytes(f),
      onOpen: (bytes) => openReportFile(f, bytes),
      onSave: (bytes) => saveReportFile(f, bytes),
    );
  }

  Widget _toMessage(int message) => AppIconButton(
    Icons.chat_bubble_outline,
    key: ValueKey('thing-go-$message'),
    name: 'Show in the chat',
    onPressed: () => _goTo(message),
  );

  Widget _nothing(IconData icon, String title) =>
      EmptyMessage(icon: icon, title: title, compact: true);

  Widget _photos(List<ChatThing> all) => all.isEmpty
      ? _nothing(Icons.photo_outlined, 'No photos yet')
      : LayoutBuilder(
          builder: (context, box) {
            const gap = 6.0;
            final across = (box.maxWidth / 130).floor().clamp(3, 6);
            final side = (box.maxWidth - gap * (across - 1)) / across;
            // (Only those on screen are read: a window scrolls as a whole.)
            return SizedBox(
              height: 380,
              child: GridView.builder(
                key: const ValueKey('things-photos'),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: across,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                ),
                itemCount: all.length,
                itemBuilder: (_, i) => _Photo(
                  key: ValueKey('thing-photo-${all[i].file.id}'),
                  thing: all[i],
                  chat: widget.chat,
                  side: side,
                  onOpen: () => _open(all[i].file),
                  onGo: () => _goTo(all[i].message),
                ),
              ),
            );
          },
        );

  Widget _files(List<ChatThing> all) => all.isEmpty
      ? _nothing(Icons.description_outlined, 'No files yet')
      : AppRows(
          children: [
            for (final t in all)
              AppListRow(
                key: ValueKey('thing-file-${t.file.id}'),
                leading: FileEnding(t.file.ending),
                title: t.file.name,
                second:
                    '${t.userName} · ${t.file.sizeText}'
                    '${t.file.createdAt == null ? '' : ' · ${_when.format(t.file.createdAt!)}'}',
                onTap: () => _open(t.file),
                actions: [_toMessage(t.message)],
              ),
          ],
        );

  Widget _links(List<ChatLink> all) => all.isEmpty
      ? _nothing(Icons.link_rounded, 'No links yet')
      : AppRows(
          children: [
            for (final l in all)
              AppListRow(
                key: ValueKey('thing-link-${l.message}'),
                leading: const PickIcon(Icons.link_rounded, Tone.blue),
                title: l.title.isEmpty ? l.url : l.title,
                second:
                    '${Uri.tryParse(l.url)?.host ?? l.url} · ${l.userName} · '
                    '${_when.format(l.at)}',
                onTap: () {
                  if (Uri.tryParse(l.url) case final page?) {
                    unawaited(openWebPage(page));
                  }
                },
                actions: [_toMessage(l.message)],
              ),
          ],
        );

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final photos = [...?all?.files.where((f) => f.file.isPhoto)];
    final files = [...?all?.files.where((f) => !f.file.isPhoto)];
    final links = all?.links ?? const <ChatLink>[];
    String label(_Kind k) => switch (k) {
      _ when all == null => k.label,
      _Kind.photos => '${k.label} ${photos.length}',
      _Kind.files => '${k.label} ${files.length}',
      _Kind.links => '${k.label} ${links.length}',
    };
    return AppWindow(
      key: const ValueKey('things-window'),
      title: 'Photos, files and links',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSegments<_Kind>(
            expand: true,
            selected: _kind,
            onChanged: (k) => setState(() => _kind = k),
            options: [
              for (final k in _Kind.values)
                (k, label(k), ValueKey('things-${k.name}')),
            ],
          ),
          const SizedBox(height: Dt.s12),
          if (_error case final error?) ...[
            AppNote(title: error, tone: Tone.red),
            const SizedBox(height: Dt.s12),
          ],
          if (all == null)
            _error == null
                ? const Padding(
                    padding: EdgeInsets.all(Dt.s24),
                    child: AppLoading(),
                  )
                : AppButton('Try again', onPressed: _read)
          else
            switch (_kind) {
              _Kind.photos => _photos(photos),
              _Kind.files => _files(files),
              _Kind.links => _links(links),
            },
        ],
      ),
    );
  }
}

/// One of a chat's photos: a press opens it, a long one (or the right
/// button) goes to its message.
class _Photo extends StatefulWidget {
  const _Photo({
    super.key,
    required this.thing,
    required this.chat,
    required this.side,
    required this.onOpen,
    required this.onGo,
  });

  final ChatThing thing;
  final ChatController chat;
  final double side;
  final VoidCallback onOpen;
  final VoidCallback onGo;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  ImageProvider? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _image = widget.chat.photoNow('f${widget.thing.file.id}');
    if (_image == null) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final image = await widget.chat.photo(widget.thing.file);
      if (mounted) setState(() => _image = image);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final gone = Icon(Icons.image_not_supported_outlined, color: c.textMuted);
    return Tooltip(
      message: '${widget.thing.userName}\nHold to show it in the chat',
      triggerMode: TooltipTriggerMode.manual,
      child: Material(
        color: c.neutralBg,
        borderRadius: BorderRadius.circular(Dt.rSm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onOpen,
          onLongPress: widget.onGo,
          onSecondaryTap: widget.onGo,
          child: _failed
              ? gone
              : _image == null
              ? const SizedBox.expand()
              : Image(
                  image: _image!,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  semanticLabel: 'Photo: ${widget.thing.file.name}',
                  errorBuilder: (_, _, _) => gone,
                ),
        ),
      ),
    );
  }
}
