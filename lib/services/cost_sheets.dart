import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_state.dart' show currentUserProvider;
import '../state/cloud_sync.dart';
import 'cloud/cloud_api.dart';
import 'exchange_rates.dart' show Money;
import 'students_service.dart';

/// What a cost is for, in the order they're shown.
enum CostGroup {
  ours('Our services'),
  school('School'),
  visa('Visa and medical'),
  living('Travel and living'),
  other('Other costs');

  const CostGroup(this.label);
  final String label;

  static CostGroup of(Object? name) =>
      values.where((g) => g.name == name).firstOrNull ?? other;
}

/// One cost: what, who it's paid to, and how much.
@immutable
class CostLine {
  const CostLine({
    required this.name,
    this.to = '',
    this.group = CostGroup.other,
    required this.amount,
    this.money = Money.kes,
    this.on = true,
    this.tuition = false,
  });

  final String name;
  final String to;
  final CostGroup group;
  final double amount;
  final Money money;

  /// Counted. Off: it's there to be put on for a client who needs it.
  final bool on;

  /// The tuition of one semester: what the bank's figures go by.
  final bool tuition;

  /// In whole shillings, with [rate] shillings to one of the course's
  /// currency.
  int shillings(double rate) =>
      (money == Money.kes ? amount : amount * rate).round();

  CostLine copyWith({
    String? name,
    String? to,
    CostGroup? group,
    double? amount,
    Money? money,
    bool? on,
    bool? tuition,
  }) => CostLine(
    name: name ?? this.name,
    to: to ?? this.to,
    group: group ?? this.group,
    amount: amount ?? this.amount,
    money: money ?? this.money,
    on: on ?? this.on,
    tuition: tuition ?? this.tuition,
  );

  static CostLine? fromJson(Object? j) => j is Map && j['a'] is num
      ? CostLine(
          name: '${j['n'] ?? ''}',
          to: '${j['to'] ?? ''}',
          group: CostGroup.of(j['g']),
          amount: (j['a'] as num).toDouble(),
          money: Money.of(j['c'] as String?) ?? Money.kes,
          on: j['off'] != true,
          tuition: j['t'] == true,
        )
      : null;

  Map<String, Object?> toJson() => {
    'n': name,
    if (to.isNotEmpty) 'to': to,
    'g': group.name,
    'a': amount,
    'c': money.code,
    if (!on) 'off': true,
    if (tuition) 't': true,
  };

  @override
  bool operator ==(Object other) =>
      other is CostLine &&
      other.name == name &&
      other.to == to &&
      other.group == group &&
      other.amount == amount &&
      other.money == money &&
      other.on == on &&
      other.tuition == tuition;

  @override
  int get hashCode => Object.hash(name, to, group, amount, money, on, tuition);
}

/// What's kept with the costs besides the lines: the rate agreed with the
/// client, how long the course is, and the bank's figures typed in.
@immutable
class CostExtra {
  const CostExtra({
    this.rate,
    this.years = 1,
    this.bankToo = false,
    this.typed = const {},
  });

  static const none = CostExtra();

  /// Null: the office's, or the day's.
  final double? rate;
  final double years;

  /// The client's copy shows what the bank needs as well.
  final bool bankToo;
  final Map<String, double> typed;

  static CostExtra fromJson(Object? j) {
    if (j is! Map) return none;
    double? number(Object? n) => n is num && n > 0 ? n.toDouble() : null;
    // (Only lengths that can be chosen.)
    final years = number(j['years']) ?? 1;
    return CostExtra(
      rate: number(j['rate']),
      years: years <= 6 && years * 2 == (years * 2).roundToDouble() ? years : 1,
      bankToo: j['show'] == true,
      typed: {
        for (final e
            in (j['bank'] is Map ? j['bank'] as Map : const {}).entries)
          if (e.value is num) '${e.key}': (e.value as num).toDouble(),
      },
    );
  }

  Map<String, Object?> toJson() => {
    'rate': ?rate,
    if (years != 1) 'years': years,
    if (bankToo) 'show': true,
    if (typed.isNotEmpty) 'bank': typed,
  };

  /// What a course keeps for everyone: its length, not one client's rate.
  CostExtra get forOffice => CostExtra(years: years);

  @override
  bool operator ==(Object other) =>
      other is CostExtra &&
      other.rate == rate &&
      other.years == years &&
      other.bankToo == bankToo &&
      mapEquals(other.typed, typed);

  @override
  int get hashCode => Object.hash(rate, years, bankToo, typed.length);
}

/// A course and its costs; or one worked out for a client.
@immutable
class CostSheet {
  const CostSheet({
    this.id,
    this.name = '',
    this.place = '',
    this.client = '',
    this.money = Money.aud,
    this.lines = const [],
    this.office = false,
    this.mayEdit = false,
    this.extra = CostExtra.none,
  });

