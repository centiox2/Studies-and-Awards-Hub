import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/export_actions.dart' show deliverFile;
import '../../services/receipts/receipt_details.dart';
import '../../services/receipts/receipt_numbers.dart';
import '../../services/receipts/receipt_pdf.dart';
import '../../state/app_state.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_layout.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/motion.dart';
import '../../widgets/parts/logo_loading.dart';
import '../daily_reports/report_style.dart';
import 'revenue_screen.dart' show payerOf;
import '../../l10n/words.dart';
import '../../services/plain_error.dart';

/// Opens [entry]'s receipt: numbered, previewed, then saved, shared or
/// printed. Refunds don't get receipts.
Future<void> showPaymentReceipt(BuildContext context, RevenueEntry entry) {
  if (entry.isRefund) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Refunds don’t get receipts.')),
    );
    return Future.value();
  }
  return showAppDialog<void>(
    context: context,
    page: true,
    builder: (_) => ReceiptPreview(entry: entry),
  );
}

/// A sample receipt with [details] (Settings › Business › Receipts): no
/// number is used up.
Future<void> showSampleReceipt(BuildContext context, ReceiptDetails details) =>
    showAppDialog<void>(
      context: context,
      page: true,
      builder: (_) => ReceiptPreview(sample: details),
    );

/// Whether receipts can be made here: they're numbered online, so a
/// signed-in account is needed.
bool receiptsAvailable(WidgetRef ref) =>
    ref.watch(accountsEnabledProvider) &&
    ref.watch(currentUserProvider) != null &&
    ref.watch(mayDoProvider(ActionRight.receipts));

/// What the receipt buttons do (replaced in tests).
class ReceiptOutput {
  const ReceiptOutput();

  /// The first page as a picture, for the preview.
  Future<Uint8List?> preview(Uint8List pdf) async {
    await for (final page in Printing.raster(pdf, pages: const [0], dpi: 150)) {
      return page.toPng();
    }
    return null;
  }

  Future<({bool print, bool share})> abilities() async {
    final info = await Printing.info();
    return (print: info.canPrint, share: info.canShare);
  }

  Future<void> print(Uint8List pdf, String name) =>
      Printing.layoutPdf(onLayout: (_) async => pdf, name: name);

  Future<void> share(Uint8List pdf, String fileName) =>
      Printing.sharePdf(bytes: pdf, filename: fileName);

  Future<void> save(BuildContext context, Uint8List pdf, String fileName) =>
      deliverFile(
        context,
        dialogTitle: 'Save receipt',
        fileName: fileName,
        extension: 'pdf',
        bytes: pdf,
      );
}

final receiptOutputProvider = Provider<ReceiptOutput>(
  (_) => const ReceiptOutput(),
);

/// The app's fonts and logo for receipts, loaded once (and loaded again
/// after a failure: see [_ReceiptPreviewState._render]).
final receiptAssetsProvider = FutureProvider<ReceiptAssets>(
  (_) => ReceiptAssets.load(),
);

/// The receipt for [entry] (or a [sample]): the page on the left, who it's
/// from, the paper and the buttons on the right (below on phones).
class ReceiptPreview extends ConsumerStatefulWidget {
  const ReceiptPreview({super.key, this.entry, this.sample})
    : assert((entry == null) != (sample == null));

  final RevenueEntry? entry;
  final ReceiptDetails? sample;

  @override
  ConsumerState<ReceiptPreview> createState() => _ReceiptPreviewState();
}

class _ReceiptPreviewState extends ConsumerState<ReceiptPreview> {
  late final _payer = TextEditingController(
    text: widget.entry == null
        ? 'Jane Wanjiru'
        : payerOf(widget.entry!.note) ?? '',
  );
  IssuedReceipt? _issued;
  String? _error;
  ReceiptPaper? _paper;
  Uint8List? _pdf;
  Uint8List? _png;
  bool _previewFailed = false;
  ({bool print, bool share}) _can = (print: true, share: false);
  Timer? _debounce;
  int _run = 0;
  bool _busy = false;

