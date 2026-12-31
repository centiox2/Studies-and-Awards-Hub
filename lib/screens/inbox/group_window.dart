import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../models/daily_report.dart';
import '../../services/app_links.dart';
import '../../services/inbox_service.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/phone_bits.dart';
import '../people/profile_photo.dart';
import '../daily_reports/chat/chat_controller.dart';
import 'chat_face.dart';
import 'pick_things.dart';
import '../../l10n/words.dart';

/// Asks which colleagues, by name. Null: cancelled.
Future<List<ChatPerson>?> pickPeople(
  BuildContext context, {
  required String title,
  required String main,
  Set<int> except = const {},
}) {
  final service = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(inboxServiceProvider);
  List<ChatPerson>? staff;
  return pickThings<ChatPerson>(
    context,
    title: title,
    hint: 'Search colleagues',
    keys: 'people',
    most: 199,
    main: main,
    describe: describeInboxError,
    none: 'No one else to pick.',
    load: (words) async {
      staff ??= await service.staff();
      return [
        (
          '',
          [
            for (final p in staff!)
              if (!except.contains(p.id) &&
                  p.name.toLowerCase().contains(words.toLowerCase()))
                personRow(p),
          ],
        ),
      ];
    },
  );
}

PickRow<ChatPerson> personRow(ChatPerson p) => PickRow(
  p,
  id: '${p.id}',
  title: p.name,
  leading: ChatFace.person(p.name, size: 32),
);

/// Asks for a group's name, and does [save] with it. True: saved.
Future<bool> askGroupName(
  BuildContext context, {
  required String title,
  required String main,
  required Future<void> Function(String name) save,
  String name = '',
}) async =>
    await showAppWindow<bool>(
      context: context,
      width: WindowWidth.small,
      builder: (_) =>
          _NameWindow(title: title, main: main, name: name, save: save),
    ) ??
    false;

class _NameWindow extends StatefulWidget {
  const _NameWindow({
    required this.title,
    required this.main,
    required this.name,
    required this.save,
  });

  final String title;
  final String main;
  final String name;
  final Future<void> Function(String name) save;

  @override
  State<_NameWindow> createState() => _NameWindowState();
}

class _NameWindowState extends State<_NameWindow> {
  late final _name = TextEditingController(text: widget.name);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 60) {
      setState(
        () => _error = name.isEmpty
            ? 'Give the group a name.'
            : 'A name takes 60 letters at most.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(name);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = describeInboxError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppWindow(
    title: widget.title,
    width: WindowWidth.small,
    main: AppButton(
      widget.main,
      key: const ValueKey('group-save'),
      kind: ButtonKind.main,
      working: _saving,
      onPressed: _save,
    ),
    child: AppTextField(
      'Name',
      key: const ValueKey('group-name'),
      controller: _name,
      example: 'Admissions team',
      error: _error,
      autofocus: true,
      action: TextInputAction.done,
      onSubmitted: (_) => _save(),
    ),
  );
}

/// What a group is about, in a few lines.
class _AboutWindow extends StatefulWidget {
  const _AboutWindow({required this.about, required this.save});

  final String about;
  final Future<void> Function(String about) save;

  @override
  State<_AboutWindow> createState() => _AboutWindowState();
}

