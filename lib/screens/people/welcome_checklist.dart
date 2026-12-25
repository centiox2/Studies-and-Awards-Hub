import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/desktop_alerts.dart';
import '../../services/phone_alerts.dart';
import '../../services/profile_service.dart';
import '../../state/app_state.dart';
import '../../widgets/clarity.dart';
import '../../widgets/motion.dart';
import '../settings/about_section.dart' show showWhatsNew;
import '../settings/tour_dialog.dart';
import 'person_avatar.dart';
import 'profile_sheet.dart';

/// The tour for someone new: a look around, not what changed lately.
const newcomerTour = <TourPage>[
  (
    icon: Icons.waving_hand_outlined,
    title: 'Welcome to S&A Hub',
    text:
        'It opens on Home: what needs you today, your to-dos, and every page '
        'you have. Here’s a quick look around.',
  ),
  (
    icon: Icons.description_outlined,
    title: 'Your tasks',
    text:
        'Daily reports holds your tasks. Send one for review when it’s done; '
        'the person who gave it, or your head, approves it. @mention someone '
        'to tell them about a task.',
  ),
  (
    icon: Icons.school_outlined,
    title: 'Applications and students',
    text:
        'Applications and Student tracker follow each client. Save the '
        'filters you use, and jump from an application to the student.',
  ),
  (
    icon: Icons.search,
    title: 'Find anything',
    text:
        'Search (Ctrl K, or the search button) finds students and tasks. '
        'Settings › Help has a short how-to for every page.',
  ),
  (
    icon: Icons.badge_outlined,
    title: 'Who’s who',
    text:
        'Tap a colleague’s photo or initials to see their work details and '
        'what they’re working on. Keep your own profile up to date in '
        'Settings.',
  ),
];

/// The accounts the welcome checklist has opened for by itself in this
/// run of the app (once each).
final _shownFor = <int>{};

/// Tests: as if the app had just started.
@visibleForTesting
void resetWelcomeShown() => _shownFor.clear();

/// Opens the welcome checklist by itself for someone new: once each time
/// the app starts, until every step is done or they choose "Finish later".
Future<void> maybeShowWelcome(BuildContext context, WidgetRef ref) async {
  final me = ref.read(currentUserProvider)?.id;
  if (me == null || _shownFor.contains(me)) return;
  OnboardingStatus? status;
  try {
    status = await ref.read(onboardingProvider.future);
  } catch (_) {
    return; // Offline, or not on the online database yet: next time.
  }
  if (status == null || !status.showsItself || !context.mounted) return;
  if (ref.read(currentUserProvider)?.id != me || !_shownFor.add(me)) return;
  await showWelcomeChecklist(context, ref);
}

/// The welcome checklist: a photo and phone, notifications, the tour and
/// who's who. Steps tick themselves as they're done; it can be opened
/// again later (Settings › Your profile).
Future<void> showWelcomeChecklist(BuildContext context, WidgetRef ref) =>
    showAppDialog<void>(
      context: context,
      page: true,
      builder: (_) => const WelcomeChecklist(),
    );

/// Whether notifications reach the person on this device: Android allows
/// them and they're on; on Windows, they're on; elsewhere only in the app.
Future<bool> notificationsOnHere(UiPrefs prefs) async {
  if (PhoneAlerts.enabled) {
    return desktopAlertsOn(prefs) && await PhoneAlerts.showsReminders();
  }
  if (DesktopAlerts.enabled) return desktopAlertsOn(prefs);
  return false;
}

class WelcomeChecklist extends ConsumerStatefulWidget {
  const WelcomeChecklist({super.key});

  @override
  ConsumerState<WelcomeChecklist> createState() => _WelcomeChecklistState();
}

