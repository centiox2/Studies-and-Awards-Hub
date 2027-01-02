import '../database/fast_dates.dart';
import '../models/text_clip.dart';
import '../database/database.dart';
import '../services/search_text.dart';
import '../models/dates.dart';

/// The student a payment is for: their id in the student tracker and their
/// name as it was when chosen.
class PaymentStudent {
  const PaymentStudent(this.id, this.name);

  /// Not chosen.
  static const none = PaymentStudent('', '');

  final String id;
  final String name;

  bool get isNone => id.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is PaymentStudent && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// One transaction (e.g. read off a WhatsApp payment photo).
class RevenueEntry {
  RevenueEntry({
    required this.id,
    required this.date,
    required this.amountCents,
    required this.note,
    required DateTime createdAt,
    this.purpose = '',
    this.student = PaymentStudent.none,
  }) : _createdAt = createdAt,
       _stamp = '';

  RevenueEntry._row({
    required this.id,
    required this.date,
    required this.amountCents,
    required this.note,
    required String stamp,
    required this.purpose,
    required this.student,
  }) : _stamp = stamp;

  final int id;

  /// The calendar day the money came in (date only).
  final DateTime date;

  /// Negative for a refund (money paid back).
  final int amountCents;

  /// Optional, e.g. "M-Pesa · Jane W." — empty when not given.
  final String note;

  /// When the payment happened (or was typed in). From the database it's
  /// read only when asked for: each time of day made asks Windows for the
  /// time zone, and sums over a year of payments never look at it.
  DateTime get createdAt => _createdAt ??= parseStamp(_stamp);
  DateTime? _createdAt;
  final String _stamp;

  /// What it was for, e.g. "Application fee"; empty when not set.
  final String purpose;

  /// Who it's for, when it was chosen.
  final PaymentStudent student;

  bool get isRefund => amountCents < 0;

  /// As noted in Recent changes (plain JSON).
  Map<String, Object?> toJson() => {
    'id': id,
    'date': date.toIso8601String(),
    'amount_cents': amountCents,
    'note': note,
    'created_at': createdAt.toIso8601String(),
    'purpose': purpose,
    if (!student.isNone) 'student_id': student.id,
    if (!student.isNone) 'student_name': student.name,
  };

  static RevenueEntry? fromJson(Object? j) {
    if (j is! Map) return null;
    final date = DateTime.tryParse(j['date'] as String? ?? '');
    final created = DateTime.tryParse(j['created_at'] as String? ?? '');
    final id = j['id'];
    final cents = j['amount_cents'];
    if (date == null || created == null || id is! int || cents is! int) {
      return null;
    }
    return RevenueEntry(
      id: id,
      date: date,
      amountCents: cents,
      note: j['note'] as String? ?? '',
      createdAt: created,
      purpose: j['purpose'] as String? ?? '',
      student: _student(j),
    );
  }

  /// The same payment, as far as a person can see.
  bool sameAs(RevenueEntry o) =>
      o.id == id &&
      o.amountCents == amountCents &&
      o.note == note &&
      o.purpose == purpose &&
      o.student == student &&
      o.date == date &&
      o.createdAt == createdAt;

  static RevenueEntry fromRow(Map<String, Object?> r) => RevenueEntry._row(
    id: r['id']! as int,
    date: parseStamp(r['date']! as String),
    amountCents: r['amount_cents']! as int,
    note: r['note']! as String,
    stamp: r['created_at']! as String,
    purpose: (r['purpose'] as String?) ?? '',
    student: _student(r),
  );

  static PaymentStudent _student(Map<Object?, Object?> r) {
    final id = r['student_id'] as String? ?? '';
    return id.isEmpty
        ? PaymentStudent.none
        : PaymentStudent(id, r['student_name'] as String? ?? '');
  }
}

/// One change to the revenue: added, edited, deleted or restored.
class RevenueChange {
  const RevenueChange({
    required this.entryId,
    required this.action,
    required this.amountCents,
    required this.date,
    required this.note,
    required this.device,
    required this.changedAt,
    this.oldAmountCents,
    this.oldDate,
    this.oldNote,
  });

  final int entryId;

  /// 'added', 'edited', 'deleted' or 'restored'.
  final String action;
  final int amountCents;
  final DateTime date;
  final String note;
  final int? oldAmountCents;
  final DateTime? oldDate;
  final String? oldNote;

