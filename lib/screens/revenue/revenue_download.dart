import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/revenue_repository.dart';
import '../../services/export_actions.dart' show deliverFile;
import '../../services/print_views.dart';
import '../../services/revenue_export.dart';

/// Download a period's payments: Excel (to work with) or PDF (to print or
/// send to the accountant).
class RevenueDownloadButton extends StatelessWidget {
  const RevenueDownloadButton({
    super.key,
    required this.entries,
    required this.from,
    required this.to,
    required this.currency,
    required this.title,
    this.compact = false,
  });

  final List<RevenueEntry> Function() entries;
  final DateTime from;
  final DateTime to;
  final String currency;
  final String title;
  final bool compact;

  String get _base =>
      'revenue_${DateFormat('yyyyMMdd').format(from)}_'
      '${DateFormat('yyyyMMdd').format(to)}';

  Future<void> _save(BuildContext context, String kind) async {
    final list = entries();
    if (kind == 'xlsx') {
      await deliverFile(
        context,
        dialogTitle: 'Save revenue as Excel',
        fileName: '$_base.xlsx',
        extension: 'xlsx',
        bytes: revenueToExcel(
          list,
          from: from,
          to: to,
          currency: currency,
          title: title,
        ),
      );
    } else {
      await savePrintable(
        context,
        fileName: '$_base.pdf',
        build: (regular, bold) => revenueToPdf(
          list,
          title: title,
          from: from,
          to: to,
          currency: currency,
          regular: regular,
          bold: bold,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    key: const ValueKey('revenue-download'),
    tooltip: 'Download for accounting',
    onSelected: (k) => _save(context, k),
    itemBuilder: (_) => const [
      PopupMenuItem(
        key: ValueKey('revenue-download-xlsx'),
        value: 'xlsx',
        child: ListTile(
          leading: Icon(Icons.table_chart_outlined),
          title: Text('Excel'),
          subtitle: Text('Every transaction, and each day’s total'),
        ),
      ),
      PopupMenuItem(
        key: ValueKey('revenue-download-pdf'),
        value: 'pdf',
        child: ListTile(
          leading: Icon(Icons.picture_as_pdf_outlined),
          title: Text('PDF'),
          subtitle: Text('Totals, what payments were for, every transaction'),
        ),
      ),
    ],
    child: IgnorePointer(
      child: compact
          ? const Padding(
              padding: EdgeInsets.all(8),
              child: Icon(Icons.download_outlined),
            )
          : OutlinedButton.icon(
              onPressed: () {},
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const Text('Download'),
            ),
    ),
  );
}
