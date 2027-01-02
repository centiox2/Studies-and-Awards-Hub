import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/cloud_config.dart';
import '../models/account_role.dart';
import '../models/action_rights.dart';
import '../models/app_user.dart';
import '../models/staff.dart';
import '../models/user_role.dart';
import '../repositories/client_count_repository.dart';
import '../repositories/report_repository.dart';
import '../repositories/revenue_repository.dart';
import '../database/database.dart';
import '../database/fast_dates.dart';
import '../repositories/week_repository.dart';
import '../services/app_diagnostic_log.dart';
import '../services/change_history.dart';
import '../services/memory_saver.dart' show Lighter;
import 'providers.dart';

export '../models/action_rights.dart';
export '../models/app_user.dart';
export '../models/daily_report.dart';
export '../models/report_days.dart';
export '../models/task_rights.dart';
export '../models/user_role.dart';
export 'providers.dart';

/// Bumps whenever any data changes so dependent providers refresh.
final dataVersionProvider = NotifierProvider<DataVersionNotifier, int>(
  DataVersionNotifier.new,
);

class DataVersionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Bumped by the "N" shortcut on Revenue: the page puts the cursor in the
/// amount box for a new payment.
final newPaymentRequestProvider = NotifierProvider<DataVersionNotifier, int>(
  DataVersionNotifier.new,
);

/// All staff (active and inactive) in display order.
final staffListProvider = Provider<List<Staff>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.read(staffRepositoryProvider).getAll();
});

/// Everyone signs in with their own username and password when this build
/// has the online database (where the accounts are kept). Without it, the
/// app keeps the four shared profiles on this device.
final accountsEnabledProvider = Provider<bool>((ref) => CloudConfig.active);

/// The person signed in (personal accounts); null before anyone signs in,
/// and always null with the shared profiles.
final currentUserProvider = NotifierProvider<CurrentUserNotifier, AppUser?>(
  CurrentUserNotifier.new,
);

class CurrentUserNotifier extends Notifier<AppUser?> {
  /// Opens straight in for the account kept signed in on this device
  /// ("Remember me"); otherwise the sign-in screen.
  @override
  AppUser? build() {
    if (!ref.read(accountsEnabledProvider)) return null;
    return ref.read(authRepositoryProvider).rememberedUser?.user;
  }

  /// The admin's own account while they preview a role (null otherwise).
  AppUser? _real;

  /// The signed-in person's own account, also while previewing a role
  /// (what's saved on this device).
  AppUser? get ownAccount => _real ?? state;

  /// An admin sees the app as role [r] gives it: its access level, pages,
  /// Overview cards, report access and actions. Their sign-in, data and
  /// what the online database lets them do stay their own. Kept in memory
  /// only; [endPreview] (or signing out) goes back.
  void preview(AccountRole r) {
    final real = _real ?? state;
    if (real == null || real.role != UserRole.admin) return;
    _real = real;
    ref.read(rolePreviewProvider.notifier)._set(r);
    ref.read(navTabProvider.notifier).reset();
    state = real.copyWith(
      role: r.base,
      reportAccess: r.reportAccess,
      pages: () => r.pages,
      cards: r.cards,
      roleId: () => r.id,
      blocked: r.base == UserRole.admin ? const {} : r.blocked,
    );
  }

  /// Back to the admin's own view after [preview].
  void endPreview() {
    final real = _real;
    if (real == null) return;
    _real = null;
    ref.read(rolePreviewProvider.notifier)._set(null);
    ref.read(navTabProvider.notifier).reset();
    state = real;
  }

  void _dropPreview() {
    _real = null;
    ref.read(rolePreviewProvider.notifier)._set(null);
  }

  /// [user] signed in (their password, and any first-time new password,
  /// already done).
  void signedIn(AppUser user) {
    _dropPreview();
    // Ctrl+Z never takes back the last person's counts.
    ref.invalidate(undoProvider);
    ref.read(navTabProvider.notifier).reset();
    state = user;
  }

  /// Their latest details from the online database (a new name, say).
  /// Nothing changes (and nothing reloads) when they're the same.
  void update(AppUser user) {
    if (_real != null) {
      // Previewing a role: their own details wait until it ends.
      if (_real!.id == user.id) _real = user;
      return;
    }
    final now = state;
    if (now?.id != user.id) return;
    if (jsonEncode(now!.toJson()) == jsonEncode(user.toJson())) return;
    state = user;
  }

  void signedOut() {
    _dropPreview();
    ref.invalidate(undoProvider);
    ref.read(navTabProvider.notifier).reset();
    state = null;
  }
}

/// The role an admin is previewing the app as (Settings › Users › Roles),
/// or null. Started and ended through [CurrentUserNotifier.preview].
final rolePreviewProvider = NotifierProvider<RolePreviewNotifier, AccountRole?>(
  RolePreviewNotifier.new,
);

class RolePreviewNotifier extends Notifier<AccountRole?> {
  @override
  AccountRole? build() => null;

  void _set(AccountRole? r) => state = r;
}

/// The actions (codes) an admin took away from the person signed in;
/// none for admins and the shared profiles.
final blockedActionsProvider = Provider<Set<String>>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null || user.role == UserRole.admin) return const {};
  return user.blocked;
});

/// Whether the person signed in may do [ActionRight] (true with the shared
/// profiles, which have no accounts).
final mayDoProvider = Provider.family<bool, ActionRight>(
  (ref, action) => !ref.watch(blockedActionsProvider).contains(action.code),
);

/// The staff member the signed-in account is linked to (Settings › Users),
/// for "your numbers" across the app; null when not linked.
final linkedStaffProvider = Provider<Staff?>((ref) {
  final id = ref.watch(currentUserProvider)?.staffId;
  if (id == null) return null;
  return ref.watch(staffListProvider).where((s) => s.id == id).firstOrNull;
});

