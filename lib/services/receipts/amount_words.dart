/// Amounts written out for receipts: 1,250,050 cents in KSh → "Twelve
/// Thousand Five Hundred Kenya Shillings and Fifty Cents Only".
library;

const _ones = [
  'Zero',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
  'Eleven',
  'Twelve',
  'Thirteen',
  'Fourteen',
  'Fifteen',
  'Sixteen',
  'Seventeen',
  'Eighteen',
  'Nineteen',
];

const _tens = [
  '',
  '',
  'Twenty',
  'Thirty',
  'Forty',
  'Fifty',
  'Sixty',
  'Seventy',
  'Eighty',
  'Ninety',
];

const _scales = [
  (1000000000000, 'Trillion'),
  (1000000000, 'Billion'),
  (1000000, 'Million'),
  (1000, 'Thousand'),
];

String _under1000(int n) {
  final out = <String>[];
  if (n >= 100) {
    out.add('${_ones[n ~/ 100]} Hundred');
    n %= 100;
  }
  if (n >= 20) {
    out.add(
      n % 10 == 0 ? _tens[n ~/ 10] : '${_tens[n ~/ 10]}-${_ones[n % 10]}',
    );
  } else if (n > 0) {
    out.add(_ones[n]);
  }
  return out.join(' ');
}

/// A whole number in words, Title Case ("Two Thousand and Five" is written
/// "Two Thousand Five", as on cheques and receipts).
String numberInWords(int n) {
  if (n < 0) return 'Minus ${numberInWords(-n)}';
  if (n == 0) return _ones[0];
  final out = <String>[];
  var rest = n;
  for (final (size, name) in _scales) {
    if (rest >= size) {
      out.add('${numberInWords(rest ~/ size)} $name');
      rest %= size;
    }
  }
  if (rest > 0) out.add(_under1000(rest));
  return out.join(' ');
}

/// A currency's names for amounts in words: one and many of the unit, then
/// of the hundredth ("Kenya Shilling", "Kenya Shillings", "Cent", "Cents").
typedef CurrencyNames = (
  String one,
  String many,
  String subOne,
  String subMany,
);

/// The names for the label shown before amounts ("KSh" → Kenya Shillings
/// and Cents); null for a label it doesn't know.
CurrencyNames? currencyNames(String currency) => switch (currency
    .trim()
    .toUpperCase()
    .replaceAll('.', '')) {
  'KSH' ||
  'KES' ||
  'KSHS' => ('Kenya Shilling', 'Kenya Shillings', 'Cent', 'Cents'),
  'USH' || 'UGX' => ('Uganda Shilling', 'Uganda Shillings', 'Cent', 'Cents'),
  'TSH' ||
  'TZS' => ('Tanzania Shilling', 'Tanzania Shillings', 'Cent', 'Cents'),
  'USD' || r'$' || r'US$' => ('US Dollar', 'US Dollars', 'Cent', 'Cents'),
  'EUR' || '€' => ('Euro', 'Euros', 'Cent', 'Cents'),
  'GBP' || '£' => ('Pound', 'Pounds', 'Penny', 'Pence'),
  'AUD' ||
  r'A$' => ('Australian Dollar', 'Australian Dollars', 'Cent', 'Cents'),
  'CAD' || r'C$' => ('Canadian Dollar', 'Canadian Dollars', 'Cent', 'Cents'),
  'NZD' ||
  r'NZ$' => ('New Zealand Dollar', 'New Zealand Dollars', 'Cent', 'Cents'),
  'RWF' || 'FRW' => ('Rwandan Franc', 'Rwandan Francs', 'Cent', 'Cents'),
  _ => null,
};

/// [cents] (zero or more) in [currency], written out as on a cheque:
/// "One Thousand Five Hundred Kenya Shillings Only", "One Kenya Shilling
/// and Fifty Cents Only", "Fifty Cents Only". A label it doesn't know is
/// kept as it is, in brackets, with any hundredths as a fraction: "One
/// Thousand and 50/100 (Sh) Only".
String amountInWords(int cents, String currency) {
  final whole = cents.abs() ~/ 100;
  final part = cents.abs() % 100;
  final names = currencyNames(currency);
  if (names == null) {
    final label = currency.trim();
    return [
      numberInWords(whole),
      if (part > 0) 'and ${part.toString().padLeft(2, '0')}/100',
      if (label.isNotEmpty) '($label)',
      'Only',
    ].join(' ');
  }
  final (one, many, subOne, subMany) = names;
  final units = '${numberInWords(whole)} ${whole == 1 ? one : many}';
  final hundredths = '${numberInWords(part)} ${part == 1 ? subOne : subMany}';
  return [
    if (whole > 0 || part == 0) units,
    if (part > 0) whole > 0 ? 'and $hundredths' : hundredths,
    'Only',
  ].join(' ');
}