  /// Which device made the change, e.g. "Windows PC".
  final String device;
  final DateTime changedAt;
}

/// Money in on one day: the total and how many transactions made it.
class RevenueDay {
  const RevenueDay(this.date, this.totalCents, this.count, [int? entries])
    : entries = entries ?? count;
  final DateTime date;

  /// Net: payments less refunds.
  final int totalCents;

  /// Payments only — a refund isn't a payment ("3 payments" means three
  /// came in).
  final int count;

  /// Everything entered that day, refunds included (whether it has any).
  final int entries;
}

/// Revenue transactions. Totals are always added up from the entries,
/// never stored, so they can't drift.
class RevenueRepository {
  RevenueRepository(this._db);

  final AppDatabase _db;

  static const int maxNoteLength = 120;

  /// Largest single amount accepted (100 million), to catch typos like a
  /// pasted phone number.
  static const int maxAmountCents = 100000000 * 100;

  /// The day's transactions, in time order.
  List<RevenueEntry> entriesFor(DateTime day) => entriesBetween(day, day);

  /// Every transaction from [from] to [to] (inclusive), in time order.
  List<RevenueEntry> entriesBetween(DateTime from, DateTime to) => [
    for (final r in _db.raw.select(
      'SELECT * FROM revenue_entries WHERE date BETWEEN ? AND ? '
      'ORDER BY date, created_at, id;',
      [dateKey(from), dateKey(to)],
    ))
      RevenueEntry.fromRow(r),
  ];

  /// The day of the earliest entry (null when there are none).
  DateTime? get firstDate {
    final v = _db.raw
        .select('SELECT MIN(date) AS d FROM revenue_entries;')
        .first['d'];
    return v == null ? null : parseStamp(v as String);
  }

  /// Monthly totals of the money from [from] to [to] (inclusive), one for
  /// every month from [from]'s to [to]'s (0 when nothing came in), oldest
  /// first.
  List<RevenueDay> monthsBetween(DateTime from, DateTime to) {
    final rows = _db.raw.select(
      'SELECT substr(date, 1, 7) AS m, SUM(amount_cents) AS total, '
      'SUM(CASE WHEN amount_cents > 0 THEN 1 ELSE 0 END) AS n, '
      'COUNT(*) AS e FROM revenue_entries WHERE date BETWEEN ? AND ? '
      'GROUP BY m;',
      // Only [from] to [to]: a range starting or ending mid-month has
      // just those days' money in its first and last months.
      [dateKey(from), dateKey(to)],
    );
    final byMonth = {
      for (final r in rows)
        r['m']! as String: (r['total']! as int, r['n']! as int, r['e']! as int),
    };
    final out = <RevenueDay>[];
    var m = localDay(from.year, from.month, 1);
    final end = localDay(to.year, to.month, 1);
    while (!m.isAfter(end)) {
      final k = dateKey(m).substring(0, 7);
      final (total, n, e) = byMonth[k] ?? (0, 0, 0);
      out.add(RevenueDay(m, total, n, e));
      m = localDay(m.year, m.month + 1, 1);
    }
    return out;
  }

  /// Totals for every day from [from] to [to] (inclusive), including days
  /// with nothing (total 0), oldest first.
  List<RevenueDay> daysBetween(DateTime from, DateTime to) {
    final rows = _db.raw.select(
      'SELECT date, SUM(amount_cents) AS total, '
      'SUM(CASE WHEN amount_cents > 0 THEN 1 ELSE 0 END) AS n, '
      'COUNT(*) AS e '
      'FROM revenue_entries WHERE date BETWEEN ? AND ? GROUP BY date;',
      [dateKey(from), dateKey(to)],
    );
    final byDate = {
      for (final r in rows)
        r['date']! as String: (
          r['total']! as int,
          r['n']! as int,
          r['e']! as int,
        ),
    };
    final out = <RevenueDay>[];
    // Walked in plain day numbers; each local date comes from the cache.
    final first = DateTime.utc(from.year, from.month, from.day);
    final last = DateTime.utc(to.year, to.month, to.day);
    for (var u = first; !u.isAfter(last); u = u.add(const Duration(days: 1))) {
      final d = localDay(u.year, u.month, u.day);
      final (total, n, e) = byDate[dateKey(d)] ?? (0, 0, 0);
      out.add(RevenueDay(d, total, n, e));
    }
    return out;
  }

  /// One day's total and count.
  RevenueDay day(DateTime day) => daysBetween(day, day).single;

