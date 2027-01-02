import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/search_text.dart';
import '../../state/app_state.dart';
import '../../state/mobile_navigation.dart' show availableAppTabsProvider;
import 'help_section.dart' show howToKeywords;

/// Who has a setting (and, without accounts, that it's for them alone).
enum SettingFor {
  everyone,

  /// Signed in with an account of their own.
  account,
  staff,
  admin,
  adminOnline,
  adminHere,
}

/// Where a setting is, what it's called and the other words someone might
/// look for it by: for the search in Settings, and the one for everything.
class SettingPlace {
  const SettingPlace(
    this.part,
    this.partName,
    this.who,
    this.title,
    this.words,
  );

  /// The part of Settings it's in, and that part's name.
  final String part;
  final String partName;
  final SettingFor who;
  final String title;
  final String? words;

  String get keywords => words ?? howToKeywords;
}

const _all = SettingFor.everyone;
const _account = SettingFor.account;
const _admin = SettingFor.admin;
const _online = SettingFor.adminOnline;
const _here = SettingFor.adminHere;

/// Every setting, by its id.
const settingPlaces = <String, SettingPlace>{
  'profile': SettingPlace(
    'you',
    'Your account',
    _account,
    'Your profile',
    'profile photo picture phone email job title welcome checklist tour',
  ),
  'account': SettingPlace(
    'you',
    'Your account',
    _account,
    'Your account',
    'change password sessions devices sign out record profile me lock '
        'fingerprint face pin windows hello',
  ),
  'authenticator': SettingPlace(
    'you',
    'Your account',
    _online,
    'Two-step sign-in',
    'two step two-step 2fa code codes google microsoft authenticator app '
        'security sign in spare',
  ),
  'notifications': SettingPlace(
    'you',
    'Your account',
    _account,
    'Notifications',
    'notify notifications alerts bell sound mention comment reminder to-do',
  ),
  'theme': SettingPlace(
    'appearance',
    'Appearance',
    _all,
    'Theme and text size',
    'dark light mode colour font bigger smaller zoom read compact '
        'comfortable density row height more on screen menu sidebar recent '
        'recently opened lighter slow fast speed motion animation memory ram',
  ),
  'language': SettingPlace(
    'appearance',
    'Appearance',
    _all,
    'Language',
    'swahili kiswahili english lugha translate words',
  ),
  'bottom-bar': SettingPlace(
    'appearance',
    'Appearance',
    _all,
    'Bottom bar',
    'mobile tablet phone navigation pages menu order more',
  ),
  'cards': SettingPlace(
    'appearance',
    'Appearance',
    _all,
    'Card layout',
    'home overview applications drag reorder move reset cards',
  ),
  'staff': SettingPlace(
    'staff',
    'Staff',
    SettingFor.staff,
    'Staff',
    'staff team names tracker add rename remove inactive order record '
        'people',
  ),
  'users': SettingPlace(
    'people',
    'People',
    _online,
    'Users',
    'accounts people staff password sign in reset role pages access switch '
        'off delete new add',
  ),
  'sign-in-rules': SettingPlace(
    'people',
    'People',
    _online,
    'Rules for signing in',
    'two step two-step 2fa code authenticator devices new device approve let '
        'in hours outside office oldest version alert security lock reset',
  ),
  'departments': SettingPlace(
    'people',
    'People',
    _online,
    'Departments',
    'teams heads department members daily reports counts people',
  ),
  'security': SettingPlace(
    'people',
    'People',
    _online,
    'Security',
    'security safe sign-ins wrong password locked new device temporary '
        'unused accounts admins',
  ),
  'table-access': SettingPlace(
    'people',
    'People',
    _online,
    'Tables staff can use',
    'airtable tables access permission share staff people view edit manage '
        'who',
  ),
  'profiles': SettingPlace(
    'people',
    'People',
    _here,
    'Profiles',
    'admin team director password open lock',
  ),
  'admin-password': SettingPlace(
    'people',
    'People',
    _here,
    'Admin password',
    'admin password change key',
  ),
  'business': SettingPlace(
    'business',
    'Business',
    _admin,
    'Targets and money',
    'daily target clients per day currency ksh usd payment purposes revenue '
        'fees',
  ),
  'receipts': SettingPlace(
    'business',
    'Business',
    _online,
    'Receipts',
    'receipt business name address phone email website logo tax pin kra '
        'footer paper a4 a5',
  ),
  'airtable': SettingPlace(
    'connections',
    'Connections',
    _online,
    'Airtable',
    'applications tracker sync api calls read',
  ),
  'google-drive': SettingPlace(
    'connections',
    'Connections',
    _online,
    'Google Drive',
    'google drive files folders clients documents upload connect',
  ),
  'ai-summary': SettingPlace(
    'connections',
    'Connections',
    _online,
    'AI daily summary',
    'gemini key model report schedule access ai',
  ),
  'news-ai': SettingPlace(
    'connections',
    'Connections',
    _online,
    'News AI',
    'news research gemini openrouter perplexity key model ai',
  ),
  'backup': SettingPlace(
    'data',
    'Data',
    _admin,
    'Back up and restore',
    'backup restore json file copy save download recover',
  ),
  'auto-backup': SettingPlace(
    'data',
    'Data',
    _admin,
    'Automatic backups',
    'daily schedule folder automatic restore',
  ),
  'online-backup': SettingPlace(
    'data',
    'Data',
    _online,
    'Nightly online backup',
    'backup online cloud night server copy database restore failed',
  ),
  'chat-storage': SettingPlace(
    'data',
    'Data',
    _online,
    'Room for chat files',
    'inbox chat storage space full photos voice messages clear old files',
  ),
  'backup-password': SettingPlace(
    'data',
    'Data',
    _admin,
    'Backup password',
    'encryption encrypt password lock backup',
  ),
  'sync': SettingPlace(
    'data',
    'Data',
    _online,
    'Online sync',
    'cloud internet send download fresh copy recovery code offline',
  ),
  'excel': SettingPlace(
    'data',
    'Data',
    _admin,
    'Excel import and export',
    'xlsx spreadsheet import export week old weekly',
  ),
  'history': SettingPlace(
    'data',
    'Data',
    _admin,
    'Change history',
    'audit changes numbers log edits who changed',
  ),
  'updates': SettingPlace(
    'updates',
    'Updates',
    _all,
    'Updates and what’s new',
    'version update updates check for updates what’s new whats new release '
        'history developer made by credit',
  ),
  'how-tos': SettingPlace('help', 'Help', _all, 'How-tos', null),
  'about': SettingPlace(
    'help',
    'Help',
    _all,
    'About',
    'version shortcuts keyboard activity log problems errors',
  ),
  'diagnostics': SettingPlace(
    'help',
    'Help',
    _all,
    'Diagnostic log',
    'diagnostics log events errors copy server jobs support',
  ),
  'design': SettingPlace(
    'help',
    'Help',
    _admin,
    'Design system',
    'gallery colours fonts buttons parts look',
  ),
};

/// The settings [search] finds, for this person: those it finds by name
/// first. Each is opened with `settingsCategoryRequestProvider`, by
/// "part/id".
List<(String, SettingPlace)> findSettings(WidgetRef ref, TextSearch search) {
  if (search.isEmpty) return const [];
  final accounts = ref.watch(accountsEnabledProvider);
  final admin = ref.watch(isAdminProvider);
  final signedIn = ref.watch(currentUserProvider.select((u) => u != null));
  final staff = ref.watch(availableAppTabsProvider).contains(AppTab.staff);
  bool theirs(SettingFor who) => switch (who) {
    SettingFor.everyone => !accounts || signedIn,
    SettingFor.account => signedIn,
    SettingFor.staff => staff,
    SettingFor.admin => admin,
    SettingFor.adminOnline => admin && accounts,
    SettingFor.adminHere => admin && !accounts,
  };
  final found = [
    for (final MapEntry(key: id, value: place) in settingPlaces.entries)
      if (theirs(place.who) && search.matchesAny([place.title, place.keywords]))
        ('${place.part}/$id', place),
  ];
  return [
    for (final f in found)
      if (search.matches(f.$2.title)) f,
    for (final f in found)
      if (!search.matches(f.$2.title)) f,
  ];
}
