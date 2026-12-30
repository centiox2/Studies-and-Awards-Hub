import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../revenue/payment_links.dart' show paymentLabel, pickPayment;

/// What a checklist needs to link payments to its steps.
class ChecklistLinks {
  const ChecklistLinks({this.pickPayment, this.paymentName});

  /// A payment's id; null: this person doesn't see transactions.
  final Future<int?> Function(BuildContext context, Set<int> chosen)?
  pickPayment;

  /// How a payment reads ("KSh 1,500 · 12 Mar · Mary W"); null for those
  /// who don't see transactions, or when it isn't on this device.
  final String? Function(int id)? paymentName;

  bool get seesPayments => pickPayment != null;
}

/// The links for a checklist, for whoever is signed in here. [reference]:
/// the task's students, to start a payment search with.
ChecklistLinks checklistLinks(WidgetRef ref, {String reference = ''}) {
  final sees = ref.read(seesTransactionsProvider);
  return ChecklistLinks(
    pickPayment: !sees
        ? null
        : (context, chosen) async => (await pickPayment(
            context,
            chosen: chosen,
            reference: reference,
          ))?.id,
    paymentName: !sees
        ? null
        : (id) => switch (ref.read(revenueRepositoryProvider).entry(id)) {
            final e? => paymentLabel(e, ref.read(currencyProvider)),
            null => null,
          },
  );
}
