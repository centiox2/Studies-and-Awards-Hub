import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'design/app_theme.dart';
import 'design/tone.dart';
import 'screens/news/news_screen.dart';
import 'screens/students/students_screen.dart';
import 'screens/tables/tables_screen.dart';
import 'screens/ai_summary/ai_summary_screen.dart';
import 'screens/converter/converter_screen.dart';
import 'screens/daily_reports/daily_reports_screen.dart';
import 'screens/daily_reports/notifications_sheet.dart';
import 'screens/daily_reports/open_notification.dart';
import 'services/diagnostic_trail.dart';
import 'services/home_widget.dart';
import 'services/inbox_service.dart' show inboxCountProvider;
import 'services/daily_reports_service.dart';
import 'screens/dashboard/dashboard_screen.dart';
import 'screens/history/history_screen.dart';
import 'screens/home/home_data.dart' show homeGreetingProvider, refreshHome;
import 'screens/home/home_screen.dart';
import 'screens/inbox/inbox_screen.dart';
import 'screens/bar_actions.dart';
import 'screens/menu_stars.dart';
import 'screens/open_link.dart';
import 'services/app_links.dart';
import 'widgets/parts/people.dart';
import 'widgets/role_preview_banner.dart';
import 'widgets/section_tabs.dart';
import 'widgets/detail_pane.dart';
import 'widgets/app_layout.dart';
import 'widgets/app_toast.dart';
import 'screens/quick_search/quick_search_dialog.dart';
import 'screens/quick_search/shortcuts_dialog.dart';
import 'screens/applications/applications_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/profile_picker.dart';
import 'screens/auth/sign_in_screen.dart';
import 'screens/reports/reports_screen.dart';
import 'screens/revenue/revenue_screen.dart';
import 'screens/revenue/scan_payments.dart';
import 'services/share_receiver.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/todo/quick_todo.dart';
import 'screens/todo/todo_screen.dart';
import 'services/ai_summary_service.dart' show aiSummariesProvider;
import 'services/desktop_alerts.dart';
import 'services/desktop_shell.dart';
import 'services/todo_service.dart';
import 'widgets/attention_line.dart';
import 'screens/weekly_tracker/new_week_dialog.dart';
import 'screens/weekly_tracker/weekly_tracker_screen.dart';
import 'state/app_state.dart';
import 'state/app_visibility.dart';
import 'state/menu_pages.dart';
import 'state/mobile_navigation.dart';
import 'services/auto_backup.dart';
import 'services/error_reporter.dart';
import 'services/app_diagnostic_log.dart';
import 'services/memory_saver.dart';
import 'screens/auth/lock_screen.dart' show AppLockCover;
import 'screens/settings/about_section.dart';
import 'screens/settings/navigation_section.dart' show maybeAskBottomBar;
import 'screens/people/welcome_checklist.dart' show maybeShowWelcome;
import 'state/cloud_sync.dart';
import 'state/unfinished.dart';
import 'widgets/motion.dart';
import 'widgets/kept_pages.dart';
import 'widgets/parts/lists.dart' show AppListRow;
import 'widgets/numeric_field.dart';
import 'widgets/app_page_header.dart';
import 'widgets/clarity.dart';
import 'services/converter/converter_state.dart' show converterProvider;
import 'services/export_actions.dart';
import 'services/export_mark.dart';
import 'services/change_history.dart';
import 'services/grid_tables.dart' show gridTablesProvider;
import 'screens/recent_changes/recent_changes_dialog.dart';

/// Signed out (or someone else signed in): whatever was open over the
/// last person's screens goes with them, not left over the sign-in page.
void _closeOpenRoutes(WidgetRef ref) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    rootNavigator.currentState?.popUntil((r) => r.isFirst);
    // Nobody may look at the converter again: reading it lets the last
    // person's files go now. Their pictures too.
    if (ref.context.mounted && ref.exists(converterProvider)) {
      ref.read(converterProvider);
    }
    PaintingBinding.instance.imageCache.clear();
  });
}

class ClientTrackerApp extends ConsumerWidget {
  const ClientTrackerApp({super.key});

  // Made once. A new one, even with the same looks, redraws everything that
  // uses it.
  static final _light = buildAppTheme(Brightness.light);
  static final _dark = buildAppTheme(Brightness.dark);
  // Made only when that's chosen.
  static final _lightCompact = buildAppTheme(Brightness.light, compact: true);
  static final _darkCompact = buildAppTheme(Brightness.dark, compact: true);
  static final _touch = Expando<ThemeData>();
  static ThemeData _forTouch(ThemeData t) => _touch[t] ??= touchTargets(t);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(sessionProvider, (before, after) {
      if (before != null && after == null) _closeOpenRoutes(ref);
    });
    ref.listen(currentUserProvider.select((u) => u?.id), (before, after) {
      if (before != null && after != before) _closeOpenRoutes(ref);
    });
    // On every list and report taken out of the app (the person's own name,
    // also while they preview a role).
    ExportMark.by =
        ref.watch(currentUserProvider.select((u) => u?.fullName)) ?? '';
    final themeMode = ref.watch(themeModeProvider);
    final scale = ref.watch(textScaleProvider);
    final compact = !isTouchDevice && ref.watch(compactProvider);
    // Windows: the tray, from the sign-in page on.
    ref.watch(desktopShellProvider);
    return MaterialApp(
      navigatorKey: rootNavigator,
      title: '${Dt.appName} · ${Dt.companyName}',
      debugShowCheckedModeBanner: false,
      theme: compact ? _lightCompact : _light,
      darkTheme: compact ? _darkCompact : _dark,
      themeMode: themeMode,
      // Light ⇄ dark switches at once. The default 200 ms fade rebuilds the
      // whole app with in-between colours on every frame, which made the
      // switch feel slow.
      themeAnimationDuration: Duration.zero,
      // Dialogs, menus and pages opening and closing, in the diagnostic log.
      navigatorObservers: [DiagnosticRouteObserver()],
      // Text size (Settings or the account menu), on top of the computer's.
      builder: (context, child) {
        // Phones and tablets: everything big enough for a finger.
        // Notices: a card at the top left (widgets/app_toast.dart).
        // An admin previewing a role: the banner with the way back.
        // Locked (Settings › Your account): nothing of it shows.
        final notices = AppLockCover(
          child: AppToastMessenger(child: RolePreviewBanner(child: child!)),
        );
        final app = isTouchDevice
            ? Theme(data: _forTouch(Theme.of(context)), child: notices)
            : notices;
        if (scale == 1.0) return app;
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(mq.textScaler.scale(1) * scale),
          ),
          child: app,
        );
      },
      // First sign in (personal accounts) or pick a profile (no online
      // database); then the app as that role allows. Keyed so switching
      // starts afresh.
      home: switch (ref.watch(sessionProvider)) {
        null when ref.watch(accountsEnabledProvider) => const LoginScreen(),
        null => const ProfilePickerScreen(),
        final role => _WindowMedia.around(
          HomeShell(key: ValueKey((role, ref.watch(currentUserProvider)?.id))),
        ),
      },
    );
  }
}

/// The screen as it is outside the shell (the shell's own bars take the
/// keyboard and the edges off), for [_PageMedia]. By itself, so a keyboard
/// sliding in, which changes it with every frame, doesn't build the whole
/// shell each time.
class _WindowMedia extends InheritedWidget {
  const _WindowMedia({required this.data, required super.child});
  final MediaQueryData data;

  static Widget around(Widget child) => Builder(
    builder: (context) =>
        _WindowMedia(data: MediaQuery.of(context), child: child),
  );

  @override
  bool updateShouldNotify(_WindowMedia old) => data != old.data;
}

