import '../../../../core/regional/school_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../domain/fee_dates.dart';
import '../../domain/fee_enums.dart';
import '../../domain/fee_extras.dart';
import '../../domain/fee_repositories.dart';
import '../../domain/invoice.dart';
import '../../domain/money.dart';
import '../../domain/payment.dart';
import '../../domain/payment_rules.dart';
import '../providers/fee_providers.dart';
import '../../../../shared/forms/app_form.dart';
import '../../../../shared/dates/school_date_picker.dart';

Widget _footer(
  BuildContext context, {
  required bool busy,
  required String action,
  required VoidCallback onSubmit,
}) {
  return Wrap(
    alignment: WrapAlignment.end,
    spacing: AppSpacing.sm,
    children: [
      TextButton(
        onPressed: busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: busy ? null : onSubmit,
        child: busy
            ? const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(action),
      ),
    ],
  );
}

/// Collect a payment against one invoice.
///
/// The idempotency key is created once when the dialog opens and reused if
/// the submit is retried (or the button is pressed twice), so the same attempt
/// can never record two payments. Validation here (positive, not above the
/// balance, reference for non-cash) is for good messages — the repository's
/// transaction and `firestore.rules` enforce it again.
class CollectPaymentDialog extends ConsumerStatefulWidget {
  final String schoolId;
  final String branchId;
  final String collectorId;
  final String collectorName;
  final Invoice invoice;

  /// Shown as "Name (Role)" on the receipt.
  final String? collectorRole;

  const CollectPaymentDialog({
    super.key,
    required this.schoolId,
    required this.branchId,
    required this.collectorId,
    required this.collectorName,
    required this.invoice,
    this.collectorRole,
  });

  @override
  ConsumerState<CollectPaymentDialog> createState() =>
      _CollectPaymentDialogState();
}