  final CostExtra extra;

  /// Null: not kept online yet.
  final int? id;
  final String name;

  /// The college and the city.
  final String place;
  final String client;

  /// What the course is paid in.
  final Money money;
  final List<CostLine> lines;

  /// Everyone's; else its maker's.
  final bool office;
  final bool mayEdit;

  CostSheet copyWith({
    String? name,
    String? place,
    String? client,
    Money? money,
    List<CostLine>? lines,
  }) => CostSheet(
    id: id,
    name: name ?? this.name,
    place: place ?? this.place,
    client: client ?? this.client,
    money: money ?? this.money,
    lines: lines ?? this.lines,
    office: office,
    mayEdit: mayEdit,
    extra: extra,
  );

  CostSheet withExtra(CostExtra extra) => CostSheet(
    id: id,
    name: name,
    place: place,
    client: client,
    money: money,
    lines: lines,
    office: office,
    mayEdit: mayEdit,
    extra: extra,
  );

  /// What the ones that are on come to, in shillings.
  int total(double rate) => [
    for (final l in lines)
      if (l.on) l.shillings(rate),
  ].fold(0, (a, b) => a + b);

  /// The tuition of a semester, on or not.
  CostLine? get tuition => lines.where((l) => l.tuition).firstOrNull;

  static CostSheet? fromJson(Object? j) => j is Map && j['id'] is num
      ? CostSheet(
          id: (j['id'] as num).toInt(),
          name: '${j['name'] ?? ''}',
          place: '${j['place'] ?? ''}',
          client: '${j['client'] ?? ''}',
          money: Money.of(j['money'] as String?) ?? Money.aud,
          lines: [
            for (final l in j['lines'] is List ? j['lines'] as List : const [])
              ?CostLine.fromJson(l),
          ],
          office: j['office'] == true,
          mayEdit: j['may_edit'] == true,
          extra: CostExtra.fromJson(j['extra']),
        )
      : null;
}

/// The office's own figures: its exchange rates, and what a bank statement
/// has to cover, in Australian dollars.
@immutable
class CostFigures {
  const CostFigures({
    this.rates = const {},
    this.living = 0,
    this.travel = 0,
    this.cover = 0,
  });

  /// Shillings to one of each.
  final Map<Money, double> rates;

  /// A year's living, a return ticket, and a year's health cover.
  final double living;
  final double travel;
  final double cover;

  static double _number(Object? part, String name) =>
      part is Map && part[name] is num ? (part[name] as num).toDouble() : 0;

  static CostFigures fromJson(Object? j) {
    final rates = j is Map ? j['rates'] : null;
    final bank = j is Map ? j['bank'] : null;
    return CostFigures(
      rates: {
        for (final m in Money.values)
          if (_number(rates, m.code) > 0) m: _number(rates, m.code),
      },
      living: _number(bank, 'living'),
      travel: _number(bank, 'travel'),
      cover: _number(bank, 'cover'),
    );
  }

  Map<String, Object?> toJson() => {
    'rates': {for (final e in rates.entries) e.key.code: e.value},
    'bank': {'living': living, 'travel': travel, 'cover': cover},
  };
}

class CostSheets {
  const CostSheets(
    this.all, {
    this.figures = const CostFigures(),
    this.mayShare = false,
  });

  final List<CostSheet> all;
  final CostFigures figures;

  /// May change the office's courses and figures.
  final bool mayShare;

  static CostSheets fromJson(Object? j) => CostSheets(
    [
      for (final s
          in j is Map && j['sheets'] is List ? j['sheets'] as List : const [])
        ?CostSheet.fromJson(s),
    ],
    figures: CostFigures.fromJson(j is Map ? j['figures'] : null),
    mayShare: j is Map && j['may_share'] == true,
  );

  /// Those with every one of [words] in the course, the college or the
  /// client.
  List<CostSheet> find(String words) {
    final parts = words
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    return [
      for (final s in all)
        if (parts.every(
          '${s.name} ${s.place} ${s.client}'.toLowerCase().contains,
        ))
          s,
    ];
  }
}

/// What a client's bank statement has to show, in the course's currency.
@immutable
class BankNeeds {
  const BankNeeds({
    this.living = 0,
    this.travel = 0,
    this.cover = 0,
    this.years = 1,
    this.tuition = 0,
    this.paid = 0,
  });

  final double living;
  final double travel;

  /// Health cover of one year.
  final double cover;

  /// How long the course is, up to the next half year.
  final double years;

  /// The first year's.
  final double tuition;

  /// Tuition paid already: it needn't be in the bank.
  final double paid;

  double get coverAll => cover * years;