/// A message for the sign-in screen: why someone was signed out.
/// Phones: the part of Settings that's open, for the page's header (its
/// name, with a way back to the list of them).
final phoneSettingsPartProvider = NotifierProvider<PhoneSettingsPart, String?>(
  PhoneSettingsPart.new,
);

class PhoneSettingsPart extends Notifier<String?> {
  @override
  String? build() => null;
  void show(String? name) => state = name;
}

final signInNoticeProvider = NotifierProvider<SignInNoticeNotifier, String?>(
  SignInNoticeNotifier.new,
);

class SignInNoticeNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? notice) => state = notice;
}

/// The role in use: the signed-in person's (personal accounts), or the
/// profile chosen on the profile screen at launch. Null until then.
final sessionProvider = NotifierProvider<SessionNotifier, UserRole?>(
  SessionNotifier.new,
);

/// The same provider by its older name (the admin was the only sign-in).
final adminSessionProvider = sessionProvider;

/// Signed in as the admin (the admin portal: revenue entry, Settings).
final isAdminProvider = Provider<bool>(
  (ref) => ref.watch(sessionProvider)?.isAdmin ?? false,
);

/// The profile can enter and change client numbers (admin, admin team).
final canEditProvider = Provider<bool>(
  (ref) => ref.watch(sessionProvider)?.canEdit ?? false,
);

/// The profile may see revenue (admin, director).
/// Revenue figures show only to roles that see revenue, and only when the
/// account may open the Revenue page (the server refuses them otherwise).
final seesRevenueProvider = Provider<bool>(
  (ref) =>
      (ref.watch(sessionProvider)?.seesRevenue ?? false) &&
      (ref.watch(currentUserProvider)?.mayOpen('revenue') ?? true),
);

/// May see Revenue › All transactions: whoever sees revenue, or staff the
/// admin allowed (they get that list only, read only).
final seesTransactionsProvider = Provider<bool>(
  (ref) =>
      ref.watch(seesRevenueProvider) ||
      (ref.watch(currentUserProvider)?.seesTransactions ?? false),
);

typedef AdminSessionNotifier = SessionNotifier;

class SessionNotifier extends Notifier<UserRole?> {
  /// Opens straight into a profile kept signed in on this device (the
  /// director's, say); otherwise the profile screen.
  @override
  UserRole? build() {
    if (ref.read(accountsEnabledProvider)) {
      return ref.watch(currentUserProvider)?.role;
    }
    return ref.read(authRepositoryProvider).rememberedProfile;
  }

  /// Checks the admin [password] and signs in on success.
  bool signIn(String password) {
    final ok = ref.read(authRepositoryProvider).verifyAdmin(password);
    if (ok) signInAfterSetup();
    return ok;
  }

  /// Signs straight in as the admin (the password was just checked or set).
  void signInAfterSetup() => open(UserRole.admin);

  /// Opens [role] (its password, if any, already checked).
  void open(UserRole role) {
    ref.read(navTabProvider.notifier).reset();
    state = role;
  }

  /// Back to the profile screen (and no longer kept signed in here). With
  /// personal accounts: signs the person out, back to the sign-in screen.
  void signOut() {
    if (ref.read(accountsEnabledProvider)) {
      // Online sync notices and ends the sign-in online too.
      ref.read(authRepositoryProvider).forgetSignIn();
      ref.read(currentUserProvider.notifier).signedOut();
      return;
    }
    ref.read(authRepositoryProvider).forgetProfile();
    ref.read(navTabProvider.notifier).reset();
    state = null;
  }
}

/// The app's views: what an account is given, a link opens and a star
/// keeps. The menu groups them into pages (menu_pages.dart).
enum AppTab {
  /// Home: the page the app opens on, the person's own. Everyone has it, so
  /// it isn't among the pages an account or a role is given.
  start('Home', Icons.home_outlined),

  /// The Overview (figures). Its name is stored online in accounts and
  /// roles, so it stays "home".
  home('Overview', Icons.grid_view_outlined),
  dailyReports('Tasks', Icons.description_outlined),

  /// The office's chats (docs/inbox.md). Everyone with an account has it.
  inbox('Inbox', Icons.forum_outlined),
  todo('To-do', Icons.checklist),
  week('Tracker', Icons.calendar_today_outlined),
  revenue('Revenue', Icons.payments_outlined),
  applications('Applications', Icons.school_outlined, 'Apps'),
  students('Students', Icons.person_search_outlined),

  /// What used to be in Airtable (docs/tables.md).
  tables('Tables', Icons.table_chart_outlined),
  history('Past weeks', Icons.history),

  /// The team's names, a part of Settings.
  staff('Staff', Icons.people_outline),
  reports('Reports', Icons.show_chart),
  aiSummary('AI summary', Icons.auto_awesome_outlined),
  news('News', Icons.newspaper_outlined),

  /// Tools: the file converter, costs, templates, forms and currencies. It
  /// began as the converter, and its name is stored online in accounts and
  /// roles, so it stays "converter".
  converter('Tools', Icons.handyman_outlined),

  /// How the app itself is used and what goes wrong in it
  /// (docs/app-insights.md). Admins only, so it isn't among the pages an
  /// account or a role is given.
  appInsights('Insights and security', Icons.insights_outlined, 'Insights'),
  settings('Settings', Icons.settings_outlined);

  const AppTab(this.label, this.icon, [String? shortLabel])
    : shortLabel = shortLabel ?? label;

  final String label;
  final IconData icon;
  final String shortLabel;
}

