import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/cloud/cloud_api.dart';
import '../../services/hand_over.dart';
import '../../services/students_service.dart';
import '../../state/app_state.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/parts.dart';
import 'users_section.dart' show describeAccountError;

/// Admins: gives the work [from] leaves behind to one of [colleagues].
/// Returns who has it now (null: nobody).
Future<AppUser?> showHandOver(
  BuildContext context, {
  required AppUser from,
  required List<AppUser> colleagues,
}) => showAppWindow<AppUser>(
  context: context,
  width: WindowWidth.small,
  builder: (_) => HandOverWindow(from: from, colleagues: colleagues),
);

class HandOverWindow extends ConsumerStatefulWidget {
  const HandOverWindow({
    super.key,
    required this.from,
    required this.colleagues,
  });

  final AppUser from;

  /// Accounts that can sign in, without [from]'s.
  final List<AppUser> colleagues;

  @override
  ConsumerState<HandOverWindow> createState() => _HandOverWindowState();
}

class _HandOverWindowState extends ConsumerState<HandOverWindow> {
  HandOver? _work;
  AppUser? _to;

  /// What stays where it is, as unticked by the admin.
  final _keep = <HandOverPart>{};
  bool _keepClients = false;
  bool _busy = false;

  /// Asking what's left, and what the colleague picked can take.
  bool _looking = true;
  String? _error;

  /// Clients moved of those to move, while they are.
  (int, int)? _moved;