  double get total {
    final needed = living + travel + coverAll + tuition - paid;
    return needed < 0 ? 0 : needed;
  }

  BankNeeds copyWith({
    double? living,
    double? travel,
    double? cover,
    double? years,
    double? tuition,
    double? paid,
  }) => BankNeeds(
    living: living ?? this.living,
    travel: travel ?? this.travel,
    cover: cover ?? this.cover,
    years: years ?? this.years,
    tuition: tuition ?? this.tuition,
    paid: paid ?? this.paid,
  );
}

class CostSheetsService {
  CostSheetsService(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;

  Future<CostSheets> list() async =>
      CostSheets.fromJson(await _call('cost_sheets'));

  /// Keeps [sheet] (a new one when it has no id); all of them, and its id.
  Future<(CostSheets, int)> save(
    CostSheet sheet, {
    required bool office,
  }) async {
    final params = {
      'p_id': sheet.id,
      'p_name': sheet.name,
      'p_place': sheet.place,
      'p_client': sheet.client,
      'p_money': sheet.money.code,
      'p_lines': [for (final l in sheet.lines) l.toJson()],
      'p_office': office,
    };
    final extra = (office ? sheet.extra.forOffice : sheet.extra).toJson();
    Object? j;
    try {
      j = await _call('cost_sheet_save', {
        ...params,
        // (Nothing to keep, nothing said: as before there was any.)
        if (extra.isNotEmpty || sheet.id != null) 'p_extra': extra,
      });
    } on CloudException catch (e) {
      // An online database from before these were kept: the costs are saved
      // all the same.
      if (e.code != 'needs_update') rethrow;
      j = await _call('cost_sheet_save', params);
    }
    return (CostSheets.fromJson(j), ((j! as Map)['saved'] as num).toInt());
  }

  Future<CostSheets> delete(int id) async =>
      CostSheets.fromJson(await _call('cost_sheet_delete', {'p_id': id}));

  Future<CostSheets> figures(CostFigures f) async => CostSheets.fromJson(
    await _call('cost_figures_save', {'p_figures': f.toJson()}),
  );
}

final costSheetsServiceProvider = Provider<CostSheetsService>(
  (ref) => CostSheetsService(ref.read(cloudSyncProvider.notifier).callAsUser),
);

/// A client whose costs are to be worked out, asked for from their window:
/// the courses are chosen from next, and the name goes on.
final costClientProvider = NotifierProvider<CostClientNotifier, String>(
  CostClientNotifier.new,
);

class CostClientNotifier extends Notifier<String> {
  @override
  String build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return '';
  }

  void ask(String name) => state = name.trim();
  void done() => state = '';
}

/// The courses' costs, while they're being looked at.
final costSheetsProvider =
    AsyncNotifierProvider.autoDispose<CostSheetsNotifier, CostSheets>(
      CostSheetsNotifier.new,
      retry: (_, _) => null,
    );

class CostSheetsNotifier extends AsyncNotifier<CostSheets> {
  @override
  Future<CostSheets> build() async {
    final me = ref.watch(currentUserProvider.select((u) => u?.id));
    if (me == null) return const CostSheets([]);
    return ref.read(costSheetsServiceProvider).list();
  }

  /// Keeps [sheet]; as it's kept now.
  Future<CostSheet?> save(CostSheet sheet, {required bool office}) async {
    int? id;
    await _change((s) async {
      final (all, saved) = await s.save(sheet, office: office);
      id = saved;
      return all;
    });
    if (!ref.mounted) return null;
    return state.value?.all.where((s) => s.id == id).firstOrNull;
  }

  Future<void> delete(int id) => _change((s) => s.delete(id));

  Future<void> figures(CostFigures f) => _change((s) => s.figures(f));

  Future<void> _change(
    Future<CostSheets> Function(CostSheetsService s) what,
  ) async {
    final me = ref.read(currentUserProvider)?.id;
    final now = await what(ref.read(costSheetsServiceProvider));
    if (!ref.mounted || ref.read(currentUserProvider)?.id != me) return;
    state = AsyncData(now);
  }
}

String describeCostError(Object e) {
  final code = e is CloudException ? e.code : '$e';
  return switch (code) {
    'unknown_cost_sheet' => 'Those costs aren’t there any more.',
    'not_allowed' =>
      'Only admins and heads of department can change the office’s.',
    'course_required' => 'Write the course.',
    'cost_name_too_long' => 'Keep each name under 120 characters.',
    'bad_costs' => 'One of the costs can’t be kept. Check the amounts.',
    'too_many_cost_sheets' =>
      'That’s the most that can be kept. Delete one you don’t use.',
    'needs_update' => 'Costs need the online database update. Ask an admin.',
    _ => describeStudentsError(e),
  };
}
