import 'package:flutter/material.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../domain/money.dart';
import '../../domain/payment.dart';

/// What [askChequeOutcome] returns.
typedef ChequeOutcome = ({bool cleared, String? note, int bounceChargeMinor});

/// FEE-01-OBS-04: a RECEIVED cheque is marked Cleared, or Bounced (which
/// reverses the payment on the server and can add a bounce charge).
Future<ChequeOutcome?> askChequeOutcome(
  BuildContext context, {
  required Payment payment,
  required bool cleared,
  required String currency,
}) => showDialog<ChequeOutcome>(
  context: context,
  builder: (_) =>
      _ChequeDialog(payment: payment, cleared: cleared, currency: currency),
);

class _ChequeDialog extends StatefulWidget {
  final Payment payment;
  final bool cleared;
  final String currency;
  const _ChequeDialog({
    required this.payment,
    required this.cleared,
    required this.currency,
  });

  @override
  State<_ChequeDialog> createState() => _ChequeDialogState();
}

class _ChequeDialogState extends State<_ChequeDialog> {
  final _note = TextEditingController();
  final _charge = TextEditingController();
  String? _noteError;
  String? _chargeError;

  @override
  void dispose() {
    _note.dispose();
    _charge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.payment;
    final currency = widget.currency;
    final amount = Money.format(p.amountMinor, currency: currency);
    return AlertDialog(
      title: Text(
        widget.cleared
            ? 'Mark cheque ${p.referenceNo ?? ''} cleared?'
            : 'Mark cheque ${p.referenceNo ?? ''} bounced?',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.cleared
                ? '$amount (${p.receiptNumber}) has reached the school account.'
                : '$amount (${p.receiptNumber}) will be reversed and the '
                      'invoice will owe it again. The receipt is kept, marked '
                      'reversed.',
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            key: const ValueKey('cheque-note'),
            controller: _note,
            decoration: InputDecoration(
              labelText: widget.cleared ? 'Note (optional)' : 'Reason',
              errorText: _noteError,
            ),
          ),
          if (!widget.cleared) ...[
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('cheque-bounce-charge'),
              controller: _charge,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Bounce charge (optional, $currency)',
                helperText: 'Added to the invoice as a separate line.',
                errorText: _chargeError,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Go back'),
        ),
        FilledButton(
          key: const ValueKey('cheque-confirm'),
          onPressed: () {
            final note = _note.text.trim();
            var charge = 0;
            String? noteError;
            String? chargeError;
            if (!widget.cleared && note.length < 3) {
              noteError = 'Give the reason (at least 3 characters).';
            }
            if (!widget.cleared && _charge.text.trim().isNotEmpty) {
              final m = Money.parseMinor(
                _charge.text,
                currency: widget.currency,
              );
              if (m == null || m < 0) {
                chargeError = Money.invalidAmountMessage(widget.currency);
              } else {
                charge = m;
              }
            }
            setState(() {
              _noteError = noteError;
              _chargeError = chargeError;
            });
            if (noteError != null || chargeError != null) return;
            Navigator.of(context).pop((
              cleared: widget.cleared,
              note: note.isEmpty ? null : note,
              bounceChargeMinor: charge,
            ));
          },
          child: Text(widget.cleared ? 'Mark cleared' : 'Mark bounced'),
        ),
      ],
    );
  }
}
