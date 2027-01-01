import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/cost_sheets.dart';
import '../services/exchange_rates.dart' show Money;
import 'app_state.dart' show currentUserProvider;

/// The costs being worked out: a course as it was opened, and what has been
/// changed for this client. The course itself stays as it is.
@immutable
class CostWork {
  const CostWork({
    required this.from,
    required this.sheet,
    required this.ids,
    required this.next,
    this.rate,
    this.typed = const {},
    this.years = 1,
    this.bankToo = false,
  });

  CostWork.open(CostSheet sheet)
    : this(
        from: sheet,
        sheet: sheet,
        ids: [for (var i = 0; i < sheet.lines.length; i++) i],
        next: sheet.lines.length,
      );

  final CostSheet from;
  final CostSheet sheet;

  /// A steady number for each line, so its box stays its own.
  final List<int> ids;
  final int next;

  /// The rate for this client, when it isn't the office's.
  final double? rate;

  /// The bank's figures typed here, by name.
  final Map<String, double> typed;

  /// How long the course is.
  final double years;

  /// The client's copy shows what the bank needs as well.
  final bool bankToo;

  /// What would be kept with it now, besides its lines.
  CostExtra get extra =>
      CostExtra(rate: rate, years: years, bankToo: bankToo, typed: typed);

  /// Changed since it was opened or saved. (What a saved one had of its own,
  /// its rate say, isn't a change.)
  bool get changed =>
      !listEquals(sheet.lines, from.lines) ||
      sheet.client != from.client ||
      sheet.money != from.money ||
      sheet.name != from.name ||
      sheet.place != from.place ||
      rate != from.extra.rate ||
      !mapEquals(typed, from.extra.typed) ||
      // (Looking at another length of a new or an office course isn't
      // work to lose; on a client's own it is.)
      (from.id != null && !from.office && extra != from.extra);

  CostWork copyWith({
    CostSheet? sheet,
    List<int>? ids,
    int? next,
    double? Function()? rate,
    Map<String, double>? typed,
    double? years,
    bool? bankToo,
  }) => CostWork(
    from: from,
    sheet: sheet ?? this.sheet,
    ids: ids ?? this.ids,
    next: next ?? this.next,
    rate: rate == null ? this.rate : rate(),
    typed: typed ?? this.typed,
    years: years ?? this.years,
    bankToo: bankToo ?? this.bankToo,
  );

  /// What the bank statement has to show: the office's figures and this
  /// course's tuition, unless something else was typed.
  BankNeeds bank(CostFigures figures, double rate) {
    // (The office's figures are Australia's.)
    final ours = sheet.money == Money.aud ? figures : const CostFigures();
    final semester = switch (sheet.tuition) {
      final t? when t.money != Money.kes => t.amount,
      final t? when rate > 0 => t.amount / rate,
      _ => 0.0,
    };
    return BankNeeds(
      living: typed['living'] ?? ours.living,
      travel: typed['travel'] ?? ours.travel,
      cover: typed['cover'] ?? ours.cover,
      years: years,
      tuition: typed['tuition'] ?? _cents(semester * 2),
      paid:
          typed['paid'] ?? (sheet.tuition?.on ?? false ? _cents(semester) : 0),
    );
  }

  static double _cents(double n) => (n * 100).roundToDouble() / 100;
}

/// Null: nothing open, the list of courses shows. It's kept while the app is
/// open, whichever page is looked at meanwhile; someone else signing in
/// begins anew.
final costWorkProvider = NotifierProvider<CostWorkNotifier, CostWork?>(
  CostWorkNotifier.new,
);

class CostWorkNotifier extends Notifier<CostWork?> {
  @override
  CostWork? build() {
    ref.watch(currentUserProvider.select((u) => u?.id));
    return null;
  }

  void open(CostSheet sheet) => state = CostWork.open(sheet);
  void close() => state = null;

  /// As the course was opened, for the same client.
  void again() {
    final w = state;
    if (w == null) return;
    state = CostWork.open(w.from).copyWith(
      sheet: w.from.copyWith(client: w.sheet.client),
      // (New numbers: what's typed in a box goes too.)
      ids: [for (var i = 0; i < w.from.lines.length; i++) w.next + i],
      next: w.next + w.from.lines.length,
      years: w.years,
      bankToo: w.bankToo,
    );
  }

  void _set(CostWork Function(CostWork w) change) {
    final w = state;
    if (w != null) state = change(w);
  }

  void client(String name) =>
      _set((w) => w.copyWith(sheet: w.sheet.copyWith(client: name)));

  /// What the course is paid in; costs in the one before are in this one
  /// now.
  void money(Money money) => _set(
    (w) => w.copyWith(
      sheet: w.sheet.copyWith(
        money: money,
        lines: [
          for (final l in w.sheet.lines)
            l.money == Money.kes ? l : l.copyWith(money: money),
        ],
      ),
      rate: () => null,
    ),
  );

  void rate(double? rate) => _set((w) => w.copyWith(rate: () => rate));

  void years(double years) => _set((w) => w.copyWith(years: years));

  void bankToo(bool on) => _set((w) => w.copyWith(bankToo: on));

  void bank(String name, double amount) =>
      _set((w) => w.copyWith(typed: {...w.typed, name: amount}));

  void line(int id, CostLine line) => _set((w) {
    final at = w.ids.indexOf(id);
    if (at < 0) return w;
    return w.copyWith(
      sheet: w.sheet.copyWith(
        lines: [
          for (final (i, l) in w.sheet.lines.indexed)
            i == at
                ? line
                // One tuition at a time.
                : line.tuition && l.tuition
                ? l.copyWith(tuition: false)
                : l,
        ],
      ),
    );
  });

  void add(CostLine line) => _set(
    (w) => w.copyWith(
      sheet: w.sheet.copyWith(
        lines: [
          for (final l in w.sheet.lines)
            line.tuition && l.tuition ? l.copyWith(tuition: false) : l,
          line,
        ],
      ),
      ids: [...w.ids, w.next],
      next: w.next + 1,
    ),
  );

  void remove(int id) => _set((w) {
    final at = w.ids.indexOf(id);
    if (at < 0) return w;
    return w.copyWith(
      sheet: w.sheet.copyWith(lines: [...w.sheet.lines]..removeAt(at)),
      ids: [...w.ids]..removeAt(at),
    );
  });

  /// It's kept as [sheet] now.
  void saved(CostSheet sheet) => _set(
    (w) => CostWork(
      from: sheet,
      sheet: sheet,
      ids: w.ids.length == sheet.lines.length
          ? w.ids
          : [for (var i = 0; i < sheet.lines.length; i++) w.next + i],
      next: w.next + sheet.lines.length,
      rate: w.rate,
      typed: w.typed,
      years: w.years,
      bankToo: w.bankToo,
    ),
  );
}
