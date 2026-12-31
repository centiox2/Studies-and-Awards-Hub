import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../design/app_theme.dart';
import '../../services/cost_sheets.dart';
import '../../services/exchange_rates.dart' show Money;
import '../../widgets/amount_field.dart';

/// What the client gets: the costs that are on, under their headings, and
/// the total. Always in light colours and at its own size, however the app
/// looks, because it's sent as a picture.
class CostSlip extends StatelessWidget {
  const CostSlip({
    super.key,
    required this.sheet,
    required this.rate,
    required this.day,
    this.bank,
  });

  final CostSheet sheet;
  final double rate;
  final DateTime day;

  /// What the bank has to show, when that's sent too.
  final BankNeeds? bank;

  static const width = 440.0;

  static final _theme = buildAppTheme(Brightness.light, touch: false);
  static final _date = DateFormat('d MMMM y', 'en');

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
    child: Theme(
      data: _theme,
      child: DefaultTextStyle(
        style: _theme.textTheme.bodyMedium!,
        child: Builder(builder: _paper),
      ),
    ),
  );

  Widget _paper(BuildContext context) {
    final theme = _theme;
    final c = context.clarity;
    final total = sheet.total(rate);
    final money = sheet.money;
    final on = [
      for (final l in sheet.lines)
        if (l.on) l,
    ];
    final foreign = on.any((l) => l.money != Money.kes);
    Widget row(String name, String amount, {String to = '', bool top = true}) =>
        Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: top
              ? BoxDecoration(
                  border: Border(top: BorderSide(color: c.borderSubtle)),
                )
              : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: theme.textTheme.bodyMedium),
                    if (to.isNotEmpty)
                      Text(
                        'Paid to $to',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: Dt.s16),
              Text(amount, style: Dt.tab(theme.textTheme.bodyMedium!)),
            ],
          ),
        );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: Dt.s16, bottom: Dt.s4),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(color: Dt.brandNavy),
      ),
    );
    final needs = bank;
    String abroad(double n) => '${money.short} ${amountText(n)}';
    return Container(
      width: width,
      color: c.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: Dt.brandNavy,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        Dt.companyShort,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Dt.brandGold,
                        ),
                      ),
                    ),
                    Text(
                      _date.format(day),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.surface.withValues(alpha: .75),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Dt.s12),
                Text(
                  sheet.name.isEmpty ? 'Your costs' : sheet.name,
                  style: theme.textTheme.titleLarge?.copyWith(color: c.surface),
                ),
                if (sheet.place.isNotEmpty)
                  Text(
                    sheet.place,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: c.surface.withValues(alpha: .85),
                    ),
                  ),
                if (sheet.client.isNotEmpty) ...[
                  const SizedBox(height: Dt.s8),
                  Text(
                    'Cost estimate for ${sheet.client}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.surface.withValues(alpha: .75),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Container(height: 3, color: Dt.brandGold),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in CostGroup.values)
                  if ([
                        for (final l in on)
                          if (l.group == g) l,
                      ]
                      case final own when own.isNotEmpty) ...[
                    heading(g.label),
                    for (final (i, l) in own.indexed)
                      row(
                        l.name,
                        amountText(l.shillings(rate).toDouble()),
                        to: l.to,
                        top: i > 0,
                      ),
                  ],
                const SizedBox(height: Dt.s16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Dt.brandNavy,
                    borderRadius: BorderRadius.circular(Dt.rMd),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: c.surface,
                          ),
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'KSh ${amountText(total.toDouble())}',
                            style: Dt.tab(theme.textTheme.headlineSmall!)
                                .copyWith(color: c.surface),
                          ),
                          if (rate > 0)
                            Text(
                              'about ${abroad((total / rate).roundToDouble())}',
                              style: Dt.tab(theme.textTheme.bodySmall!)
                                  .copyWith(
                                    color: c.surface.withValues(alpha: .75),
                                  ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (needs != null) ...[
                  const SizedBox(height: Dt.s8),
                  heading('Money to show in the bank'),
                  row(
                    'Living costs, one year',
                    abroad(needs.living),
                    top: false,
                  ),
                  row('Return travel', abroad(needs.travel)),
                  row(
                    'Health cover, ${amountText(needs.years)} '
                    '${needs.years == 1 ? 'year' : 'years'}',
                    abroad(needs.coverAll),
                  ),
                  row('Tuition, first year', abroad(needs.tuition)),
                  if (needs.paid > 0)
                    row(
                      'Less the tuition paid already',
                      '− ${abroad(needs.paid)}',
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: c.text)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            'Needed in the bank',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'KSh ${amountText((needs.total * rate).roundToDouble())}',
                              style: Dt.tab(theme.textTheme.titleSmall!),
                            ),
                            Text(
                              abroad(needs.total),
                              style: Dt.tab(theme.textTheme.bodySmall!)
                                  .copyWith(color: c.textMuted),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: Dt.s12),
                Text(
                  [
                    if (rate > 0 && (foreign || needs != null || total > 0))
                      '1 ${money.short} = KSh ${amountText(rate)}.',
                    'This is an estimate: fees, tickets and the exchange rate '
                        'can change.',
                  ].join(' '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.textMuted,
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

/// The slip under [key] (a [RepaintBoundary]) as a sharp PNG.
Future<Uint8List> slipPicture(GlobalKey key) async {
  final slip = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await slip.toImage(pixelRatio: 3);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// That picture on one A4 page.
Future<Uint8List> slipPdf(Uint8List png, {required String title}) {
  final doc = pw.Document(title: title, author: Dt.companyName);
  final image = pw.MemoryImage(png);
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (_) => pw.Align(
        alignment: pw.Alignment.topCenter,
        child: pw.Image(image, width: 440, fit: pw.BoxFit.contain),
      ),
    ),
  );
  return doc.save();
}

/// "Costs, Wren Hale, Diploma of IT": what the file is called.
String slipName(CostSheet s) => [
  'Costs',
  if (s.client.isNotEmpty) s.client,
  if (s.name.isNotEmpty) s.name,
].join(', ').replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
