import 'package:flutter/material.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../shared/dates/school_date_picker.dart';
import '../../../attendance/domain/attendance_date.dart';
import '../../domain/fee_dates.dart';
import '../../domain/fee_enums.dart';
import '../../domain/money.dart';
import '../../domain/student_fee_assignment.dart';

/// FEE-01-DEF-02: "Cancel" / "Re-activate" a student's fee asks first and
/// needs a reason (written to the audit log by the server). Returns it.
Future<String?> askFeeStatusReason(
  BuildContext context, {
  required StudentFeeAssignment assignment,
  required String studentName,
}) {
  final cancel = assignment.isActive;
  return showDialog<String>(
    context: context,
    builder: (_) => _ReasonDialog(
      title: cancel
          ? 'Cancel ${assignment.structureName}?'
          : 'Re-activate ${assignment.structureName}?',
      message: cancel
          ? '$studentName will no longer be billed for this fee. Invoices '
                'already issued are not changed; unpaid ones must be voided '
                'or settled first.'
          : '$studentName will be billed for this fee again from the next '
                'invoice.',
      action: cancel ? 'Cancel fee' : 'Re-activate',
    ),
  );
}

class _ReasonDialog extends StatefulWidget {
  final String title;
  final String message;
  final String action;
  const _ReasonDialog({
    required this.title,
    required this.message,
    required this.action,
  });

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.message),
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: const ValueKey('fee-status-reason'),
          controller: _reason,
          autofocus: true,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(labelText: 'Reason', errorText: _error),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Go back'),
      ),
      FilledButton(
        key: const ValueKey('fee-status-confirm'),
        onPressed: () {
          final r = _reason.text.trim();
          if (r.length < 3) {
            setState(() => _error = 'Enter a reason (at least 3 characters).');
            return;
          }
          Navigator.of(context).pop(r);
        },
        child: Text(widget.action),
      ),
    ],
  );
}

/// What [showConcessionDialog] returns.
typedef ConcessionInput = ({
  ConcessionType type,
  int value,
  String reason,
  String approvedByName,
  String effectiveFromKey,
});

/// FEE-01-DEF-01: add / change the concession of a fee the student already
/// has: a percentage (0-100) or a fixed amount not above the fee, a reason,
/// who approved it and the date from which new invoices use it.
Future<ConcessionInput?> showConcessionDialog(
  BuildContext context, {
  required StudentFeeAssignment assignment,
  required int feeAmountMinor,
  required String currency,
  required String approverName,
}) => showDialog<ConcessionInput>(
  context: context,
  builder: (_) => _ConcessionDialog(
    assignment: assignment,
    feeAmountMinor: feeAmountMinor,
    currency: currency,
    approverName: approverName,
  ),
);

class _ConcessionDialog extends StatefulWidget {
  final StudentFeeAssignment assignment;
  final int feeAmountMinor;
  final String currency;
  final String approverName;
  const _ConcessionDialog({
    required this.assignment,
    required this.feeAmountMinor,
    required this.currency,
    required this.approverName,
  });

  @override
  State<_ConcessionDialog> createState() => _ConcessionDialogState();
}

class _ConcessionDialogState extends State<_ConcessionDialog> {
  late ConcessionType _type = widget.assignment.hasConcession
      ? widget.assignment.concessionType
      : ConcessionType.percent;
  late final _value = TextEditingController(
    text: !widget.assignment.hasConcession
        ? ''
        : widget.assignment.concessionType == ConcessionType.percent
        ? (widget.assignment.concessionValue / 100).toStringAsFixed(2)
        : Money.plain(
            widget.assignment.concessionValue,
            currency: widget.currency,
          ),
  );
  final _reason = TextEditingController();
  late final _approvedBy = TextEditingController(text: widget.approverName);
  DateTime _from = DateTime.parse(FeeDates.todayKey());
  String? _valueError;
  String? _reasonError;

  @override
  void dispose() {
    _value.dispose();
    _reason.dispose();
    _approvedBy.dispose();
    super.dispose();
  }