class _CollectPaymentDialogState extends ConsumerState<CollectPaymentDialog> {
  final _key = newPaymentKey();
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: Money.plain(
      widget.invoice.balanceMinor,
      currency: widget.invoice.currency,
    ),
  );
  final _reference = TextEditingController();
  final _methodLabel = TextEditingController();
  final _notes = TextEditingController();
  // FEE-01-OBS-04: cheque details.
  final _bankName = TextEditingController();
  DateTime? _chequeDate;

  /// FEE-01-DEF-04: why a reference already on another payment is reused.
  String? _referenceNote;
  PaymentMethod _method = PaymentMethod.cash;
  late String _dateKey = FeeDates.todayKey();
  bool _busy = false;
  bool _confirming = false;

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final amount = Money.parseMinor(
      _amount.text,
      currency: widget.invoice.currency,
    )!;
    final problem = PaymentRules.checkCollect(
      status: widget.invoice.status,
      balanceMinor: widget.invoice.balanceMinor,
      amountMinor: amount,
      method: _method,
      methodLabel: _methodLabel.text,
      referenceNo: _reference.text,
      paymentDateKey: _dateKey,
      todayKey: FeeDates.todayKey(),
      currency: widget.invoice.currency,
    );
    if (problem != null) {
      context.showSnackBar(problem, isError: true);
      return;
    }
    // A double click must not open two confirmations (STU-01-DEF-01); the
    // payment id already makes a repeated request the same payment.
    if (_confirming) return;
    _confirming = true;
    final bool confirmed;
    try {
      if (!await _referenceAccepted()) return;
      confirmed = await _confirm(amount);
    } finally {
      _confirming = false;
    }
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(paymentRepositoryProvider)
          .collectPayment(
            CollectPaymentRequest(
              schoolId: widget.schoolId,
              branchId: widget.branchId,
              invoiceId: widget.invoice.invoiceId,
              paymentId: _key,
              amountMinor: amount,
              method: _method,
              methodLabel: _methodLabel.text,
              referenceNo: _reference.text,
              paymentDateKey: _dateKey,
              notes: _notes.text,
              collectorId: widget.collectorId,
              collectorName: widget.collectorName,
              collectorRole: widget.collectorRole,
              referenceNote: _referenceNote,
              bankName: _method == PaymentMethod.cheque ? _bankName.text : null,
              chequeDateKey:
                  _method == PaymentMethod.cheque && _chequeDate != null
                  ? FeeDates.todayKey(_chequeDate)
                  : null,
              // Receipt numbering follows the INVOICE's academic year, not
              // whichever year the screen happens to be showing.
              info: InvoiceSchoolInfo(
                schoolName: widget.invoice.schoolName,
                branchName: widget.invoice.branchName,
                academicYearName: widget.invoice.academicYearName,
                academicYearStartYear: widget.invoice.numberYear,
                currency: widget.invoice.currency,
              ),
            ),
          );
      if (mounted) {
        notifyFeeDataChanged(context);
        Navigator.of(context).pop(_key);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        context.showSnackBar(userMessageFor(error), isError: true);
      }
    }
  }

  /// FEE-01-DEF-04: "QA123456 is already on RCT-2026-000001 (₹1,000,
  /// 28/11/2026). Record anyway?" - going on needs a note.
  Future<bool> _referenceAccepted() async {
    _referenceNote = null;
    final reference = _reference.text.trim();
    if (reference.isEmpty || !PaymentReference.isChecked(_method.wireValue)) {
      return true;
    }
    final used = await ref
        .read(paymentRepositoryProvider)
        .findReferenceUse(
          schoolId: widget.schoolId,
          methodWire: _method.wireValue,
          referenceNo: reference,
        );
    if (used == null || !mounted) return used == null;
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _DuplicateReferenceDialog(
        warning: PaymentReference.duplicateWarning(
          referenceNo: reference,
          receiptNumber: used.receiptNumber,
          amount: Money.format(
            used.amountMinor,
            currency: widget.invoice.currency,
          ),
          date: FeeDates.display(used.paymentDateKey),
        ),
      ),
    );
    if (note == null) return false;
    _referenceNote = note;
    return true;
  }

  /// Last look before money is recorded; a payment can only be reversed, not
  /// edited, so the details are spelled out first.
  Future<bool> _confirm(int amountMinor) async {
    final invoice = widget.invoice;
    final method = _method == PaymentMethod.other
        ? _methodLabel.text.trim()
        : _method.displayName;
    final reference = _reference.text.trim();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Record this payment?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${invoice.invoiceNumber} · ${invoice.studentName}'),
            const SizedBox(height: AppSpacing.sm),
            Text(
              Money.format(amountMinor, currency: invoice.currency),
              style: context.textStyles.headlineSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text('Method: $method'),
            if (reference.isNotEmpty && _method.needsReference)
              Text('Reference: $reference'),
            Text('Date: ${FeeDates.display(_dateKey)}'),
            if (amountMinor < invoice.balanceMinor)
              Text(
                'Balance after payment: ${Money.format(invoice.balanceMinor - amountMinor, currency: invoice.currency)}',
              ),
            const SizedBox(height: AppSpacing.sm),
            const Text('A recorded payment cannot be edited — only reversed.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  void dispose() {
    for (final c in [_amount, _reference, _methodLabel, _notes, _bankName]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final invoice = widget.invoice;
    return AppForm(
      formKey: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Collect payment', style: context.textStyles.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${invoice.invoiceNumber} · ${invoice.studentName}',
            style: context.textStyles.bodySmall,
          ),
          Text(
            'Balance due: ${Money.format(invoice.balanceMinor, currency: invoice.currency)}',
            style: context.textStyles.titleSmall,
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            controller: _amount,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Amount (${invoice.currency})',
              helperText:
                  'Partial payments are fine; not more than the balance.',
            ),
            validator: (v) {
              final minor = Money.parseMinor(
                v ?? '',
                currency: invoice.currency,
              );
              if (minor == null) {
                return Money.invalidAmountMessage(invoice.currency);
              }
              if (minor <= 0) return 'Enter an amount greater than zero.';
              if (minor > invoice.balanceMinor) {
                return 'More than the balance due.';
              }
              return null;
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          DropdownButtonFormField<PaymentMethod>(
            isExpanded: true,
            value: _method,
            decoration: const InputDecoration(labelText: 'Payment method'),
            items: [
              for (final m in PaymentMethod.values)
                DropdownMenuItem(value: m, child: Text(m.displayName)),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() => _method = v ?? _method),
          ),
          if (_method == PaymentMethod.other) ...[
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              controller: _methodLabel,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Method name'),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Name the payment method.' : null,
            ),
          ],
          if (_method.needsReference) ...[
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              controller: _reference,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: _method == PaymentMethod.cheque
                    ? 'Cheque number'
                    : 'Transaction / reference number',
              ),
              validator: (v) => (v ?? '').trim().length < 3
                  ? 'Enter the reference number.'
                  : null,
            ),
          ],
          if (_method == PaymentMethod.cheque) ...[
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              key: const ValueKey('cheque-bank'),
              controller: _bankName,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Bank name'),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter the bank name.' : null,
            ),
            const SizedBox(height: AppSpacing.sm),
            FormField<DateTime>(
              validator: (_) =>
                  _chequeDate == null ? 'Choose the cheque date.' : null,
              builder: (state) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('cheque-date'),
                    icon: const Icon(Icons.event),
                    label: Text(
                      _chequeDate == null
                          ? 'Cheque date'
                          : 'Cheque date: ${FeeDates.display(FeeDates.todayKey(_chequeDate))}',
                    ),
                    onPressed: _busy
                        ? null
                        : () async {
                            final now = SchoolTime.wallNow();
                            final picked = await showSchoolDatePicker(
                              context: context,
                              initialDate: _chequeDate ?? now,
                              firstDate: DateTime(now.year - 1),
                              lastDate: DateTime(now.year + 1),
                            );
                            if (picked != null) {
                              setState(() => _chequeDate = picked);
                              state.didChange(picked);
                            }
                          },
                  ),
                  if (state.errorText != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        state.errorText!,
                        style: TextStyle(color: context.colors.error),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'A cheque is recorded as Received; mark it Cleared or Bounced '
                'from Payments once the bank confirms.',
                style: context.textStyles.bodySmall,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    final now = SchoolTime.wallNow();
                    final picked = await showSchoolDatePicker(
                      context: context,
                      initialDate: now,
                      firstDate: DateTime(now.year - 1),
                      lastDate: now,
                    );
                    if (picked != null) {
                      setState(() => _dateKey = FeeDates.todayKey(picked));
                    }
                  },
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text('Payment date: ${FeeDates.display(_dateKey)}'),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            controller: _notes,
            enabled: !_busy,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Notes (optional)'),
          ),
          const SizedBox(height: AppSpacing.md),
          _footer(
            context,
            busy: _busy,
            action: 'Record payment',
            onSubmit: _submit,
          ),
        ],
      ),
    );
  }
}

