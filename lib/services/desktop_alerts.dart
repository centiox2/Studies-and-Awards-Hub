import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/application_repository.dart';
import '../state/app_state.dart';
import '../state/mobile_navigation.dart';
import 'daily_reports_service.dart';
import 'desktop_toast_stub.dart'
    if (dart.library.io) 'desktop_toast_io.dart'
    as toast;

/// Shows one notification on the desktop (Windows).
typedef DesktopToaster = Future<void> Function(
  int id,
  String title,
  String body,
);

/// The device's notifier: Windows only, in the real app (main() turns it
/// on); tests put in their own.
final desktopToasterProvider = FutureProvider<DesktopToaster?>((ref) async {
  if (!DesktopAlerts.enabled) return null;
  return toast.openDesktopToaster();
});

/// Settings › Your account › Notifications: Windows notifications on this
/// computer (on unless switched off).
const desktopAlertsPref = 'notify.desktop';
bool desktopAlertsOn(UiPrefs prefs) => prefs.get(desktopAlertsPref) != 'off';

/// Which Daily reports notifications also show on the desktop.
const desktopKinds = {
  NotificationKind.assigned,
  NotificationKind.returned,
  NotificationKind.mention,
};

/// Windows notifications for what shouldn't wait until someone looks: a
/// task given to you or returned, an @mention, and (once a day) your offer
/// letters that are overdue. To-dos whose time has come are shown by
/// TodoReminder.
final desktopAlertsProvider = NotifierProvider<DesktopAlerts, int>(
  DesktopAlerts.new,
);

class DesktopAlerts extends Notifier<int> {
  /// Set by main() for the real app on Windows.
  static bool enabled = false;

  bool _checking = false;
  bool _checkingOffers = false;

  @override
  int build() {
    // Something new in Daily reports: the badge's count went up.
    ref.listen(reportBadgeProvider, (before, now) {
      if (now != null && (before == null || now.unread > before.unread)) {
        unawaited(checkReports());
      }
    });
    ref.listen(currentUserProvider.select((u) => u?.id), (_, _) {
      unawaited(checkOffers());
    });
    unawaited(checkOffers());
    return 0;
  }

  Future<DesktopToaster?> _toaster() async {
    if (!desktopAlertsOn(ref.read(uiPrefProvider))) return null;
    try {
      return await ref.read(desktopToasterProvider.future);
    } catch (_) {
      return null;
    }
  }

  Future<void> _show(DesktopToaster show, int id, String t, String b) async {
    try {
      await show(id, t, b);
      state++;
    } catch (_) {
      // Windows refused this one: nothing else to do.
    }
  }

  /// New notifications since the last look. The first time on a device
  /// only notes where things are, so old ones don't all pop up at once.
  Future<void> checkReports() async {
    if (_checking) return;
    final user = ref.read(currentUserProvider)?.id;
    if (user == null) return;
    final show = await _toaster();
    if (show == null) return;
    _checking = true;
    try {
      final items = await ref.read(reportNotificationsProvider).load();
      if (!ref.mounted) return;
      final key = 'notify.desktop.last.$user';
      final prefs = ref.read(uiPrefProvider);
      final last = int.tryParse(prefs.get(key) ?? '');
      final newest = items.fold<int>(0, (m, n) => n.id > m ? n.id : m);
      if (newest > (last ?? 0)) prefs.set(key, '$newest');
      if (last == null) return;
      final fresh = [
        for (final n in items)
          if (n.id > last && !n.read && desktopKinds.contains(n.kind)) n,
      ];
      if (fresh.length > 3) {
        await _show(
          show,
          fresh.first.id,
          '${fresh.length} new in Daily reports',
          fresh.map((n) => n.title).take(3).join(' · '),
        );
        return;
      }
      for (final n in fresh) {
        await _show(show, n.id, n.title, n.detail);
      }
    } catch (_) {
      // Offline: asked again when the badge next changes.
    } finally {
      _checking = false;
    }
  }

  /// Once a day: the signed-in person's applications waiting too long for
  /// an offer letter (assignee matched by first name, as in Applications'
  /// "My overdue offers").
  Future<void> checkOffers() async {
    final me = ref
        .read(currentUserProvider)
        ?.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .first
        .toLowerCase();
    if (me == null || me.isEmpty) return;
    if (!ref.read(availableAppTabsProvider).contains(AppTab.applications)) {
      return;
    }
    final now = DateTime.now();
    final stamp = '${now.year}-${now.month}-${now.day}';
    final key = 'notify.desktop.offers.${ref.read(currentUserProvider)!.id}';
    final prefs = ref.read(uiPrefProvider);
    // One check at a time (start-up and a sign-in can ask together).
    if (prefs.get(key) == stamp || _checkingOffers) return;
    _checkingOffers = true;
    try {
      await _offers(me, now, key, stamp);
    } finally {
      _checkingOffers = false;
    }
  }

  Future<void> _offers(
    String me,
    DateTime now,
    String key,
    String stamp,
  ) async {
    final prefs = ref.read(uiPrefProvider);
    final show = await _toaster();
    if (show == null || !ref.mounted) return;
    final mine = ref
        .read(applicationRepositoryProvider)
        .all()
        .where(
          (a) =>
              a.assignee.trim().split(RegExp(r'\s+')).first.toLowerCase() ==
                  me &&
              a.offerOverdue(now),
        )
        .length;
    prefs.set(key, stamp);
    if (mine == 0) return;
    await _show(
      show,
      900000 + now.day,
      mine == 1
          ? '1 offer letter is overdue'
          : '$mine offer letters are overdue',
      'Waiting more than ${ApplicationRepository.offerReminderDays} days. '
      'Open Applications › My overdue offers.',
    );
  }
}