  /// The payer or the paper was changed and the PDF not made again yet.
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _payer.dispose();
    super.dispose();
  }

  ReceiptDetails get _details {
    final ReceiptDetails saved = ref.read(receiptDetailsProvider);
    return (widget.sample ?? saved).copyWith(paper: _paper);
  }

  Future<void> _start() async {
    final output = ref.read(receiptOutputProvider);
    unawaited(
      output.abilities().then((can) {
        if (mounted) setState(() => _can = can);
      }, onError: (_) {}),
    );
    final entry = widget.entry;
    if (entry != null) {
      setState(() => _error = null);
      try {
        final issued = await ref
            .read(receiptNumbersProvider)
            .issue(
              entry.id,
              amountCents: entry.amountCents,
              currency: ref.read(currencyProvider),
            );
        if (!mounted) return;
        setState(() => _issued = issued);
      } on ReceiptRefused catch (e) {
        if (mounted) setState(() => _error = e.message);
        return;
      } catch (_) {
        if (mounted) {
          setState(
            () => _error =
                'Couldn’t get a receipt number. Try again in a '
                'moment.',
          );
        }
        return;
      }
    }
    await _render();
  }

  ReceiptData get _data {
    final entry = widget.entry;
    if (entry == null) {
      final now = DateTime.now();
      return ReceiptData(
        number: 'SAMPLE',
        issuedAt: now,
        paidAt: now,
        payer: _payer.text,
        amountCents: 1250000,
        currency: ref.read(currencyProvider),
        purpose: 'Application fee',
        method: 'M-Pesa',
        code: 'UK12AB34CD',
        issuedBy: ref.read(currentUserProvider)?.fullName ?? '',
        sample: true,
      );
    }
    final issued = _issued!;
    return ReceiptData.fromEntry(
      entry,
      number: issued.label,
      issuedAt: issued.issuedAt,
      // As it was numbered: the amount, and the currency of that day.
      amountCents: issued.amountCents,
      currency: issued.currency.isNotEmpty
          ? issued.currency
          : ref.read(currencyProvider),
      payer: _payer.text,
      issuedBy: issued.issuedBy.isNotEmpty
          ? issued.issuedBy
          : ref.read(currentUserProvider)?.fullName ?? '',
      replaces: issued.replaces == null ? '' : receiptLabel(issued.replaces!),
    );
  }

  /// Makes the PDF (and its preview) again. False when it couldn't: the
  /// reason is shown with a way to try again.
  Future<bool> _render() async {
    final run = ++_run;
    if (_error != null) setState(() => _error = null);
    try {
      final assets = await ref.read(receiptAssetsProvider.future);
      final pdf = await receiptToPdf(_data, _details, assets);
      if (!mounted || run != _run) return false;
      setState(() {
        _pdf = pdf;
        _stale = false;
      });
      Uint8List? png;
      try {
        png = await ref.read(receiptOutputProvider).preview(pdf);
      } catch (_) {
        png = null;
      }
      if (!mounted || run != _run) return true;
      setState(() {
        _png = png;
        _previewFailed = png == null;
      });
      return true;
    } catch (e) {
      // Not remembered: the next try loads the fonts and logo again.
      ref.invalidate(receiptAssetsProvider);
      if (mounted && run == _run) {
        setState(() {
          _pdf = null;
          _error =
              'Couldn’t make the receipt. ${plainError('receipt preview', e)}';
        });
      }
      return false;
    }
  }

  void _payerChanged(String _) {
    // Now: the warning about letters that can't be printed follows typing.
    setState(() => _stale = true);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _render);
  }

  Future<void> _do(
    Future<void> Function(Uint8List pdf, String name) act,
  ) async {
    if (_pdf == null || _busy) return;
    setState(() => _busy = true);
    try {
      // The payer was just changed: use what's typed now, and hand over
      // nothing if that couldn't be made.
      if (_stale) {
        _debounce?.cancel();
        if (!await _render()) return;
      }
      final now = _pdf;
      if (now == null) return;
      await act(now, _data.fileName);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Couldn’t finish that. ${plainError('receipt preview', e)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final size = MediaQuery.sizeOf(context);
    final page = !AppLayout.sidebar(context);
    final details = _details;
    final output = ref.read(receiptOutputProvider);

    final title = Row(
      children: [
        if (page) ...[const PhoneBackButton(), const SizedBox(width: 4)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.sample != null ? 'Sample receipt' : 'Receipt',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.sample != null
                    ? 'How receipts will look. No number is used.'
                    : 'Check it, then save, share or print.',
                style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ),
        if (!page)
          IconButton(
            key: const ValueKey('receipt-close'),
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, size: 20),
          ),
      ],
    );

    final Widget body;
    if (_error case final error?) {
      body = EmptyState(
        key: const ValueKey('receipt-error'),
        icon: Icons.receipt_long_outlined,
        title: 'No receipt yet',
        message: error,
        actionLabel: 'Try again',
        onAction: () => unawaited(_start()),
      );
    } else {
      final sheet = _Sheet(
        png: _png,
        paper: details.paper,
        failed: _previewFailed,
        waiting: widget.entry != null && _issued == null
            ? 'Getting the receipt number…'
            : 'Making the receipt…',
      );
      final controls = _Controls(
        issued: _issued,
        currency: ref.watch(currencyProvider),
        unprintable: [
          if (!printableOnReceipt(_payer.text)) 'the payer’s name',
          if (!printableOnReceipt(details.printedText)) 'the business details',
        ].join(' and '),
        sample: widget.sample != null,
        entry: widget.entry,
        payer: _payer,
        onPayer: _payerChanged,
        paper: details.paper,
        onPaper: (p) {
          setState(() {
            _paper = p;
            _stale = true;
          });
          unawaited(_render());
        },
        ready: _pdf != null && !_busy,
        busy: _busy,
        canPrint: _can.print,
        canShare: _can.share,
        onPrint: () => _do(output.print),
        onShare: () => _do(output.share),
        onSave: () => _do((pdf, name) => output.save(context, pdf, name)),
      );
      body = LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 720) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                SizedBox(
                  height: math.min(520, math.max(300, box.maxHeight * .55)),
                  child: sheet,
                ),
                const SizedBox(height: 16),
                controls,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  color: c.chrome,
                  padding: const EdgeInsets.all(24),
                  child: sheet,
                ),
              ),
              VerticalDivider(width: 1, color: c.border),
              SizedBox(
                width: 330,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                  child: controls,
                ),
              ),
            ],
          );
        },
      );
    }

    return ReportTheme(
      child: OwnPhoneBar(
        child: Dialog(
          key: const ValueKey('receipt-preview'),
          clipBehavior: Clip.antiAlias,
          insetPadding: page ? EdgeInsets.zero : const EdgeInsets.all(24),
          child: SizedBox(
            width: page ? double.infinity : math.min(1000, size.width - 48),
            height: page ? double.infinity : math.min(820, size.height * .92),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    page ? 4 : 24,
                    page ? 4 : 18,
                    12,
                    page ? 8 : 14,
                  ),
                  child: title,
                ),
                Divider(height: 1, color: c.border),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The first page, on a shadowed sheet of the paper's shape.
class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.png,
    required this.paper,
    required this.failed,
    required this.waiting,
  });

  final Uint8List? png;
  final ReceiptPaper paper;
  final bool failed;
  final String waiting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final png = this.png;
    final Widget inside;
    if (png != null) {
      inside = Image.memory(
        png,
        key: const ValueKey('receipt-page'),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
      );
    } else {
      inside = Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!failed)
                const LogoLoading(size: 20)
              else
                Icon(
                  Icons.picture_as_pdf_outlined,
                  size: 28,
                  color: const Color(0xFF66656E),
                ),
              const SizedBox(height: 10),
              Text(
                failed
                    ? 'The preview can’t be shown on this device. Save, '
                          'share or print still work.'
                    : waiting,
                key: const ValueKey('receipt-page-waiting'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: const Color(0xFF66656E),
                ),
              ),
            ],
          ),
        ),
      );
    }
    // A5 and A4 are the same shape.
    return Center(
      child: AspectRatio(
        aspectRatio: 1 / math.sqrt2,
        child: DecoratedBox(
          decoration: BoxDecoration(
            // Paper is white in both themes.
            color: Colors.white,
            borderRadius: BorderRadius.circular(Dt.rSm),
            border: Border.all(color: c.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Dt.rSm),
            child: inside,
          ),
        ),
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.issued,
    required this.currency,
    required this.unprintable,
    required this.sample,
    required this.entry,
    required this.payer,
    required this.onPayer,
    required this.paper,
    required this.onPaper,
    required this.ready,
    required this.busy,
    required this.canPrint,
    required this.canShare,
    required this.onPrint,
    required this.onShare,
    required this.onSave,
  });

  final IssuedReceipt? issued;
  final String currency;

  /// Where there are letters the receipt's font can't draw ("the payer’s
  /// name"); empty when none.
  final String unprintable;
  final bool sample;
  final RevenueEntry? entry;
  final TextEditingController payer;
  final ValueChanged<String> onPayer;
  final ReceiptPaper paper;
  final ValueChanged<ReceiptPaper> onPaper;
  final bool ready;
  final bool busy;
  final bool canPrint;
  final bool canShare;
  final VoidCallback onPrint;
  final VoidCallback onShare;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = Clarity.of(theme);
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.textMuted);
    final issued = this.issued;
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: c.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    Widget fact(String name, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 104, child: Text(name, style: muted)),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.text,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    final e = entry;
    final method = e == null ? 'M-Pesa' : paymentMethodOf(e.note);
    final code = e == null ? 'UK12AB34CD' : transactionCodeOf(e.note);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ToneTag(
              sample
                  ? 'Sample'
                  : issued == null
                  ? 'Numbering…'
                  : issued.label,
              key: const ValueKey('receipt-number'),
              tone: sample ? Tone.amber : Tone.blue,
              icon: Icons.tag,
            ),
            const SizedBox(width: 8),
            if (issued != null)
              Flexible(
                child: Text(
                  'Since ${DateFormat('d MMM y').format(issued.issuedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ),
          ],
        ),
        if (issued?.replaces case final old?) ...[
          const SizedBox(height: 8),
          Text(
            'Replaces ${receiptLabel(old)}: the amount was changed after that '
            'receipt was made.',
            key: const ValueKey('receipt-replaces'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: c.text,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          'Each payment keeps one number: printing it again gives the same '
          'receipt.',
          style: muted,
        ),
        const SizedBox(height: 18),
        label('Received from'),
        TextField(
          key: const ValueKey('receipt-payer'),
          controller: payer,
          onChanged: onPayer,
          maxLength: 80,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            isDense: true,
            hintText: 'Who paid',
            counterText: '',
          ),
        ),
        const SizedBox(height: 4),
        Text('Only on this receipt: the payment isn’t changed.', style: muted),
        if (unprintable.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            key: const ValueKey('receipt-unprintable'),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: c.warningBg,
              borderRadius: BorderRadius.circular(Dt.rSm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, size: 16, color: c.warningFg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Some letters in $unprintable can’t be printed on the '
                    'receipt. Write them in Latin letters (A–Z).',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: c.warningFg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        label('Paper'),
        SoftSegments<ReceiptPaper>(
          key: const ValueKey('receipt-paper'),
          expand: true,
          options: [
            for (final p in ReceiptPaper.values)
              (p, p.label, ValueKey('receipt-paper-${p.name}')),
          ],
          selected: paper,
          onChanged: onPaper,
        ),
        const SizedBox(height: 16),
        Divider(height: 1, color: c.borderSubtle),
        const SizedBox(height: 10),
        if (e != null) ...[
          fact(
            'Amount',
            formatMoney(
              issued?.amountCents ?? e.amountCents,
              issued == null || issued.currency.isEmpty
                  ? currency
                  : issued.currency,
            ),
          ),
          fact('Paid', DateFormat('d MMM y, HH:mm').format(e.createdAt)),
          if (e.purpose.isNotEmpty) fact('For', e.purpose),
        ],
        if (method != 'Not noted') fact('Method', method),
        if (code != null) fact('Code', code),
        const SizedBox(height: 18),
        if (canPrint)
          FilledButton.icon(
            key: const ValueKey('receipt-print'),
            onPressed: ready ? onPrint : null,
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const TrText('Print'),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (canShare) ...[
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('receipt-share'),
                  style: quietOutline(theme),
                  onPressed: ready ? onShare : null,
                  icon: const Icon(Icons.ios_share, size: 18),
                  label: const TrText('Share'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('receipt-save'),
                style: quietOutline(theme),
                onPressed: ready ? onSave : null,
                icon: busy
                    ? const LogoLoading(size: 14)
                    : const Icon(Icons.download_outlined, size: 18),
                label: const Text('Save PDF'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