  /// Goes up with each look, so an answer for someone picked before isn't
  /// used.
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _look();
  }

  String get _first => widget.from.fullName.trim().split(RegExp(r'\s+')).first;

  Future<void> _look() async {
    final turn = ++_turn;
    try {
      final work = await ref
          .read(handOverProvider)
          .look(widget.from.id, to: _to?.id);
      if (mounted && turn == _turn) {
        setState(() {
          _work = work;
          _looking = false;
        });
      }
    } catch (e) {
      if (mounted && turn == _turn) {
        setState(() {
          _error = _describe(e);
          _looking = false;
        });
      }
    }
  }

  static String _describe(Object e) =>
      e is CloudException && const {'PGRST202', 'needs_update'}.contains(e.code)
      ? 'Handing over needs the online database update.'
      : describeAccountError(e);

  void _pick(AppUser? to) {
    setState(() {
      _to = to;
      _error = null;
      _looking = true;
    });
    _look();
  }

  static int _count(HandOver w, HandOverPart p) => switch (p) {
    HandOverPart.tasks => w.tasks,
    HandOverPart.checks => w.checks,
    HandOverPart.groups => w.groups,
    HandOverPart.followUps => w.followUps,
  };

  static String _says(HandOverPart p, int n) => switch (p) {
    HandOverPart.tasks => n == 1 ? '1 open task' : '$n open tasks',
    HandOverPart.checks =>
      n == 1
          ? '1 task they gave out or look over'
          : '$n tasks they gave out or look over',
    HandOverPart.groups =>
      n == 1 ? '1 chat group they manage' : '$n chat groups they manage',
    HandOverPart.followUps =>
      n == 1 ? '1 client to call again' : '$n clients to call again',
  };

  List<HandOverClient> _clients(HandOver w) => [
    for (final c in w.clients)
      if (w.contactFor(c) != null) c,
  ];

  Set<HandOverPart> _parts(HandOver w) => {
    for (final p in HandOverPart.values)
      if (_count(w, p) > 0 && !_keep.contains(p)) p,
  };

  Future<void> _give() async {
    final to = _to;
    final work = _work;
    if (to == null || work == null || _busy) return;
    final clients = _keepClients ? const <HandOverClient>[] : _clients(work);
    setState(() {
      _busy = true;
      _error = null;
      _moved = clients.isEmpty ? null : (0, clients.length);
    });
    try {
      // Clients first: their days to call go only to who may open them.
      final byContact = <String, List<String>>{};
      for (final c in clients) {
        byContact.putIfAbsent(work.contactFor(c)!, () => []).add(c.rec);
      }
      var done = 0;
      final students = ref.read(studentsProvider);
      for (final MapEntry(key: contact, value: recs) in byContact.entries) {
        for (var i = 0; i < recs.length; i += _atOnce) {
          final some = recs.skip(i).take(_atOnce).toList();
          await students.reassign(some, contact);
          done += some.length;
          if (mounted) setState(() => _moved = (done, clients.length));
        }
      }
      final parts = _parts(work);
      if (parts.isNotEmpty) {
        await ref.read(handOverProvider).give(widget.from.id, to.id, parts);
      }
      if (mounted) Navigator.pop(context, to);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _moved = null;
        _looking = true;
        _error = clients.isEmpty ? _describe(e) : describeStudentsError(e);
      });
      // What went already is off the list.
      await _look();
    }
  }

  /// Clients in one request (Airtable takes ten at a time).
  static const _atOnce = 20;

  @override
  Widget build(BuildContext context) {
    final work = _work;
    final to = _to;
    final ready =
        to != null &&
        work != null &&
        !_looking &&
        (_parts(work).isNotEmpty ||
            (!_keepClients && _clients(work).isNotEmpty));
    return PopScope(
      canPop: !_busy,
      child: AppWindow(
        key: const ValueKey('hand-over'),
        title: 'Hand over $_first’s work',
        width: WindowWidth.small,
        cancel: work != null && work.isEmpty ? 'Close' : 'Not now',
        main: work != null && work.isEmpty
            ? null
            : AppButton(
                'Hand over',
                key: const ValueKey('hand-over-do'),
                kind: ButtonKind.main,
                working: _busy,
                onPressed: ready && !_busy ? _give : null,
                whyOff: to == null
                    ? 'Choose who takes it over'
                    : _looking
                    ? 'Checking what they can take'
                    : 'Tick something to hand over',
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (work == null && _error == null)
              const Skeleton(lines: 4)
            else if (work != null && work.isEmpty)
              EmptyMessage(
                title: 'Nothing to hand over',
                icon: AppIcons.task,
                text:
                    '$_first has no open tasks, clients, groups or calls '
                    'left.',
                compact: true,
              )
            else if (work != null) ...[
              AppField(
                'Who takes it over',
                child: AppSelect<int>(
                  key: const ValueKey('hand-over-to'),
                  isExpanded: true,
                  menuMaxHeight: 360,
                  value: to?.id,
                  items: [
                    for (final u in widget.colleagues)
                      DropdownMenuItem(
                        value: u.id,
                        child: Text(
                          u.fullName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (id) => _pick(
                          widget.colleagues
                              .where((u) => u.id == id)
                              .firstOrNull,
                        ),
                ),
              ),
              const SizedBox(height: Dt.s16),
              if (work.clients.isNotEmpty) _clientsLine(context, work),
              for (final p in HandOverPart.values)
                if (_count(work, p) > 0)
                  TickLine(
                    _says(p, _count(work, p)),
                    key: ValueKey('hand-over-${p.code}'),
                    on: !_keep.contains(p),
                    onChanged: _busy
                        ? null
                        : (on) => setState(
                            () => on ? _keep.remove(p) : _keep.add(p),
                          ),
                  ),
              const SizedBox(height: Dt.s12),
              Text(
                'Finished work and work waiting for review stay in $_first’s '
                'name. Private chats aren’t handed over.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: context.clarity.textMuted),
              ),
              if (_moved case (final done, final all)?) ...[
                const SizedBox(height: Dt.s16),
                ProgressLine('Moving clients', value: done, of: all),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: Dt.s12),
              AppNote(
                key: const ValueKey('hand-over-error'),
                title: _error!,
                text: work == null
                    ? null
                    : 'What wasn’t handed over is still listed here.',
                tone: Tone.red,
                action: work == null
                    ? AppButton(
                        'Try again',
                        size: ButtonSize.small,
                        onPressed: () {
                          setState(() => _error = null);
                          _look();
                        },
                      )
                    : null,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _clientsLine(BuildContext context, HandOver work) {
    final sizes = context.sizes;
    final n = work.clients.length;
    final to = _to;
    final can = _clients(work).length;
    final known = to != null && !_looking;
    final why = !known || can == n
        ? null
        : can == 0
        ? '${to.fullName} isn’t one of the contact names, so clients stay. '
              'Connect a name to them in the Student tracker’s settings.'
        : '${n - can} stay: ${to.fullName} has no contact name for '
              '${work.visaContact == null ? 'the visa stage' : 'them'}.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TickLine(
          n == 1 ? '1 client' : '$n clients',
          key: const ValueKey('hand-over-clients'),
          on: !_keepClients && (!known || can > 0),
          onChanged: _busy || (known && can == 0)
              ? null
              : (on) => setState(() => _keepClients = !on),
        ),
        if (why != null)
          Padding(
            // Under the line's words, past its tick.
            padding: EdgeInsetsDirectional.only(
              start: sizes.tick + (sizes.isTouch ? 12 : 8),
              bottom: Dt.s8,
            ),
            child: Text(
              why,
              key: const ValueKey('hand-over-clients-why'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.clarity.textMuted),
            ),
          ),
      ],
    );
  }
}