  /// Which device this is, recorded with every change ("Windows PC",
  /// "Android phone"…). Set at start-up.
  static String deviceLabel = 'This device';

  RevenueEntry? entry(int id) {
    final rows = _db.raw.select('SELECT * FROM revenue_entries WHERE id = ?;', [
      id,
    ]);
    return rows.isEmpty ? null : RevenueEntry.fromRow(rows.first);
  }

  /// [at] is when the payment happened, when known (e.g. read from the
  /// payment message); otherwise now. Entries are listed in that order.
  /// A negative amount is a refund.
  int add(
    DateTime day,
    int amountCents, {
    String note = '',
    DateTime? at,
    String purpose = '',
    PaymentStudent student = PaymentStudent.none,
  }) {
    _check(amountCents);
    final now = DateTime.now().toIso8601String();
    final when = (at ?? DateTime.now()).toIso8601String();
    return _db.transaction(() {
      _db.raw.execute(
        'INSERT INTO revenue_entries '
        '(id, date, amount_cents, note, created_at, updated_at, purpose, '
        'student_id, student_name) '
        'VALUES (new_id(), ?, ?, ?, ?, ?, ?, ?, ?);',
        [
          dateKey(day),
          amountCents,
          _clean(note),
          when,
          now,
          _cleanPurpose(purpose),
          ..._studentColumns(student),
        ],
      );
      final id = _db.raw.lastInsertRowId;
      _log(id, 'added', after: entry(id));
      return id;
    });
  }

  /// Changes an entry; [at] (when given) moves it to that date and time.
  void update(
    int id, {
    required int amountCents,
    required String note,
    DateTime? at,
    String? purpose,

    /// Null leaves it as it is; [PaymentStudent.none] takes it off.
    PaymentStudent? student,
  }) {
    _check(amountCents);
    final now = DateTime.now().toIso8601String();
    _db.transaction(() {
      final before = entry(id);
      _db.raw.execute(
        'UPDATE revenue_entries SET amount_cents = ?, note = ?, '
        'date = COALESCE(?, date), created_at = COALESCE(?, created_at), '
        'purpose = COALESCE(?, purpose), updated_at = ? WHERE id = ?;',
        [
          amountCents,
          _clean(note),
          at == null ? null : dateKey(at),
          at?.toIso8601String(),
          purpose == null ? null : _cleanPurpose(purpose),
          now,
          id,
        ],
      );
      if (student != null && before != null && student != before.student) {
        _setStudent(id, student);
      }
      final after = entry(id);
      if (before != null &&
          after != null &&
          (before.amountCents != after.amountCents ||
              before.note != after.note ||
              before.date != after.date ||
              before.createdAt != after.createdAt ||
              before.purpose != after.purpose ||
              before.student != after.student)) {
        _log(id, 'edited', before: before, after: after);
      }
    });
  }

  /// Puts an entry back exactly as [before] was (Recent changes › Undo of
  /// an edit): amount, note, purpose, day and time.
  void revert(RevenueEntry before) => _db.transaction(() {
    final current = entry(before.id);
    if (current == null) return;
    _db.raw.execute(
      'UPDATE revenue_entries SET amount_cents = ?, note = ?, date = ?, '
      'created_at = ?, purpose = ?, updated_at = ? WHERE id = ?;',
      [
        before.amountCents,
        before.note,
        dateKey(before.date),
        before.createdAt.toIso8601String(),
        before.purpose,
        DateTime.now().toIso8601String(),
        before.id,
      ],
    );
    if (before.student != current.student) {
      _setStudent(before.id, before.student);
    }
    _log(before.id, 'edited', before: current, after: entry(before.id));
  });

  static List<String?> _studentColumns(PaymentStudent s) =>
      s.isNone ? const [null, null] : [s.id, s.name];

  void _setStudent(int id, PaymentStudent student) => _db.raw.execute(
    'UPDATE revenue_entries SET student_id = ?, student_name = ? '
    'WHERE id = ?;',
    [..._studentColumns(student), id],
  );