/// The page's room: the window without the [paneWidth] beside it.
class _PageMedia extends StatelessWidget {
  const _PageMedia({required this.paneWidth, required this.child});
  final double paneWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = context.dependOnInheritedWidgetOfExactType<_WindowMedia>()!.data;
    return MediaQuery(
      data: mq.copyWith(
        size: Size(
          (mq.size.width - paneWidth).clamp(0, mq.size.width),
          mq.size.height,
        ),
      ),
      child: child,
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final _focusNode = FocusNode();

  /// View-only profiles (Director, Team): nothing that changes data.
  bool get _isViewer => !ref.read(canEditProvider);

  /// The pages this profile may open: revenue only for the admin and the
  /// director; Settings for everyone (their own part of it).
  List<AppTab> get _tabs => ref.read(availableAppTabsProvider);

  AppTab _visibleTab(AppTab requested, List<AppTab> allowed) {
    if (allowed.contains(requested)) return requested;
    // Everyone has Home.
    return AppTab.start;
  }

  AppTab get _activeTab => _visibleTab(ref.read(navTabProvider), _tabs);

  /// Notices when the date changes so "today" (Quick view, the tracker's
  /// today column, the start-week banner) moves on even if the app is left
  /// open overnight. A refresh is cheap; once a minute is plenty.
  Timer? _clock;
  DateTime _today = _dateOnly(DateTime.now());

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  late final _todoReminder = TodoReminder(ref, (text, action, onAction) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        key: const ValueKey('todo-reminder'),
        content: Text(text),
        duration: const Duration(seconds: 15),
        persist: false,
        action: SnackBarAction(label: action, onPressed: onAction),
      ),
    );
  });
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    _todoReminder.start();
    AppDiagnosticLog.record(DiagnosticEvent.pageOpened, _activeTab.name);
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      // The to-do list: things given to you arrive, now and then.
      // Not while the window is hidden: it catches up when it's back.
      if (++_ticks % 2 == 0 && ref.read(appVisibleProvider)) {
        ref.read(todoListProvider.notifier).refresh();
        // A table given to them (or taken away): Tables comes or goes.
        if (_ticks % 10 == 0) ref.read(gridTablesProvider.notifier).refresh();
      }
      final now = _dateOnly(DateTime.now());
      if (now != _today) {
        // A new day: the daily report reminder checks again.
        ref.read(reportsChangedProvider.notifier).bump();
        // Revenue was showing "today": move it on to the new day too.
        final revenueDay = ref.read(revenueDateProvider.notifier);
        if (ref.read(revenueDateProvider) == _today) revenueDay.set(now);
        _today = now;
        ref.read(dataVersionProvider.notifier).bump();
        ref.read(autoBackupProvider.notifier).ensureToday();
      }
      // Notifications: today's overdue offer letters, once, and any that
      // couldn't be fetched.
      ref.read(desktopAlertsProvider.notifier).tick();
    });
    ref.listenManual(appVisibleProvider, (before, visible) {
      if (visible && before == false) {
        ref.read(todoListProvider.notifier).refresh();
        ref.read(gridTablesProvider.notifier).refresh();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(shellContextProvider.notifier).capture(context);
      // The drawing engine's cache, sized for this screen (Windows).
      GraphicsCache.inUse();
      _focusNode.requestFocus();
      // Today's automatic backup, if there isn't one yet.
      ref.read(autoBackupProvider.notifier).ensureToday();
      // Online sync: download the latest, then live updates.
      ref.read(cloudSyncProvider.notifier).start();
      // Unexpected errors go online from now on (Settings › Problems).
      ErrorReporter.send = ref.read(cloudSyncProvider.notifier).reportError;
      maybeShowWhatsNew(context, ref).then((_) {
        // First sign-in on a phone: choose the bottom bar's four pages.
        if (!mounted) return;
        // Then, for someone new, the welcome checklist.
        maybeAskBottomBar(context, ref).then((_) {
          if (mounted) maybeShowWelcome(context, ref);
        });
      });
      // Share → S&A Hub (phones): payment photos or an M-Pesa SMS.
      listenForShares(_onShared);
      // sahub:// links (another app, a chat, the home-screen widget).
      ref.read(appLinksProvider);
      ref.listenManual(pendingLinkProvider, (_, _) => _openPendingLink());
      _openPendingLink();
      // Windows and Android notifications (tasks, mentions, overdue
      // offers), and Android's checks with the app closed.
      ref.read(desktopAlertsProvider);
      ref.read(phoneAlertsProvider);
      // Android's My day home-screen widget (kept listened to, so it
      // follows every change).
      ref.listenManual(homeWidgetProvider, (_, _) {});
      _checkKeptSignIn();
    });
  }

  /// Kept signed in on this device: if the admin has since changed this
  /// profile's password, ask for it again.
  Future<void> _checkKeptSignIn() async {
    if (ref.read(accountsEnabledProvider)) {
      // Personal accounts: still signed in online (the account wasn't
      // switched off, the password not reset), and another 30 days.
      final sync = ref.read(cloudSyncProvider.notifier);
      await sync.ready;
      if (mounted) await sync.checkSession(unlessRecent: true);
      return;
    }
    final auth = ref.read(authRepositoryProvider);
    final role = ref.read(sessionProvider);
    if (role == null || auth.rememberedProfile != role) return;
    final sync = ref.read(cloudSyncProvider.notifier);
    await sync.ready;
    if (!mounted) return;
    if (sync.enabled && !sync.canRead) {
      // Kept signed in from before reading needed a sign-in: an open
      // profile signs in again by itself; a locked one asks once.
      if (!auth.isLocked(role)) {
        await sync.openProfile(role, '');
        return;
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      ref.read(sessionProvider.notifier).signOut();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Please sign in to ${role.label} once more to keep getting the '
            'latest data.',
          ),
        ),
      );
      return;
    }
    final now = await sync.profileVersion(role);
    if (now == null || !mounted) return; // offline: stay signed in
    final kept = auth.rememberedVersion(role);
    if (kept == null) {
      auth.setRememberedVersion(role, now); // first check: note it
    } else if (kept != now) {
      final messenger = ScaffoldMessenger.of(context);
      ref.read(sessionProvider.notifier).signOut();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'The ${role.label} password was changed. Sign in again.',
          ),
        ),
      );
    }
  }

  /// Photos or text shared into the app: to Revenue, read and reviewed.
  /// Adding needs the admin, so sign in first if needed.
  Future<void> _onShared(SharedItems items) async {
    if (!mounted) return;
    if (!ref.read(isAdminProvider) && ref.read(accountsEnabledProvider)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Only an admin can add payments.')),
      );
      await deleteSharedCopies(items.photos);
      return;
    }
    if (!ref.read(isAdminProvider)) {
      await showAdminSignIn(context);
      if (!mounted || !ref.read(isAdminProvider)) {
        await deleteSharedCopies(items.photos);
        return;
      }
    }
    if (!ref.read(seesRevenueProvider)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Revenue access is required to import payments.'),
        ),
      );
      await deleteSharedCopies(items.photos);
      return;
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    ref.read(navTabProvider.notifier).set(AppTab.revenue);
    ref.read(revenueDateProvider.notifier).set(today);
    // Let the Revenue page come up behind the review.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted ||
        !ref.read(isAdminProvider) ||
        !ref.read(seesRevenueProvider)) {
      await deleteSharedCopies(items.photos);
      return;
    }
    if (items.photos.isNotEmpty) {
      await importPaymentPhotos(
        context,
        ref,
        today,
        items.photos,
        shared: true,
      );
    } else if (items.text != null) {
      await reviewSharedText(context, ref, today, items.text!);
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _todoReminder.stop();
    _focusNode.dispose();
    super.dispose();
  }

  /// True while the cursor is in an ordinary text box (a name, a search, a
  /// password) — not one of the tracker's number cells, where the page and
  /// undo shortcuts are meant to work.
  bool get _typingInTextField {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    final inText =
        focused.findAncestorWidgetOfExactType<EditableText>() != null;
    final inCountCell =
        focused.findAncestorWidgetOfExactType<NumericField>() != null;
    return inText && !inCountCell;
  }

  /// True while the cursor is in any text box, number cells included.
  bool get _inAnyTextField =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  /// Single keys (no Ctrl): "/" search, "N" new payment or week, "?" help.
  /// Never while typing, and never with a dialog open.
  KeyEventResult _plainKey(KeyEvent event) {
    if (_inAnyTextField) return KeyEventResult.ignored;
    if (ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final char = event.character;
    final onReports = _activeTab == AppTab.dailyReports;
    if (key == LogicalKeyboardKey.slash && char != '?') {
      if (onReports) {
        // Daily reports: its own search box.
        ref.read(reportFocusProvider.notifier).request(ReportFocus.search);
        return KeyEventResult.handled;
      }
      showQuickSearch(context);
      return KeyEventResult.handled;
    }
    if (char == '?') {
      showShortcutsDialog(context);
      return KeyEventResult.handled;
    }
    // T: add a to-do, from any page.
    if (_tabs.contains(AppTab.todo) &&
        key == LogicalKeyboardKey.keyT &&
        !HardwareKeyboard.instance.isAltPressed) {
      showQuickTodo(context);
      return KeyEventResult.handled;
    }
    // Daily reports: N puts the cursor in the quick line (for everyone).
    if (key == LogicalKeyboardKey.keyN &&
        onReports &&
        !HardwareKeyboard.instance.isAltPressed) {
      ref.read(reportFocusProvider.notifier).request(ReportFocus.quickLine);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN &&
        !_isViewer &&
        !HardwareKeyboard.instance.isAltPressed) {
      final tab = _activeTab;
      if (tab == AppTab.revenue && ref.read(isAdminProvider)) {
        ref.read(newPaymentRequestProvider.notifier).bump();
        return KeyEventResult.handled;
      }
      if (tab == AppTab.week || tab == AppTab.history) {
        showNewWeekDialog(context, ref);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final modifier =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (!modifier) return _plainKey(event);
    // Search is for everyone; new week, undo and the tab keys are for
    // people who can edit.
    if (event.logicalKey == LogicalKeyboardKey.keyK) {
      // Handled, so the browser doesn't also open its own Ctrl+K search.
      showQuickSearch(context);
      return KeyEventResult.handled;
    }
    if (_isViewer) return KeyEventResult.ignored;
    // Ctrl+V on Revenue (not in a text box): a screenshot or copied photo
    // of a payment message is read; text opens the paste box.
    if (event.logicalKey == LogicalKeyboardKey.keyV &&
        !_typingInTextField &&
        _activeTab == AppTab.revenue &&
        ref.read(isAdminProvider) &&
        ModalRoute.of(context)?.isCurrent != false) {
      pastePaymentMessage(context, ref, ref.read(revenueDateProvider));
      return KeyEventResult.handled;
    }
    final allowed = ref.read(availableAppTabsProvider);
    // In a text box, Ctrl+Z undoes the typing, Ctrl+N is no new week, and
    // Ctrl+1–8 must not throw away what was typed by jumping to another
    // page. (Tracker cells aren't text boxes here.)
    if (_typingInTextField) return KeyEventResult.ignored;
    // Tables undoes its own changes, and Ctrl+N there isn't about weeks.
    if (_activeTab == AppTab.tables &&
        (event.logicalKey == LogicalKeyboardKey.keyZ ||
            event.logicalKey == LogicalKeyboardKey.keyN)) {
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyN &&
        (allowed.contains(AppTab.week) || allowed.contains(AppTab.history))) {
      // Instead of the browser's "new window".
      showNewWeekDialog(context, ref);
      return KeyEventResult.handled;
    }
    // On another page the newest recent change there (a payment just deleted,
    // say) comes before a count typed earlier on the tracker.
    if (event.logicalKey == LogicalKeyboardKey.keyZ &&
        !HardwareKeyboard.instance.isShiftPressed &&
        allowed.contains(AppTab.week) &&
        (_activeTab == AppTab.week ||
            ref.read(changeHistoryProvider.notifier).latest == null)) {
      final undone = ref.read(appActionsProvider).undoLastEdit();
      if (undone != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Undo ${undone.isNew ? 'New' : 'Existing'} · ${undone.value}',
            ),
            duration: const Duration(milliseconds: 1400),
          ),
        );
      }
      // Done here: a tracker cell's own undo would change it again.
      if (undone != null) return KeyEventResult.handled;
    }
    // Ctrl+Z anywhere else: the person's newest recent change, if made in
    // the last few minutes (not in a tracker cell or under a dialog).
    if (event.logicalKey == LogicalKeyboardKey.keyZ &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !_inAnyTextField &&
        ModalRoute.of(context)?.isCurrent != false &&
        ref.read(changeHistoryProvider.notifier).latest != null) {
      undoLatestChange(context, ref);
      return KeyEventResult.handled;
    }
    final keys = <LogicalKeyboardKey>[
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
    ];
    final index = keys.indexOf(event.logicalKey);
    // In the menu's order.
    final menu = ref.read(menuEntriesProvider);
    if (index >= 0 && index < menu.length) openMenuEntry(ref, menu[index]);
    return KeyEventResult.ignored;
  }

  /// Each page's widget and the settings it was made with. Handing a kept
  /// page the same widget again spares it a full rebuild on every visit.
  /// The tablet rail was checked once (the menu starts closed there).
  bool _railChecked = false;

  final _pageCache = <AppTab, (Object?, Widget)>{};

  Widget _page(AppTab tab) {
    final config = switch (tab) {
      AppTab.revenue => (
        ref.read(isAdminProvider),
        ref.read(seesRevenueProvider),
      ),
      AppTab.applications || AppTab.history => _isViewer,
      _ => null,
    };
    final cached = _pageCache[tab];
    if (cached != null && cached.$1 == config) return cached.$2;
    final page = _newPage(tab);
    _pageCache[tab] = (config, page);
    return page;
  }

  Widget _newPage(AppTab tab) => switch (tab) {
    AppTab.start => const HomeScreen(),
    AppTab.home => const DashboardScreen(),
    AppTab.dailyReports => const DailyReportsScreen(),
    AppTab.inbox => const InboxScreen(),
    AppTab.todo => const WithSectionTabs(
      tab: SectionTab.todo,
      child: TodoScreen(),
    ),
    AppTab.week => const WithSectionTabs(
      tab: SectionTab.thisWeek,
      child: WeeklyTrackerScreen(),
    ),
    AppTab.revenue => RevenueScreen(
      readOnly: !ref.read(isAdminProvider),
      transactionsOnly: !ref.read(seesRevenueProvider),
    ),
    AppTab.applications => ApplicationsScreen(canUpload: !_isViewer),
    AppTab.history => WithSectionTabs(
      tab: SectionTab.pastWeeks,
      child: HistoryScreen(readOnly: _isViewer),
    ),
    AppTab.reports => const ReportsScreen(),
    // (Staff is a part of Settings: NavTabNotifier opens it there.)
    AppTab.settings || AppTab.staff => const SettingsScreen(),
    AppTab.aiSummary => const WithSectionTabs(
      tab: SectionTab.aiSummary,
      child: AiSummaryScreen(),
    ),
    AppTab.news => const NewsScreen(),
    AppTab.converter => const ConverterScreen(),
    AppTab.students => const StudentsScreen(),
    AppTab.tables => const TablesScreen(),
  };

  /// Every page starts with its Clarity header (title, date, sync). Home
  /// draws its own, with its toolbar.
  Widget _withHeader(AppTab tab) => _pullToRefresh(tab, _withHeaderOnly(tab));

  /// Pages that refresh themselves when pulled (their own lists), and
  /// Settings, which has nothing to download.
  static const _ownPullToRefresh = {
    AppTab.news,
    AppTab.students,
    AppTab.tables,
    AppTab.dailyReports,
    AppTab.inbox,
    AppTab.converter,
    AppTab.settings,
  };

  final _pageKeys = <AppTab, GlobalKey>{};

  /// Phones and tablets: pull down at the top of any page for the latest.
  Widget _pullToRefresh(AppTab tab, Widget page) {
    // Never wrapped: nothing to keep across a width change (Settings, for
    // one, starts at its menu again on a phone).
    if (_ownPullToRefresh.contains(tab)) return page;
    // The same key either way: crossing 1050 px (a tablet turned, a window
    // snapped) adds or drops the wrapper, and the page moves into it with
    // its state (typing, scroll, selection) instead of starting over.
    final child = KeyedSubtree(
      key: _pageKeys.putIfAbsent(tab, GlobalKey.new),
      child: page,
    );
    if (MediaQuery.sizeOf(context).width >= 1050) return child;
    return RefreshIndicator(
      key: ValueKey('pull-refresh-${tab.name}'),
      // Any vertical list on the page (they sit under the page header).
      notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
      onRefresh: () => _refreshTab(tab),
      // The page, exactly the screen's height, in a scroll view of its
      // own: an empty or short page (nothing of its own scrolls) can still
      // be pulled, and pages that scroll keep doing so as before.
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          primary: false,
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(height: box.maxHeight, child: child),
        ),
      ),
    );
  }

  /// Downloads the latest (sending waiting changes first), then whatever
  /// the page reads online by itself.
  Future<void> _refreshTab(AppTab tab) async {
    await ref.read(cloudSyncProvider.notifier).syncNow();
    if (!mounted) return;
    switch (tab) {
      case AppTab.start:
        await refreshHome(ref);
      case AppTab.todo:
        await ref.read(todoListProvider.notifier).refresh();
      case AppTab.aiSummary:
        ref.invalidate(aiSummariesProvider);
      default:
        break;
    }
    if (mounted) ref.read(dataVersionProvider.notifier).bump();
  }

  Widget _withHeaderOnly(AppTab tab) {
    final page = _page(tab);
    if (!AppLayout.sidebar(context)) {
      // Phones: the large title over every page.
      final actions = _headerActions(tab);
      return _ScrollEdgeHeader(
        header: (tucked) => _PhoneHeader(
          tab: tab,
          collapsed: tucked,
          account: !_hasMore(),
          actions: actions,
        ),
        page: page,
      );
    }
    if (tab == AppTab.start) return page;
    final padding = clarityPagePadding(MediaQuery.sizeOf(context).width);
    return _ScrollEdgeHeader(
      header: (_) => Padding(
        padding: padding.copyWith(bottom: Dt.s8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Dt.contentMaxWidth),
            child: SizedBox(
              width: double.infinity,
              child: AppPageHeader(
                tab: tab,
                title: menuEntryOf(ref.watch(menuEntriesProvider), tab).label,
                actions: _headerActions(tab),
              ),
            ),
          ),
        ),
      ),
      page: page,
    );
  }

  /// The buttons in a page's header (the main one last). The bell is on
  /// Tasks; without that page it is on every page.
  List<Widget> _headerActions(AppTab tab) => [
    if (AppLayout.sidebar(context) && ref.watch(bellEverywhereProvider))
      const ReportBell(),
    ..._pageActions(tab),
  ];

  List<Widget> _pageActions(AppTab tab) {
    final canEdit = ref.read(canEditProvider);
    final narrow = MediaQuery.sizeOf(context).width < 920;
    Widget newWeek() => FilledButton.icon(
      key: const ValueKey('header-new-week'),
      onPressed: () => showNewWeekDialog(context, ref),
      icon: const Icon(Icons.add),
      label: const Text('New week'),
    );
    return switch (tab) {
      AppTab.week => [
        // Narrow screens: the week (wide ones have it on the board; phones
        // have a calendar in the title's row).
        if (narrow && AppLayout.sidebar(context))
          WeekRangeButton(canStart: canEdit),
        if (canEdit && !narrow) newWeek(),
      ],
      // (Phones: the button over the page.)
      AppTab.inbox when AppLayout.sidebar(context) => [
        FilledButton.icon(
          key: const ValueKey('header-new-chat'),
          onPressed: () => startChat(context, ref),
          icon: const Icon(AppIcons.add),
          label: const Text('New chat'),
        ),
      ],
      // (Phones: in the calendar's menu.)
      AppTab.history => [if (canEdit && AppLayout.sidebar(context)) newWeek()],
      // Desktop only: narrower windows have the bell in the top bar.
      // To-do is another of its tabs, so the header stays the same.
      AppTab.dailyReports || AppTab.todo
          when AppLayout.sidebar(context) &&
              ref
                  .watch(availableAppTabsProvider)
                  .contains(AppTab.dailyReports) =>
        [const ReportBell(labelled: true)],
      AppTab.revenue when !narrow && ref.watch(seesRevenueProvider) => [
        OutlinedButton.icon(
          key: const ValueKey('header-change-log'),
          onPressed: () => showRevenueHistory(context, ref),
          icon: const Icon(Icons.history),
          label: const Text('Change log'),
        ),
      ],
      _ => const [],
    };
  }

  /// Phones: some pages don't fit the bottom bar.
  bool _hasMore() {
    final bar = ref.watch(mobileBarProvider);
    return ref
        .watch(menuEntriesProvider)
        .any((e) => !bar.any((b) => b.page == e.page));
  }

  /// The phone's "More" sheet: what's starred, then the pages that don't fit
  /// the bottom bar under the menu's own headings, two beside each other.
  /// Marked like the sidebar (the open page highlighted, the same badges).
  void _showMore(
    List<MenuEntry> entries,
    AppTab current, {
    int reportCount = 0,
    bool reportDue = false,
  }) {
    final stars = ref.read(menuStarsProvider);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (sheet) {
        final theme = Theme.of(sheet);
        final c = sheet.clarity;
        Widget tile({
          required String id,
          required String label,
          required Widget icon,
          required VoidCallback onTap,
          bool selected = false,
        }) => ListTile(
          key: ValueKey(id),
          leading: icon,
          title: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: c.text,
            ),
          ),
          selected: selected,
          selectedTileColor: c.selectedBg,
          iconColor: c.textMuted,
          selectedColor: c.text,
          horizontalTitleGap: 12,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          minTileHeight: 52,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dt.rMd),
          ),
          onTap: () {
            Navigator.of(sheet).pop();
            onTap();
          },
        );
        final groups = <(String, List<Widget>)>[
          if (stars.isNotEmpty)
            (
              'Starred',
              [
                for (final s in stars)
                  tile(
                    id: 'more-star-${s.id}',
                    label: s.label,
                    icon: Icon(s.icon, size: 22),
                    onTap: () => s.open(ref),
                  ),
              ],
            ),
          for (final g in MenuGroup.values)
            (
              g.label,
              [
                for (final e in entries)
                  if (e.page.group == g)
                    tile(
                      id: 'more-${e.lead.name}',
                      label: e.label,
                      icon: _EntryBadge(
                        e,
                        reportCount,
                        reportDue,
                        Icon(e.icon, size: 22),
                      ),
                      selected: e.has(current),
                      onTap: () => openMenuEntry(ref, e),
                    ),
              ],
            ),
        ].where((g) => g.$2.isNotEmpty).toList();
        return SafeArea(
          child: SingleChildScrollView(
            key: const ValueKey('more-sheet'),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: LayoutBuilder(
              builder: (context, box) {
                // Two beside each other, with room for the names whole.
                final cols =
                    box.maxWidth >= MediaQuery.textScalerOf(context).scale(320)
                    ? 2
                    : 1;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, (label, tiles)) in groups.indexed) ...[
                      if (label.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            i == 0 ? 0 : 12,
                            12,
                            4,
                          ),
                          child: Text(label, style: microLabel(theme)),
                        )
                      else if (i > 0)
                        Divider(height: 17, color: c.borderSubtle),
                      for (var t = 0; t < tiles.length; t += cols)
                        Row(
                          children: [
                            for (var k = t; k < t + cols; k++)
                              Expanded(
                                child: k < tiles.length
                                    ? tiles[k]
                                    : const SizedBox.shrink(),
                              ),
                          ],
                        ),
                    ],
                    Divider(height: 17, color: c.borderSubtle),
                    _AccountRow(
                      onTap: () {
                        Navigator.of(sheet).pop();
                        _showAccountSheet(context, ref);
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// Says what's new for a few seconds (desktop_alerts.dart decides when).
  void _announce(AppAlert alert) {
    if (!mounted) return;
    final n = alert.items.first;
    final one = alert.single != null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        key: const ValueKey('notification-snack'),
        content: AppNotice(
          text: one ? n.title : '${alert.items.length} new notifications',
          detail: one ? (n.detail.isEmpty ? null : n.detail) : n.title,
          icon: one ? n.kind.icon : Icons.notifications_none,
          tone: one ? n.kind.tone : Tone.blue,
        ),
        action: SnackBarAction(
          label: one ? 'Open' : 'View',
          onPressed: () {
            if (!mounted) return;
            if (!one) {
              showReportNotifications(context, ref);
              return;
            }
            ref.read(reportBadgeProvider.notifier).markRead([n.id]).ignore();
            openNotification(context, ref, n);
          },
        ),
      ),
    );
  }

  /// A link that came in: opened once the shell is up (over whatever is
  /// showing).
  void _openPendingLink() {
    final link = ref.read(pendingLinkProvider);
    if (link == null || !mounted) return;
    ref.read(pendingLinkProvider.notifier).done();
    // Windows: bring the window up (it may be in the tray).
    unawaited(DesktopShell.show());
    openAppLink(context, ref, link);
  }

  @override
  Widget build(BuildContext context) {
    // Pages are made again when what may be changed does.
    ref.watch(canEditProvider);
    // Async AI access and Admin page assignments update desktop navigation too.
    final allowed = ref.watch(availableAppTabsProvider);
    ref.watch(currentUserProvider);
    final requested = ref.watch(navTabProvider);
    // Daily reports: a count of unread notifications and work to review,
    // or a dot when nothing has been submitted today.
    final badge = ref.watch(reportBadgeProvider);
    final reportCount = badge?.count ?? 0;
    final reportDue =
        badge != null && badge.needsReport && !badge.submittedToday;
    // Keeps the Daily reports page's data loaded in the background, so
    // the page opens at once.
    ref.listen(reportStartProvider, (_, _) {});
    // The to-do list stays loaded (its badge, the end-of-day reminder).
    ref.listen(todoListProvider, (_, _) {});
    // A message about the page being left (its Undo included) doesn't
    // follow to the next page.
    ref.listen(navTabProvider, (before, after) {
      if (before == after) return;
      AppDiagnosticLog.record(DiagnosticEvent.pageOpened, _activeTab.name);
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    });
    ref.listen(cloudSyncProvider.select((state) => state.phase), (
      before,
      after,
    ) {
      if (before != after) {
        AppDiagnosticLog.record(DiagnosticEvent.syncChanged, after.name);
      }
    });
    ref.listen(sessionProvider, (before, after) {
      if (before != after) {
        AppDiagnosticLog.record(
          DiagnosticEvent.sessionChanged,
          after == null ? 'signed_out' : 'signed_in',
        );
      }
    });
    // A new notification: say so, wherever the person is.
    ref.listen(appAlertProvider, (_, alert) {
      if (alert != null) _announce(alert);
    });
    // Never render a page this profile may not see, whatever the nav state.
    final tab = _visibleTab(requested, allowed);
    final desktop = AppLayout.sidebar(context);
    // Tablets: the icon rail stays beside the page and the full menu opens
    // over it (there isn't room for both).
    final overPage = AppLayout.railOverPage(context);
    if (overPage && !_railChecked) {
      _railChecked = true;
      // Opened last time on a wider screen: start with the rail here.
      if (!ref.read(sidebarCollapsedProvider)) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => ref.read(sidebarCollapsedProvider.notifier).set(true),
        );
      }
    }

    // A tablet held sideways: room on the right for the record open beside
    // the list (widgets/detail_pane.dart).
    final paneWidth = ref.watch(detailPaneWidthProvider);
    final focused = Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: (_, event) => _handleKey(event),
      child: KeptPages<AppTab>(
        current: tab,
        allowed: allowed,
        together: (a, b) => menuPageOf(a, allowed) == menuPageOf(b, allowed),
        // The last few pages stay open: hidden ones are paused (no
        // rebuilds, timers or animations), and coming back is instant.
        // Older ones are built again when next opened.
        keep: 6,
        // The tracker's grid of editors: going back to it is the most
        // common switch, and pausing it made that slow.
        keepRunning: const {AppTab.week},
        paused: !ref.watch(appVisibleProvider),
        dormant: ref.watch(dormantProvider),
        builder: _withHeader,
      ),
    );
    // Always the same widgets (only their values change), so the pages
    // keep their state when a pane opens.
    final content = Padding(
      padding: EdgeInsets.only(right: paneWidth),
      // The page lays itself out for the room it has left.
      child: _PageMedia(paneWidth: paneWidth, child: focused),
    );

    if (!desktop) {
      final menu = ref.watch(menuEntriesProvider);
      final bar = ref.watch(mobileBarProvider);
      final more = [
        for (final e in menu)
          if (!bar.any((b) => b.page == e.page)) e,
      ];
      final useMore = more.isNotEmpty;
      final barIndex = bar.indexWhere((e) => e.has(tab));
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              // Offline, a new version, or a health problem: one line.
              const AttentionLine(),
              Expanded(child: content),
            ],
          ),
        ),
        bottomNavigationBar: menu.length < 2
            ? null
            : DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: context.clarity.border),
                  ),
                ),
                // Hold a button: that page's quick actions (and changing
                // the bar). The bar's own taps work as before.
                child: LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    key: const ValueKey('bottom-bar-hold'),
                    onLongPressStart: (d) {
                      final count = bar.length + (useMore ? 1 : 0);
                      final i = (d.localPosition.dx / (box.maxWidth / count))
                          .floor()
                          .clamp(0, count - 1);
                      showBarActions(
                        this.context,
                        ref,
                        i < bar.length ? bar[i] : null,
                      );
                    },
                    child: NavigationBar(
                      // A page under "More" lights up the More button.
                      selectedIndex: barIndex >= 0 ? barIndex : bar.length,
                      onDestinationSelected: (index) {
                        if (index < bar.length) {
                          openMenuEntry(ref, bar[index]);
                        } else {
                          _showMore(
                            more,
                            tab,
                            reportCount: reportCount,
                            reportDue: reportDue,
                          );
                        }
                      },
                      destinations: [
                        for (final e in bar)
                          NavigationDestination(
                            icon: _EntryBadge(
                              e,
                              reportCount,
                              reportDue,
                              Icon(e.icon),
                            ),
                            selectedIcon: Icon(e.icon),
                            label: e.shortLabel,
                            // Holding opens quick actions, not a tooltip.
                            tooltip: '',
                          ),
                        if (useMore)
                          NavigationDestination(
                            icon: _MoreBadge(
                              more,
                              reportCount,
                              reportDue,
                              const Icon(Icons.menu),
                            ),
                            selectedIcon: const Icon(Icons.menu),
                            label: 'More',
                            tooltip: '',
                          ),
                      ],
                    ),
                  ),
                ),
              ),
      );
    }

    // The page's panel follows the sidebar's edge frame by frame (only its
    // box moves), while what's on the page keeps the width it had until
    // the move ends and is laid out once, at the new width. Laying the
    // page out at its new width before the move (a long list or table
    // takes a moment) held the sidebar still, then it jumped.
    final c = context.clarity;
    // The page on a panel inset from the frame. Built here once: opening
    // or closing the sidebar only moves it (the Consumer below), so the
    // page isn't rebuilt for it.
    final page = Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 8, 8),
      child: Container(
        key: const ValueKey('page-panel'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: BorderRadius.circular(Dt.rMd + 2),
          border: Border.all(color: c.border),
        ),
        child: Consumer(
          builder: (context, ref, column) => _SettledWidth(
            // Over the page, the menu doesn't change the page's width.
            moving: !overPage && ref.watch(_sidebarMovingProvider),
            collapsed: ref.watch(sidebarCollapsedProvider),
            child: column!,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Offline, a new version, or a health problem.
              const AttentionLine(),
              Expanded(child: RepaintBoundary(child: content)),
            ],
          ),
        ),
      ),
    );
    return Scaffold(
      backgroundColor: c.chrome,
      body: Stack(
        children: [
          Consumer(
            builder: (context, ref, page) {
              final sideWidth = overPage || ref.watch(sidebarCollapsedProvider)
                  ? _AppSidebar.stripWidth
                  : _AppSidebar.fullWidth;
              return TweenAnimationBuilder<double>(
                tween: Tween(end: sideWidth),
                duration: Motion.of(context, _AppSidebar.duration),
                curve: _AppSidebar.curve,
                onEnd: () =>
                    ref.read(_sidebarMovingProvider.notifier).set(false),
                builder: (_, edge, page) =>
                    Positioned.fill(left: edge, child: page!),
                child: page,
              );
            },
            child: page,
          ),
          // Tablets: the page dims under the open menu; a tap closes it.
          if (overPage)
            Consumer(
              builder: (context, ref, _) {
                final open = !ref.watch(sidebarCollapsedProvider);
                return Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !open,
                    child: AnimatedOpacity(
                      opacity: open ? 1 : 0,
                      duration: Motion.of(context, _AppSidebar.duration),
                      curve: _AppSidebar.curve,
                      child: GestureDetector(
                        key: const ValueKey('sidebar-scrim'),
                        onTap: () => _moveSidebar(ref, collapsed: true),
                        child: ColoredBox(color: c.scrim),
                      ),
                    ),
                  ),
                );
              },
            ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: RepaintBoundary(
              child: _AppSidebar(
                reportDue: reportDue,
                reportCount: reportCount,
                menu: ref.watch(menuEntriesProvider),
                selected: tab,
                onOpened: () {
                  if (overPage) _moveSidebar(ref, collapsed: true);
                },
                onSearch: () {
                  if (overPage) _moveSidebar(ref, collapsed: true);
                  showQuickSearch(context);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Phones: a page's [icon] with what's waiting on it. Tasks counts the
/// notifications and reviews ([count]) with the to-dos given by a colleague;
/// a dot when there are none and today's report isn't sent ([due]).
class _EntryBadge extends ConsumerWidget {
  const _EntryBadge(this.entry, this.count, this.due, this.icon);

  final MenuEntry entry;
  final int count;
  final bool due;
  final Widget icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (entry.page == MenuPage.inbox) {
      final chats = ref.watch(inboxCountProvider);
      return chats == 0
          ? icon
          : Badge.count(
              key: const ValueKey('inbox-count'),
              count: chats,
              child: icon,
            );
    }
    final daily = entry.has(AppTab.dailyReports);
    final reports = daily ? count : 0;
    final given = entry.has(AppTab.todo) ? ref.watch(todoNewCountProvider) : 0;
    if (reports + given > 0) {
      return Badge.count(
        key: ValueKey(reports > 0 ? 'report-count' : 'todo-new-count'),
        count: reports + given,
        child: icon,
      );
    }
    return daily && due ? Badge(smallSize: 8, child: icon) : icon;
  }
}

/// Phones: More, with what's waiting on the pages under it. The Inbox's
/// chats, else the tasks'.
class _MoreBadge extends ConsumerWidget {
  const _MoreBadge(this.more, this.count, this.due, this.icon);

  final List<MenuEntry> more;
  final int count;
  final bool due;
  final Widget icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    MenuEntry? of(MenuPage page) =>
        more.where((e) => e.page == page).firstOrNull;
    final entry = ref.watch(inboxCountProvider) > 0
        ? of(MenuPage.inbox) ?? of(MenuPage.tasks)
        : of(MenuPage.tasks);
    return entry == null ? icon : _EntryBadge(entry, count, due, icon);
  }
}

/// The sidebar (248px): the brand, search, the menu, a backup notice when
/// one is due, and who's signed in with the light/dark switch and sign out.
class _AppSidebar extends ConsumerWidget {
  const _AppSidebar({
    this.reportDue = false,
    this.reportCount = 0,
    required this.menu,
    required this.selected,
    required this.onOpened,
    required this.onSearch,
  });
  final List<MenuEntry> menu;

  /// Nothing recorded today yet: a dot on Daily reports.
  final bool reportDue;

  /// Unread notifications plus work to review.
  final int reportCount;
  final AppTab selected;

  /// Something in it was opened (a menu over the page closes).
  final VoidCallback onOpened;

  /// Null hides the search box (signed out there's nothing to search).
  final VoidCallback? onSearch;

  static const fullWidth = 248.0;
  static const stripWidth = 64.0;

  /// Opening and closing: the sidebar and the page beside it move together.
  static const duration = Duration(milliseconds: 240);
  static const curve = Curves.easeInOutCubic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    // Each layout keeps its own width while the sidebar opens or closes:
    // the edge reveals or covers it (nothing is squeezed or laid out again
    // on each frame), and the menu and the strip of icons fade into each
    // other.
    Widget fixed(double width, Widget child) => OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: width,
      maxWidth: width,
      child: child,
    );
    final strip = fixed(stripWidth, _strip(context, ref));
    final full = fixed(fullWidth, _full(context, ref));
    return Consumer(
      builder: (context, ref, _) {
        final collapsed = ref.watch(sidebarCollapsedProvider);
        return AnimatedContainer(
          key: const ValueKey('sidebar'),
          duration: Motion.of(context, duration),
          curve: curve,
          width: collapsed ? stripWidth : fullWidth,
          // The frame's colour; the page panel beside it draws the edge.
          decoration: BoxDecoration(color: c.chrome),
          clipBehavior: Clip.hardEdge,
          // Both are kept built and cross-fade: opening the sidebar used to
          // build the whole menu afresh (over a thousand widgets in one frame),
          // which made it stutter. The hidden one is offstage (not laid out or
          // painted) once the move has finished.
          child: _fade(context, collapsed, strip, full),
        );
      },
    );
  }

  /// The strip of icons and the full menu, built once each; only their
  /// fade changes from frame to frame.
  Widget _fade(
    BuildContext context,
    bool collapsed,
    Widget strip,
    Widget full,
  ) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: collapsed ? 0 : 1),
      duration: Motion.of(context, duration),
      builder: (context, open, _) {
        Widget layer(String key, double opacity, Widget child) {
          final shown = opacity > 0;
          return Offstage(
            offstage: !shown,
            child: IgnorePointer(
              ignoring: opacity < 1,
              child: ExcludeFocus(
                excluding: opacity < 1,
                child: Opacity(
                  opacity: opacity,
                  child: KeyedSubtree(key: ValueKey(key), child: child),
                ),
              ),
            ),
          );
        }

        final fullOpacity = const Interval(
          0.25,
          1,
          curve: Curves.easeOut,
        ).transform(open);
        final stripOpacity = const Interval(
          0.5,
          1,
          curve: Curves.easeIn,
        ).transform(1 - open);
        return Stack(
          alignment: Alignment.topLeft,
          fit: StackFit.expand,
          children: [
            layer('sidebar-strip', stripOpacity, strip),
            layer('sidebar-full', fullOpacity, full),
          ],
        );
      },
    );
  }

  /// What's waiting on a page of the menu: a count, or a dot when nothing
  /// has been submitted today.
  Widget? _waiting(BuildContext context, WidgetRef ref, MenuEntry e) {
    if (e.page == MenuPage.inbox) {
      final chats = ref.watch(inboxCountProvider);
      return chats == 0
          ? null
          : Tooltip(
              message: 'Chats with something new',
              child: Badge.count(
                key: const ValueKey('inbox-count'),
                count: chats,
              ),
            );
    }
    final reports = e.has(AppTab.dailyReports) ? reportCount : 0;
    final given = e.has(AppTab.todo) ? ref.watch(todoNewCountProvider) : 0;
    if (reports + given > 0) {
      return Tooltip(
        message: [
          if (reports > 0) 'New notifications or work to review',
          if (given > 0) 'To-dos given to you by a colleague',
        ].join('\n'),
        child: Badge.count(
          key: ValueKey(reports > 0 ? 'report-count' : 'todo-new-count'),
          count: reports + given,
        ),
      );
    }
    if (e.has(AppTab.dailyReports) && reportDue) {
      return Tooltip(
        message: 'Nothing submitted today yet',
        child: Container(
          key: const ValueKey('report-due-dot'),
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: context.clarity.seriesNew,
            shape: BoxShape.circle,
          ),
        ),
      );
    }
    return null;
  }

  /// One page of the menu.
  Widget _navItem(
    BuildContext context,
    WidgetRef ref,
    MenuEntry e, {
    bool strip = false,
  }) {
    final active = e.has(selected);
    void open() {
      openMenuEntry(ref, e);
      onOpened();
    }

    final dot = _waiting(context, ref, e);
    return strip
        ? _railItem(context, e, dot, active, open)
        : _line(
            context,
            key: ValueKey('menu-${e.lead.name}'),
            icon: e.icon,
            label: e.label,
            active: active,
            onTap: open,
            trailing: [
              ?dot,
              if (e.has(AppTab.todo)) const QuickTodoButton(compact: true),
            ],
          );
  }

  /// A line of the full menu: an icon and a name.
  Widget _line(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
    List<Widget> trailing = const [],
  }) {
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: AnimatedHighlight(
        on: active,
        color: c.selectedBg,
        radius: Dt.rSm,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(Dt.rSm),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(Dt.rSm),
            hoverColor: c.text.withValues(alpha: 0.05),
            onTap: onTap,
            child: Semantics(
              selected: active,
              button: true,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: MediaQuery.textScalerOf(context).scale(13) + 21,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 18,
                        color: active ? c.text : c.textMuted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: active ? c.text : c.textSecondary,
                              ),
                        ),
                      ),
                      ...trailing,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One page in the icon rail: a 36px square on a soft tile when it's the
  /// open page; the name shows on hover.
  Widget _railItem(
    BuildContext context,
    MenuEntry e,
    Widget? dot,
    bool active,
    VoidCallback onTap,
  ) {
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Center(
        child: Tooltip(
          message: e.label,
          preferBelow: false,
          verticalOffset: 0,
          margin: const EdgeInsets.only(left: 56),
          child: Semantics(
            selected: active,
            button: true,
            label: e.label,
            child: AnimatedHighlight(
              on: active,
              color: c.selectedBg,
              radius: Dt.rSm,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(Dt.rSm),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('strip-${e.lead.name}'),
                  hoverColor: c.text.withValues(alpha: 0.06),
                  onTap: onTap,
                  child: SizedBox.square(
                    dimension: 36,
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        Icon(
                          e.icon,
                          size: 19,
                          color: active ? c.text : c.textMuted,
                        ),
                        if (dot != null)
                          Positioned(right: 2, top: 2, child: dot),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The menu in the middle, scrolling only if the window is very short:
  /// Home, what's starred, then the pages under their headings. The rail has
  /// a thin line where a heading would be.
  Widget _menu(BuildContext context, WidgetRef ref, {required bool strip}) {
    final theme = Theme.of(context);
    final c = context.clarity;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
      child: Text(text, style: microLabel(theme)),
    );
    final top = [
      for (final e in menu)
        if (e.page.group == MenuGroup.top)
          _navItem(context, ref, e, strip: strip),
    ];
    return Expanded(
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              if (!strip) _stars(context, ref, heading('Starred')),
              for (final g in MenuGroup.values)
                if (g != MenuGroup.top && g != MenuGroup.foot)
                  if ([
                        for (final e in menu)
                          if (e.page.group == g)
                            _navItem(context, ref, e, strip: strip),
                      ]
                      case final items when items.isNotEmpty) ...[
                    if (strip)
                      Container(
                        margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        height: 1,
                        color: c.border,
                      )
                    else
                      heading(g.label),
                    ...items,
                  ],
            ],
          ),
        ),
      ),
    );
  }

  /// Starred pages, tables and reports (nothing when none are starred).
  Widget _stars(BuildContext context, WidgetRef ref, Widget heading) {
    final stars = ref.watch(menuStarsProvider);
    if (stars.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('menu-favourites'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        for (final s in stars)
          _line(
            context,
            key: ValueKey('favourite-${s.id}'),
            icon: s.icon,
            label: s.label,
            active: s.view == selected,
            onTap: () {
              s.open(ref);
              onOpened();
            },
          ),
      ],
    );
  }

  Widget _full(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final backupDue = ref.watch(backupDueProvider);
    final lastBackup = ref.watch(lastBackupProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: _Brand()),
              IconButton(
                key: const ValueKey('sidebar-collapse'),
                tooltip: 'Close sidebar',
                onPressed: () => _moveSidebar(ref, collapsed: true),
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (onSearch != null) ...[
            _SearchBox(onTap: onSearch!),
            const SizedBox(height: 18),
          ],
          _menu(context, ref, strip: false),
          const SizedBox(height: 12),
          if (backupDue) ...[
            NoticeBox(
              key: const ValueKey('backup-notice'),
              title: lastBackup == null
                  ? 'No backup yet'
                  : 'Last backup '
                        '${DateTime.now().difference(lastBackup).inDays} days ago',
              message:
                  'Data lives only on this device. Save a copy to USB or '
                  'email.',
              actionLabel: 'Back up now',
              onAction: () => backupToFile(context, ref),
            ),
            const SizedBox(height: 12),
          ],
          // Settings at the foot of the menu, above who's signed in.
          for (final e in menu)
            if (e.page.group == MenuGroup.foot) _navItem(context, ref, e),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: c.border),
          ),
          const _UserRow(),
        ],
      ),
    );
  }

  /// The icon rail (the default): the mark, the pages, then search,
  /// settings, opening the full sidebar and who's signed in at the foot.
  Widget _strip(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final backupDue = ref.watch(backupDueProvider);
    Widget railButton({
      required Key key,
      required String tooltip,
      required IconData icon,
      required VoidCallback onPressed,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Center(
        child: IconButton(
          key: key,
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            fixedSize: const Size.square(36),
            minimumSize: const Size.square(36),
            foregroundColor: c.textMuted,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
          ),
          icon: Icon(icon, size: 19),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: _BrandMark(size: 36)),
          const SizedBox(height: 18),
          _menu(context, ref, strip: true),
          if (backupDue)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: IconButton(
                  key: const ValueKey('strip-backup'),
                  tooltip: 'No recent backup — back up now',
                  onPressed: () => backupToFile(context, ref),
                  style: IconButton.styleFrom(
                    backgroundColor: c.noticeBg,
                    foregroundColor: c.noticeFg,
                    side: BorderSide(color: c.noticeBorder),
                  ),
                  icon: const Icon(Icons.backup_outlined, size: 18),
                ),
              ),
            ),
          if (onSearch != null)
            railButton(
              key: const ValueKey('strip-search'),
              tooltip: 'Search (Ctrl K)',
              icon: Icons.search,
              onPressed: onSearch!,
            ),
          for (final e in menu)
            if (e.page.group == MenuGroup.foot)
              _navItem(context, ref, e, strip: true),
          railButton(
            key: const ValueKey('sidebar-expand'),
            tooltip: 'Open sidebar',
            icon: Icons.keyboard_double_arrow_right_rounded,
            onPressed: () => _moveSidebar(ref, collapsed: false),
          ),
          const SizedBox(height: 4),
          const _UserRow(strip: true),
        ],
      ),
    );
  }
}

