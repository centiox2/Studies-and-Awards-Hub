import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../design/app_theme.dart';
import '../../models/staff.dart';
import '../../repositories/auth_repository.dart';
import '../../services/app_diagnostic_log.dart';
import '../../services/auto_backup.dart';
import '../../services/daily_reports_service.dart' show reportsChangedProvider;
import '../../services/export_actions.dart';
import '../../services/file_delivery.dart';
import '../../services/search_text.dart';
import '../../state/app_state.dart';
import '../../state/sidebar_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/parts/logo_loading.dart';
import '../../widgets/parts/people.dart';
import 'help_section.dart';
import '../../state/cloud_sync.dart';
import '../../widgets/card_board.dart';
import '../../widgets/clarity.dart';
import '../../widgets/kept_pages.dart' show PageActivity;
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';
import '../../widgets/sync_status.dart';
import '../../widgets/motion.dart';
import '../auth/login_screen.dart' show showChangeOwnPassword;
import '../history/change_history_dialog.dart';
import '../reports/reports_screen.dart' show showStaffProfile;
import '../staff_management/staff_management_screen.dart';
import '../../services/favourites_service.dart' show FavouriteKind;
import '../../state/mobile_navigation.dart' show availableAppTabsProvider;
import '../../widgets/star_button.dart';
import '../revenue/receipt_settings.dart' show ReceiptDetailsSection;
import '../../services/backup_crypto.dart';
import '../../services/backup_service.dart';
import 'about_section.dart';
import 'business_section.dart';
import 'backup_password_section.dart';
import 'ai_summary_settings.dart';
import 'news_ai_settings.dart';
import 'airtable_section.dart';
import 'drive_section.dart';
import 'import_dialog.dart';
import 'departments_section.dart';
import 'design_gallery.dart';
import 'diagnostics_section.dart';
import '../auth/lock_screen.dart' show AppLockSwitch;
import '../people/profile_sheet.dart' show MyProfileCard;
import 'security_section.dart';
import 'table_access_section.dart';
import 'updates_section.dart';
import 'users_section.dart';
import 'navigation_section.dart';
import 'notifications_section.dart';
import 'chat_storage_section.dart';
import 'online_backup_section.dart';
import '../../widgets/app_select.dart';
import '../../widgets/detail_pane.dart' show isTouchDevice;
import '../../l10n/language.dart';
import '../../l10n/words.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int? _exportWeekId;
  bool _busy = false;

  /// Which part of Settings is open (remembered on this device). Older
  /// names from before the regrouping still land in the right place.
  late String _category = switch (ref
      .read(uiPrefProvider)
      .get('settings.category')) {
    'team' => 'people',
    'workspace' => 'business',
    'about' || 'diagnostics' => 'help',
    final String id => id,
    null => 'you',
  };

  /// On a phone: a category is open (otherwise the menu of them shows).
  bool _phoneOpen = false;

  @override
  void initState() {
    super.initState();
    // "Open settings" from the line above the page: that category.
    void openRequested(String? id) {
      if (id == null) return;
      _category = id;
      _phoneOpen = true;
      // A search typed earlier would cover it.
      _query.clear();
      Future.microtask(() {
        if (mounted) ref.read(settingsCategoryRequestProvider.notifier).done();
      });
    }

    openRequested(ref.read(settingsCategoryRequestProvider));
    // The arrow by the page's name (phones) closes the part.
    ref.listenManual(phoneSettingsPartProvider, (was, now) {
      if (was != null && now == null && _phoneOpen) _closePart();
    });
    ref.listenManual(settingsCategoryRequestProvider, (_, id) {
      if (id != null) setState(() => openRequested(id));
    });
  }

  /// Search across every setting.
  final _query = TextEditingController();

  // Shared by the Scrollbar and the list: on desktop a list doesn't attach
  // to the primary controller, so a scrollbar without one can't paint.
  final _scroll = ScrollController();

  /// Each section's place, so a search result can scroll to it.
  final _sectionKeys = <String, GlobalKey>{};
  GlobalKey _keyFor(String id) =>
      _sectionKeys.putIfAbsent(id, () => GlobalKey(debugLabel: id));

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Phones: back to the list of parts.
  void _closePart() {
    setState(() => _phoneOpen = false);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Tells the page's header which part is open (after this build).
  void _tellHeader(String? part) {
    if (ref.read(phoneSettingsPartProvider) == part) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(phoneSettingsPartProvider.notifier).show(part);
    });
  }

  /// Opens [category] (and scrolls to [entry] in it).
  void _goTo(String category, [String? entry]) {
    setState(() {
      _category = category;
      _phoneOpen = true;
      _query.clear();
    });
    AppDiagnosticLog.record(DiagnosticEvent.settingsOpened, category);
    ref.read(uiPrefProvider).set('settings.category', category);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (entry == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _sectionKeys[entry]?.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        duration: Motion.of(context, Motion.medium),
        curve: Motion.curve,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final weeks = ref.watch(historyProvider);
    final themeMode = ref.watch(themeModeProvider);
    final lastBackup = ref.watch(lastBackupProvider);
    // Rebuilt after each sync, so a recovery copy shows when it's made.
    final syncOn =
        ref
            .watch(
              cloudSyncProvider.select(
                (c) => (c.lastSynced, c.heldBack, c.phase),
              ),
            )
            .$3 !=
        SyncPhase.off;
    final theme = Theme.of(context);
    final c = context.clarity;
    // The export dropdown follows the week list until the user picks one.
    final effectiveWeekId =
        _exportWeekId ?? (weeks.isNotEmpty ? weeks.first.week.id : null);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    Widget spinnerOr(IconData icon) =>
        _busy ? const LogoLoading(size: 14) : Icon(icon, size: 16);

    final accounts = ref.watch(accountsEnabledProvider);
    final admin = ref.watch(isAdminProvider);
    final user = ref.watch(currentUserProvider);

    final appearance = <_Entry>[
      _Entry(
        'theme',
        'Theme and text size',
        'dark light mode colour font bigger smaller zoom read compact '
            'comfortable density row height more on screen menu sidebar '
            'recent recently opened',
        _Section(
          title: 'Theme and text size',
          icon: Icons.palette_outlined,
          description: 'How the app looks on this device.',
          child: Wrap(
            spacing: 16,
            runSpacing: 12,
            children: [
              SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.light, label: TrText('Light')),
                  ButtonSegment(
                    value: ThemeMode.system,
                    label: TrText('System'),
                  ),
                  ButtonSegment(value: ThemeMode.dark, label: TrText('Dark')),
                ],
                selected: {themeMode},
                showSelectedIcon: false,
                onSelectionChanged: (s) =>
                    ref.read(themeModeProvider.notifier).set(s.first),
              ),
              const TextSizePicker(),
              if (!isTouchDevice)
                SegmentedButton<bool>(
                  key: const ValueKey('row-height'),
                  segments: const [
                    ButtonSegment(value: false, label: TrText('Comfortable')),
                    ButtonSegment(value: true, label: TrText('Compact')),
                  ],
                  selected: {ref.watch(compactProvider)},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) =>
                      ref.read(compactProvider.notifier).set(s.first),
                ),
              if (AppLayout.sidebar(context))
                FilterChip(
                  key: const ValueKey('menu-recent-switch'),
                  label: const Text('Recently opened in the menu'),
                  tooltip:
                      'The last 3 records, tasks or tables you opened, at '
                      'the foot of the menu',
                  selected: ref.watch(menuRecentProvider),
                  onSelected: ref.read(menuRecentProvider.notifier).set,
                ),
            ],
          ),
        ),
      ),
      _Entry(
        'language',
        'Language',
        'swahili kiswahili english lugha translate words',
        _Section(
          title: 'Language',
          icon: Icons.translate,
          description:
              'The menu, buttons and everyday pages change. Dates, reports, '
              'files and what people write stay as they are.',
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppSegments<AppLanguage>(
              options: [
                for (final l in AppLanguage.values)
                  (l, l.label, ValueKey('language-${l.code}')),
              ],
              selected: ref.watch(languageProvider),
              onChanged: ref.read(languageProvider.notifier).set,
            ),
          ),
        ),
      ),
      const _Entry(
        'bottom-bar',
        'Bottom bar',
        'mobile tablet phone navigation pages menu order more',
        NavigationSection(),
      ),
      _Entry(
        'cards',
        'Card layout',
        'home overview applications drag reorder move reset cards',
        _Section(
          title: 'Card layout',
          icon: Icons.dashboard_customize_outlined,
          description:
              'Cards on Home, Overview and Applications can be dragged into '
              'any order (press and hold on a phone or tablet). This puts them '
              'back the way they started.',
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('reset-card-order'),
              onPressed: () {
                ref.read(uiPrefProvider)
                  ..clearPrefix('cards.')
                  ..clearPrefix(CardBoard.prefPrefix);
                ref.read(cardOrderVersionProvider.notifier).bump();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cards are back in order.')),
                );
              },
              icon: const Icon(Icons.dashboard_customize_outlined, size: 16),
              label: const TrText('Reset card order'),
            ),
          ),
        ),
      ),
    ];

    final data = <_Entry>[
      _Entry(
        'backup',
        'Back up and restore',
        'backup restore json file copy save download recover',
        _Section(
          title: 'Back up and restore',
          icon: Icons.backup_outlined,
          description:
              'One file with everything in the app (online: daily reports, '
              'to-do lists, departments and accounts too, without '
              'passwords). Keep a copy somewhere other than this device.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: Dt.s8,
                runSpacing: Dt.s8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _busyWrap(() => backupToFile(context, ref)),
                    icon: spinnerOr(Icons.download_outlined),
                    label: const Text('Back up data'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _restore,
                    icon: spinnerOr(Icons.restore),
                    label: const Text('Restore from a file'),
                  ),
                ],
              ),
              const SizedBox(height: Dt.s8),
              Text(
                lastBackup == null
                    ? 'No backup saved from this device yet.'
                    : 'Last backup: '
                          '${DateFormat('d MMM y, HH:mm').format(lastBackup)}',
                style: muted,
              ),
              ..._keptChanges(),
            ],
          ),
        ),
      ),
      _Entry(
        'auto-backup',
        'Automatic backups',
        'daily schedule folder automatic restore',
        _AutoBackupSection(onRestore: _busy ? null : _restoreAuto),
      ),
      if (admin && accounts)
        const _Entry(
          'online-backup',
          'Nightly online backup',
          'backup online cloud night server copy database restore failed',
          OnlineBackupSection(),
        ),
      if (admin && accounts)
        const _Entry(
          'chat-storage',
          'Room for chat files',
          'inbox chat storage space full photos voice messages clear old files',
          ChatStorageSection(),
        ),
      if (admin)
        const _Entry(
          'backup-password',
          'Backup password',
          'encryption encrypt password lock backup',
          BackupPasswordSection(),
        ),
      if (syncOn)
        const _Entry(
          'sync',
          'Online sync',
          'cloud internet send download fresh copy recovery code offline',
          _OnlineSyncSection(),
        ),
      _Entry(
        'excel',
        'Excel import and export',
        'xlsx spreadsheet import export week old weekly',
        _Section(
          title: 'Excel import and export',
          icon: Icons.table_view_outlined,
          description:
              'Weeks in the old weekly spreadsheet layout: Monday to Friday '
              'with Staff, New and Existing. Reports exports any day, week '
              'or month.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Export a week', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: Dt.s8,
                runSpacing: Dt.s8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: AppSelect<int>(
                      value: effectiveWeekId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Week to export',
                        isDense: true,
                      ),
                      items: [
                        for (final w in weeks)
                          DropdownMenuItem(
                            value: w.week.id,
                            child: Text(
                              _weekLabel(w.week),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _exportWeekId = v),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: effectiveWeekId == null || _busy
                        ? null
                        : _exportWeek,
                    icon: spinnerOr(Icons.download_outlined),
                    label: const Text('Export .xlsx'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text('Import past weeks', style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(
                'You’ll see what was found and match names to staff before '
                'anything is saved.',
                style: muted,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _busyWrap(() => importFromExcel(context, ref)),
                  icon: spinnerOr(Icons.upload_file_outlined),
                  label: const Text('Choose .xlsx file'),
                ),
              ),
            ],
          ),
        ),
      ),
      _Entry(
        'history',
        'Change history',
        'audit changes numbers log edits who changed',
        _Section(
          title: 'Change history',
          icon: Icons.manage_history,
          description:
              'Every change to a client number: whose day, from what to '
              'what, and when. Useful when a number looks wrong.',
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => showChangeHistory(context),
              icon: const Icon(Icons.manage_history, size: 16),
              label: const Text('View change history'),
            ),
          ),
        ),
      ),
    ];

    final people = <_Entry>[
      // Personal accounts replace the shared profiles and their passwords.
      if (accounts) ...[
        const _Entry(
          'users',
          'Users',
          'accounts people staff password sign in reset role pages access '
              'switch off delete new add',
          UsersSection(),
        ),
        const _Entry(
          'departments',
          'Departments',
          'teams heads department members daily reports counts people',
          DepartmentsSection(),
        ),
        const _Entry(
          'security',
          'Security',
          'security safe sign-ins wrong password locked new device temporary '
              'unused accounts admins',
          SecuritySection(),
        ),
        const _Entry(
          'table-access',
          'Tables staff can use',
          'airtable tables access permission share staff people view edit '
              'manage who',
          TableAccessSection(),
        ),
      ] else ...[
        const _Entry(
          'profiles',
          'Profiles',
          'admin team director password open lock',
          _ProfilesSection(),
        ),
        _Entry(
          'admin-password',
          'Admin password',
          'admin password change key',
          _Section(
            title: 'Admin password',
            icon: Icons.key_outlined,
            description:
                'Needed to open the Admin profile (revenue and settings).',
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _changePassword,
                icon: const Icon(Icons.key_outlined, size: 16),
                label: const Text('Change admin password'),
              ),
            ),
          ),
        ),
      ],
    ];

    final categories = <_Category>[
      if (user != null)
        const _Category(
          'you',
          'Your account',
          Icons.person_outline,
          'Your profile, password, where you’re signed in, and signing '
              'out.',
          _Group.personal,
          [
            _Entry(
              'profile',
              'Your profile',
              'profile photo picture phone email job title welcome checklist '
                  'tour',
              MyProfileCard(),
            ),
            _Entry(
              'account',
              'Your account',
              'password sessions devices sign out record profile me lock '
                  'fingerprint face pin windows hello',
              _YouSection(),
            ),
            _Entry(
              'notifications',
              'Notifications',
              'notify notifications alerts bell mention comment reminder '
                  'to-do',
              NotificationsSection(),
            ),
          ],
        ),
      _Category(
        'appearance',
        'Appearance',
        Icons.palette_outlined,
        'Theme, text size, the bottom bar and cards, on this device.',
        _Group.personal,
        appearance,
      ),
      if (ref.watch(availableAppTabsProvider).contains(AppTab.staff))
        const _Category(
          'staff',
          'Staff',
          Icons.badge_outlined,
          'The names on the tracker, their order and records.',
          _Group.organisation,
          [
            _Entry(
              'staff',
              'Staff',
              'staff team names tracker add rename remove inactive order '
                  'record people',
              SizedBox.shrink(),
            ),
          ],
        ),
      if (admin) ...[
        _Category(
          'people',
          'People',
          Icons.groups_2_outlined,
          accounts
              ? 'Accounts, departments, security and the tables staff can use.'
              : 'Profiles and the admin password.',
          _Group.organisation,
          people,
        ),
        _Category(
          'business',
          'Business',
          Icons.storefront_outlined,
          accounts
              ? 'The daily target, currency, payment purposes and receipts.'
              : 'The daily target, currency and payment purposes.',
          _Group.organisation,
          [
            const _Entry(
              'business',
              'Targets and money',
              'daily target clients per day currency ksh usd payment purposes '
                  'revenue fees',
              BusinessSection(),
            ),
            // Receipts are numbered online: only with accounts.
            if (accounts)
              const _Entry(
                'receipts',
                'Receipts',
                'receipt business name address phone email website logo tax pin '
                    'kra footer paper a4 a5',
                ReceiptDetailsSection(),
              ),
          ],
        ),
        if (accounts)
          const _Category(
            'connections',
            'Connections',
            Icons.hub_outlined,
            'Airtable, Google Drive and the AI features, with their keys.',
            _Group.organisation,
            [
              _Entry(
                'airtable',
                'Airtable',
                'applications tracker sync api calls read',
                AirtableSection(),
              ),
              _Entry(
                'google-drive',
                'Google Drive',
                'google drive files folders clients documents upload connect',
                DriveSection(),
              ),
              _Entry(
                'ai-summary',
                'AI daily summary',
                'gemini key model report schedule access ai',
                AiSummarySettings(),
              ),
              _Entry(
                'news-ai',
                'News AI',
                'news research gemini openrouter perplexity key model ai',
                NewsAiSettings(),
              ),
            ],
          ),
        _Category(
          'data',
          'Data',
          Icons.storage_outlined,
          'Backups, online sync, Excel and the change history.',
          _Group.organisation,
          data,
        ),
      ],
      const _Category(
        'updates',
        'Updates',
        Icons.auto_awesome_outlined,
        'Your version, what’s new, and who makes the app.',
        _Group.help,
        [
          _Entry(
            'updates',
            'Updates and what’s new',
            'version update updates check for updates what’s new whats new '
                'release history developer made by credit',
            UpdatesSection(),
          ),
        ],
      ),
      _Category(
        'help',
        'Help',
        Icons.help_outline,
        'How-tos, shortcuts, problems and the diagnostic log.',
        _Group.help,
        [
          _Entry('how-tos', 'How-tos', howToKeywords, const HowTosSection()),
          _Entry(
            'about',
            'About',
            'version shortcuts keyboard activity log '
                'problems errors',
            AboutSection(online: accounts, admin: admin),
          ),
          _Entry(
            'diagnostics',
            'Diagnostic log',
            'diagnostics log events errors copy server jobs support',
            DiagnosticsSection(serverAvailable: accounts && admin),
          ),
          if (admin)
            const _Entry(
              'design',
              'Design system',
              'gallery colours fonts buttons parts look',
              DesignSystemSection(),
            ),
        ],
      ),
    ];
    // The part open, if it's still one of theirs.
    final current = categories.firstWhere(
      (cat) => cat.id == _category,
      orElse: () => categories.first,
    );
    final query = TextSearch(_query.text);

    final search = TextField(
      key: const ValueKey('settings-search'),
      controller: _query,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 18),
        hintText: 'Search settings',
        suffixIcon: _query.text.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('settings-search-clear'),
                tooltip: 'Clear',
                icon: const Icon(Icons.close, size: 16),
                onPressed: () => setState(_query.clear),
              ),
      ),
    );

    Widget results() {
      final hits = [
        for (final cat in categories)
          for (final e in cat.entries)
            if (query.matchesAny([e.title, e.keywords, cat.label])) (cat, e),
      ];
      return AppPanel(
        key: const ValueKey('settings-results'),
        title: hits.isEmpty
            ? 'Nothing found'
            : '${hits.length} setting${hits.length == 1 ? '' : 's'} found',
        child: hits.isEmpty
            ? Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                child: Text(
                  'No setting matches “${_query.text.trim()}”. Try another '
                  'word, like password, backup or target.',
                  style: muted,
                ),
              )
            : Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (final (cat, e) in hits)
                      ListTile(
                        key: ValueKey('settings-result-${e.id}'),
                        leading: Icon(cat.icon, size: 20),
                        title: Text(e.title),
                        subtitle: Text(cat.label),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () => _goTo(cat.id, e.id),
                      ),
                  ],
                ),
              ),
      );
    }

    Widget sections(_Category cat) => Column(
      key: ValueKey('settings-${cat.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, e) in cat.entries.indexed) ...[
          FadeSlideIn(
            index: i,
            child: KeyedSubtree(key: _keyFor(e.id), child: e.child),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );

    // Under the header's name on phones: what's in the part.
    Widget about(_Category cat) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(cat.blurb, style: muted),
    );

    Widget heading(_Category cat) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  cat.label,
                  key: const ValueKey('settings-heading'),
                  style: theme.textTheme.titleLarge,
                ),
              ),
              // It was a page of the menu: its star still puts it there.
              if (cat.id == 'staff') ...[
                const SizedBox(width: 4),
                StarButton(
                  kind: FavouriteKind.page,
                  id: AppTab.staff.name,
                  what: 'Staff (it shows under Starred in the menu)',
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Text(cat.blurb, style: muted),
        ],
      ),
    );

    // Staff scrolls by itself (its list is dragged into order), so it takes
    // the whole part rather than a place in the list of settings.
    final staff = current.id == 'staff' && query.isEmpty
        ? StaffManagementScreen(
            readOnly: !ref.watch(canEditProvider),
            embedded: true,
          )
        : null;

    return LayoutBuilder(
      builder: (context, viewport) {
        final pad = clarityHPad(context);
        final side = viewport.maxWidth >= 900;
        final groups = [
          for (final g in _Group.values)
            (
              g,
              [
                for (final cat in categories)
                  if (cat.group == g) cat,
              ],
            ),
        ].where((g) => g.$2.isNotEmpty).toList();

        // Phones: the part's name and the way back are the page's header.
        final inHeader = !AppLayout.sidebar(context);
        _tellHeader(
          inHeader && !side && _phoneOpen && query.isEmpty
              ? current.label
              : null,
        );

        if (side) {
          final nav = ListView(
            padding: EdgeInsets.fromLTRB(pad, 18, 0, 28),
            children: [
              search,
              for (final (g, cats) in groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 18, 0, 6),
                  child: Text(g.label, style: microLabel(theme)),
                ),
                for (final cat in cats)
                  _CategoryTile(
                    cat: cat,
                    selected: cat.id == current.id && query.isEmpty,
                    onTap: () => _goTo(cat.id),
                  ),
              ],
            ],
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 232 + pad, child: nav),
              const SizedBox(width: 24),
              if (staff != null)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: 18, right: pad),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        heading(current),
                        Expanded(child: staff),
                      ],
                    ),
                  ),
                )
              else
                Expanded(
                  child: Scrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: ListView(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(0, 18, pad, 28),
                      children: [
                        Align(
                          alignment: Alignment.topLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 860),
                            child: query.isEmpty
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      heading(current),
                                      sections(current),
                                    ],
                                  )
                                : results(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        }

        // A phone or narrow window: a menu of the parts, then one part at
        // a time with a way back.
        final menu = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (g, cats) in groups) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 18, 0, 6),
                child: Text(g.label, style: microLabel(theme)),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border.all(color: c.borderSubtle),
                  borderRadius: BorderRadius.circular(Dt.rMd),
                ),
                child: Column(
                  children: [
                    for (final (i, cat) in cats.indexed) ...[
                      if (i > 0) Divider(height: 1, color: c.borderSubtle),
                      _MenuRow(cat: cat, onTap: () => _goTo(cat.id)),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
        final back = Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('settings-back'),
            onPressed: _closePart,
            icon: const Icon(Icons.arrow_back, size: 18),
            label: const TrText('All settings'),
          ),
        );
        return PopScope(
          // Behind another page, "back" is that one's.
          canPop: !(_phoneOpen && PageActivity.of(context)),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && PageActivity.read(context)) {
              _closePart();
            }
          },
          child: _phoneOpen && staff != null
              ? Padding(
                  padding: EdgeInsets.fromLTRB(pad, 14, pad, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (inHeader)
                        about(current)
                      else ...[
                        back,
                        const SizedBox(height: 4),
                        heading(current),
                      ],
                      Expanded(child: staff),
                    ],
                  ),
                )
              : Scrollbar(
                  controller: _scroll,
                  child: ListView(
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(pad, 14, pad, 28),
                    children: [
                      if (!_phoneOpen) ...[
                        search,
                        const SizedBox(height: 6),
                        if (query.isEmpty)
                          menu
                        else ...[
                          const SizedBox(height: 8),
                          results(),
                        ],
                      ] else ...[
                        if (inHeader)
                          about(current)
                        else ...[
                          back,
                          const SizedBox(height: 4),
                          heading(current),
                        ],
                        sections(current),
                      ],
                    ],
                  ),
                ),
        );
      },
    );
  }

  /// What couldn't be sent, or was replaced by the online data: the way to
  /// keep it or let it go.
  List<Widget> _keptChanges() {
    final sync = ref.read(cloudSyncProvider.notifier);
    return [
      if (sync.heldBack case final held when held.isNotEmpty) ...[
        const SizedBox(height: Dt.s12),
        Text(
          '${held.length == 1 ? '1 change' : '${held.length} changes'} '
          'made on this device couldn’t be sent: the online database '
          'refused ${held.length == 1 ? 'it' : 'them'} '
          '(${{for (final h in held) h.reason}.join(', ')}). Everything '
          'else was sent. Save a copy, try again once the cause is '
          'fixed, or discard ${held.length == 1 ? 'it' : 'them'}.',
          key: const ValueKey('held-back-note'),
        ),
        const SizedBox(height: Dt.s8),
        Wrap(
          spacing: Dt.s8,
          runSpacing: Dt.s8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('held-back-save'),
              onPressed: () => deliverFile(
                context,
                dialogTitle: 'Save the changes that weren’t sent',
                fileName:
                    'client_tracker_not_sent_'
                    '${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}'
                    '.json',
                extension: 'json',
                bytes: Uint8List.fromList(
                  utf8.encode(
                    const JsonEncoder.withIndent('  ')
                        .convert([for (final h in held) h.toJson()]),
                  ),
                ),
              ),
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const TrText('Save a copy'),
            ),
            OutlinedButton(
              key: const ValueKey('held-back-retry'),
              onPressed: () {
                sync.retryHeldBack();
                setState(() {});
              },
              child: const TrText('Try again'),
            ),
            TextButton(
              key: const ValueKey('held-back-discard'),
              onPressed: () {
                sync.discardHeldBack();
                setState(() {});
              },
              child: const TrText('Discard'),
            ),
          ],
        ),
      ],
      if (sync.recovery case final kept?) ...[
        const SizedBox(height: Dt.s12),
        Text(
          'Changes made on this device before '
          '${DateFormat('d MMM y, HH:mm').format(kept.at)} hadn’t been '
          'sent when the online data replaced them. They are kept '
          'here as a backup file: save it to look through, or restore '
          'it on its own if you need it.',
          key: const ValueKey('recovery-note'),
        ),
        const SizedBox(height: Dt.s8),
        Wrap(
          spacing: Dt.s8,
          runSpacing: Dt.s8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('recovery-save'),
              onPressed: () async {
                final saved = await deliverFile(
                  context,
                  dialogTitle: 'Save kept changes',
                  fileName:
                      'client_tracker_kept_changes_'
                      '${DateFormat('yyyyMMdd_HHmm').format(kept.at)}'
                      '.json',
                  extension: 'json',
                  bytes: Uint8List.fromList(utf8.encode(kept.json)),
                );
                if (saved && mounted) setState(() {});
              },
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const Text('Save kept changes'),
            ),
            TextButton(
              key: const ValueKey('recovery-discard'),
              onPressed: () {
                sync.discardRecovery();
                setState(() {});
              },
              child: const Text('Discard them'),
            ),
          ],
        ),
      ],
    ];
  }

  /// "5 Oct – 9 Oct 2026": short enough for a phone.
  String _weekLabel(Week w) =>
      '${DateFormat('d MMM').format(w.startDate)} – '
      '${DateFormat('d MMM y').format(w.endDate)}';

  Future<void> _changePassword() async {
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (_) => const _PasswordDialog(),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Admin password changed')));
    }
  }

  Future<void> _busyWrap(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportWeek() => _busyWrap(() async {
    final weekId =
        _exportWeekId ??
        (ref.read(historyProvider).isNotEmpty
            ? ref.read(historyProvider).first.week.id
            : null);
    if (weekId == null) return;
    final week = ref.read(weekRepositoryProvider).getWeek(weekId);
    if (week == null) return;

    final result = ref.read(exportServiceProvider).exportWeek(week);
    final defaultName =
        'weekly_clients_${DateFormat('yyyyMMdd').format(week.startDate)}.xlsx';
    final saved = await saveFileBytes(
      dialogTitle: 'Export week to Excel',
      defaultName: defaultName,
      extensions: ['xlsx'],
      bytes: result.bytes,
    );
    if (saved == null) return; // user cancelled
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Exported to $saved')));
    }
  });

  Future<void> _restore() => _busyWrap(() async {
    final bytes = await openFileBytes(
      dialogTitle: 'Restore from backup',
      extensions: ['json'],
    );
    if (bytes == null) return;
    await _restoreJson(utf8.decode(bytes));
  });

  /// Opens a backup file's [text] (asking for the backup password when it
  /// needs one). Null when cancelled or it can't be opened (said why).
  Future<String?> _openBackup(String text) async {
    final service = ref.read(backupServiceProvider);
    String? password;
    String? error;
    while (true) {
      if (BackupService.needsPassword(text)) {
        password = await askBackupPassword(context, error: error);
        if (password == null || !mounted) return null;
      }
      try {
        return await service.open(text, password: password);
      } on BackupCryptoException catch (e) {
        if (e.code == 'wrong_password' && mounted) {
          error = backupErrorMessage(e);
          continue;
        }
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(backupErrorMessage(e))));
        }
        return null;
      }
    }
  }

  /// Restores an automatic backup ([read] gets it), busy like the other
  /// backup buttons so two restores can't overlap.
  Future<void> _restoreAuto(Future<String?> Function() read, {String? from}) =>
      _busyWrap(() async {
        final json = await read();
        if (!mounted) return;
        if (json == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('That backup couldn’t be read.')),
          );
          return;
        }
        await _restoreJson(json, from: from);
      });

  /// Confirms, then replaces all data with the backup in [text].
  Future<void> _restoreJson(String text, {String? from}) async {
    if (!mounted) return;
    final json = await _openBackup(text);
    if (json == null || !mounted) return;

    // Double-confirm: restore replaces everything.
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialog(
        title: const Text('Replace all data?'),
        content: Text(
          '${from == null ? '' : 'Restore the backup from $from?\n\n'}'
          'Restoring will overwrite ALL current staff, weeks and counts '
          'with the backup contents. A safety copy of the current data '
          'is saved first.',
        ),
        actions: [
          DismissButton(
            'Cancel',
            onPressed: () => Navigator.pop(dialogContext, false),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // The web has no folder for the safety copy: download it first, and
    // restore only once it's saved.
    if (kIsWeb) {
      final stamp = DateTime.now().toIso8601String().substring(0, 16);
      final copy = await ref.read(backupServiceProvider).currentSealed();
      if (!mounted) return;
      final saved = await deliverFile(
        context,
        dialogTitle: 'Save a safety copy first',
        fileName: 'before_restore_${stamp.replaceAll(':', '-')}.json',
        extension: 'json',
        bytes: Uint8List.fromList(utf8.encode(copy)),
      );
      if (!saved || !mounted) return;
    }

    await ref.read(backupServiceProvider).restoreJson(json);
    ref.read(backupPasswordVersionProvider.notifier).bump();
    ref.read(dataVersionProvider.notifier).bump();
    // The restored database has different week ids — clear the selection
    // so the dashboard/tracker fall back to the newest week instead of
    // pointing at an id that may no longer exist.
    ref.read(currentWeekIdProvider.notifier).set(null);

    // A full backup also carries what lives only online: put back whatever
    // is missing there (nothing online is overwritten or deleted).
    var message = 'Data restored.';
    final online = onlinePartOf(json);
    if (online != null &&
        ref.read(accountsEnabledProvider) &&
        ref.read(isAdminProvider)) {
      try {
        final counts = await ref
            .read(cloudSyncProvider.notifier)
            .restoreOnline(online);
        final back = counts.values.whereType<num>().fold<num>(
          0,
          (a, b) => a + b,
        );
        message = back == 0
            ? 'Data restored. Tasks, reports and departments online were '
                  'already complete.'
            : 'Data restored, and $back missing online records (daily '
                  'reports, comments, departments) put back.';
        ref.read(reportsChangedProvider.notifier).bump();
      } catch (e) {
        message =
            'Data restored on this device. The daily reports in the backup '
            'couldn’t be put back online (${describeAccountError(e)}). '
            'Try Restore again when online.';
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

/// The online database: status, waiting changes, sync now, and the way out
/// when something can't be sent.
class _OnlineSyncSection extends ConsumerWidget {
  const _OnlineSyncSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(cloudSyncProvider);
    if (s.phase == SyncPhase.off) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final sync = ref.read(cloudSyncProvider.notifier);
    final (icon, color, label, tip) = describeSync(s, theme);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    return _Section(
      title: 'Online sync',
      icon: Icons.cloud_outlined,
      description:
          'Numbers are saved on this device and sent to the online database '
          'within seconds, so every device — and your boss — sees them live. '
          'Without a connection everything keeps working and catches up '
          'later.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color ?? Dt.textMuted(theme)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(tip, style: muted),
          if (!s.adminLinked && !ref.watch(accountsEnabledProvider)) ...[
            const SizedBox(height: 4),
            Text(
              'This device isn’t signed in online yet — sign out and in '
              'again as admin to send changes.',
              style: muted,
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: Dt.s8,
            runSpacing: Dt.s8,
            children: [
              OutlinedButton.icon(
                onPressed: sync.syncNow,
                icon: const Icon(Icons.sync, size: 16),
                label: const Text('Sync now'),
              ),
              if (s.adminLinked && !ref.watch(accountsEnabledProvider))
                OutlinedButton.icon(
                  key: const ValueKey('create-recovery'),
                  onPressed: () => _createRecoveryCode(context, ref),
                  icon: const Icon(Icons.key_outlined, size: 16),
                  label: const TrText('Recovery code'),
                ),
              if (s.phase == SyncPhase.error || s.pending > 0)
                TextButton(
                  onPressed: () async {
                    final ok = await showAppDialog<bool>(
                      context: context,
                      builder: (context) => AppDialog(
                        title: const Text('Download a fresh copy?'),
                        content: Text(
                          s.pending == 0
                              ? 'This device’s data is replaced with the '
                                    'online data.'
                              : 'The online data is used instead of the '
                                    '${s.pending} change(s) on this device '
                                    'that haven’t been sent. They are kept '
                                    'as a copy you can save from Backup & '
                                    'restore.',
                        ),
                        actions: [
                          DismissButton(
                            'Cancel',
                            onPressed: () => Navigator.pop(context, false),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const TrText('Download'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    final done = await sync.resetFromCloud();
                    if (!done && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Nothing changed: no connection, or there is no '
                            'online data yet. This device’s changes are '
                            'still waiting to be sent.',
                          ),
                        ),
                      );
                    }
                  },
                  child: const Text('Download fresh copy'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Makes a recovery code for a forgotten admin password and shows it once.
Future<void> _createRecoveryCode(BuildContext context, WidgetRef ref) async {
  final sync = ref.read(cloudSyncProvider.notifier);
  final had = await sync.hasRecoveryCode();
  if (!context.mounted) return;
  final go = await showAppDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      title: const TrText('Recovery code'),
      content: SizedBox(
        width: 420,
        child: Text(
          'If the admin password is ever forgotten, a recovery code lets you '
          'set a new one from the sign-in screen ("Forgot password?").\n\n'
          'The code is shown once. Write it down or keep it somewhere safe '
          'and private — anyone with it can set the admin password. Each '
          'code works once.'
          '${had == true ? '\n\nA code already exists: making a new one '
                    'replaces it.' : ''}',
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context, false)),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(had == true ? 'Make a new code' : 'Make a code'),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final code = await sync.createRecoveryCode();
  if (!context.mounted) return;
  if (code == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Couldn’t make a code — check the connection, or sign in again.',
        ),
      ),
    );
    return;
  }
  await showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AppDialog(
      title: const Text('Your recovery code'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(
              code,
              key: const ValueKey('recovery-code'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontFamily: 'monospace',
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Write it down now. It won’t be shown again.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: code)),
          icon: const Icon(Icons.copy, size: 16),
          label: const TrText('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('I’ve saved it'),
        ),
      ],
    ),
  );
}

/// Daily automatic backups: where they go, the latest ones, and Restore.
class _AutoBackupSection extends ConsumerWidget {
  const _AutoBackupSection({required this.onRestore});

  /// Null while another backup action runs.
  final Future<void> Function(Future<String?> Function() read, {String? from})?
  onRestore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(autoBackupProvider);
    final controller = ref.read(autoBackupProvider.notifier);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: Dt.textMuted(theme),
      height: 1.45,
    );
    final browser = state.location == 'this browser';
    String when(DateTime t) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final day = DateTime(t.year, t.month, t.day);
      final time = DateFormat('HH:mm').format(t);
      if (day == today) return 'Today, $time';
      if (day == today.subtract(const Duration(days: 1))) {
        return 'Yesterday, $time';
      }
      return DateFormat('EEE d MMM y, HH:mm').format(t);
    }

    return _Section(
      title: 'Automatic backups',
      icon: Icons.schedule,
      description: browser
          ? 'A browser can’t save files on its own: use Back up data to '
                'download a copy.'
          : state.enabled
          ? 'A backup is saved automatically every day the app is used, '
                'keeping the last ${state.keep} days.'
          : 'Not available on this device. Use Back up data to save a '
                'copy.',
      child: !state.loaded
          ? const SizedBox(height: 20)
          : !state.enabled && state.entries.isEmpty
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!browser) ...[
                  Text('Saved to', style: microLabel(theme)),
                  const SizedBox(height: 2),
                  SelectableText(
                    state.location,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                ],
                Wrap(
                  spacing: Dt.s8,
                  runSpacing: Dt.s8,
                  children: [
                    if (state.enabled)
                      OutlinedButton.icon(
                        onPressed: () async {
                          final ok = await controller.backupNow();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? 'Backup saved'
                                    : 'Couldn’t save the backup here',
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Back up now'),
                      ),
                    if (state.canChooseFolder)
                      OutlinedButton.icon(
                        onPressed: () async {
                          final ok = await controller.chooseFolder();
                          if (ok != false || !context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Couldn’t save a backup in that folder. '
                                'Choose another one.',
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.folder_open_outlined, size: 16),
                        label: const Text('Change folder'),
                      ),
                    if (state.customFolder)
                      TextButton(
                        onPressed: controller.useDefaultFolder,
                        child: const Text('Use default folder'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (state.entries.isEmpty)
                  Text('No automatic backups yet.', style: muted)
                else ...[
                  Text('Latest', style: microLabel(theme)),
                  for (final e in state.entries.take(7))
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          Icon(
                            Icons.description_outlined,
                            size: 15,
                            color: Dt.textMuted(theme),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              when(e.savedAt),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          Text('${(e.bytes / 1024).ceil()} KB', style: muted),
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: onRestore == null
                                ? null
                                : () => onRestore!(
                                    () => controller.read(e.id),
                                    from: when(e.savedAt),
                                  ),
                            child: const Text('Restore'),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

/// The headings Settings' parts sit under.
enum _Group {
  personal('Personal'),
  organisation('Organisation'),
  help('Help');

  const _Group(this.label);
  final String label;
}

/// One part of Settings, e.g. People or Data.
class _Category {
  const _Category(
    this.id,
    this.label,
    this.icon,
    this.blurb,
    this.group,
    this.entries,
  );
  final String id;
  final String label;
  final IconData icon;

  /// What's in it, in a line.
  final String blurb;
  final _Group group;
  final List<_Entry> entries;
}

/// One section in a part of Settings, findable by search.
class _Entry {
  const _Entry(this.id, this.title, this.keywords, this.child);
  final String id;
  final String title;

  /// Other words someone might search for it by.
  final String keywords;
  final Widget child;
}

/// A part of Settings in the phone menu: icon, name and what's in it.
class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.cat, required this.onTap});

  final _Category cat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final theme = Theme.of(context);
    return InkWell(
      key: ValueKey('settings-cat-${cat.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(cat.icon, size: 20, color: c.textSecondary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cat.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    cat.blurb,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 20, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.cat,
    required this.selected,
    required this.onTap,
  });

  final _Category cat;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.clarity;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: AnimatedHighlight(
        on: selected,
        color: c.selectedBg,
        radius: Dt.rSm,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(Dt.rSm),
          child: InkWell(
            key: ValueKey('settings-cat-${cat.id}'),
            borderRadius: BorderRadius.circular(Dt.rSm),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    cat.icon,
                    size: 18,
                    color: selected ? c.text : c.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    cat.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? c.text : c.textSecondary,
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

/// Your account: who you're signed in as, your staff record, password and
/// where you're signed in.
class _YouSection extends ConsumerWidget {
  const _YouSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final me = ref.watch(linkedStaffProvider);
    if (user == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final c = context.clarity;
    return AppPanel(
      key: const ValueKey('you-section'),
      title: 'Your account',
      icon: Icons.person_outline,
      subtitle: 'Signed in as ${user.username} · ${user.role.label}',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PersonFace(user.fullName, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(user.fullName, style: theme.textTheme.titleSmall),
                      Text(
                        me == null
                            ? 'Not linked to a staff member'
                            : 'Staff record: ${me.name}'
                                  '${me.active ? '' : ' (inactive)'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (me != null)
                  FilledButton.tonalIcon(
                    key: const ValueKey('you-open-record'),
                    onPressed: () => showStaffProfile(context, me.id),
                    icon: const Icon(Icons.badge_outlined, size: 16),
                    label: const Text('Your record'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => showChangeOwnPassword(context),
                  icon: const Icon(Icons.key_outlined, size: 16),
                  label: const TrText('Change password'),
                ),
                OutlinedButton.icon(
                  onPressed: () => showSessions(context),
                  icon: const Icon(Icons.devices_outlined, size: 16),
                  label: const TrText('Your sessions'),
                ),
                OutlinedButton.icon(
                  onPressed: () => ref.read(sessionProvider.notifier).signOut(),
                  icon: const Icon(Icons.logout, size: 16),
                  label: const TrText('Sign out'),
                ),
              ],
            ),
            const AppLockSwitch(),
          ],
        ),
      ),
    );
  }
}

/// One settings section: a panel with a short explanation and its control.
class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.description,
    this.child,
  });

  final String title;
  final IconData icon;
  final String description;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // Clarity: the description sits under the title, in the card head.
    return AppPanel(
      title: title,
      icon: icon,
      subtitle: description,
      child: child == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
              child: child!,
            ),
    );
  }
}

/// Changes the admin password. Asks for the current one first, so an
/// unattended signed-in screen can't be used to lock the owner out.
class _PasswordDialog extends ConsumerStatefulWidget {
  const _PasswordDialog();

  @override
  ConsumerState<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends ConsumerState<_PasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final auth = ref.read(authRepositoryProvider);
    const min = AuthRepository.minPasswordLength;
    String? error;
    if (!auth.verifyAdmin(_current.text)) {
      error = 'Current admin password is wrong.';
    } else if (_next.text.length < min) {
      error = 'Use at least $min characters.';
    } else if (_next.text != _confirm.text) {
      error = 'The passwords don’t match.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    // Same password online, so other devices keep working with it: when
    // this device is signed in online, the online change must work first.
    setState(() {
      _busy = true;
      _error = null;
    });
    final sync = ref.read(cloudSyncProvider);
    final online = sync.adminLinked;
    // Signed in only on this device while the password lives online too:
    // a local-only change would be undone at the next online sign-in.
    if (!online && sync.phase != SyncPhase.off && sync.claimed != false) {
      setState(() {
        _busy = false;
        _error =
            'This device isn’t signed in online, so the password can’t '
            'change everywhere. Connect, sign in again, then change it.';
      });
      return;
    }
    if (online &&
        !await ref
            .read(cloudSyncProvider.notifier)
            .changePassword(_next.text)) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'The online password couldn’t be changed (no connection?). '
            'Nothing was changed; try again.';
      });
      return;
    }
    auth.setAdminPassword(_next.text);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: const Text('Change admin password'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _current,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Current admin password',
              ),
            ),
            const SizedBox(height: Dt.s12),
            TextField(
              controller: _next,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'New password'),
            ),
            const SizedBox(height: Dt.s12),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Confirm new password',
                errorText: _error,
                errorMaxLines: 2,
              ),
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
      actions: [
        DismissButton('Cancel', onPressed: () => Navigator.pop(context, false)),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const TrText('Save'),
        ),
      ],
    );
  }
}

/// Settings › Profiles: the admin gives Admin team, Director and Team a
/// password, or leaves them open (anyone can choose them at launch).
class _ProfilesSection extends ConsumerStatefulWidget {
  const _ProfilesSection();

  @override
  ConsumerState<_ProfilesSection> createState() => _ProfilesSectionState();
}

class _ProfilesSectionState extends ConsumerState<_ProfilesSection> {
  UserRole? _saving;

  /// Saves online first (so every device gets it), then on this device.
  Future<void> _save(UserRole role, String password) async {
    final messenger = ScaffoldMessenger.of(context);
    final sync = ref.read(cloudSyncProvider.notifier);
    setState(() => _saving = role);
    final online =
        !sync.enabled || await sync.setProfilePassword(role, password);
    if (!mounted) return;
    setState(() => _saving = null);
    if (!online) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Couldn’t save it online, so nothing was changed. Check the '
            'internet connection (and that the admin is signed in online), '
            'then try again.',
          ),
          duration: Duration(seconds: 6),
        ),
      );
      return;
    }
    ref.read(authRepositoryProvider).setProfilePassword(role, password);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          password.isEmpty
              ? '${role.label} is open — no password needed'
              : '${role.label} password set',
        ),
      ),
    );
  }

  Future<void> _setPassword(UserRole role) async {
    final password = await showAppDialog<String>(
      context: context,
      builder: (_) => _ProfilePasswordDialog(role: role),
    );
    if (password != null && mounted) await _save(role, password);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = Dt.textMuted(theme);
    final auth = ref.read(authRepositoryProvider);
    return _Section(
      title: 'Profiles',
      icon: Icons.switch_account_outlined,
      description:
          'Everyone picks a profile when the app opens. Admin team enters '
          'and edits everything except revenue; Director views everything; '
          'Team views everything except revenue. Give a profile a password, '
          'or leave it open.',
      child: Column(
        children: [
          for (final role in UserRole.others) ...[
            if (role != UserRole.others.first)
              Divider(height: 1, color: theme.colorScheme.outline),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(
                    auth.isLocked(role)
                        ? Icons.lock_outline
                        : Icons.lock_open_outlined,
                    size: 18,
                    color: muted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(role.label, style: theme.textTheme.titleSmall),
                        Text(
                          auth.isLocked(role)
                              ? 'Password set'
                              : 'Open — no password',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_saving == role)
                    const LogoLoading(size: 18)
                  else
                    // Large text: one button under the other.
                    Flexible(
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 4,
                        children: [
                          if (auth.isLocked(role))
                            TextButton(
                              key: ValueKey('profile-open-${role.name}'),
                              onPressed: _saving != null
                                  ? null
                                  : () => _save(role, ''),
                              child: const Text('Make open'),
                            ),
                          OutlinedButton(
                            key: ValueKey('profile-set-${role.name}'),
                            onPressed: _saving != null
                                ? null
                                : () => _setPassword(role),
                            child: Text(
                              auth.isLocked(role) ? 'Change' : 'Set password',
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A new password for one profile, typed twice. Returns it.
class _ProfilePasswordDialog extends StatefulWidget {
  const _ProfilePasswordDialog({required this.role});
  final UserRole role;

  @override
  State<_ProfilePasswordDialog> createState() => _ProfilePasswordDialogState();
}

class _ProfilePasswordDialogState extends State<_ProfilePasswordDialog> {
  final _first = TextEditingController();
  final _second = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  void _submit() {
    final p = _first.text;
    if (p.length < AuthRepository.minPasswordLength) {
      setState(
        () => _error =
            'Use at least ${AuthRepository.minPasswordLength} characters.',
      );
      return;
    }
    if (p != _second.text) {
      setState(() => _error = 'The two passwords don’t match.');
      return;
    }
    Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: Text('${widget.role.label} password'),
    content: SizedBox(
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('profile-new-password'),
            controller: _first,
            autofocus: true,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'New password'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('profile-new-password-again'),
            controller: _second,
            obscureText: true,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Type it again',
              errorText: _error,
            ),
          ),
        ],
      ),
    ),
    actions: [
      DismissButton('Cancel', onPressed: () => Navigator.of(context).pop()),
      FilledButton(
        key: const ValueKey('profile-save-password'),
        onPressed: _submit,
        child: const TrText('Save'),
      ),
    ],
  );
}
