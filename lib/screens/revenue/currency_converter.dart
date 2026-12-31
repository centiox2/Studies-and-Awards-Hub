import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_theme.dart';
import '../../repositories/revenue_repository.dart';
import '../../services/exchange_rates.dart';
import '../../widgets/app_select.dart';
import '../../widgets/motion.dart';
import '../../widgets/panels.dart';
import '../../widgets/parts/parts.dart';

/// What an amount is in the other currencies, at the day's rates. Pressing a
/// currency turns it round: that amount becomes the one typed.
class CurrencyConverter extends ConsumerStatefulWidget {
  const CurrencyConverter({super.key});

  @override
  ConsumerState<CurrencyConverter> createState() => _CurrencyConverterState();
}

class _CurrencyConverterState extends ConsumerState<CurrencyConverter> {
  final _amount = TextEditingController(text: '1,000');
  Money _from = Money.kes;

  static final _money = NumberFormat('#,##0.00', 'en');

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _turnTo(Money to, double amount) => setState(() {
    _from = to;
    _amount.text = _money.format(amount);
  });

  /// "today at 03:02", "yesterday…", "29 Dec".
  static String _when(DateTime at) {
    final now = DateTime.now();
    if (DateUtils.isSameDay(at, now)) {
      return 'today at ${DateFormat('HH:mm').format(at)}';
    }
    return DateFormat('d MMM, HH:mm').format(at);
  }

  /// Small rates need their digits: "0.0119", "84.35".
  static String _rate(double r) =>
      NumberFormat(r >= 1 ? '#,##0.00' : '0.0000', 'en').format(r);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(exchangeRatesProvider);
    final rates = state.rates;
    final cents = RevenueRepository.parseAmount(_amount.text);
    final again = AppIconButton(
      AppIcons.refresh,
      key: const ValueKey('rates-refresh'),
      name: 'Read the rates again',
      small: true,
      onPressed: state.loading
          ? null
          : ref.read(exchangeRatesProvider.notifier).refresh,
    );
    final typed = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: AppField(
            'Amount',
            error: cents == null && _amount.text.trim().isNotEmpty
                ? 'Like 1500 or 1,500.50'
                : null,
            child: TextField(
              key: const ValueKey('converter-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        const SizedBox(width: Dt.s12),
        Expanded(
          flex: 2,
          child: AppField(
            'From',
            child: AppSelect<Money>(
              key: const ValueKey('converter-from'),
              value: _from,
              isExpanded: true,
              items: [
                for (final m in Money.values)
                  DropdownMenuItem(value: m, child: Text(m.short)),
              ],
              onChanged: (m) => setState(() => _from = m ?? _from),
            ),
          ),
        ),
      ],
    );
    return AppPanel(
      key: const ValueKey('currency-converter'),
      title: 'Currency converter',
      compactHeader: true,
      trailingWidget: again,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: typed,
          ),
          if (rates == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: state.failed
                  ? AppNote(
                      key: const ValueKey('rates-failed'),
                      title: 'Couldn’t get the rates',
                      text: 'Check the connection.',
                      tone: Tone.red,
                      action: AppButton(
                        'Try again',
                        size: ButtonSize.small,
                        onPressed: ref
                            .read(exchangeRatesProvider.notifier)
                            .refresh,
                      ),
                    )
                  : const Skeleton(lines: 4),
            )
          else ...[
            AppRows(
              edge: false,
              children: [
                for (final m in Money.values)
                  if (m != _from)
                    Tooltip(
                      message: 'Turn round: from ${m.label}',
                      waitDuration: const Duration(milliseconds: 600),
                      child: _Line(
                        key: ValueKey('converter-${m.code}'),
                        money: m,
                        amount: cents == null
                            ? '–'
                            : _money.format(
                                rates.convert(cents / 100, _from, m),
                              ),
                        // Always the way that gives a number one can say.
                        rate: rates.rate(m, _from) >= 1
                            ? '1 ${m.short} = ${_rate(rates.rate(m, _from))} '
                                  '${_from.short}'
                            : '1 ${_from.short} = '
                                  '${_rate(rates.rate(_from, m))} ${m.short}',
                        onTap: cents == null
                            ? null
                            : () => _turnTo(
                                m,
                                rates.convert(cents / 100, _from, m),
                              ),
                      ),
                    ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 12),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Dt.s4,
                children: [
                  Text(
                    state.failed || rates.stale(DateTime.now())
                        ? 'Offline: rates from ${_when(rates.at)}.'
                        : 'Rates from ${_when(rates.at)}, new ones each day.',
                    key: const ValueKey('rates-when'),
                    style: theme.textTheme.bodySmall,
                  ),
                  AppButton(
                    'Rates By Exchange Rate API',
                    kind: ButtonKind.quiet,
                    size: ButtonSize.small,
                    onPressed: () => launchUrl(
                      Uri.https('www.exchangerate-api.com'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.money,
    required this.amount,
    required this.rate,
    required this.onTap,
  });

  final Money money;
  final String amount;
  final String rate;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      money.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      rate,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Dt.tab(theme.textTheme.bodySmall!),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Dt.s12),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${money.short} $amount',
                    maxLines: 1,
                    style: Dt.tab(theme.textTheme.bodyMedium!)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