/// Asks for a reason (and optionally an amount) for a sensitive action:
/// waiver, void, reversal/refund.
class ReasonDialog extends StatefulWidget {
  final String title;
  final String? description;
  final String actionLabel;
  final bool destructive;
  final String? amountLabel;
  final int? maxAmountMinor;
  final String currency;
  final List<ReversalKind>? kinds;

  /// Does the work. Throws on failure (shown to the user); the dialog closes on success.
  final Future<void> Function(
    String reason,
    int? amountMinor,
    ReversalKind? kind,
  )
  onConfirm;

  const ReasonDialog({
    super.key,
    required this.title,
    this.description,
    required this.actionLabel,
    this.destructive = false,
    this.amountLabel,
    this.maxAmountMinor,
    required this.currency,
    this.kinds,
    required this.onConfirm,
  });

  @override
  State<ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<ReasonDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late final _amount = TextEditingController(
    text: widget.maxAmountMinor == null
        ? ''
        : Money.plain(widget.maxAmountMinor!, currency: widget.currency),
  );
  late ReversalKind? _kind = widget.kinds?.first;
  bool _busy = false;

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    try {
      await widget.onConfirm(
        _reason.text.trim(),
        widget.amountLabel == null
            ? null
            : Money.parseMinor(_amount.text, currency: widget.currency),
        _kind,
      );
      if (mounted) {
        notifyFeeDataChanged(context);
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        context.showSnackBar(userMessageFor(error), isError: true);
      }
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppForm(
      formKey: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: context.textStyles.titleLarge),
          if (widget.description != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(widget.description!),
            ),
          const SizedBox(height: AppSpacing.md),
          if (widget.kinds != null) ...[
            DropdownButtonFormField<ReversalKind>(
              isExpanded: true,
              value: _kind,
              decoration: const InputDecoration(
                labelText: 'Type',
                helperText:
                    'Reversal: recorded in error. Refund: money returned.',
              ),
              items: [
                for (final k in widget.kinds!)
                  DropdownMenuItem(value: k, child: Text(k.displayName)),
              ],
              onChanged: _busy ? null : (v) => setState(() => _kind = v),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (widget.amountLabel != null) ...[
            TextFormField(
              controller: _amount,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: widget.amountLabel),
              validator: (v) {
                final minor = Money.parseMinor(
                  v ?? '',
                  currency: widget.currency,
                );
                if (minor == null || minor <= 0) {
                  return 'Enter an amount greater than zero.';
                }
                if (widget.maxAmountMinor != null &&
                    minor > widget.maxAmountMinor!) {
                  return 'More than ${Money.format(widget.maxAmountMinor!, currency: widget.currency)}.';
                }
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          TextFormField(
            controller: _reason,
            enabled: !_busy,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'Reason (recorded in the audit log)',
            ),
            validator: (v) =>
                (v ?? '').trim().length < 3 ? 'Give a reason.' : null,
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            children: [
              TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: widget.destructive
                    ? FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error,
                      )
                    : null,
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(widget.actionLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Convenience used by tests and pages: whether a payment can still be reversed.
bool canReverse(Payment payment) => payment.isActive;

/// FEE-01-DEF-04: the reference is already on an active payment. Returns the
/// note to record with the new one, or null to go back.
class _DuplicateReferenceDialog extends StatefulWidget {
  final String warning;
  const _DuplicateReferenceDialog({required this.warning});

  @override
  State<_DuplicateReferenceDialog> createState() =>
      _DuplicateReferenceDialogState();
}

class _DuplicateReferenceDialogState extends State<_DuplicateReferenceDialog> {
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('duplicate-reference'),
    title: const Text('Reference already used'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.warning),
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: const ValueKey('duplicate-reference-note'),
          controller: _note,
          autofocus: true,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: 'Note (why it is recorded again)',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Go back'),
      ),
      FilledButton(
        key: const ValueKey('duplicate-reference-confirm'),
        onPressed: () {
          final n = _note.text.trim();
          if (n.length < 3) {
            setState(() => _error = 'Add a note (at least 3 characters).');
            return;
          }
          Navigator.of(context).pop(n);
        },
        child: const Text('Record anyway'),
      ),
    ],
  );
}