  /// Which of [codes] (transaction codes) are already in a saved note —
  /// so the same message can't be added twice. Letter O and zero count as
  /// the same: text readers mix them up ("EX4AMPO8PA" vs "EX4AMP08PA"), and
  /// the phone and the PC may read the same photo differently.
  Set<String> existingCodes(Iterable<String> codes) {
    final left = {
      for (final c in codes)
        if (c.isNotEmpty) c: c.toUpperCase().replaceAll('O', '0'),
    };
    final found = <String>{};
    if (left.isEmpty) return found;
    // The notes are gone through once, however many codes there are.
    for (final r in _db.raw.select(
      "SELECT replace(upper(note), 'O', '0') AS note FROM revenue_entries "
      "WHERE note <> '';",
    )) {
      final note = r['note']! as String;
      left.removeWhere((code, as) {
        if (!note.contains(as)) return false;
        found.add(code);
        return true;
      });
      if (left.isEmpty) break;
    }
    return found;
  }

  /// Payments that share a transaction code (the same M-Pesa message
  /// added twice), newest group first. Letter O and zero count as the same.
  List<List<RevenueEntry>> duplicateGroups() {
    final byCode = <String, List<int>>{};
    // A code has ten characters at least: shorter notes have none.
    for (final r in _db.raw.select(
      'SELECT id, note FROM revenue_entries WHERE length(note) >= 10 '
      'ORDER BY date, created_at, id;',
    )) {
      final code = transactionCodeOf(r['note']! as String);
      if (code == null) continue;
      byCode.putIfAbsent(code, () => []).add(r['id']! as int);
    }
    // Only those entered twice are read whole.
    return [
      for (final g in byCode.values)
        if (g.length > 1) [for (final id in g) ?entry(id)],
    ]..sort((a, b) => b.last.date.compareTo(a.last.date));
  }

  /// The payments of a student, newest first: those chosen as theirs
  /// ([studentId]), and of the others those whose payer or account matches
  /// [studentName] by the full name, or by surname only (perhaps a parent).
  List<(RevenueEntry, PaymentMatch)> paymentsForStudent(
    String studentName, {
    String studentId = '',
  }) {
    final out = <(RevenueEntry, PaymentMatch)>[];
    for (final r in _db.raw.select(
      "SELECT * FROM revenue_entries WHERE note <> '' "
      'OR student_id IS NOT NULL '
      'ORDER BY date DESC, created_at DESC, id DESC;',
    )) {
      final e = RevenueEntry.fromRow(r);
      // Chosen for someone else: it isn't theirs, whatever the name says.
      final m = e.student.isNone || studentId.isEmpty
          ? matchPaymentToStudent(e.note, studentName)
          : e.student.id == studentId
          ? PaymentMatch.chosen
          : null;
      if (m != null) out.add((e, m));
    }
    return out;
  }

  void delete(int id) => _db.transaction(() {
    final before = entry(id);
    _db.raw.execute('DELETE FROM revenue_entries WHERE id = ?;', [id]);
    if (before != null) _log(id, 'deleted', before: before);
  });

  /// Puts back a deleted entry exactly as it was (Undo). Already back
  /// (synced in meanwhile): left as it is.
  void restore(RevenueEntry e) => _db.transaction(() {
    _db.raw.execute(
      'INSERT OR IGNORE INTO revenue_entries '
      '(id, date, amount_cents, note, created_at, updated_at, purpose, '
      'student_id, student_name) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        e.id,
        dateKey(e.date),
        e.amountCents,
        e.note,
        e.createdAt.toIso8601String(),
        DateTime.now().toIso8601String(),
        e.purpose,
        ..._studentColumns(e.student),
      ],
    );
    if (_db.raw.updatedRows == 0) return;
    _log(e.id, 'restored', after: e);
  });

