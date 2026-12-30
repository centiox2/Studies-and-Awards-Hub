import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../design/tone.dart';
import '../../models/app_user.dart';
import '../../models/user_role.dart';
import '../../services/account_services.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import 'user_sign_ins.dart';

/// Settings › People › Security (admins): sign-ins that went wrong, new
/// devices, and accounts to tidy up. A press shows that account's sign-ins,
/// where it can be signed out everywhere.
class SecuritySection extends ConsumerWidget {
  const SecuritySection({super.key});

  static String _day(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    if (DateUtils.isSameDay(t, now)) return 'today, ${_time(t)}';
    if (DateUtils.isSameDay(t, now.subtract(const Duration(days: 1)))) {
      return 'yesterday, ${_time(t)}';
    }
    return DateFormat(t.year == now.year ? 'd MMM' : 'd MMM y').format(t);
  }

  static String _time(DateTime t) => DateFormat('HH:mm').format(t);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final asked = ref.watch(securityOverviewProvider);
    final s = asked.value;
    void again() => ref.invalidate(securityOverviewProvider);

    final Widget body;
    if (s == null) {
      body = asked.hasError && !asked.isLoading
          ? _Problem(describeAccountError(asked.error!), onAgain: again)
          : const Skeleton(lines: 4);
    } else {
      final groups =
          <(String, IconData, Tone, List<(SecurityFinding, String)>)>[
            (
              'Locked now',
              AppIcons.locked,
              Tone.red,
              [
                for (final f in s.locked)
                  (
                    f,
                    f.at == null
                        ? 'Too many wrong passwords'
                        : 'Too many wrong passwords; opens again at '
                              '${_time(f.at!)}',
                  ),
              ],
            ),
            (
              'Wrong passwords in the last 7 days',
              AppIcons.problem,
              Tone.amber,
              [
                for (final f in s.failed)
                  (
                    f,
                    '${f.times == 1 ? 'Once' : '${f.times} times'}, last '
                        '${_day(f.at)}',
                  ),
              ],
            ),
            (
              'New devices in the last 30 days',
              Icons.devices_outlined,
              Tone.blue,
              [
                for (final f in s.devices)
                  (f, [?f.device, _day(f.at)].join(', ')),
              ],
            ),
            (
              'Still on the password you gave them',
              Icons.key_outlined,
              Tone.amber,
              [
                for (final f in s.temporary)
                  (f, 'They choose their own when they sign in'),
              ],
            ),
            (
              'Not used for 60 days',
              Icons.person_off_outlined,
              Tone.neutral,
              [
                for (final f in s.unused)
                  (
                    f,
                    f.at == null
                        ? 'Never signed in. Switch it off if it isn’t needed'
                        : 'Last used ${_day(f.at)}. Switch it off if it isn’t '
                              'needed',
                  ),
              ],
            ),
          ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${s.admins} ${s.admins == 1 ? 'admin' : 'admins'}, signed in on '
            '${s.signedIn} ${s.signedIn == 1 ? 'device' : 'devices'} in all.',
            key: const ValueKey('security-figures'),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: Dt.s16),
          if (s.allWell)
            const AppNote(
              key: ValueKey('security-well'),
              tone: Tone.green,
              icon: Icons.verified_user_outlined,
              title: 'All is well',
              text:
                  'No wrong passwords this week, no new devices, and every '
                  'account is in use.',
            ),
          for (final (title, icon, tone, found) in groups)
            if (found.isNotEmpty) _Group(title, icon, tone, found),
        ],
      );
    }
    return AppPanel(
      key: const ValueKey('security-section'),
      title: 'Security',
      subtitle: 'Sign-ins to look at, and accounts to tidy up.',
      compactHeader: true,
      trailingWidget: AppIconButton(
        AppIcons.refresh,
        key: const ValueKey('security-refresh'),
        name: 'Refresh',
        small: true,
        onPressed: asked.isLoading ? null : again,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: body,
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.why, {required this.onAgain});
  final String why;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) => AppNote(
    title: 'Couldn’t load this',
    text: why,
    tone: Tone.red,
    action: AppButton(
      'Try again',
      key: const ValueKey('security-again'),
      size: ButtonSize.small,
      onPressed: onAgain,
    ),
  );
}

/// A long list stays short until it's asked for.
class _Group extends StatefulWidget {
  const _Group(this.title, this.icon, this.tone, this.found);

  final String title;
  final IconData icon;
  final Tone tone;
  final List<(SecurityFinding, String)> found;

  @override
  State<_Group> createState() => _GroupState();
}

class _GroupState extends State<_Group> {
  static const _few = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final colours = context.clarity.tone(widget.tone);
    final found = widget.found;
    final shown = _all || found.length <= _few + 1
        ? found
        : found.take(_few).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: Dt.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GroupHeading(widget.title, count: found.length),
          const SizedBox(height: Dt.s4),
          AppRows(
            children: [
              for (final (f, line) in shown)
                AppListRow(
                  leading: Icon(widget.icon, size: 20, color: colours.fg),
                  title: f.name,
                  second: line,
                  onTap: () => showUserSignIns(
                    context,
                    AppUser(
                      id: f.userId,
                      username: '',
                      fullName: f.name,
                      role: UserRole.team,
                    ),
                  ),
                ),
            ],
          ),
          if (shown.length < found.length)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Show all ${found.length}',
                kind: ButtonKind.quiet,
                onPressed: () => setState(() => _all = true),
              ),
            ),
        ],
      ),
    );
  }
}