/// The "S&A" mark and the company.
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          const _BrandMark(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  Dt.appName,
                  style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
                ),
                Tooltip(
                  message: Dt.companyName,
                  child: Text(
                    Dt.companyShort,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Looks like a field; opens the quick search (Ctrl K).
class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.clarity;
    return Semantics(
      button: true,
      label: 'Search',
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rSm),
          side: BorderSide(color: c.border),
        ),
        child: InkWell(
          key: const ValueKey('sidebar-search'),
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(Icons.search, size: 18, color: c.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Search…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: c.textMuted,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: c.border),
                      borderRadius: BorderRadius.circular(Dt.rTag),
                    ),
                    child: Text(
                      'Ctrl K',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Who's signed in (tap for the account menu), the light/dark switch and
/// sign out.
class _UserRow extends ConsumerWidget {
  const _UserRow({this.strip = false});

  /// The closed sidebar: avatar, light/dark and sign out, one under another.
  final bool strip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = context.clarity;
    final role = ref.watch(sessionProvider);
    final user = ref.watch(currentUserProvider);
    final name = user?.fullName ?? role?.label ?? '';
    final dark = theme.brightness == Brightness.dark;
    final avatar = PersonFace(name, size: 30);
    final account = MenuAnchor(
      alignmentOffset: const Offset(0, -4),
      menuChildren: [
        if (ref.watch(linkedStaffProvider) case final me?)
          MenuItemButton(
            key: const ValueKey('menu-your-record'),
            leadingIcon: const Icon(Icons.badge_outlined, size: 16),
            onPressed: () => showStaffProfile(context, me.id),
            child: Text('Your record · ${me.name}'),
          ),
        if (user != null) ...[
          MenuItemButton(
            leadingIcon: const Icon(Icons.key_outlined, size: 16),
            onPressed: () => showChangeOwnPassword(context),
            child: const Text('Change password'),
          ),
          MenuItemButton(
            key: const ValueKey('menu-sessions'),
            leadingIcon: const Icon(Icons.devices_outlined, size: 16),
            onPressed: () => showSessions(context),
            child: const Text('Your sessions'),
          ),
        ],
        if (user != null || !ref.watch(accountsEnabledProvider))
          MenuItemButton(
            key: const ValueKey('menu-recent-changes'),
            leadingIcon: const Icon(Icons.history_toggle_off, size: 16),
            onPressed: () => showRecentChanges(context),
            child: const Text('Recent changes'),
          ),
        MenuItemButton(
          key: const ValueKey('menu-text-size'),
          leadingIcon: const Icon(Icons.format_size, size: 16),
          onPressed: () => showTextSize(context),
          child: const Text('Text size'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.keyboard_outlined, size: 16),
          onPressed: () => showShortcutsDialog(context),
          child: const Text('Keyboard shortcuts'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.refresh, size: 16),
          onPressed: () => ref.read(dataVersionProvider.notifier).bump(),
          child: const Text('Refresh data'),
        ),
        // The rail keeps only the avatar: light/dark and signing out live
        // in its menu.
        if (strip) ...[
          const Divider(height: 1),
          MenuItemButton(
            key: const ValueKey('theme-toggle'),
            leadingIcon: Icon(
              dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              size: 16,
            ),
            onPressed: () => ref
                .read(themeModeProvider.notifier)
                .toggle(MediaQuery.platformBrightnessOf(context)),
            child: Text(dark ? 'Switch to light' : 'Switch to dark'),
          ),
          MenuItemButton(
            key: ValueKey(user != null ? 'sign-out' : 'switch-profile'),
            leadingIcon: Icon(
              user != null ? Icons.logout : Icons.switch_account_outlined,
              size: 16,
            ),
            onPressed: () => ref.read(sessionProvider.notifier).signOut(),
            child: Text(user != null ? 'Sign out' : 'Switch profile'),
          ),
        ],
      ],
      builder: (context, controller, _) => Tooltip(
        message: strip ? name : '',
        child: InkWell(
          key: const ValueKey('account-menu'),
          borderRadius: BorderRadius.circular(Dt.rSm),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: strip
                ? avatar
                : Row(
                    children: [
                      avatar,
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: c.text,
                              ),
                            ),
                            Text(
                              user?.role == UserRole.admin
                                  ? 'Administrator'
                                  : user?.role.label ??
                                        (role == null ? '' : 'Profile'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
    final themeButton = IconButton(
      key: const ValueKey('theme-toggle'),
      tooltip: dark ? 'Switch to light' : 'Switch to dark',
      onPressed: () => ref
          .read(themeModeProvider.notifier)
          .toggle(MediaQuery.platformBrightnessOf(context)),
      icon: Icon(
        dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        size: 18,
      ),
    );
    final signOut = user != null
        ? IconButton(
            key: const ValueKey('sign-out'),
            tooltip: 'Sign out',
            onPressed: () => ref.read(sessionProvider.notifier).signOut(),
            icon: const Icon(Icons.logout, size: 18),
          )
        : IconButton(
            key: const ValueKey('switch-profile'),
            tooltip: 'Switch profile',
            onPressed: () => ref.read(sessionProvider.notifier).signOut(),
            icon: const Icon(Icons.switch_account_outlined, size: 18),
          );
    if (strip) return Center(child: account);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Expanded(child: account),
          themeButton,
          signOut,
        ],
      ),
    );
  }
}

/// A phone page's header: one row with the page's name in large type and
/// at most two buttons. The name shrinks once the page is scrolled. The
/// account is under More (here when there's no More), notifications on Home
/// and Tasks; being offline or a failed sync has a line of its own above.
class _PhoneHeader extends ConsumerWidget {
  const _PhoneHeader({
    required this.tab,
    required this.collapsed,
    required this.account,
    this.actions = const [],
  });

  final AppTab tab;

  /// The page is scrolled: the name is small.
  final bool collapsed;

  /// The account's button is here: no More to have it under.
  final bool account;

  /// The page's own buttons, under its name.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    // A part of Settings has its own name, and a way back to the rest.
    final part = tab == AppTab.settings
        ? ref.watch(phoneSettingsPartProvider)
        : null;
    final title =
        part ?? menuEntryOf(ref.watch(menuEntriesProvider), tab).label;
    final motion = Motion.of(context, const Duration(milliseconds: 200));
    final signedIn =
        ref.watch(accountsEnabledProvider) &&
        ref.watch(currentUserProvider) != null;
    final bell =
        signedIn &&
        (ref.watch(bellEverywhereProvider) ||
            tab == AppTab.start ||
            tab == AppTab.dailyReports ||
            tab == AppTab.todo);
    // Home greets the person; its name shows once scrolled.
    final words = tab == AppTab.start && !collapsed
        ? ref.watch(homeGreetingProvider)
        : title;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: part == null ? 16 : 4, end: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: [
                if (part != null) ...[
                  IconButton(
                    key: const ValueKey('settings-back'),
                    tooltip: 'All settings',
                    onPressed: () =>
                        ref.read(phoneSettingsPartProvider.notifier).show(null),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Semantics(
                    header: true,
                    child: AnimatedDefaultTextStyle(
                      duration: motion,
                      curve: Curves.easeOutCubic,
                      style:
                          (collapsed || part != null
                                  ? AppText.section
                                  : AppText.pagePhone)
                              .copyWith(color: c.text),
                      maxLines: collapsed ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      child: Text(
                        words,
                        key: ValueKey(
                          part == null ? 'phone-title' : 'settings-heading',
                        ),
                        // Already large: past ×1.3 it splits words.
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.3),
                      ),
                    ),
                  ),
                ),
                if (bell) const ReportBell(),
                if (tab == AppTab.week || tab == AppTab.history)
                  WeekRangeButton(
                    canStart: ref.watch(canEditProvider),
                    iconOnly: true,
                  ),
                IconButton(
                  key: const ValueKey('phone-search'),
                  tooltip: 'Search',
                  onPressed: () => showQuickSearch(context),
                  icon: const Icon(AppIcons.search),
                ),
                if (account) const _AccountButton(),
              ],
            ),
          ),
          if (actions.isNotEmpty)
            ClipRect(
              child: AnimatedSize(
                duration: motion,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topLeft,
                child: collapsed
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsetsDirectional.only(
                          end: 12,
                          bottom: Dt.s8,
                        ),
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: actions,
                          ),
                        ),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The signed-in person's face: opens the account sheet.
class _AccountButton extends ConsumerWidget {
  const _AccountButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(sessionProvider);
    final user = ref.watch(currentUserProvider);
    final name = user?.fullName ?? role?.label ?? '';
    return Tooltip(
      message: 'Account',
      child: InkResponse(
        key: const ValueKey('phone-menu'),
        radius: 22,
        onTap: () => _showAccountSheet(context, ref),
        child: SizedBox.square(
          dimension: 48,
          child: Center(child: PersonFace(name, size: 34)),
        ),
      ),
    );
  }
}

/// Who's signed in, at the foot of More: opens the account sheet.
class _AccountRow extends ConsumerWidget {
  const _AccountRow({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.clarity;
    final role = ref.watch(sessionProvider);
    final user = ref.watch(currentUserProvider);
    final name = user?.fullName ?? role?.label ?? '';
    return AppListRow(
      key: const ValueKey('more-account'),
      onTap: onTap,
      leading: PersonFace(name, size: 36),
      title: name,
      second: user == null ? 'Profile' : user.role.label,
      actions: [Icon(Icons.chevron_right, color: c.textMuted)],
    );
  }
}

/// The account sheet (phones): who's signed in, then their record,
/// Settings, password and sessions, text size, light or dark, refresh and
/// sign out.
void _showAccountSheet(BuildContext context, WidgetRef ref) {
  final role = ref.read(sessionProvider);
  final user = ref.read(currentUserProvider);
  final me = ref.read(linkedStaffProvider);
  final name = user?.fullName ?? role?.label ?? '';
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      final theme = Theme.of(sheet);
      final c = sheet.clarity;
      final dark = theme.brightness == Brightness.dark;
      Widget row(
        String key,
        IconData icon,
        String label,
        VoidCallback onTap, {
        Color? color,
      }) => ListTile(
        key: ValueKey(key),
        leading: Icon(icon, size: 22, color: color ?? c.textMuted),
        title: Text(
          label,
          style: theme.textTheme.bodyLarge?.copyWith(color: color ?? c.text),
        ),
        minTileHeight: 52,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dt.rMd),
        ),
        onTap: () {
          Navigator.of(sheet).pop();
          onTap();
        },
      );
      return SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('account-sheet'),
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Row(
                  children: [
                    PersonFace(name, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            user != null
                                ? '${user.username} · ${user.role.label}'
                                : '${role?.label ?? ''} profile',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: c.border),
              const SizedBox(height: 6),
              if (me != null)
                row(
                  'account-record',
                  Icons.badge_outlined,
                  'Your record',
                  () => showStaffProfile(context, me.id),
                ),
              row(
                'account-settings',
                Icons.settings_outlined,
                'Settings',
                () => ref.read(appActionsProvider).selectTab(AppTab.settings),
              ),
              if (user != null) ...[
                row(
                  'account-password',
                  Icons.key_outlined,
                  'Change password',
                  () => showChangeOwnPassword(context),
                ),
                row(
                  'account-sessions',
                  Icons.devices_outlined,
                  'Your sessions',
                  () => showSessions(context),
                ),
                row(
                  'account-recent-changes',
                  Icons.history_toggle_off,
                  'Recent changes',
                  () => showRecentChanges(context),
                ),
              ],
              row(
                'account-text-size',
                Icons.format_size,
                'Text size',
                () => showTextSize(context),
              ),
              row(
                'theme-toggle',
                dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                dark ? 'Switch to light' : 'Switch to dark',
                () => ref
                    .read(themeModeProvider.notifier)
                    .toggle(MediaQuery.platformBrightnessOf(context)),
              ),
              row(
                'account-refresh',
                Icons.refresh,
                'Refresh data',
                () => ref.read(dataVersionProvider.notifier).bump(),
              ),
              const SizedBox(height: 6),
              Divider(height: 1, color: c.border),
              const SizedBox(height: 6),
              row(
                user != null ? 'sign-out' : 'switch-profile',
                user != null ? Icons.logout : Icons.switch_account_outlined,
                user != null
                    ? 'Sign out'
                    : 'Switch profile (${role?.label ?? ''})',
                () => ref.read(sessionProvider.notifier).signOut(),
                color: user != null ? theme.colorScheme.error : null,
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The S&A mark: the brand gold square with "S&A" in the page colour.
class _BrandMark extends StatelessWidget {
  const _BrandMark({this.size = 28});
  final double size;

  // The Studies and Awards logo on its light square, readable on both
  // themes.
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.28),
    child: Image.asset(
      Dt.logoAsset,
      key: const ValueKey('brand-logo'),
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: '${Dt.companyName} logo',
    ),
  );
}

/// A page's title above its content. Once the content is scrolled, a thin
/// line shows under the title, so the content reads as sliding beneath it
/// rather than being cut off.
class _ScrollEdgeHeader extends StatefulWidget {
  const _ScrollEdgeHeader({required this.header, required this.page});

  /// The header, told whether the page is scrolled far enough to tuck a
  /// large title away (phones).
  final Widget Function(bool tucked) header;
  final Widget page;

  @override
  State<_ScrollEdgeHeader> createState() => _ScrollEdgeHeaderState();
}

class _ScrollEdgeHeaderState extends State<_ScrollEdgeHeader> {
  bool _scrolled = false;
  bool _tucked = false;

  bool _onScroll(ScrollNotification n) {
    // The page's own vertical scrolling (not a table scrolling sideways or
    // a small list inside a card).
    if (n.depth <= 1 && n.metrics.axis == Axis.vertical) {
      final before = n.metrics.extentBefore;
      final scrolled = before > 0.5;
      // Tucked only on a page that scrolls well past the title's height
      // (so tucking it can't make the page stop scrolling and the title
      // come back), and back only near the top: no flicker either way.
      final range = before + n.metrics.extentAfter;
      final tucked = _tucked ? before > 4 : before > 24 && range > 160;
      if (scrolled != _scrolled || tucked != _tucked) {
        setState(() {
          _scrolled = scrolled;
          _tucked = tucked;
        });
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedContainer(
          key: const ValueKey('page-header-edge'),
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: _scrolled ? c.border : c.border.withValues(alpha: 0),
              ),
            ),
          ),
          child: widget.header(_tucked),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.page,
          ),
        ),
      ],
    );
  }
}