/// The shell's context, captured by [HomeShell] so helper functions outside
/// the widget tree (e.g. [jumpWeeks]) can show snackbars. Null until the
/// shell has mounted.
final shellContextProvider =
    NotifierProvider<ShellContextNotifier, BuildContext?>(
      ShellContextNotifier.new,
    );

class ShellContextNotifier extends Notifier<BuildContext?> {
  @override
  BuildContext? build() => null;

  /// Captures the shell's context (called once from [HomeShell]).
  void capture(BuildContext context) => state = context;
}

/// The currently visible tab.
final navTabProvider = NotifierProvider<NavTabNotifier, AppTab>(
  NavTabNotifier.new,
);

class NavTabNotifier extends Notifier<AppTab> {
  /// Opened this session, the latest last.
  final _opened = <AppTab>[];

  @override
  AppTab build() => AppTab.start;

  void set(AppTab tab) {
    // Staff is a part of Settings: wherever it's opened from, it opens there.
    if (tab == AppTab.staff) {
      ref.read(settingsCategoryRequestProvider.notifier).open('staff');
      tab = AppTab.settings;
    }
    _opened
      ..remove(tab)
      ..add(tab);
    state = tab;
  }

  /// Back to Home with nothing remembered (someone else signs in next).
  void reset() {
    _opened.clear();
    state = AppTab.start;
  }

  /// The one of [views] opened last; the first when none was.
  AppTab latestOf(List<AppTab> views) =>
      _opened.reversed.where(views.contains).firstOrNull ?? views.first;
}

/// The part of Settings to open: the category with this id (Settings
/// clears it once it has).
final settingsCategoryRequestProvider =
    NotifierProvider<SettingsCategoryRequest, String?>(
      SettingsCategoryRequest.new,
    );

class SettingsCategoryRequest extends Notifier<String?> {
  @override
  String? build() => null;

  void open(String id) => state = id;
  void done() => state = null;
}

/// A starred report ("students", "revenue|month") Reports should open on
/// (set by the menu's Favourites); Reports consumes and clears it.
final reportViewRequestProvider =
    NotifierProvider<ReportViewRequestNotifier, String?>(
      ReportViewRequestNotifier.new,
    );

class ReportViewRequestNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? view) => state = view;
}

/// A table the Tables page should open on (from quick search); it clears
/// this once it has.
final tableRequestProvider = NotifierProvider<TableRequestNotifier, int?>(
  TableRequestNotifier.new,
);

class TableRequestNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int? table) => state = table;
}

/// A table the Tables page should add a record to once it's open (Home's
/// "Add a record"); it clears this once it has.
final tableAddRequestProvider = NotifierProvider<TableRequestNotifier, int?>(
  TableRequestNotifier.new,
);

/// A day whose week Reports should open on in Details (set by History's
/// "View report"); Reports consumes and clears it when it opens.
final reportWeekRequestProvider =
    NotifierProvider<ReportWeekRequestNotifier, DateTime?>(
      ReportWeekRequestNotifier.new,
    );

class ReportWeekRequestNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void set(DateTime? day) => state = day;
}

/// Future days the user has confirmed editing in this session (the
/// tracker dims days after today and asks before the first number).
final unlockedDaysProvider = NotifierProvider<UnlockedDaysNotifier, Set<int>>(
  UnlockedDaysNotifier.new,
);

class UnlockedDaysNotifier extends Notifier<Set<int>> {
  @override
  Set<int> build() => const {};

  void unlock(int dayId) => state = {...state, dayId};
}

/// Finished weeks (by their Monday) the user said yes to changing, this
/// session.
final unlockedWeeksProvider =
    NotifierProvider<UnlockedWeeksNotifier, Set<DateTime>>(
      UnlockedWeeksNotifier.new,
    );

class UnlockedWeeksNotifier extends Notifier<Set<DateTime>> {
  @override
  Set<DateTime> build() => const {};

  void unlock(DateTime monday) => state = {...state, monday};
}

/// The week the user is currently working with (dashboard + tracker).
final currentWeekIdProvider = NotifierProvider<CurrentWeekIdNotifier, int?>(
  CurrentWeekIdNotifier.new,
);

class CurrentWeekIdNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int? id) => state = id;
}

class CurrentWeekData {
  CurrentWeekData({
    required this.week,
    required this.days,
    required this.totals,
    required this.staffTotals,
    this.notes = const {},
  });

  final Week week;
  final List<DayWithCounts> days;
  final WeekTotals totals;
  final List<StaffWeekTotals> staffTotals;

  /// Day notes for this week, keyed by day id.
  final Map<int, String> notes;

