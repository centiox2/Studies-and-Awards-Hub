/// Your notification settings (Settings › Notifications), kept online for
/// your account; the server and this device both follow them.
library;

import 'notification_kind.dart';

/// Your notification settings, kept for your account.
class NotifySettings {
  const NotifySettings({
    this.off = const {},
    this.pushOff = const {},
    this.quietFrom,
    this.quietTo,
    this.quietWeekends = false,
    this.digestMinute,
    this.quietNow = false,
    this.serverKinds = const [],
  });

  /// Not under the bell (and so not popping up either).
  final Set<String> off;

  /// Under the bell, but not popping up on a phone or computer.
  final Set<String> pushOff;

  /// Quiet hours, minutes after midnight office time; both or neither.
  final int? quietFrom;
  final int? quietTo;

  /// Quiet all Saturday and Sunday too.
  final bool quietWeekends;

  /// When the morning summary comes, minutes after midnight (null: off).
  final int? digestMinute;

  /// In quiet hours right now, as the server reckons it.
  final bool quietNow;

  /// Every kind the server has for this person: (kind, what, when, pops
  /// up). Empty with an older online database.
  final List<(String, String, String, bool)> serverKinds;

  /// The kinds with a switch in Settings: the ones this version knows and
  /// those added to the server since.
  List<(String, String, String, bool)> get kinds {
    final known = {for (final k in notificationKinds) k.$1};
    final here = {for (final k in serverKinds) k.$1: k.$4};
    return [
      for (final (kind, label, hint) in notificationKinds)
        if (here.isEmpty || here.containsKey(kind))
          (kind, label, hint, here[kind] ?? popUpKinds.contains(kind)),
      for (final k in serverKinds)
        if (!known.contains(k.$1)) k,
    ];
  }

  bool get hasQuietHours => quietFrom != null && quietTo != null;

  bool underBell(String kind) => !off.contains(kind);

  /// Pops up on a device (when it is a kind that can).
  bool popsUp(String kind) => _canPopUp(kind) && wants(kind);

  /// As the server has it; an older one: as this version knows it.
  bool _canPopUp(String kind) {
    for (final k in serverKinds) {
      if (k.$1 == kind) return k.$4;
    }
    return popUpKinds.contains(kind);
  }

  /// Not switched off for pop-ups (nor altogether).
  bool wants(String kind) => underBell(kind) && !pushOff.contains(kind);

  /// Quiet at [at] (office time is East Africa, UTC+3, all year).
  bool quietAt(DateTime at) {
    final local = at.toUtc().add(const Duration(hours: 3));
    if (quietWeekends && local.weekday >= DateTime.saturday) return true;
    final from = quietFrom, to = quietTo;
    if (from == null || to == null || from == to) return false;
    final m = local.hour * 60 + local.minute;
    return from < to ? m >= from && m < to : m >= from || m < to;
  }

  NotifySettings copyWith({
    Set<String>? off,
    Set<String>? pushOff,
    int? Function()? quietFrom,
    int? Function()? quietTo,
    bool? quietWeekends,
    int? Function()? digestMinute,
  }) => NotifySettings(
    off: off ?? this.off,
    pushOff: pushOff ?? this.pushOff,
    quietFrom: quietFrom == null ? this.quietFrom : quietFrom(),
    quietTo: quietTo == null ? this.quietTo : quietTo(),
    quietWeekends: quietWeekends ?? this.quietWeekends,
    digestMinute: digestMinute == null ? this.digestMinute : digestMinute(),
    quietNow: quietNow,
    serverKinds: serverKinds,
  );

  static int? _minute(Object? v) => (v as num?)?.toInt();

  factory NotifySettings.fromJson(Map<String, Object?> json) => NotifySettings(
    off: {for (final k in json['off'] as List? ?? const []) '$k'},
    pushOff: {for (final k in json['push_off'] as List? ?? const []) '$k'},
    quietFrom: _minute(json['quiet_from']),
    quietTo: _minute(json['quiet_to']),
    quietWeekends: json['quiet_weekends'] as bool? ?? false,
    digestMinute: _minute(json['digest_minute']),
    quietNow: json['quiet_now'] as bool? ?? false,
    serverKinds: [
      for (final k in json['kinds'] as List? ?? const [])
        if (k is Map && '${k['label'] ?? ''}'.isNotEmpty)
          (
            '${k['kind']}',
            '${k['label']}',
            '${k['hint'] ?? ''}',
            k['pops_up'] as bool? ?? true,
          ),
    ],
  );

  Map<String, Object?> toJson() => {
    'off': off.toList()..sort(),
    'push_off': pushOff.toList()..sort(),
    'quiet_from': quietFrom,
    'quiet_to': quietTo,
    'quiet_weekends': quietWeekends,
    'digest_minute': digestMinute,
  };
}
