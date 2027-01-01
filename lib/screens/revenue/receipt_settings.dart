import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/app_theme.dart';
import '../../services/receipts/receipt_details.dart';
import '../../widgets/panels.dart';
import '../daily_reports/report_style.dart' show SoftSegments;
import 'receipt_preview.dart' show showSampleReceipt;
import '../../l10n/words.dart';
import '../../widgets/parts/fields.dart';

/// Settings › Business › Receipts: the name, address and contacts printed
/// at the top of every receipt, the tax PIN, the closing line, the logo
/// and the paper. Saved with one button, like the rest of Business.
class ReceiptDetailsSection extends ConsumerStatefulWidget {
  const ReceiptDetailsSection({super.key});

  @override
  ConsumerState<ReceiptDetailsSection> createState() =>
      _ReceiptDetailsSectionState();
}

class _ReceiptDetailsSectionState extends ConsumerState<ReceiptDetailsSection> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _website = TextEditingController();
  final _pin = TextEditingController();
  final _footer = TextEditingController();
  var _showLogo = true;
  var _paper = ReceiptPaper.a5;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _address,
      _phone,
      _email,
      _website,
      _pin,
      _footer,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _reset() {
    final d = ref.read(receiptDetailsProvider);
    _name.text = d.name;
    _address.text = d.address;
    _phone.text = d.phone;
    _email.text = d.email;
    _website.text = d.website;
    _pin.text = d.taxPin;
    _footer.text = d.footer;
    _showLogo = d.showLogo;
    _paper = d.paper;
  }

  ReceiptDetails get _typed => ReceiptDetails(
    name: _name.text.trim(),
    address: _address.text.trim(),
    phone: _phone.text.trim(),
    email: _email.text.trim(),
    website: _website.text.trim(),
    taxPin: _pin.text.trim(),
    footer: _footer.text.trim(),
    showLogo: _showLogo,
    paper: _paper,
  );

  bool get _dirty => _typed != ref.read(receiptDetailsProvider);

  void _save() {
    saveReceiptDetails(ref, _typed);
    setState(_reset);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Receipt details saved')));
  }

  @override
  Widget build(BuildContext context) {
    // Saved elsewhere (another device, a restore): show it, unless edited.
    ref.listen(receiptDetailsProvider, (before, now) {
      if (before != now && !_dirty) setState(_reset);
    });
    final theme = Theme.of(context);
    final c = context.clarity;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: c.textMuted,
      height: 1.45,
    );
    final dirty = _dirty;
    void changed(String _) => setState(() {});

    Widget input(
      String key,
      TextEditingController controller,
      String label, {
      int max = ReceiptDetails.lineMax,
      int lines = 1,
      String? hint,
      TextInputType? type,
    }) => AppField(
      label,
      child: TextField(
        key: ValueKey('receipt-$key'),
        controller: controller,
        maxLength: max,
        minLines: lines,
        maxLines: lines,
        keyboardType: type,
        onChanged: changed,
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          counterText: '',
        ),
      ),
    );

    Widget pair(Widget a, Widget b) => LayoutBuilder(
      builder: (context, box) => box.maxWidth < 520
          ? Column(children: [a, const SizedBox(height: 12), b])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: a),
                const SizedBox(width: 12),
                Expanded(child: b),
              ],
            ),
    );

    return AppPanel(
      key: const ValueKey('receipt-details-section'),
      title: 'Receipts',
      icon: Icons.receipt_long_outlined,
      trailing: dirty ? 'Not saved yet' : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Printed at the top of every payment receipt. Each payment '
              'gets its own receipt number, the same every time it’s '
              'printed.',
              style: muted,
            ),
            const SizedBox(height: 16),
            input(
              'name',
              _name,
              'Business name',
              max: ReceiptDetails.nameMax,
              hint: Dt.companyName,
            ),
            const SizedBox(height: 12),
            input(
              'address',
              _address,
              'Address',
              max: ReceiptDetails.addressMax,
              lines: 3,
              hint: 'Building, street\nP.O. Box, town',
              type: TextInputType.multiline,
            ),
            const SizedBox(height: 12),
            pair(
              input('phone', _phone, 'Phone', type: TextInputType.phone),
              input('email', _email, 'Email', type: TextInputType.emailAddress),
            ),
            const SizedBox(height: 12),
            pair(
              input('website', _website, 'Website', type: TextInputType.url),
              input('pin', _pin, 'Tax PIN', hint: 'e.g. KRA PIN'),
            ),
            const SizedBox(height: 12),
            input(
              'footer',
              _footer,
              'Closing line',
              max: ReceiptDetails.footerMax,
              lines: 2,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Show the logo', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text('The S&A logo beside the name', style: muted),
                    ],
                  ),
                ),
                Switch(
                  key: const ValueKey('receipt-logo'),
                  value: _showLogo,
                  onChanged: (v) => setState(() => _showLogo = v),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const SizedBox(height: 4),
            Text('Paper', style: theme.textTheme.titleSmall),
            const SizedBox(height: 2),
            Text(_paper.help, style: muted),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: SoftSegments<ReceiptPaper>(
                key: const ValueKey('receipt-default-paper'),
                options: [
                  for (final p in ReceiptPaper.values)
                    (p, p.label, ValueKey('receipt-default-${p.name}')),
                ],
                selected: _paper,
                onChanged: (p) => setState(() => _paper = p),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: Dt.s8,
              runSpacing: Dt.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton(
                  key: const ValueKey('receipt-details-save'),
                  onPressed: dirty ? _save : null,
                  child: const TrText('Save changes'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('receipt-sample'),
                  onPressed: () => showSampleReceipt(context, _typed),
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                  label: const Text('Preview a sample'),
                ),
                if (dirty)
                  TextButton(
                    key: const ValueKey('receipt-details-undo'),
                    onPressed: () => setState(_reset),
                    child: const TrText('Undo changes'),
                  )
                else
                  Text('All saved', style: muted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