class _AboutWindowState extends State<_AboutWindow> {
  late final _about = TextEditingController(text: widget.about);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _about.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final about = _about.text.trim();
    if (about.length > 300) {
      setState(() => _error = 'A description takes 300 letters at most.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(about);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = describeInboxError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppWindow(
    title: 'What the group is for',
    width: WindowWidth.small,
    main: AppButton(
      'Save',
      key: const ValueKey('about-save'),
      kind: ButtonKind.main,
      working: _saving,
      onPressed: _save,
    ),
    child: AppTextField(
      'Description',
      key: const ValueKey('about-text'),
      controller: _about,
      optional: true,
      example: 'Offers and deadlines of the February intake',
      error: _error,
      lines: 4,
      autofocus: true,
    ),
  );
}

/// Asks first, then leaves the group. True: left.
Future<bool> leaveGroup(BuildContext context, int chat, String name) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final service = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(inboxServiceProvider);
  final sure = await askToDelete(
    context,
    title: 'Leave “$name”?',
    what:
        'You no longer see its messages. Only someone in the group can add '
        'you again. When the last person leaves, the group is deleted.',
    action: 'Leave the group',
  );
  if (!sure) return false;
  try {
    await service.changeGroup(chat, 'leave');
    return true;
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(describeInboxError(e))));
    return false;
  }
}

/// A group's people and, for its managers, what can be changed. True: they
/// left it.
Future<bool> showGroupWindow(BuildContext context, ChatController chat) async =>
    await showAppWindow<bool>(
      context: context,
      builder: (_) => _GroupWindow(chat),
    ) ??
    false;

class _GroupWindow extends ConsumerStatefulWidget {
  const _GroupWindow(this.chat);

  final ChatController chat;

  @override
  ConsumerState<_GroupWindow> createState() => _GroupWindowState();
}

class _GroupWindowState extends ConsumerState<_GroupWindow> {
  bool _working = false;
  String? _error;

  ChatController get _chat => widget.chat;
  int get _id => _chat.source.id!;