  DayWithCounts? dayFor(DateTime date) {
    for (final d in days) {
      if (_sameDay(d.day.date, date)) return d;
    }
    return null;
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// Hydrated data for the week being worked with. Uses the explicitly
/// selected week, falling back to the most recent one — so after a restart
/// the dashboard/tracker immediately show the current week.
final currentWeekProvider = Provider<CurrentWeekData?>((ref) {
  ref.watch(dataVersionProvider);
  final weeks = ref.read(weekRepositoryProvider);
  final counts = ref.read(clientCountRepositoryProvider);
  final stats = ref.read(statisticsServiceProvider);

  CurrentWeekData? build(Week week) {
    final days = counts.weekDaysWithCounts(week.id);
    return CurrentWeekData(
      week: week,
      days: days,
      totals: stats.weekTotals(week),
      staffTotals: stats.staffWeekTotals(week),
      notes: ref.read(dayNotesRepositoryProvider).notesForWeek(week.id),
    );
  }

  final id = ref.watch(currentWeekIdProvider);
  if (id != null) {
    final week = weeks.getWeek(id);
    if (week != null) return build(week);
  }
  // None picked: this week (the weekend: the one just gone), so a week
  // made ahead of time isn't opened instead and typed into; the newest
  // when every week is still to come.
  final now = today();
  final all = weeks.getAllWeeks();
  final current =
      all.where((w) => !w.startDate.isAfter(now)).firstOrNull ??
      all.firstOrNull;
  return current == null ? null : build(current);
});

/// The day the Overview's cards are "as of", so they all follow the week
/// picked in its header: today until a week is picked, and today while
/// the picked week is this one (weekend included); otherwise that week's
/// Friday, or its Monday for a week still to come.
DateTime overviewDay(WidgetRef ref) {
  final now = today();
  if (ref.watch(currentWeekIdProvider) == null) return now;
  final week = ref.watch(currentWeekProvider.select((d) => d?.week));
  if (week == null) return now;
  final monday = week.startDate;
  final nextMonday = localDay(monday.year, monday.month, monday.day + 7);
  if (now.isBefore(monday)) return monday;
  if (now.isBefore(nextMonday)) return now;
  return week.endDate;
}

/// Totals for the week before the one being worked with, used for the
/// dashboard's "vs last week" comparison. Null when that week doesn't exist.
final previousWeekTotalsProvider = Provider<WeekTotals?>((ref) {
  final current = ref.watch(currentWeekProvider);
  if (current == null) return null;
  final previous = ref
      .read(weekRepositoryProvider)
      .findByStartDate(
        current.week.startDate.subtract(const Duration(days: 7)),
      );
  if (previous == null) return null;
  final totals = ref.read(statisticsServiceProvider).weekTotals(previous);
  // The week shown is still going: compare with the same days of last week
  // (Mon–Thu against Mon–Thu), not the whole of it.
  final today = DateTime.now();
  final start = current.week.startDate;
  final end = current.week.endDate;
  final inProgress =
      !today.isBefore(start) &&
      !today.isAfter(end.add(const Duration(days: 1)));
  if (!inProgress) return totals;
  final cutoff = today.weekday;
  final days = ref.read(weekRepositoryProvider).getDays(previous.id);
  var n = 0, e = 0;
  for (final d in days) {
    if (d.date.weekday > cutoff) continue;
    final t = totals.perDay[d.id];
    if (t == null) continue;
    n += t.newClients;
    e += t.existingClients;
  }
  return WeekTotals(
    newClients: n,
    existingClients: e,
    dailyAverage: totals.dailyAverage,
    perDay: totals.perDay,
  );
});

/// The Monday of the week the user should be working in today (next week on
/// Saturdays and Sundays) when that week hasn't been created yet; otherwise
/// null. Drives the dashboard's one-click "Start week" banner.
final suggestedWeekStartProvider = Provider<DateTime?>((ref) {
  ref.watch(dataVersionProvider);
  final today = DateTime.now();
  final monday = today.weekday >= DateTime.saturday
      ? WeekRepository.mondayOf(today.add(const Duration(days: 7)))
      : WeekRepository.mondayOf(today);
  final exists =
      ref.read(weekRepositoryProvider).findByStartDate(monday) != null;
  return exists ? null : monday;
});

/// Detailed report for a date range (Reports page). Refreshes whenever any
/// data changes, so numbers entered in the tracker show up immediately.
/// Auto-disposed: periods you browse past are dropped instead of being kept
/// (and recalculated) for the rest of the session.
final reportProvider = Provider.autoDispose
    .family<Report, (DateTime, DateTime)>((ref, range) {
      ref.watch(dataVersionProvider);
      return ref.read(reportRepositoryProvider).report(range.$1, range.$2);
    });

/// The first tracked working day (for "all time" ranges); null when none.
final firstTrackedDayProvider = Provider<DateTime?>((ref) {
  ref.watch(dataVersionProvider);
  return ref.read(reportRepositoryProvider).firstDay();
});

/// Clients per day the team aims for (Settings); null when unset.
final dailyTargetProvider = Provider<int?>((ref) {
  ref.watch(dataVersionProvider);
  return ref.read(appSettingsRepositoryProvider).dailyTarget;
});

/// Revenue transactions entered for one day.
final revenueEntriesProvider = Provider.family<List<RevenueEntry>, DateTime>((
  ref,
  day,
) {
  ref.watch(dataVersionProvider);
  return ref.read(revenueRepositoryProvider).entriesFor(day);
});

/// Daily revenue totals for an inclusive date range (every day included).
final revenueDaysProvider =
    Provider.family<List<RevenueDay>, (DateTime, DateTime)>((ref, range) {
      ref.watch(dataVersionProvider);
      return ref
          .read(revenueRepositoryProvider)
          .daysBetween(range.$1, range.$2);
    });

/// What payments can be for ("Application fee", …), editable in Settings.
final revenuePurposesProvider = Provider<List<String>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.read(appSettingsRepositoryProvider).revenuePurposes;
});

/// The currency label shown before amounts ("KSh" unless changed).
final currencyProvider = Provider<String>((ref) {
  ref.watch(dataVersionProvider);
  return ref.read(appSettingsRepositoryProvider).currency;
});

/// The day the Revenue page shows (today unless another day is picked).
final revenueDateProvider = NotifierProvider<RevenueDateNotifier, DateTime>(
  RevenueDateNotifier.new,
);

class RevenueDateNotifier extends Notifier<DateTime> {
  @override
  DateTime build() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  void set(DateTime day) => state = DateTime(day.year, day.month, day.day);
}

/// When a number was last saved in this session — the tracker's quiet
/// "Saved · 10:42" so you can trust autosave. Null until the first save.
final lastSavedProvider = NotifierProvider<LastSavedNotifier, DateTime?>(
  LastSavedNotifier.new,
);

class LastSavedNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void markNow() => state = DateTime.now();
}

/// Month-to-date totals (derived from day data, never stored).
final monthTotalsProvider = Provider<MonthTotals>((ref) {
  ref.watch(dataVersionProvider);
  return ref.read(statisticsServiceProvider).monthTotals(DateTime.now());
});

/// All weeks for the History screen (newest first) with their totals.
class WeekSummary {
  WeekSummary({required this.week, required this.totals});

  final Week week;
  final WeekTotals totals;
}

final historyProvider = Provider<List<WeekSummary>>((ref) {
  ref.watch(dataVersionProvider);
  final weeks = ref.read(weekRepositoryProvider);
  // Every week's totals in one read, not two queries per week.
  final totals = ref.read(clientCountRepositoryProvider).allWeekTotals();
  const none = WeekTotals(
    newClients: 0,
    existingClients: 0,
    dailyAverage: 0,
    perDay: {},
  );
  return [
    for (final w in weeks.getAllWeeks())
      WeekSummary(week: w, totals: totals[w.id] ?? none),
  ];
});

/// When a backup file was last saved on this device (shared_preferences),
/// for the "back up your data" reminder. Null: never, or not loaded yet.
final lastBackupProvider = NotifierProvider<LastBackupNotifier, DateTime?>(
  LastBackupNotifier.new,
);

class LastBackupNotifier extends Notifier<DateTime?> {
  static const _key = 'last_backup_at';

  /// True once the stored value has been read (so the reminder doesn't
  /// flash before it's known).
  bool loaded = false;

  @override
  DateTime? build() {
    SharedPreferences.getInstance().then((prefs) {
      loaded = true;
      final raw = prefs.getString(_key);
      state = raw == null ? null : DateTime.tryParse(raw);
      ref.notifyListeners();
    });
    return null;
  }

  void markNow() {
    final now = DateTime.now();
    state = now;
    SharedPreferences.getInstance().then(
      (p) => p.setString(_key, now.toIso8601String()),
    );
  }
}

/// True when the backup reminder should show: never backed up, or not in
/// the last 7 days. (With accounts only an admin is told: the others have
/// no backups in Settings, and their work is online.)
final backupDueProvider = Provider<bool>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user != null && user.role != UserRole.admin) return false;
  final last = ref.watch(lastBackupProvider);
  if (!ref.read(lastBackupProvider.notifier).loaded) return false;
  return last == null ||
      DateTime.now().difference(last) > const Duration(days: 7);
});

/// Theme mode (light / dark / system), persisted via shared_preferences.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  bool _loaded = false;

  @override
  ThemeMode build() {
    _load();
    // The redesign is dark-first: dark until someone picks Light or System
    // in Settings or with the moon button.
    return ThemeMode.dark;
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;

    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getInt('themeMode') ?? ThemeMode.dark.index;
    if (index >= 0 && index < ThemeMode.values.length) {
      state = ThemeMode.values[index];
    }
  }

  /// The moon button: light ↔ dark ([platform] is the computer's setting,
  /// for when nothing has been picked yet).
  void toggle(Brightness platform) {
    final dark = switch (state) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platform == Brightness.dark,
    };
    set(dark ? ThemeMode.light : ThemeMode.dark);
  }

  void set(ThemeMode mode) {
    state = mode;
    SharedPreferences.getInstance().then(
      (p) => p.setInt('themeMode', mode.index),
    );
  }
}

/// Actions shared by screens (keeps business logic out of widgets).
class AppActions {
  AppActions(this._ref);

  final Ref _ref;

  /// Switches the visible section; can open a specific week in the tracker.
  /// Opens Reports › Details on the week containing [day].
  void openWeekReport(DateTime day) {
    _ref.read(reportWeekRequestProvider.notifier).set(day);
    _ref.read(navTabProvider.notifier).set(AppTab.reports);
  }

  void selectTab(AppTab tab, {int? weekId}) {
    if (weekId != null) {
      _ref.read(currentWeekIdProvider.notifier).set(weekId);
    }
    _ref.read(navTabProvider.notifier).set(tab);
  }

  /// Creates the week for the Monday–Friday containing [anyDay]. Returns the
  /// new week, or throws [StateError] if it already exists.
  Week createWeek(DateTime anyDay) {
    final week = _ref.read(weekRepositoryProvider).createWeekFor(anyDay);
    _touch('week_created');
    return week;
  }

  /// Saves cumulative New/Existing counts for one staff/day. The stored value
  /// is the new cumulative total (3 → 5 stores 5, not 8).
  ///
  /// Before overwriting, the previous value is remembered in the undo buffer
  /// so the user can revert a mistaken edit (Clear or Ctrl+Z restore it).
  void saveCount({
    required int dayId,
    required int staffId,
    required int newClients,
    required int existingClients,
  }) {
    final repo = _ref.read(clientCountRepositoryProvider);
    final existing = repo.countValues(dayId, staffId);
    // Only the half that changed: Ctrl+Z then undoes that one, not the
    // untouched other half (which would look like nothing happened).
    if (existing.newClients != newClients) {
      rememberCount(dayId, staffId, true, existing.newClients);
    }
    if (existing.existingClients != existingClients) {
      rememberCount(dayId, staffId, false, existing.existingClients);
    }
    repo.saveCount(
      dayId: dayId,
      staffId: staffId,
      newClients: newClients,
      existingClients: existingClients,
      by: _ref.read(currentUserProvider)?.fullName,
    );
    _saved('client_count_saved');
  }

