import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Uint8List;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../database/fast_dates.dart' show midnightOf;
import '../../design/app_theme.dart';
import '../../services/inbox_service.dart';
import '../../services/profile_service.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart' show availableAppTabsProvider;
import '../../widgets/app_dialog.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../../widgets/launch_or_copy.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/logo_loading.dart';
import '../revenue/payment_links.dart' show openLinkedTask;
import '../../services/leave_service.dart' show upcomingLeaveProvider;
import 'person_avatar.dart';
import 'profile_photo.dart';
import 'welcome_checklist.dart';
import '../../widgets/parts/buttons.dart';
import '../../widgets/parts/messages.dart';
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';
import '../../models/dates.dart';

/// "Away until 24 Dec" / "Away 2 – 5 Jan": their approved leave now or in
/// the next four weeks, from what the Overview's "Who's away" reads. Null
/// when they aren't away (or leave can't be read).
Widget? personAwayLine(BuildContext context, WidgetRef ref, int userId) {
  final upcoming = ref.watch(upcomingLeaveProvider).value;
  if (upcoming == null) return null;
  final today = midnightOf(DateTime.now());
  final next = [
    for (final r in upcoming.team)
      if (r.userId == userId && !r.end.isBefore(today)) r,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final r = next.firstOrNull;
  if (r == null) return null;
  final f = Dates.dayMonth;
  final text = r.start.isAfter(today)
      ? 'Away ${DateUtils.isSameDay(r.start, r.end) ? f.format(r.start) : '${f.format(r.start)} – ${f.format(r.end)}'}'
      : 'Away until ${f.format(r.end)}';
  final c = context.clarity;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.luggage_outlined, size: 16, color: c.warningFg),
      const SizedBox(width: 6),
      Text(
        text,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: c.warningFg, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

/// Opens someone's profile: their work basics, when they were last
/// active, and their open and latest tasks (only those you may see). A
/// dialog on a computer; the whole screen on a phone. [away] is shown
/// under their name (their approved leave, by default). [message]: offers
/// to write to them in the Inbox (not from the chat with them).
Future<void> showPersonProfile(
  BuildContext context,
  WidgetRef ref,
  int userId, {
  Widget? away,
  bool message = true,
}) => showAppDialog<void>(
  context: context,
  page: true,
  builder: (_) =>
      PersonProfileDialog(userId: userId, away: away, message: message),
);

/// When someone was last active: "Just now", "12 minutes ago", "3 hours
/// ago", "Yesterday", "3 Nov"; "Not yet" when never.
String lastActiveText(DateTime? at, {DateTime? now}) {
  if (at == null) return 'Not yet';
  final n = now ?? DateTime.now();
  final d = n.difference(at);
  if (d.inMinutes < 5) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} minutes ago';
  final today = midnightOf(n);
  final day = midnightOf(at);
  if (day == today) {
    return d.inHours == 1 ? 'An hour ago' : '${d.inHours} hours ago';
  }
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
  return DateFormat(at.year == n.year ? 'd MMM' : 'd MMM y').format(at);
}

/// The profile, read when it opens.
class PersonProfileDialog extends ConsumerWidget {
  const PersonProfileDialog({
    super.key,
    required this.userId,
    this.away,
    this.message = true,
  });

  final int userId;
  final Widget? away;
  final bool message;

  /// Opens the chat with them in the Inbox, in place of what's open.
  Future<void> _write(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    final requests = ref.read(chatRequestProvider.notifier);
    final actions = ref.read(appActionsProvider);
    try {
      final chat = await ref.read(inboxServiceProvider).direct(userId);
      if (!context.mounted) return;
      navigator.popUntil((r) => r.isFirst);
      requests.open(ChatRequest(chat));
      actions.selectTab(AppTab.inbox);
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(describeInboxError(e))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(staffProfileProvider(userId));
    final profile = async.value;
    final me = ref.watch(currentUserProvider)?.id;
    Widget body;
    if (profile != null) {
      body = _ProfileBody(
        profile: profile,
        you: profile.id == me,
        away: away ?? personAwayLine(context, ref, userId),
      );
    } else if (async.hasError) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, color: context.clarity.textMuted),
            const SizedBox(height: 10),
            Text(
              describeProfileError(async.error!),
              key: const ValueKey('person-profile-error'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            TryAgainButton(
              () => ref.refresh(staffProfileProvider(userId).future),
              kind: ButtonKind.quiet,
            ),
          ],
        ),
      );
    } else {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: AppLoading(),
      );
    }
    return AppDialog(
      key: const ValueKey('person-profile'),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      content: SizedBox(width: 480, child: SingleChildScrollView(child: body)),
      actions: [
        if (profile != null && profile.canEdit)
          TextButton.icon(
            key: const ValueKey('person-profile-edit'),
            onPressed: () => showEditProfile(context, ref, profile),
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: Text(profile.id == me ? 'Edit your profile' : 'Edit'),
          ),
        if (message &&
            profile != null &&
            profile.id != me &&
            profile.active &&
            ref.watch(availableAppTabsProvider).contains(AppTab.inbox))
          OutlinedButton.icon(
            key: const ValueKey('person-profile-message'),
            onPressed: () => _write(context, ref),
            icon: const Icon(Icons.forum_outlined, size: 16),
            label: const TrText('Message'),
          ),
        FilledButton(
          key: const ValueKey('person-profile-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const TrText('Close'),
        ),
      ],
    );
  }
}