  Future<void> _change(String what, List<int> people) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await ref
          .read(inboxServiceProvider)
          .changeGroup(_id, what, people: people);
      if (mounted) await _chat.refresh();
    } catch (e) {
      if (mounted) setState(() => _error = describeInboxError(e));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _add(List<ChatPerson> had) async {
    final more = await pickPeople(
      context,
      title: 'Add people',
      main: 'Add',
      except: {for (final p in had) p.id},
    );
    if (more == null || !mounted) return;
    await _change('add', [for (final p in more) p.id]);
  }

  /// Does [what] to the group's look, once at a time.
  Future<void> _look(Future<void> Function() what) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await what();
      if (mounted) await _chat.refresh();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ProfilePhotoException
              ? e.message
              : describeInboxError(e),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _picture() => _look(() async {
    final service = ref.read(inboxServiceProvider);
    final chosen = await pickProfilePicture();
    if (chosen == null) return;
    await service.groupLook(_id, picture: await squareProfilePhoto(chosen));
  });

  Future<void> _noPicture() => _look(
    () => ref.read(inboxServiceProvider).groupLook(_id, picture: Uint8List(0)),
  );

  Future<void> _about(String about) async {
    final done = await showAppWindow<bool>(
      context: context,
      width: WindowWidth.small,
      builder: (_) => _AboutWindow(
        about: about,
        save: (about) =>
            ref.read(inboxServiceProvider).groupLook(_id, about: about),
      ),
    );
    if ((done ?? false) && mounted) await _chat.refresh();
  }

  Future<void> _rename(String name) async {
    final done = await askGroupName(
      context,
      title: 'Rename the group',
      main: 'Rename',
      name: name,
      save: (name) =>
          ref.read(inboxServiceProvider).changeGroup(_id, 'rename', name: name),
    );
    if (done && mounted) await _chat.refresh();
  }

  Future<void> _write(ChatPerson p) async {
    try {
      final to = await ref.read(inboxServiceProvider).direct(p.id);
      if (!mounted) return;
      final pending = ref.read(pendingLinkProvider.notifier);
      Navigator.of(context).pop();
      pending.open(AppLink.chat(to));
    } catch (e) {
      if (mounted) setState(() => _error = describeInboxError(e));
    }
  }

  Future<void> _leave(String name) async {
    if (await leaveGroup(context, _id, name) && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _chat,
    builder: (context, _) {
      final info = _chat.chat?.info;
      final people = _chat.chat?.people ?? const <ChatPerson>[];
      final manager = info?.manager ?? false;
      final name = info?.name ?? '';
      return AppWindow(
        key: const ValueKey('group-window'),
        title: name,
        typed: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ChatFace.group(size: 56, chat: _id, picture: info?.picture),
                const SizedBox(width: Dt.s16),
                Expanded(
                  child: Text(
                    (info?.about ?? '').isEmpty
                        ? manager
                              ? 'Say what this group is for, so everyone '
                                    'knows what to write here.'
                              : 'No description yet.'
                        : info!.about,
                    key: const ValueKey('group-about'),
                    style: (info?.about ?? '').isEmpty
                        ? Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.clarity.textMuted)
                        : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Dt.s16),
            Wrap(
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              children: [
                if (manager) ...[
                  AppButton(
                    'Add people',
                    key: const ValueKey('group-add'),
                    icon: Icons.person_add_alt_1_outlined,
                    onPressed: _working ? null : () => _add(people),
                  ),
                  AppButton(
                    'Rename',
                    key: const ValueKey('group-rename'),
                    icon: AppIcons.change,
                    onPressed: _working ? null : () => _rename(name),
                  ),
                  AppButton(
                    'Description',
                    key: const ValueKey('group-describe'),
                    icon: Icons.notes,
                    onPressed: _working
                        ? null
                        : () => _about(info?.about ?? ''),
                  ),
                  AppButton(
                    info?.picture == null ? 'Add a picture' : 'New picture',
                    key: const ValueKey('group-picture'),
                    icon: Icons.add_a_photo_outlined,
                    onPressed: _working ? null : _picture,
                  ),
                  if (info?.picture != null)
                    AppButton(
                      'Remove picture',
                      key: const ValueKey('group-no-picture'),
                      icon: Icons.hide_image_outlined,
                      onPressed: _working ? null : _noPicture,
                    ),
                ],
                AppButton(
                  'Leave the group',
                  key: const ValueKey('group-leave'),
                  icon: Icons.logout,
                  onPressed: _working ? null : () => _leave(name),
                ),
              ],
            ),
            if (_error case final error?) ...[
              const SizedBox(height: Dt.s12),
              AppNote(title: error, tone: Tone.red),
            ],
            const SizedBox(height: Dt.s20),
            GroupHeading('People', count: people.length),
            const SizedBox(height: Dt.s8),
            AppRows(
              children: [
                for (final p in people)
                  AppListRow(
                    key: ValueKey('group-person-${p.id}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    leading: ChatFace.person(p.name, size: 32),
                    title: p.id == _chat.me ? 'You' : p.name,
                    second: !p.active
                        ? 'No longer has an account'
                        : p.manager
                        ? 'Manager'
                        : null,
                    actions: [
                      if (p.id != _chat.me)
                        PhoneMoreMenu(
                          key: ValueKey('group-more-${p.id}'),
                          tooltip: 'More about ${p.name}',
                          items: _items(p, manager),
                        ),
                    ],
                  ),
              ],
            ),
            if (!manager) ...[
              const SizedBox(height: Dt.s12),
              TrText(
                'Its managers add people, and change its name and picture.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      );
    },
  );

  List<PhoneMenuItem> _items(ChatPerson p, bool manager) => [
    if (p.active)
      (
        key: ValueKey('group-write-${p.id}'),
        icon: Icons.chat_bubble_outline,
        label: 'Write to them',
        onTap: () => _write(p),
      ),
    if (manager) ...[
      (
        key: ValueKey('group-manager-${p.id}'),
        icon: Icons.shield_outlined,
        label: p.manager ? 'No longer a manager' : 'Make a manager',
        onTap: () => _change(p.manager ? 'member' : 'manager', [p.id]),
      ),
      (
        key: ValueKey('group-remove-${p.id}'),
        icon: Icons.person_remove_outlined,
        label: 'Take out of the group',
        onTap: () => _change('remove', [p.id]),
      ),
    ],
  ];
}