  /// Marks (or unmarks) one staff member off on one working day. Numbers
  /// already entered are kept but excluded from every total.
  void setStaffDayOff({
    required int dayId,
    required int staffId,
    required bool off,
  }) {
    _ref
        .read(timeOffRepositoryProvider)
        .setDay(dayId: dayId, staffId: staffId, off: off);
    _touch('staff_day_off_saved');
  }

  /// Marks several staff on or off for one day at once ([changes] maps
  /// staff id → off) — the day time-off dialog and "Holiday".
  void setDayOffForStaff({
    required int dayId,
    required Map<int, bool> changes,
  }) {
    if (changes.isEmpty) return;
    _ref
        .read(timeOffRepositoryProvider)
        .setDayForStaff(dayId: dayId, changes: changes);
    _touch('day_off_saved_for_staff');
  }

  /// Show / hide zeros: a display preference of this device only. It used
  /// to be saved on the week, which is shared online — so each press
  /// queued an upload and flipped every other device too.
  void toggleShowZeros() => _ref.read(showZerosProvider.notifier).toggle();

  void _touch(String operation) {
    AppDiagnosticLog.record(DiagnosticEvent.localDataChanged, operation);
    _ref.read(dataVersionProvider.notifier).bump();
  }

  /// A change to client numbers: refresh, and record the save time.
  void _saved(String operation) {
    _ref.read(lastSavedProvider.notifier).markNow();
    _touch(operation);
  }

  /// Saves (or, when blank, removes) a day's note.
  void setDayNote(int dayId, String note) {
    _ref.read(dayNotesRepositoryProvider).setNote(dayId, note);
    _touch('day_note_saved');
  }

  // ---- Revenue -----------------------------------------------------------

  int addRevenue(
    DateTime day,
    int amountCents, {
    String note = '',
    DateTime? at,
    String purpose = '',
    PaymentStudent student = PaymentStudent.none,
  }) {
    final repo = _ref.read(revenueRepositoryProvider);
    final id = repo.add(
      day,
      amountCents,
      note: note,
      at: at,
      purpose: purpose,
      student: student,
    );
    _touch('revenue_added');
    final after = repo.entry(id);
    if (after != null) {
      _remember('money.add', 'Added a payment', _paymentLine(after), {
        'after': after.toJson(),
      });
    }
    return id;
  }

  /// Takes back a batch just added (Undo after adding from photos).
  void removeRevenue(Iterable<int> ids) {
    final repo = _ref.read(revenueRepositoryProvider);
    for (final id in ids) {
      repo.delete(id);
    }
    _touch('revenue_batch_removed');
  }

  void updateRevenue(
    int id, {
    required int amountCents,
    required String note,
    DateTime? at,
    String? purpose,
    PaymentStudent? student,
  }) {
    final repo = _ref.read(revenueRepositoryProvider);
    final before = repo.entry(id);
    repo.update(
      id,
      amountCents: amountCents,
      note: note,
      at: at,
      purpose: purpose,
      student: student,
    );
    _touch('revenue_updated');
    final after = repo.entry(id);
    if (before != null && after != null && !before.sameAs(after)) {
      final currency = _ref.read(currencyProvider);
      _remember(
        'money.edit',
        'Edited a payment',
        before.amountCents == after.amountCents
            ? _paymentLine(after)
            : '${formatMoney(before.amountCents, currency)} → '
                  '${formatMoney(after.amountCents, currency)}',
        {'before': before.toJson(), 'after': after.toJson()},
      );
    }
  }

  void deleteRevenue(int id) {
    final repo = _ref.read(revenueRepositoryProvider);
    final before = repo.entry(id);
    repo.delete(id);
    _touch('revenue_deleted');
    if (before != null) {
      _remember('money.delete', 'Deleted a payment', _paymentLine(before), {
        'before': before.toJson(),
      });
    }
  }

  /// "KES 5,000 · M-Pesa Jane W."
  String _paymentLine(RevenueEntry e) {
    final money = formatMoney(e.amountCents, _ref.read(currencyProvider));
    final note = e.note.split('\n').first.trim();
    return note.isEmpty ? money : '$money · $note';
  }

  /// Notes a money change in Recent changes (so it can be undone).
  void _remember(
    String kind,
    String title,
    String detail,
    Map<String, Object?> data,
  ) {
    try {
      _ref
          .read(changeHistoryProvider.notifier)
          .record(
            area: ChangeArea.money,
            kind: kind,
            title: title,
            detail: detail,
            data: data,
          );
    } catch (_) {
      // The history is a convenience: the change itself is saved.
    }
  }

  /// Takes a money change back (Recent changes › Undo). Not noted as a
  /// change of its own.
  UndoOutcome undoRevenue(String kind, Map<String, Object?> data) {
    final repo = _ref.read(revenueRepositoryProvider);
    final before = RevenueEntry.fromJson(data['before']);
    final after = RevenueEntry.fromJson(data['after']);
    switch (kind) {
      case 'money.add' when after != null:
        final now = repo.entry(after.id);
        if (now == null) return UndoOutcome.gone;
        if (!now.sameAs(after)) return UndoOutcome.changedSince;
        repo.delete(after.id);
      case 'money.edit' when before != null && after != null:
        final now = repo.entry(after.id);
        if (now == null || now.sameAs(before)) return UndoOutcome.gone;
        if (!now.sameAs(after)) return UndoOutcome.changedSince;
        repo.revert(before);
      case 'money.delete' when before != null:
        if (repo.entry(before.id) != null) return UndoOutcome.gone;
        repo.restore(before);
      default:
        return UndoOutcome.failed;
    }
    _touch('revenue_undone');
    return UndoOutcome.done;
  }

  void restoreRevenue(RevenueEntry entry) {
    _ref.read(revenueRepositoryProvider).restore(entry);
    _touch('revenue_restored');
  }

