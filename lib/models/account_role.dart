import 'action_rights.dart';
import 'daily_report.dart';
import 'user_role.dart';

/// A role the admin names and gives out (Settings › Users › Roles): an
/// access level the server enforces ([base]), with the report access,
/// pages and Overview cards that go with it. Giving someone a role gives
/// them all of these; changing the role changes everyone who has it.
class AccountRole {
  const AccountRole({
    required this.id,
    required this.name,
    required this.base,
    this.reportAccess = ReportAccess.employee,
    this.pages,
    this.cards = const {},
    this.members = 0,
    this.blocked = const {},
  });

  final int id;
  final String name;

  /// Admin, admin team, director or team: what this role may do.
  final UserRole base;
  final ReportAccess reportAccess;

  /// The pages (AppTab names) it opens; null means every page [base] allows.
  final Set<String>? pages;

  /// Overview cards it gives ('department').
  final Set<String> cards;

  /// The actions ([ActionRight] codes) it takes away; always none for an
  /// admin role.
  final Set<String> blocked;

  /// How many accounts have it.
  final int members;

  /// Longest name the server takes.
  static const maxName = 40;

  factory AccountRole.fromJson(Map<String, Object?> json) => AccountRole(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    base: UserRole.fromServerName(json['base_role'] as String),
    reportAccess: ReportAccess.fromCode(json['report_access'] as String?),
    // An empty list is a real choice (no pages), not "every page".
    pages: switch (json['pages']) {
      final List<dynamic> list => {for (final p in list) '$p'},
      _ => null,
    },
    cards: {for (final c in (json['cards'] as List? ?? const [])) '$c'},
    members: (json['members'] as num?)?.toInt() ?? 0,
    blocked: ActionRight.parse(json['blocked']),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'base_role': base.serverName,
    'report_access': reportAccess.code,
    'pages': pages?.toList(),
    'cards': cards.toList(),
    'members': members,
    'blocked': blocked.toList()..sort(),
  };

  /// Whether an account with these settings has exactly this role's.
  bool matches({
    required UserRole role,
    required ReportAccess access,
    required Set<String>? pages,
    required Set<String> cards,
    Set<String> blocked = const {},
  }) =>
      role == base &&
      access == reportAccess &&
      _same(pages, this.pages) &&
      _same(cards, this.cards) &&
      _same(role == UserRole.admin ? const {} : blocked, this.blocked);

  static bool _same(Set<String>? a, Set<String>? b) =>
      (a == null && b == null) ||
      (a != null && b != null && a.length == b.length && a.containsAll(b));
}