  /// Records one change in the history (synced, so every device sees it).
  void _log(
    int entryId,
    String action, {
    RevenueEntry? before,
    RevenueEntry? after,
  }) {
    final shown = after ?? before!;
    _db.raw.execute(
      'INSERT INTO revenue_changes (id, entry_id, action, amount_cents, '
      'date, note, old_amount_cents, old_date, old_note, device, changed_at) '
      'VALUES (new_id(), ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        entryId,
        action,
        shown.amountCents,
        dateKey(shown.date),
        shown.note,
        if (before != null && after != null) ...[
          before.amountCents,
          dateKey(before.date),
          before.note,
        ] else ...[
          null,
          null,
          null,
        ],
        deviceLabel,
        DateTime.now().toIso8601String(),
      ],
    );
  }

  /// The change history, newest first.
  List<RevenueChange> changes({int limit = 300}) => [
    for (final r in _db.raw.select(
      'SELECT * FROM revenue_changes ORDER BY changed_at DESC, id DESC '
      'LIMIT ?;',
      [limit],
    ))
      RevenueChange(
        entryId: r['entry_id']! as int,
        action: r['action']! as String,
        amountCents: r['amount_cents']! as int,
        date: parseStamp(r['date']! as String),
        note: r['note']! as String,
        oldAmountCents: r['old_amount_cents'] as int?,
        oldDate: r['old_date'] == null
            ? null
            : parseStamp(r['old_date']! as String),
        oldNote: r['old_note'] as String?,
        device: r['device']! as String,
        changedAt: parseStamp(r['changed_at']! as String),
      ),
  ];

  /// Payments whose note or purpose holds every word of [query] (in any
  /// order; case, accents and punctuation ignored: "Mary," finds "MARY
  /// WANJIKU"), or whose amount is a number typed. An M-Pesa "O" typed for
  /// a zero still matches a code. Newest first; all of them, or [limit].
  List<RevenueEntry> search(String query, {int? limit}) {
    final raw = query.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final words = <(String, int?)>[
      for (final w in raw)
        for (final part
            in RegExp(r'^[\d,.]+$').hasMatch(w) ? [w] : searchWords(w))
          (
            RegExp(r'^[\d,.]+$').hasMatch(part) ? part : searchKey(part),
            RegExp(r'^[\d,.]+$').hasMatch(part) ? parseAmount(part) : null,
          ),
    ];
    if (words.isEmpty) return const [];
    final out = <RevenueEntry>[];
    for (final r in _db.raw.select(
      'SELECT * FROM revenue_entries ORDER BY date DESC, created_at DESC;',
    )) {
      final e = RevenueEntry.fromRow(r);
      final key = searchKey('${e.note} ${e.purpose} ${e.student.name}');
      final joined = key.replaceAll(' ', '');
      final zeroed = joined.replaceAll('o', '0');
      var all = true;
      for (final (w, cents) in words) {
        final plain = w.replaceAll(RegExp('[,.]'), '');
        final hit =
            (cents != null && e.amountCents.abs() == cents) ||
            key.contains(w) ||
            joined.contains(plain) ||
            zeroed.contains(plain.replaceAll('o', '0'));
        if (!hit) {
          all = false;
          break;
        }
      }
      if (all) {
        out.add(e);
        if (out.length == limit) break;
      }
    }
    return out;
  }

  static void _check(int cents) {
    if (cents == 0 || cents.abs() > maxAmountCents) {
      throw ArgumentError.value(cents, 'amountCents', 'out of range');
    }
  }

  static String _cleanPurpose(String p) {
    final t = p.trim();
    return clipText(t, 40);
  }

  static String _clean(String note) {
    final t = note.trim().replaceAll(RegExp(r'\s+'), ' ');
    return clipText(t, maxNoteLength);
  }

  /// Reads a typed amount: "1,500", "1500.50", "KSh 2 000". Returns cents,
  /// or null when it isn't a positive amount with at most two decimals.
  /// A comma or space only counts as a thousands mark between groups of
  /// three ("1,500"); "1,5" is refused rather than read as 15.
  static int? parseAmount(String text) {
    var t = text.replaceAll(RegExp(r'[^0-9., ]'), '').trim();
    if (RegExp(r'^\d{1,3}([, ]\d{3})+(\.\d*)?$').hasMatch(t)) {
      t = t.replaceAll(RegExp(r'[, ]'), '');
    }
    if (!RegExp(r'^\d*(\.\d*)?$').hasMatch(t)) return null;
    if (t.isEmpty || '.'.allMatches(t).length > 1) return null;
    final parts = t.split('.');
    if (parts.length == 2 && parts[1].length > 2) return null;
    final whole = int.tryParse(parts[0].isEmpty ? '0' : parts[0]);
    if (whole == null) return null;
    final frac = parts.length == 2 ? parts[1].padRight(2, '0') : '00';
    final cents = whole * 100 + int.parse(frac.isEmpty ? '0' : frac);
    return cents <= 0 || cents > maxAmountCents ? null : cents;
  }
}

/// "KSh 45,300" — or "KSh 45,300.50" when there are cents.
String formatMoney(int cents, String currency) {
  final whole = cents ~/ 100;
  final frac = cents.remainder(100).abs();
  final digits = whole.abs().toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  final sign = cents < 0 ? '-' : '';
  final tail = frac == 0 ? '' : '.${frac.toString().padLeft(2, '0')}';
  return '$currency $sign$grouped$tail';
}