class _WelcomeChecklistState extends ConsumerState<WelcomeChecklist> {
  OnboardingStep? _busy;
  String? _note;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _opened());
  }

  /// Someone who never had it starts it; notifications already on tick
  /// that step.
  Future<void> _opened() async {
    final notifier = ref.read(onboardingProvider.notifier);
    OnboardingStatus? status;
    try {
      status = await ref.read(onboardingProvider.future);
    } catch (_) {
      return;
    }
    if (!mounted || status == null) return;
    if (!status.started) await notifier.start();
    if (!mounted) return;
    if (!status.has(OnboardingStep.notifications) &&
        await notificationsOnHere(ref.read(uiPrefProvider))) {
      await notifier.mark(OnboardingStep.notifications);
    }
  }

  Future<void> _run(OnboardingStep step) async {
    setState(() {
      _busy = step;
      _note = null;
    });
    try {
      switch (step) {
        case OnboardingStep.profile:
          await _profile();
        case OnboardingStep.notifications:
          await _notifications();
        case OnboardingStep.tour:
          if (await showTour(context, pages: newcomerTour) && mounted) {
            await showWhatsNew(context);
          }
          await ref.read(onboardingProvider.notifier).mark(step);
        case OnboardingStep.whosWho:
          await ref.read(onboardingProvider.notifier).mark(step);
          if (mounted) await showWhosWho(context, ref);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _profile() async {
    final me = ref.read(currentUserProvider)?.id;
    if (me == null) return;
    StaffProfile profile;
    try {
      // Straight from the service: nothing here keeps the cached profile
      // alive while it loads.
      profile = await ref.read(profileServiceProvider).profile(me);
    } catch (e) {
      if (mounted) setState(() => _note = describeProfileError(e));
      return;
    }
    if (!mounted) return;
    await showEditProfile(context, ref, profile);
    await ref.read(onboardingProvider.notifier).reload();
    if (!mounted) return;
    final s = ref.read(onboardingProvider).value;
    if (s != null && !s.has(OnboardingStep.profile)) {
      setState(
        () => _note =
            'This ticks once you have both a photo and a phone '
            'number.',
      );
    }
  }

  Future<void> _notifications() async {
    final prefs = ref.read(uiPrefProvider);
    final notifier = ref.read(onboardingProvider.notifier);
    if (PhoneAlerts.enabled) {
      prefs.remove(desktopAlertsPref);
      await PhoneAlerts.askPermission();
      ref.read(phoneAlertsProvider.notifier).apply();
      if (await PhoneAlerts.showsReminders()) {
        await notifier.mark(OnboardingStep.notifications);
      } else if (mounted) {
        setState(
          () => _note =
              'Your phone is blocking notifications from S&A Hub. '
              'Allow them in the phone’s Settings › Apps › S&A Hub, then '
              'try again.',
        );
      }
      return;
    }
    if (DesktopAlerts.enabled) {
      prefs.remove(desktopAlertsPref);
      await notifier.mark(OnboardingStep.notifications);
      return;
    }
    // In a browser: they show in the app, under the bell.
    await notifier.mark(OnboardingStep.notifications);
  }

  Future<void> _later() async {
    await ref.read(onboardingProvider.notifier).dismiss();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final me = ref.watch(currentUserProvider);
    final async = ref.watch(onboardingProvider);
    final status = async.value;
    final first = (me?.fullName ?? '').trim().split(RegExp(r'\s+')).first;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary);

    String subtitle(OnboardingStep s) => switch (s) {
      OnboardingStep.profile =>
        'So colleagues know who you are and how to reach you.',
      OnboardingStep.notifications =>
        PhoneAlerts.enabled
            ? 'Hear about new tasks and mentions on this phone, even with the '
                  'app closed.'
            : DesktopAlerts.enabled
            ? 'Hear about new tasks and mentions on this computer, even with '
                  'the window minimised.'
            : 'In a browser they show inside the app, under the bell.',
      OnboardingStep.tour => 'A quick look around, in five short pages.',
      OnboardingStep.whosWho => 'Your department, your head and your team.',
    };
    String action(OnboardingStep s) => switch (s) {
      OnboardingStep.profile => 'Add',
      OnboardingStep.notifications =>
        PhoneAlerts.enabled || DesktopAlerts.enabled ? 'Turn on' : 'Got it',
      OnboardingStep.tour => 'Start',
      OnboardingStep.whosWho => 'Have a look',
    };
    IconData icon(OnboardingStep s) => switch (s) {
      OnboardingStep.profile => Icons.account_circle_outlined,
      OnboardingStep.notifications => Icons.notifications_active_outlined,
      OnboardingStep.tour => Icons.explore_outlined,
      OnboardingStep.whosWho => Icons.groups_2_outlined,
    };

    final done = status?.done ?? 0;
    final total = OnboardingStep.values.length;
    final complete = status?.complete ?? false;
    return AlertDialog(
      key: const ValueKey('welcome-checklist'),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (me != null)
                    PersonAvatar(userId: me.id, name: me.fullName, size: 48)
                  else
                    const SizedBox.shrink(),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          complete
                              ? 'You’re all set${first.isEmpty ? '' : ', $first'}'
                              : 'Welcome${first.isEmpty ? '' : ', $first'}!',
                          key: const ValueKey('welcome-title'),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          complete
                              ? 'Everything’s ready. You can come back to this '
                                    'from Settings.'
                              : 'A few quick steps to get you going. They tick '
                                    'themselves as you do them.',
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(Dt.rPill),
                      child: LinearProgressIndicator(
                        value: status == null ? null : done / total,
                        minHeight: 6,
                        backgroundColor: c.track,
                        color: complete ? c.positiveFg : c.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '$done of $total done',
                    key: const ValueKey('welcome-progress'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (async.hasError && status == null)
                Text(
                  'The checklist couldn’t be read. Check the internet and '
                  'open it again.',
                  style: muted,
                )
              else
                for (final (i, s) in OnboardingStep.values.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _StepRow(
                    key: ValueKey('welcome-step-${s.code}'),
                    number: i + 1,
                    icon: icon(s),
                    title: s.label,
                    subtitle: subtitle(s),
                    action: action(s),
                    done: status?.has(s) ?? false,
                    // A spinner only while asking the device; the other steps
                    // open a page of their own.
                    busy: _busy == s && s == OnboardingStep.notifications,
                    onTap: status == null || _busy != null
                        ? null
                        : () => _run(s),
                  ),
                ],
              if (_note case final n?) ...[
                const SizedBox(height: 12),
                Container(
                  key: const ValueKey('welcome-note'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.noticeBg,
                    border: Border.all(color: c.noticeBorder),
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: Text(
                    n,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.noticeFg,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!complete)
          TextButton(
            key: const ValueKey('welcome-later'),
            onPressed: _busy != null ? null : _later,
            child: const Text('Finish later'),
          ),
        FilledButton(
          key: const ValueKey('welcome-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(complete ? 'Done' : 'Close'),
        ),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    super.key,
    required this.number,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.action,
    required this.done,
    required this.busy,
    required this.onTap,
  });

  final int number;
  final IconData icon;
  final String title;
  final String subtitle;
  final String action;
  final bool done;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Material(
      color: done ? c.positiveBg.withValues(alpha: 0.5) : c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dt.rMd),
        side: BorderSide(color: done ? Colors.transparent : c.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              AnimatedContainer(
                duration: Motion.of(context, const Duration(milliseconds: 200)),
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? c.positiveFg : c.accentSoft,
                ),
                child: done
                    ? Icon(Icons.check_rounded, size: 18, color: c.surface)
                    : Icon(icon, size: 17, color: c.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$number. $title',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: done ? c.textSecondary : c.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (busy)
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (done)
                Text(
                  'Done',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: c.positiveFg,
                    fontWeight: FontWeight.w600,
                  ),
                )
              else
                Text(
                  action,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: c.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- who's who --

/// The person's department: its head and the people in it (tap one for
/// their profile).
Future<void> showWhosWho(BuildContext context, WidgetRef ref) =>
    showAppDialog<void>(
      context: context,
      page: true,
      builder: (_) => const WhosWhoDialog(),
    );

class WhosWhoDialog extends ConsumerWidget {
  const WhosWhoDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final me = ref.watch(currentUserProvider);
    final async = ref.watch(staffDirectoryProvider);
    final people = async.value;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.textSecondary);
    final mine = people?.where((p) => p.id == me?.id).firstOrNull;
    final dept = mine?.departmentId ?? me?.departmentId;
    final team = [
      for (final p in people ?? const <StaffPerson>[])
        if (dept != null && p.departmentId == dept) p,
    ];
    final heads = [
      for (final p in team)
        if (p.head) p,
    ];
    final others = [
      for (final p in team)
        if (!p.head) p,
    ];
    final deptName = team.firstOrNull?.department ?? '';

    Widget person(StaffPerson p) => _PersonRow(
      key: ValueKey('whos-who-${p.id}'),
      person: p,
      you: p.id == me?.id,
      onTap: () => showPersonProfile(context, ref, p.id),
    );

    Widget body;
    if (people == null && async.hasError) {
      body = Text(
        'The team couldn’t be read. Check the internet and try again.',
        style: muted,
      );
    } else if (people == null) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (dept == null || team.isEmpty) {
      body = Text(
        'You’re not in a department yet. An admin can add you; your head '
        'and team show here then.',
        key: const ValueKey('whos-who-none'),
        style: muted,
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            heads.isEmpty
                ? 'Your department has no head yet.'
                : heads.length == 1
                ? 'Your head'
                : 'Your heads',
            style: theme.textTheme.labelLarge?.copyWith(
              color: c.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          for (final p in heads) person(p),
          if (others.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Your team · ${others.length}',
              style: theme.textTheme.labelLarge?.copyWith(
                color: c.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            for (final p in others) person(p),
          ],
        ],
      );
    }
    return AlertDialog(
      key: const ValueKey('whos-who'),
      title: Text(deptName.isEmpty ? 'Who’s who' : 'Who’s who in $deptName'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: body)),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    super.key,
    required this.person,
    required this.you,
    required this.onTap,
  });

  final StaffPerson person;
  final bool you;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Dt.rSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Row(
          children: [
            PersonAvatar(userId: person.id, name: person.fullName, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          person.fullName,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (you) ...[const SizedBox(width: 6), const YouTag()],
                    ],
                  ),
                  if (person.jobTitle.isNotEmpty)
                    Text(
                      person.jobTitle,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------- admins' progress --

/// "2 of 4 done", "All done", or null for someone who never had the
/// welcome checklist (or when it can't be read). For the Users list.
String? onboardingProgressText(WidgetRef ref, int userId) {
  final s = ref.watch(onboardingProgressProvider).value?[userId];
  if (s == null || !s.started) return null;
  return s.label;
}

/// Admins: a small pill with someone's welcome checklist progress ("2 of 4
/// done"); nothing for people who never had it, or for non-admins.
class OnboardingProgressChip extends ConsumerWidget {
  const OnboardingProgressChip(this.userId, {super.key});
  final int userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(onboardingProgressProvider).value?[userId];
    if (s == null || !s.started) return const SizedBox.shrink();
    final left = [
      for (final step in OnboardingStep.values)
        if (!s.has(step)) step.label,
    ];
    return Tooltip(
      message: s.complete
          ? 'Welcome checklist: all done'
          : 'Welcome checklist${s.dismissed ? ' (put away)' : ''}. '
                'Still to do: ${left.join(', ')}.',
      child: StatusPill(
        s.label,
        key: ValueKey('onboarding-chip-$userId'),
        tone: s.complete
            ? PillTone.positive
            : s.dismissed
            ? PillTone.neutral
            : PillTone.warning,
      ),
    );
  }
}