/// The sidebar opening or closing: the page keeps its width until it ends.
final _sidebarMovingProvider = NotifierProvider<_SidebarMoving, bool>(
  _SidebarMoving.new,
);

class _SidebarMoving extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

/// Opens or closes the sidebar, the page keeping its width while it moves.
void _moveSidebar(WidgetRef ref, {required bool collapsed}) {
  if (ref.read(sidebarCollapsedProvider) == collapsed) return;
  final moving = ref.read(_sidebarMovingProvider.notifier)..set(true);
  ref.read(sidebarCollapsedProvider.notifier).set(collapsed);
  // In case the move's end is never heard (no animation at all).
  Future.delayed(
    _AppSidebar.duration + const Duration(milliseconds: 120),
    () => moving.set(false),
  );
}

/// [child] laid out once at the width it will have when the sidebar has
/// finished moving, while the box around it changes size frame by frame:
/// closing, the page is already at its wider width and is uncovered as the
/// edge moves; opening, it's at its narrower width from the start. So
/// nothing is laid out again on each frame, and nothing jumps at the end.
class _SettledWidth extends StatefulWidget {
  const _SettledWidth({
    required this.moving,
    required this.collapsed,
    required this.child,
  });
  final bool moving;
  final bool collapsed;
  final Widget child;

  @override
  State<_SettledWidth> createState() => _SettledWidthState();
}

class _SettledWidthState extends State<_SettledWidth> {
  double? _width;

  /// Whether the sidebar was closed when [_width] was last measured.
  bool? _measuredCollapsed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (!widget.moving || _width == null) {
        _width = box.maxWidth;
        _measuredCollapsed = widget.collapsed;
      } else if (_measuredCollapsed != widget.collapsed) {
        // The move has just begun: the room the page will have at its end.
        const change = _AppSidebar.fullWidth - _AppSidebar.stripWidth;
        _width = (_width! + (widget.collapsed ? change : -change)).clamp(
          0.0,
          double.infinity,
        );
        _measuredCollapsed = widget.collapsed;
      }
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: _width,
          maxWidth: _width,
          child: widget.child,
        ),
      );
    },
  );
}