  void setRevenuePurposes(List<String> purposes) {
    _ref.read(appSettingsRepositoryProvider).revenuePurposes = purposes;
    _touch('payment_purposes_saved');
  }

  void setCurrency(String currency) {
    _ref.read(appSettingsRepositoryProvider).currency = currency;
    _touch('currency_saved');
  }

  /// Sets the daily client target; null or 0 clears it.
  void setDailyTarget(int? target) {
    _ref.read(appSettingsRepositoryProvider).dailyTarget = target;
    _touch('daily_target_saved');
  }

  /// Repeats last week's time off on the same weekdays of [weekId] — for
  /// regular days off (e.g. someone who never works Fridays). Returns how
  /// many staff-days were marked; existing marks are left as they are.
  int copyPreviousWeekTimeOff(int weekId) {
    final weeks = _ref.read(weekRepositoryProvider);
    final week = weeks.getWeek(weekId);
    if (week == null) return 0;
    final previous = weeks.findByStartDate(
      week.startDate.subtract(const Duration(days: 7)),
    );
    if (previous == null) return 0;
    final timeOff = _ref.read(timeOffRepositoryProvider);
    final lastWeek = timeOff.offMapForWeek(previous.id);
    final prevDays = {for (final d in weeks.getDays(previous.id)) d.id: d};
    final thisDays = {for (final d in weeks.getDays(weekId)) d.weekday: d};
    // Only staff who are on this week's board.
    final onBoard = {
      for (final d
          in _ref
              .read(clientCountRepositoryProvider)
              .weekDaysWithCounts(weekId))
        for (final r in d.rows) r.staffId,
    };
    var marked = 0;
    for (final MapEntry(key: prevDayId, value: staffIds) in lastWeek.entries) {
      final weekday = prevDays[prevDayId]?.weekday;
      final target = weekday == null ? null : thisDays[weekday];
      if (target == null) continue;
      final already = timeOff.offStaffIds(target.id);
      final changes = {
        for (final s in staffIds)
          if (onBoard.contains(s) && !already.contains(s)) s: true,
      };
      if (changes.isEmpty) continue;
      timeOff.setDayForStaff(dayId: target.id, changes: changes);
      marked += changes.length;
    }
    if (marked > 0) _touch('time_off_copied');
    return marked;
  }

  /// Remembers the last committed value for one count cell so the user can
  /// undo a mistaken edit (the Clear affordance and Ctrl+Z both restore it).
  void rememberCount(int dayId, int staffId, bool isNew, int value) {
    final key = '$dayId:$staffId:${isNew ? "n" : "e"}';
    _ref.read(undoProvider.notifier).remember(key, value);
  }

  /// Restores the previous value for one count cell, if one was remembered.
  /// Returns the restored value, or `null` when there is nothing to undo.
  /// The restored value is written to the database *without* re-memorizing,
  /// so the undo buffer for the other cell in the same row is preserved.
  int? undoCount(int dayId, int staffId, bool isNew) {
    final key = '$dayId:$staffId:${isNew ? "n" : "e"}';
    final restored = _ref.read(undoProvider.notifier).pop(key);
    if (restored == null) return null;
    _ref
        .read(clientCountRepositoryProvider)
        .saveCount(
          dayId: dayId,
          staffId: staffId,
          newClients: isNew ? restored : _currentNew(dayId, staffId),
          existingClients: isNew ? _currentExisting(dayId, staffId) : restored,
          by: _ref.read(currentUserProvider)?.fullName,
        );
    _saved('client_count_undone');
    return restored;
  }

  /// The currently stored New value for one cell.
  int _currentNew(int dayId, int staffId) {
    return _ref
        .read(clientCountRepositoryProvider)
        .countValues(dayId, staffId)
        .newClients;
  }

  /// The currently stored Existing value for one cell.
  int _currentExisting(int dayId, int staffId) {
    return _ref
        .read(clientCountRepositoryProvider)
        .countValues(dayId, staffId)
        .existingClients;
  }

  /// Undoes the most recent count edit, regardless of which cell it was in.
  /// Returns the cell identity and restored value, or `null` when the buffer
  /// is empty. Used by the global Ctrl+Z / Cmd+Z shortcut.
  ({int dayId, int staffId, bool isNew, int value})? undoLastEdit() {
    final popped = _ref.read(undoProvider.notifier).popMostRecent();
    if (popped == null) return null;
    final (key, previous) = popped;
    final parts = key.split(':');
    final dayId = int.parse(parts[0]);
    final staffId = int.parse(parts[1]);
    final isNew = parts[2] == 'n';
    _ref
        .read(clientCountRepositoryProvider)
        .saveCount(
          dayId: dayId,
          staffId: staffId,
          newClients: isNew ? previous : _currentNew(dayId, staffId),
          existingClients: isNew ? _currentExisting(dayId, staffId) : previous,
          by: _ref.read(currentUserProvider)?.fullName,
        );
    _saved('client_count_undone');
    return (dayId: dayId, staffId: staffId, isNew: isNew, value: previous);
  }
}

final appActionsProvider = Provider<AppActions>((ref) => AppActions(ref));

/// Empty tracker cells as "0" (true) or a dash. Kept on this device only
/// (in the local sync_state table, which is never uploaded), so changing it
/// starts no sync and leaves everyone else's screen as it is.
final showZerosProvider = NotifierProvider<ShowZerosNotifier, bool>(
  ShowZerosNotifier.new,
);

class ShowZerosNotifier extends Notifier<bool> {
  static const _key = 'show_zeros';

  @override
  bool build() {
    final rows = ref.read(databaseProvider).raw.select(
      'SELECT v FROM sync_state WHERE k = ?;',
      [_key],
    );
    return rows.isEmpty ? true : rows.first['v'] == '1';
  }

