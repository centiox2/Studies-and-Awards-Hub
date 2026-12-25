/// Settings › Notifications › Send a test: shows one here now, and says
/// what would stop the real ones on this device.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart';
import 'alert_sound.dart';
import 'app_links.dart';
import 'desktop_alerts.dart';
import 'desktop_shell.dart';
import 'kept_notify_settings.dart';
import 'phone_alerts.dart';
import 'push_setup.dart';

/// Where to put it right.
enum AlertFix {
  windows('Open Windows settings'),
  phone('Open phone settings'),
  battery('Open battery settings');

  const AlertFix(this.label);
  final String label;

  Future<void> open() async {
    try {
      switch (this) {
        case windows:
          await DesktopShell.channel.invokeMethod<void>(
            'openNotificationSettings',
          );
        case phone:
          await PhoneAlerts.openSettings();
        case battery:
          await PushSetup.channel.invokeMethod<bool>('openAppSettings');
      }
    } on MissingPluginException {
      // An older window: the text says where to look.
    } on PlatformException {
      // The same.
    }
  }
}

/// Something that stops, quietens or delays notifications here.
class AlertProblem {
  const AlertProblem(this.text, {this.fix, this.stops = true});
  final String text;
  final AlertFix? fix;

  /// They don't show at all (false: only later, or without a sound).
  final bool stops;
}

/// The result of a test: whether one was shown, and what's in the way.
typedef AlertCheck = ({bool sent, List<AlertProblem> problems});

final alertCheckProvider = Provider<Future<AlertCheck> Function()>(
  (ref) => () async {
    final prefs = ref.read(uiPrefProvider);
    final sound = alertSoundOf(prefs);
    if (PhoneAlerts.enabled) await PhoneAlerts.askPermission();
    final problems = await alertProblems(
      on: desktopAlertsOn(prefs),
      quiet:
          keptNotifySettings(
            prefs,
            ref.read(currentUserProvider)?.id,
          )?.quietAt(DateTime.now()) ??
          false,
      sound: sound,
    );
    var sent = false;
    if (problems.every((p) => !p.stops)) {
      try {
        final show = await ref.read(desktopToasterProvider.future);
        await show?.call(
          // A new one each time: Android says one it still shows only once.
          710000 + DateTime.now().second,
          'This is a test',
          'Notifications from S&A Hub look like this.',
          link: AppLink.page(AppTab.settings).url,
        );
        sent = show != null;
      } catch (_) {
        // Said below: it wasn't shown.
      }
      // Android's comes with the notification.
      if (!PhoneAlerts.enabled) {
        await ref.read(alertSoundsProvider).preview(sound);
      }
    }
    return (sent: sent, problems: problems);
  },
);

/// What is in the way on this device, the worst first.
Future<List<AlertProblem>> alertProblems({
  required bool on,
  required bool quiet,
  required AlertSound sound,
}) async {
  final found = <AlertProblem>[];
  if (!on) {
    found.add(
      AlertProblem(
        PhoneAlerts.enabled
            ? 'Phone notifications are switched off on this page.'
            : 'Windows notifications are switched off on this page.',
      ),
    );
  }
  if (PhoneAlerts.enabled) {
    found.addAll(await _phoneProblems(sound));
  } else if (DesktopShell.enabled) {
    found.addAll(await _windowsProblems());
  } else if (kIsWeb) {
    found.add(
      const AlertProblem(
        'In a browser, notifications show and sound only while S&A Hub is '
        'open in a tab.',
        stops: false,
      ),
    );
  }
  if (quiet) {
    found.add(
      const AlertProblem(
        'These are your quiet hours: nothing pops up until they end.',
        stops: false,
      ),
    );
  }
  return found;
}

Future<List<AlertProblem>> _windowsProblems() async {
  String? held;
  try {
    held = await DesktopShell.channel.invokeMethod<String>(
      'whatHoldsNotifications',
    );
  } on MissingPluginException {
    held = null;
  } on PlatformException {
    held = null;
  }
  return switch (held) {
    'off' => const [
      AlertProblem(
        'Notifications are switched off in Windows.',
        fix: AlertFix.windows,
      ),
    ],
    'app_off' => const [
      AlertProblem(
        'Windows has notifications from S&A Hub switched off.',
        fix: AlertFix.windows,
      ),
    ],
    'dnd' => const [
      AlertProblem(
        'Do not disturb is on in Windows: notifications wait by the clock, '
        'without a sound.',
        fix: AlertFix.windows,
        stops: false,
      ),
    ],
    'busy' => const [
      AlertProblem(
        'Something is showing full screen: Windows holds notifications back '
        'until it’s closed.',
        stops: false,
      ),
    ],
    _ => const [],
  };
}

Future<List<AlertProblem>> _phoneProblems(AlertSound sound) async {
  final found = <AlertProblem>[];
  if (!await PhoneAlerts.showsReminders()) {
    found.add(
      const AlertProblem(
        'Your phone doesn’t allow notifications from S&A Hub.',
        fix: AlertFix.phone,
      ),
    );
  } else if (await PhoneAlerts.channelOff(sound)) {
    found.add(
      const AlertProblem(
        '“Tasks and reminders” is switched off for S&A Hub in the phone’s '
        'settings.',
        fix: AlertFix.phone,
      ),
    );
  }
  Map<Object?, Object?>? phone;
  try {
    phone = await PushSetup.channel.invokeMapMethod('phoneState');
  } on MissingPluginException {
    phone = null;
  } on PlatformException {
    phone = null;
  }
  if (phone?['restricted'] == true) {
    found.add(
      const AlertProblem(
        'The phone restricts S&A Hub’s battery use, so notifications may '
        'come late or not at all with the app closed. Choose '
        '“Unrestricted” or “Optimised”.',
        fix: AlertFix.battery,
        stops: false,
      ),
    );
  }
  if (!PhoneAlerts.pushReady) {
    found.add(
      const AlertProblem(
        'With the app closed, this phone looks for new ones about every 15 '
        'minutes.',
        stops: false,
      ),
    );
  }
  if (phone?['silent'] == true && sound != AlertSound.off) {
    found.add(
      const AlertProblem(
        'The phone is on silent, vibrate or Do not disturb: no sound.',
        stops: false,
      ),
    );
  }
  return found;
}
