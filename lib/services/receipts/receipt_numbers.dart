import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/cloud_sync.dart';
import '../cloud/cloud_api.dart' show CloudException;

/// A receipt as the online database numbered it.
class IssuedReceipt {
  const IssuedReceipt({
    required this.number,
    required this.issuedAt,
    required this.amountCents,
    required this.currency,
    this.issuedBy = '',
    this.replaces,
  });

  /// 1, 2, 3… across the whole business, never reused.
  final int number;

  /// When the number was given (reprints keep it).
  final DateTime issuedAt;

  /// The amount it was made for.
  final int amountCents;

  /// The currency label it was made in (printed, not today's setting).
  final String currency;

  /// Who made the receipt (printed as "Issued by").
  final String issuedBy;

  /// The number of the receipt this one replaces (the payment's amount was
  /// changed after that one was made).
  final int? replaces;

  /// "RCT-000123".
  String get label => receiptLabel(number);

  factory IssuedReceipt.fromJson(Map<String, Object?> j) => IssuedReceipt(
    number: (j['no']! as num).toInt(),
    issuedAt:
        DateTime.tryParse(j['issued_at'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    amountCents: (j['amount_cents']! as num).toInt(),
    currency: (j['currency'] as String? ?? '').trim(),
    issuedBy: (j['issued_by_name'] as String? ?? '').trim(),
    replaces: (j['replaces'] as num?)?.toInt(),
  );
}

/// How a receipt number is printed.
String receiptLabel(int number) => 'RCT-${number.toString().padLeft(6, '0')}';

/// Hands out receipt numbers. They come from the online database, so the
/// same payment gets the same number on every device and two receipts never
/// share one; a number fetched once is kept for the rest of the session.
class ReceiptNumbers {
  ReceiptNumbers(this._call);

  final Future<Object?> Function(String name, [Map<String, Object?>? params])
  _call;
  final _kept = <(int, int), IssuedReceipt>{};

  /// The receipt for payment [revenueId] of [amountCents] (as this device
  /// has it) in [currency]: the one it has, or a new number when it has
  /// none or its amount was changed since. Throws [ReceiptRefused] with
  /// words to show, whatever went wrong.
  Future<IssuedReceipt> issue(
    int revenueId, {
    required int amountCents,
    required String currency,
  }) async {
    final key = (revenueId, amountCents);
    if (_kept[key] case final r?) return r;
    try {
      final reply = await _call('receipt_issue', {
        'p_revenue': revenueId,
        'p_amount_cents': amountCents,
        'p_currency': currency,
      });
      final r = IssuedReceipt.fromJson((reply! as Map).cast<String, Object?>());
      // One made for an earlier amount is replaced by this: should the amount
      // go back to what it was, that one isn't handed out again.
      _kept.removeWhere((k, _) => k.$1 == revenueId);
      return _kept[key] = r;
    } on CloudException catch (e) {
      throw ReceiptRefused(_why(e));
    } on TimeoutException {
      throw const ReceiptRefused(offline);
    } on Exception {
      // No answer at all (no network, the server unreachable).
      throw const ReceiptRefused(offline);
    } catch (_) {
      // An answer of an unexpected shape.
      throw const ReceiptRefused(_other);
    }
  }

  static const offline =
      'No connection. Receipt numbers come from the online database so each '
      'payment keeps one number: connect and try again.';

  static const _other = 'Couldn’t get a receipt number. Try again in a moment.';

  static const notSynced =
      'This payment hasn’t finished syncing. Wait a moment for it to sync, '
      'then try again.';

  static String _why(CloudException e) {
    // The server's own refusals arrive as the whole message.
    final said = (e.detail ?? '').trim();
    bool hit(String code) => e.code == code || said == code;
    if (hit('unknown_payment')) {
      return 'This payment hasn’t reached the online database yet. Wait a '
          'moment for it to sync, then try again.';
    }
    if (hit('not_synced')) return notSynced;
    if (hit('refund_no_receipt')) {
      return 'Refunds don’t get receipts.';
    }
    if (hit('not_allowed')) {
      return 'Only people who see all transactions can make receipts.';
    }
    if (hit('needs_update')) {
      return 'Receipts aren’t set up in the online database yet. Ask the '
          'admin to update it.';
    }
    if (hit('not_signed_in')) {
      return 'Sign in again to make receipts.';
    }
    if (hit('network') || hit('offline') || hit('timeout')) return offline;
    return _other;
  }
}

/// Words for why a receipt couldn't be made.
class ReceiptRefused implements Exception {
  const ReceiptRefused(this.message);
  final String message;

  @override
  String toString() => message;
}

final receiptNumbersProvider = Provider<ReceiptNumbers>(
  (ref) => ReceiptNumbers(ref.read(cloudSyncProvider.notifier).callAsUser),
);
