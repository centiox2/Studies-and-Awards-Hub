/// Your notification settings (Settings › Notifications), kept online for
/// your account; the server and this device both follow them.
library;

/// The kinds that can pop up on a phone or computer; the rest only wait
/// under the bell. The same list as the server's push_claim.
const popUpKinds = {
  'assigned',
  'returned',
  'mention',
  'overdue',
  'reminder',
  'follow_up',
  'doc_expiry',
  'digest',
  'leave_request',
  'leave_decision',
};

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

  bool get hasQuietHours => quietFrom != null && quietTo != null;

  bool underBell(String kind) => !off.contains(kind);

  /// Pops up on a device (when it is a kind that can).
  bool popsUp(String kind) =>
      popUpKinds.contains(kind) && underBell(kind) && !pushOff.contains(kind);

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