/// "KSh 45.7k", "KSh 1.2M" — for chart labels where space is short.
/// Negative amounts (refunds) keep their sign ("KSh -2.5k"), and an amount
/// that would round up to 1000 of a unit moves to the next one ("KSh 1M",
/// not "KSh 1000k").
String formatMoneyShort(int cents, String currency) {
  final sign = cents < 0 ? '-' : '';
  final v = cents.abs() / 100;
  String trim(double x) {
    final s = x.toStringAsFixed(x >= 100 ? 0 : 1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  // From 999.5 of a unit, the figure rounds to 1000: use the next unit.
  if (v >= 999500) return '$currency $sign${trim(v / 1000000)}M';
  if (v >= 999.5) return '$currency $sign${trim(v / 1000)}k';
  return '$currency $sign${v.round()}';
}

/// The transaction code in a payment's note ("UK123ABCDE · M-Pesa · …"),
/// with letter O read as zero; null when there isn't one. A code is 10–12
/// capitals and digits with at least one of each.
String? transactionCodeOf(String note) {
  for (final part in note.split(_codeBreaks)) {
    final t = part.trim();
    if (_codeShape.hasMatch(t) && _digit.hasMatch(t) && _capital.hasMatch(t)) {
      return t.replaceAll('O', '0');
    }
  }
  return null;
}

final _codeBreaks = RegExp(r'[·\s,;]+');
final _codeShape = RegExp(r'^[A-Z0-9]{10,12}$');
final _digit = RegExp(r'[0-9]');
final _capital = RegExp(r'[A-Z]');

/// How a payment came in, from its note ("M-Pesa · …" from a scanned
/// message, or whatever was typed): M-Pesa, Bank, Airtel Money, Cash, Card,
/// or Not noted.
String paymentMethodOf(String note) {
  final n = note.toLowerCase();
  if (n.contains('m-pesa') || n.contains('mpesa')) return 'M-Pesa';
  if (n.contains('airtel')) return 'Airtel Money';
  if (RegExp(r'\b(bank|equity|kcb|co-?op|ncba|absa|stanbic|family|transfer)\b')
      .hasMatch(n)) {
    return 'Bank';
  }
  if (RegExp(r'\bcash\b').hasMatch(n)) return 'Cash';
  if (RegExp(r'\b(card|visa|mastercard|pdq)\b').hasMatch(n)) return 'Card';
  if (n.startsWith('payment')) return 'Other';
  return 'Not noted';
}

/// The names in a payment's note: the payer and the account reference
/// ("UK1… · M-Pesa · David Payer · Acc: Example Student"), each as
/// lower-case words. Methods and transaction codes are left out.
List<Set<String>> namesInNote(String note) {
  const methods = {'m-pesa', 'airtel money', 'bank', 'payment'};
  final out = <Set<String>>[];
  for (var part in note.split(' · ')) {
    part = part.trim();
    if (part.toLowerCase().startsWith('acc:')) part = part.substring(4);
    final lower = part.trim().toLowerCase();
    if (lower.isEmpty || methods.contains(lower)) continue;
    if (transactionCodeOf(part) != null && !part.contains(' ')) continue;
    final words = {
      for (final w in lower.split(RegExp(r'[^a-z\u00c0-\u024f]+')))
        if (w.length > 1) w,
    };
    if (words.isNotEmpty) out.add(words);
  }
  return out;
}

/// How a payment's note matches a student's name.
enum PaymentMatch {
  /// The student was chosen for it.
  chosen,

  /// Every word of the name (at least two) is in the payer or the account.
  name,

  /// Only the surname (the last word) matches: perhaps a parent.
  surname,
}

/// How [note] matches [studentName], or null when it doesn't.
PaymentMatch? matchPaymentToStudent(String note, String studentName) {
  final name = [
    for (final w in studentName.toLowerCase().split(
      RegExp(r'[^a-z\u00c0-\u024f]+'),
    ))
      if (w.length > 1) w,
  ];
  if (name.length < 2) return null;
  final names = namesInNote(note);
  if (names.any((n) => name.every(n.contains))) return PaymentMatch.name;
  final surname = name.last;
  if (surname.length >= 3 && names.any((n) => n.contains(surname))) {
    return PaymentMatch.surname;
  }
  return null;
}