  void toggle() => set(!state);

  void set(bool on) {
    state = on;
    ref.read(databaseProvider).raw.execute(
      'INSERT INTO sync_state (k, v) VALUES (?, ?) '
      'ON CONFLICT(k) DO UPDATE SET v = excluded.v;',
      [_key, on ? '1' : '0'],
    );
  }
}

/// The desktop sidebar folded to a strip of icons. Kept on this device only
/// (local sync_state table, never uploaded).
final sidebarCollapsedProvider =
    NotifierProvider<SidebarCollapsedNotifier, bool>(
      SidebarCollapsedNotifier.new,
    );

class SidebarCollapsedNotifier extends Notifier<bool> {
  static const _key = 'sidebar_collapsed';

  @override
  bool build() {
    final rows = ref.read(databaseProvider).raw.select(
      'SELECT v FROM sync_state WHERE k = ?;',
      [_key],
    );
    // The icon rail is the default; the full sidebar is opened on purpose.
    return rows.isEmpty || rows.first['v'] != '0';
  }

  void toggle() => set(!state);

  void set(bool collapsed) {
    state = collapsed;
    ref.read(databaseProvider).raw.execute(
      'INSERT INTO sync_state (k, v) VALUES (?, ?) '
      'ON CONFLICT(k) DO UPDATE SET v = excluded.v;',
      [_key, collapsed ? '1' : '0'],
    );
  }
}

/// Text size on this device, from 0.8 (smaller) to 1.3 (larger); 1.0 is
/// normal. Applied on top of the computer's own setting; never synced.
final textScaleProvider = NotifierProvider<TextScaleNotifier, double>(
  TextScaleNotifier.new,
);

class TextScaleNotifier extends Notifier<double> {
  static const _key = 'text_scale';
  static const sizes = <(double, String)>[
    (0.8, 'Smaller'),
    (0.9, 'Small'),
    (1.0, 'Normal'),
    (1.15, 'Large'),
    (1.3, 'Larger'),
  ];

  @override
  double build() {
    final rows = ref.read(databaseProvider).raw.select(
      'SELECT v FROM sync_state WHERE k = ?;',
      [_key],
    );
    return rows.isEmpty ? 1.0 : double.tryParse('${rows.first['v']}') ?? 1.0;
  }

  void set(double scale) {
    state = scale;
    ref.read(databaseProvider).raw.execute(
      'INSERT INTO sync_state (k, v) VALUES (?, ?) '
      'ON CONFLICT(k) DO UPDATE SET v = excluded.v;',
      [_key, '$scale'],
    );
  }
}

/// More on the screen: lower rows and buttons, on this computer. Phones and
/// tablets keep everything big enough for a finger.
final compactProvider = NotifierProvider<CompactNotifier, bool>(
  CompactNotifier.new,
);

class CompactNotifier extends Notifier<bool> {
  static const _key = 'compact';

  @override
  bool build() => ref.read(uiPrefProvider).get(_key) == '1';

  void set(bool on) {
    ref.read(uiPrefProvider).set(_key, on ? '1' : '0');
    state = on;
  }
}

/// Lighter on this device: nothing moves and less is kept in memory
/// ([Lighter]). For slow computers and phones.
final lighterProvider = NotifierProvider<LighterNotifier, bool>(
  LighterNotifier.new,
);

class LighterNotifier extends Notifier<bool> {
  static const _key = 'lighter';

  @override
  bool build() {
    final on = ref.read(uiPrefProvider).get(_key) == '1';
    if (on != Lighter.on) Lighter.set(on);
    return on;
  }

  void set(bool on) {
    ref.read(uiPrefProvider).set(_key, on ? '1' : '0');
    Lighter.set(on);
    state = on;
  }
}

/// Small per-device remembered choices (a page's last tab, sort…), kept in
/// the local sync_state table under "ui." plus the name. Never synced.
/// Bumped when card orders are reset, so every grid reloads its order.
final cardOrderVersionProvider = NotifierProvider<DataVersionNotifier, int>(
  DataVersionNotifier.new,
);

final uiPrefProvider = Provider<UiPrefs>(
  (ref) => UiPrefs(ref.read(databaseProvider)),
);

class UiPrefs {
  UiPrefs(this._db);
  final AppDatabase _db;

  String? get(String name) {
    try {
      final rows = _db.raw.select('SELECT v FROM sync_state WHERE k = ?;', [
        'ui.$name',
      ]);
      return rows.isEmpty ? null : rows.first['v'] as String?;
    } catch (_) {
      return null;
    }
  }

  void set(String name, String value) {
    try {
      _db.raw.execute(
        'INSERT INTO sync_state (k, v) VALUES (?, ?) '
        'ON CONFLICT(k) DO UPDATE SET v = excluded.v;',
        ['ui.$name', value],
      );
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('ui_setting_save', e, s);
    }
  }

  /// Forgets one setting.
  void remove(String name) {
    try {
      _db.raw.execute('DELETE FROM sync_state WHERE k = ?;', ['ui.$name']);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('ui_setting_remove', e, s);
    }
  }

  /// Forgets every setting whose name starts with [prefix].
  void clearPrefix(String prefix) {
    try {
      _db.raw.execute('DELETE FROM sync_state WHERE k LIKE ?;', [
        'ui.$prefix%',
      ]);
    } catch (e, s) {
      AppDiagnosticLog.noteHandled('ui_setting_clear', e, s);
    }
  }

  /// The enum value saved under [name], or [fallback].
  T pick<T extends Enum>(String name, List<T> values, T fallback) {
    final saved = get(name);
    return values.where((v) => v.name == saved).firstOrNull ?? fallback;
  }
}