  /// The value in basis points (percent) or paise (fixed), or an error.
  ({int? value, String? error}) _parsed() {
    if (_type == ConcessionType.none) return (value: 0, error: null);
    final text = _value.text.trim();
    if (_type == ConcessionType.percent) {
      final n = double.tryParse(text);
      if (n == null || n <= 0 || n > 100) {
        return (value: null, error: 'Enter a percentage up to 100.');
      }
      return (value: (n * 100).round(), error: null);
    }
    final minor = Money.parseMinor(text, currency: widget.currency);
    if (minor == null || minor <= 0) {
      return (value: null, error: Money.invalidAmountMessage(widget.currency));
    }
    if (minor > widget.feeAmountMinor) {
      return (
        value: null,
        error:
            'The concession cannot be more than the fee '
            '(${Money.format(widget.feeAmountMinor, currency: widget.currency)}).',
      );
    }
    return (value: minor, error: null);
  }

  String _describe(String type, int value) => switch (type) {
    'PERCENT' => '${(value / 100).toStringAsFixed(2)}%',
    'FIXED' => Money.format(value, currency: widget.currency),
    _ => 'None',
  };

  @override
  Widget build(BuildContext context) {
    final history = widget.assignment.concessionHistory.reversed.toList();
    return AlertDialog(
      title: Text('Concession · ${widget.assignment.structureName}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Applies to invoices generated from the date below. Issued '
                'invoices keep their amounts (use Waive for those).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<ConcessionType>(
                key: const ValueKey('concession-type'),
                value: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Concession'),
                items: [
                  for (final c in ConcessionType.values)
                    DropdownMenuItem(value: c, child: Text(c.displayName)),
                ],
                onChanged: (v) => setState(() {
                  _type = v ?? _type;
                  _valueError = null;
                }),
              ),
              if (_type != ConcessionType.none) ...[
                const SizedBox(height: AppSpacing.sm),
                TextField(
                  key: const ValueKey('concession-value'),
                  controller: _value,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    if (_valueError != null) setState(() => _valueError = null);
                  },
                  decoration: InputDecoration(
                    labelText: _type == ConcessionType.percent
                        ? 'Percentage (0-100)'
                        : 'Amount per billing (${widget.currency})',
                    errorText: _valueError,
                    errorMaxLines: 3,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const ValueKey('concession-reason'),
                controller: _reason,
                onChanged: (_) {
                  if (_reasonError != null) setState(() => _reasonError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Reason',
                  errorText: _reasonError,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _approvedBy,
                decoration: const InputDecoration(labelText: 'Approved by'),
              ),
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton.icon(
                key: const ValueKey('concession-from'),
                icon: const Icon(Icons.event),
                label: Text(
                  'Applies from ${FeeDates.display(AttendanceDate.key(_from))}',
                ),
                onPressed: () async {
                  final picked = await showSchoolDatePicker(
                    context: context,
                    initialDate: _from,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => _from = picked);
                },
              ),
              if (history.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Text('History', style: Theme.of(context).textTheme.titleSmall),
                for (final h in history)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${_describe(h.previousType, h.previousValue)} → '
                      '${_describe(h.type, h.value)} from '
                      '${FeeDates.display(h.effectiveFromKey)}',
                    ),
                    subtitle: Text(
                      [
                        if ((h.reason ?? '').isNotEmpty) h.reason!,
                        if ((h.approvedByName ?? '').isNotEmpty)
                          'approved by ${h.approvedByName}',
                      ].join(' · '),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('concession-save'),
          onPressed: () {
            final p = _parsed();
            final reason = _reason.text.trim();
            setState(() {
              _valueError = p.error;
              _reasonError = reason.length < 3
                  ? 'Give a reason for the concession.'
                  : null;
            });
            if (p.error != null || _reasonError != null) return;
            Navigator.of(context).pop((
              type: _type,
              value: p.value!,
              reason: reason,
              approvedByName: _approvedBy.text.trim(),
              effectiveFromKey: AttendanceDate.key(_from),
            ));
          },
          child: const Text('Save concession'),
        ),
      ],
    );
  }
}