class _ProfileBody extends ConsumerWidget {
  const _ProfileBody({
    required this.profile,
    required this.you,
    required this.away,
  });

  final StaffProfile profile;
  final bool you;
  final Widget? away;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary);
    final p = profile;
    final tasks = p.recentTasks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            PersonAvatar(
              userId: p.id,
              name: p.fullName,
              photoVersion: p.photoVersion,
              size: 72,
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        p.fullName,
                        key: const ValueKey('person-profile-name'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (you) const YouTag(),
                    ],
                  ),
                  if (p.roleLine.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(p.roleLine, style: muted),
                  ],
                  if (p.head || !p.active) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (p.head)
                          const StatusPill(
                            'Head of department',
                            tone: PillTone.accent,
                          ),
                        if (!p.active) const StatusPill('Account switched off'),
                      ],
                    ),
                  ],
                  if (away case final line?) ...[
                    const SizedBox(height: 8),
                    KeyedSubtree(
                      key: const ValueKey('person-profile-away'),
                      child: line,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const _GroupLabel('Work details'),
        const SizedBox(height: 8),
        _InfoGroup(
          rows: [
            _InfoRow(
              key: const ValueKey('person-profile-phone'),
              icon: Icons.phone_outlined,
              label: 'Phone',
              value: p.phone,
              empty: 'Not added',
              action: p.phone.isEmpty
                  ? null
                  : (
                      Icons.call_outlined,
                      'Call',
                      () => openOrCopy(
                        context,
                        Uri(
                          scheme: 'tel',
                          path: p.phone.replaceAll(RegExp(r'[^0-9+]'), ''),
                        ),
                        p.phone,
                      ),
                    ),
            ),
            _InfoRow(
              key: const ValueKey('person-profile-email'),
              icon: Icons.mail_outline,
              label: 'Work email',
              value: p.workEmail,
              empty: 'Not added',
              action: p.workEmail.isEmpty
                  ? null
                  : (
                      Icons.send_outlined,
                      'Email',
                      () => openOrCopy(
                        context,
                        Uri(scheme: 'mailto', path: p.workEmail),
                        p.workEmail,
                      ),
                    ),
            ),
            _InfoRow(
              key: const ValueKey('person-profile-start'),
              icon: Icons.event_outlined,
              label: 'Started',
              value: p.startDate == null
                  ? ''
                  : Dates.dayLongMonthYear.format(p.startDate!),
              empty: 'Not added',
            ),
            _InfoRow(
              key: const ValueKey('person-profile-active'),
              icon: Icons.schedule_outlined,
              label: 'Last active',
              value: p.lastActive == null && p.lastActiveHidden
                  ? ''
                  : lastActiveText(p.lastActive),
              empty: 'Hidden',
            ),
          ],
        ),
        if (tasks != null) ...[
          const SizedBox(height: 22),
          Row(
            children: [
              const Expanded(child: _GroupLabel('Activity')),
              StatusPill(
                p.openTasks == 1
                    ? '1 open task'
                    : '${p.openTasks ?? 0} open tasks',
                tone: (p.openTasks ?? 0) > 0
                    ? PillTone.accent
                    : PillTone.neutral,
                key: const ValueKey('person-profile-open'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                you
                    ? 'No tasks yet.'
                    : 'None of their tasks are ones you can see.',
                key: const ValueKey('person-profile-no-tasks'),
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            )
          else
            _InfoGroup(
              rows: [
                for (final t in tasks)
                  _TaskRow(
                    key: ValueKey('person-profile-task-${t.id}'),
                    task: t,
                    onTap: () => openLinkedTask(context, ref, t.id),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: context.clarity.textMuted,
      fontWeight: FontWeight.w600,
    ),
  );
}

/// Rows in a bordered group, with hairlines between them.
class _InfoGroup extends StatelessWidget {
  const _InfoGroup({required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.borderSubtle),
        borderRadius: BorderRadius.circular(Dt.rMd),
      ),
      child: Column(
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: c.borderSubtle),
            r,
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.empty,
    this.action,
  });

  final IconData icon;
  final String label;
  final String value;
  final String empty;
  final (IconData, String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final has = value.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 6, action == null ? 14 : 8, 6),
      child: Row(
        children: [
          // Every row 32 high inside, like those with a button.
          const SizedBox(height: 32),
          Icon(icon, size: 18, color: c.textMuted),
          const SizedBox(width: 12),
          SizedBox(
            width: MediaQuery.sizeOf(context).width < 500 ? 78 : 92,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: has
                ? SelectableText(value, style: theme.textTheme.bodyMedium)
                : Text(
                    empty,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
          ),
          if (action case (final i, final tip, final tap))
            IconButton(
              tooltip: tip,
              // Small, so rows with and without one are the same height; a
              // finger gets its full size.
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: context.sizes.isTouch ? 48 : 32,
                height: context.sizes.isTouch ? 48 : 32,
              ),
              iconSize: 18,
              onPressed: tap,
              icon: Icon(i, size: 18, color: c.accent),
            ),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({super.key, required this.task, required this.onTap});

  final ProfileTask task;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final tone = switch (task.status) {
      'done' => PillTone.positive,
      'blocked' => PillTone.negative,
      'waiting' => PillTone.warning,
      'in_progress' => PillTone.accent,
      _ => PillTone.neutral,
    };
    final when = task.updatedAt == null
        ? null
        : Dates.dayMonth.format(task.updatedAt!);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Icon(
              task.done ? Icons.task_alt : Icons.radio_button_unchecked,
              size: 18,
              color: task.done ? c.positiveFg : c.textMuted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (when != null)
                    Text(
                      'Updated $when',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            StatusPill(task.statusLabel, tone: tone),
            Icon(Icons.chevron_right, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- editing --

/// Changes a profile's photo and work basics (their own, or anyone's as an
/// admin; only an admin changes the start date). The profile back once
/// saved; null when closed without saving (a new photo is kept at once).
Future<StaffProfile?> showEditProfile(
  BuildContext context,
  WidgetRef ref,
  StaffProfile profile,
) => showAppDialog<StaffProfile>(
  context: context,
  page: true,
  builder: (_) => ProfileEditor(profile: profile),
);

/// Loose checks, the same as the online database's.
String? phoneProblem(String phone) {
  final p = phone.trim();
  if (p.isEmpty) return null;
  final digits = p.replaceAll(RegExp(r'[^0-9]'), '').length;
  if (p.length > 30 ||
      !RegExp(r'^\+?[0-9() .-]+$').hasMatch(p) ||
      digits < 7 ||
      digits > 15) {
    return 'Use digits, spaces and an optional + at the start.';
  }
  return null;
}

String? emailProblem(String email) {
  final e = email.trim();
  if (e.isEmpty) return null;
  if (e.length > 120 ||
      !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s.]{2,}$').hasMatch(e)) {
    return 'That doesn’t look like an email address.';
  }
  return null;
}

class ProfileEditor extends ConsumerStatefulWidget {
  const ProfileEditor({super.key, required this.profile});
  final StaffProfile profile;

  @override
  ConsumerState<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends ConsumerState<ProfileEditor> {
  late final _title = TextEditingController(text: widget.profile.jobTitle);
  late final _phone = TextEditingController(text: widget.profile.phone);
  late final _email = TextEditingController(text: widget.profile.workEmail);
  late DateTime? _start = widget.profile.startDate;
  late int? _photoVersion = widget.profile.photoVersion;

  /// A photo just chosen here (shown before the team list catches up).
  Uint8List? _newPhoto;
  bool _photoBusy = false;
  bool _saving = false;
  bool _tried = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  int get _id => widget.profile.id;

  /// The app's providers, kept from before an await: the editor may be
  /// closed by the time a save finishes, and the lists still refresh.
  late final ProviderContainer _app = ProviderScope.containerOf(
    context,
    listen: false,
  );

  void _changed() {
    _app.invalidate(staffDirectoryProvider);
    _app.invalidate(staffProfileProvider(_id));
    if (_id == _app.read(currentUserProvider)?.id) {
      unawaited(_app.read(onboardingProvider.notifier).reload());
    }
  }

  Future<void> _choosePhoto() async {
    final app = _app;
    setState(() => _error = null);
    Uint8List? picked;
    try {
      picked = await pickProfilePicture();
    } on ProfilePhotoException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The file chooser couldn’t open here.');
      }
      return;
    }
    if (picked == null || !mounted) return;
    setState(() => _photoBusy = true);
    try {
      final jpeg = await squareProfilePhoto(picked);
      final version = await app
          .read(profileServiceProvider)
          .setPhoto(_id, jpeg);
      if (version != null) {
        app.read(photoCacheProvider).write(_id, version, jpeg);
      }
      _changed();
      if (!mounted) return;
      setState(() {
        _newPhoto = jpeg;
        _photoVersion = version;
      });
    } on ProfilePhotoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _removePhoto() async {
    setState(() {
      _error = null;
      _photoBusy = true;
    });
    final app = _app;
    try {
      await app.read(profileServiceProvider).setPhoto(_id, null);
      app.read(photoCacheProvider).forget(_id);
      _changed();
      if (!mounted) return;
      setState(() {
        _newPhoto = null;
        _photoVersion = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _start ?? now,
      firstDate: DateTime(1980),
      lastDate: DateTime(now.year + 1, now.month, now.day),
      helpText: 'Start date',
    );
    if (picked != null && mounted) setState(() => _start = picked);
  }

  Future<void> _save() async {
    setState(() {
      _tried = true;
      _error = null;
    });
    if (phoneProblem(_phone.text) != null ||
        emailProblem(_email.text) != null ||
        _title.text.trim().length > 80) {
      return;
    }
    final app = _app; // before the await: the editor may close meanwhile
    setState(() => _saving = true);
    try {
      final saved = await app
          .read(profileServiceProvider)
          .save(
            _id,
            jobTitle: _title.text,
            phone: _phone.text,
            workEmail: _email.text,
            startDate: _start,
          );
      _changed();
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = describeProfileError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final p = widget.profile;
    final you = p.id == ref.watch(currentUserProvider)?.id;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final version = _photoVersion;
    final photo =
        _newPhoto ??
        (version == null
            ? null
            : ref.watch(staffPhotoProvider((_id, version))).value);
    final busy = _saving || _photoBusy;
    return AppDialog(
      key: const ValueKey('profile-editor'),
      title: Text(you ? 'Your profile' : 'Edit ${p.fullName}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      PersonAvatarFace(
                        name: p.fullName,
                        size: 72,
                        photo: photo,
                      ),
                      if (_photoBusy) const LogoLoading(size: 28),
                    ],
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            FilledButton.tonalIcon(
                              key: const ValueKey('profile-photo-choose'),
                              onPressed: busy ? null : _choosePhoto,
                              icon: const Icon(
                                Icons.photo_camera_outlined,
                                size: 16,
                              ),
                              label: Text(
                                photo == null ? 'Add a photo' : 'Change photo',
                              ),
                            ),
                            if (photo != null)
                              TextButton(
                                key: const ValueKey('profile-photo-remove'),
                                onPressed: busy ? null : _removePhoto,
                                child: const TrText('Remove'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TrText(
                          'A clear photo of your face works best. It’s cut '
                          'square and made small.',
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              AppField(
                'Job title',
                child: TextField(
                  key: const ValueKey('profile-title'),
                  controller: _title,
                  textInputAction: TextInputAction.next,
                  enabled: !busy,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'e.g. Admissions counsellor',
                    counterText: '',
                    errorText: _tried && _title.text.trim().length > 80
                        ? 'Keep it under 80 characters.'
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: Dt.s12),
              AppField(
                'Work phone',
                child: TextField(
                  key: const ValueKey('profile-phone'),
                  controller: _phone,
                  textInputAction: TextInputAction.next,
                  enabled: !busy,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  onChanged: (_) => _tried ? setState(() {}) : null,
                  decoration: InputDecoration(
                    hintText: 'e.g. +254 712 345 678',
                    errorText: _tried ? phoneProblem(_phone.text) : null,
                  ),
                ),
              ),
              const SizedBox(height: Dt.s12),
              AppField(
                'Work email',
                child: TextField(
                  key: const ValueKey('profile-email'),
                  controller: _email,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => busy ? null : _save(),
                  enabled: !busy,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.email],
                  onChanged: (_) => _tried ? setState(() {}) : null,
                  decoration: InputDecoration(
                    hintText: 'e.g. name@studiesandawards.com',
                    errorText: _tried ? emailProblem(_email.text) : null,
                  ),
                ),
              ),
              const SizedBox(height: Dt.s16),
              Row(
                children: [
                  Icon(Icons.event_outlined, size: 18, color: c.textMuted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TrText('Start date', style: muted),
                        Text(
                          _start == null
                              ? 'Not added'
                              : Dates.dayLongMonthYear.format(_start!),
                          key: const ValueKey('profile-start'),
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  if (p.canEditStart) ...[
                    if (_start != null)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() => _start = null),
                        child: const TrText('Clear'),
                      ),
                    OutlinedButton(
                      key: const ValueKey('profile-start-pick'),
                      onPressed: busy ? null : _pickStart,
                      child: Text(_start == null ? 'Add' : 'Change'),
                    ),
                  ] else
                    TrText('Set by an admin', style: muted),
                ],
              ),
              const SizedBox(height: Dt.s12),
              TrText(
                'Everyone signed in can see these work details. Your name '
                'and department come from your account.',
                style: muted,
              ),
              if (_error case final e?) ...[
                const SizedBox(height: Dt.s12),
                Text(
                  e,
                  key: const ValueKey('profile-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        DismissButton(
          'Cancel',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
        FilledButton(
          key: const ValueKey('profile-save'),
          onPressed: busy ? null : _save,
          child: WorkingWords(_saving, const TrText('Save')),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------- my profile --

/// Settings: the signed-in person's profile at a glance, with Edit, how
/// others see it, and the welcome checklist. Nothing without an account.
class MyProfileCard extends ConsumerWidget {
  const MyProfileCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserProvider);
    if (me == null || !ref.watch(accountsEnabledProvider)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final async = ref.watch(staffProfileProvider(me.id));
    final p = async.value;
    final onboarding = ref.watch(onboardingProvider).value;

    Widget body;
    if (p == null && async.hasError) {
      body = Row(
        children: [
          Icon(Icons.cloud_off_outlined, size: 18, color: c.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(describeProfileError(async.error!), style: muted),
          ),
          TryAgainButton(
            () => ref.refresh(staffProfileProvider(me.id).future),
            kind: ButtonKind.quiet,
          ),
        ],
      );
    } else if (p == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Skeleton(lines: 4),
      );
    } else {
      final details = [
        if (p.phone.isNotEmpty) p.phone,
        if (p.workEmail.isNotEmpty) p.workEmail,
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              PersonAvatar(
                userId: p.id,
                name: p.fullName,
                photoVersion: p.photoVersion,
                size: 56,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.fullName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      p.roleLine.isEmpty ? 'No job title yet' : p.roleLine,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      details.isEmpty
                          ? 'Add your phone and work email so people can '
                                'reach you.'
                          : details.join(' · '),
                      style: muted,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('my-profile-edit'),
                onPressed: () => showEditProfile(context, ref, p),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const TrText('Edit profile'),
              ),
              OutlinedButton(
                key: const ValueKey('my-profile-view'),
                onPressed: () => showPersonProfile(context, ref, p.id),
                child: const TrText('See it as others do'),
              ),
              TextButton.icon(
                key: const ValueKey('my-profile-welcome'),
                onPressed: () => showWelcomeChecklist(context, ref),
                icon: Icon(
                  onboarding?.complete ?? false
                      ? Icons.task_alt
                      : Icons.checklist_rtl_outlined,
                  size: 16,
                ),
                label: Text(
                  onboarding == null || !onboarding.started
                      ? 'Welcome checklist'
                      : 'Welcome checklist · ${onboarding.label}',
                ),
              ),
            ],
          ),
        ],
      );
    }
    return AppPanel(
      key: const ValueKey('my-profile-card'),
      title: 'Your profile',
      icon: Icons.badge_outlined,
      subtitle:
          'Your photo and work details, as everyone in the team sees them.',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: body,
      ),
    );
  }
}
