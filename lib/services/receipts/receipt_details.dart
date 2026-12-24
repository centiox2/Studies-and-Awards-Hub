import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/database.dart';
import '../../design/app_theme.dart';
import '../../state/app_state.dart' show dataVersionProvider;
import '../../state/providers.dart' show databaseProvider;
import '../app_diagnostic_log.dart';
import '../todo_model.dart' show cutText;

/// The paper a receipt is printed on.
enum ReceiptPaper {
  a5('A5', 'Half a sheet: the usual receipt'),
  a4('A4', 'A full sheet');

  const ReceiptPaper(this.label, this.help);
  final String label;
  final String help;

  static ReceiptPaper fromCode(Object? code) =>
      code == 'a4' ? ReceiptPaper.a4 : ReceiptPaper.a5;
}

/// What every receipt carries: the business's name and contacts, its tax
/// PIN, a closing line, whether the logo shows and the paper size. Set in
/// Settings › Business › Receipts; kept with the other settings, so every
/// device prints the same.
class ReceiptDetails {
  const ReceiptDetails({
    this.name = Dt.companyName,
    this.address = '',
    this.phone = '',
    this.email = '',
    this.website = '',
    this.taxPin = '',
    this.footer = defaultFooter,
    this.showLogo = true,
    this.paper = ReceiptPaper.a5,
  });

  static const defaultFooter =
      'Thank you for your payment. Please keep this receipt for your records.';

  /// Longest each field may be.
  static const nameMax = 80;
  static const addressMax = 200;
  static const lineMax = 80;
  static const footerMax = 200;

  final String name;

  /// Lines of the postal or street address.
  final String address;
  final String phone;
  final String email;
  final String website;

  /// The tax number (e.g. a KRA PIN); empty: not shown.
  final String taxPin;
  final String footer;
  final bool showLogo;
  final ReceiptPaper paper;

  ReceiptDetails copyWith({
    String? name,
    String? address,
    String? phone,
    String? email,
    String? website,
    String? taxPin,
    String? footer,
    bool? showLogo,
    ReceiptPaper? paper,
  }) => ReceiptDetails(
    name: name ?? this.name,
    address: address ?? this.address,
    phone: phone ?? this.phone,
    email: email ?? this.email,
    website: website ?? this.website,
    taxPin: taxPin ?? this.taxPin,
    footer: footer ?? this.footer,
    showLogo: showLogo ?? this.showLogo,
    paper: paper ?? this.paper,
  );

  /// The name to print: the company's when none is set.
  String get displayName => name.trim().isEmpty ? Dt.companyName : name.trim();

  /// The address's lines (blank ones left out).
  List<String> get addressLines => [
    for (final l in address.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  /// Phone, email and website on one line; empty when none is set.
  String get contactLine => [
    phone,
    email,
    website,
  ].map((s) => s.trim()).where((s) => s.isNotEmpty).join('  ·  ');

  /// The contact lines under the name: address lines, then phone, email and
  /// website on one line.
  List<String> get contactLines => [
    ...addressLines,
    if (contactLine.isNotEmpty) contactLine,
  ];

  /// Every text printed from these details (to check it can be printed).
  String get printedText =>
      [name, address, phone, email, website, taxPin, footer].join(' ');

  static String _clip(Object? v, int max) {
    final s = v is String ? v.trim() : '';
    return cutText(s, max);
  }

  factory ReceiptDetails.fromJson(Map<String, Object?> j) => ReceiptDetails(
    name: _clip(j['name'], nameMax),
    address: _clip(j['address'], addressMax),
    phone: _clip(j['phone'], lineMax),
    email: _clip(j['email'], lineMax),
    website: _clip(j['website'], lineMax),
    taxPin: _clip(j['tax_pin'], lineMax),
    footer: j['footer'] is String
        ? _clip(j['footer'], footerMax)
        : defaultFooter,
    showLogo: j['show_logo'] != false,
    paper: ReceiptPaper.fromCode(j['paper']),
  );

  Map<String, Object?> toJson() => {
    'name': _clip(name, nameMax),
    'address': _clip(address, addressMax),
    'phone': _clip(phone, lineMax),
    'email': _clip(email, lineMax),
    'website': _clip(website, lineMax),
    'tax_pin': _clip(taxPin, lineMax),
    'footer': _clip(footer, footerMax),
    'show_logo': showLogo,
    'paper': paper.name,
  };

  @override
  bool operator ==(Object other) =>
      other is ReceiptDetails &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Reads and saves [ReceiptDetails] in the settings table.
class ReceiptDetailsStore {
  ReceiptDetailsStore(this._db);

  final AppDatabase _db;

  static const key = 'receipt_details';

  ReceiptDetails read() {
    final rows = _db.raw.select(
      'SELECT value FROM app_settings WHERE key = ?;',
      [key],
    );
    if (rows.isEmpty) return const ReceiptDetails();
    try {
      final j = jsonDecode(rows.first['value']! as String);
      return j is Map
          ? ReceiptDetails.fromJson(j.cast<String, Object?>())
          : const ReceiptDetails();
    } on FormatException {
      return const ReceiptDetails();
    }
  }

  void write(ReceiptDetails details) {
    if (details == const ReceiptDetails()) {
      _db.raw.execute('DELETE FROM app_settings WHERE key = ?;', [key]);
      return;
    }
    _db.raw.execute(
      'INSERT INTO app_settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [key, jsonEncode(details.toJson())],
    );
  }
}

/// The receipt details as saved (follows changes from other devices).
final receiptDetailsProvider = Provider<ReceiptDetails>((ref) {
  ref.watch(dataVersionProvider);
  return ReceiptDetailsStore(ref.read(databaseProvider)).read();
});

/// Saves [details] for every receipt from now on (and for other devices,
/// with the rest of the settings).
void saveReceiptDetails(WidgetRef ref, ReceiptDetails details) {
  ReceiptDetailsStore(ref.read(databaseProvider)).write(details);
  AppDiagnosticLog.record(
    DiagnosticEvent.localDataChanged,
    'receipt_details_saved',
  );
  ref.read(dataVersionProvider.notifier).bump();
}
