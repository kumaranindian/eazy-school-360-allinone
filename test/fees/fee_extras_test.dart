import 'package:eazy_school_360/features/fees/domain/fee_enums.dart';
import 'package:eazy_school_360/features/fees/domain/fee_extras.dart';
import 'package:eazy_school_360/features/fees/domain/invoice.dart';
import 'package:flutter_test/flutter_test.dart';

InvoiceLine _line(String name, int amount, {int discount = 0}) => InvoiceLine(
  assignmentId: 'a_$name',
  structureId: 's_$name',
  name: name,
  category: FeeCategory.tuition,
  amountMinor: amount,
  discountMinor: discount,
  chargeId: 'c_$name',
);

void main() {
  group('FEE-01-OBS-03 amount in words (Indian numbering)', () {
    test('rupees, thousands, lakhs, crores and paise', () {
      expect(AmountInWords.money(100000), 'Rupees One Thousand only');
      expect(
        AmountInWords.money(12345650),
        'Rupees One Lakh Twenty Three Thousand Four Hundred Fifty Six and '
        'Fifty Paise only',
      );
      expect(AmountInWords.money(1000000000), 'Rupees One Crore only');
      expect(AmountInWords.money(0), 'Rupees Zero only');
    });
  });

  group('FEE-01-OBS-03 fee-head breakdown on the receipt', () {
    final lines = [
      _line('Tuition', 50000, discount: 5000),
      _line('Bus', 20000),
    ];

    test('a first payment covers the heads in order', () {
      final c = ReceiptCoverage.allocate(
        lines,
        alreadySettledMinor: 0,
        amountMinor: 50000,
      );
      expect(c.map((e) => (e.name, e.amountMinor)), [
        ('Tuition', 45000),
        ('Bus', 5000),
      ]);
    });

    test('a later payment starts after what is already settled', () {
      final c = ReceiptCoverage.allocate(
        lines,
        alreadySettledMinor: 50000,
        amountMinor: 15000,
      );
      expect(c.map((e) => (e.name, e.amountMinor)), [('Bus', 15000)]);
    });
  });

  group('FEE-01-DEF-04 payment references', () {
    test(
      'only cheque / UPI / bank references are checked, case-insensitive',
      () {
        expect(PaymentReference.isChecked('UPI'), isTrue);
        expect(PaymentReference.isChecked('CASH'), isFalse);
        expect(
          PaymentReference.key('UPI', ' QA/123 '),
          PaymentReference.key('UPI', 'qa/123'),
        );
        expect(PaymentReference.key('UPI', 'QA/1'), 'UPI_qa%2F1');
      },
    );

    test('the warning names the receipt, amount and date', () {
      expect(
        PaymentReference.duplicateWarning(
          referenceNo: 'QA123456',
          receiptNumber: 'RCT-2026-000001',
          amount: '₹1,000',
          date: '28/11/2026',
        ),
        startsWith(
          'QA123456 is already on RCT-2026-000001 (₹1,000, 28/11/2026).',
        ),
      );
    });
  });

  group('FEE-01-OBS-01 late fee', () {
    test('nothing within the grace period, then flat once', () {
      const r = LateFeeRule(kind: 'FLAT', amountMinor: 10000, graceDays: 3);
      expect(r.feeOn('2026-11-10', '2026-11-13'), 0);
      expect(r.feeOn('2026-11-10', '2026-11-14'), 10000);
      expect(r.feeOn('2026-11-10', '2026-12-30'), 10000);
    });

    test('per day after the grace period, capped at the maximum', () {
      const r = LateFeeRule(
        kind: 'PER_DAY',
        amountMinor: 1000,
        graceDays: 2,
        maxMinor: 5000,
      );
      expect(r.feeOn('2026-11-10', '2026-11-14'), 2000);
      expect(r.feeOn('2026-11-10', '2026-12-10'), 5000);
    });

    test('settings are checked on the structure form', () {
      expect(
        LateFeeRule.problem(kind: 'FLAT', amountMinor: 0, graceDays: 0),
        'Enter the late fee amount.',
      );
      expect(
        LateFeeRule.problem(
          kind: 'FLAT',
          amountMinor: 1000,
          graceDays: 0,
          maxMinor: 500,
        ),
        'The maximum cannot be below the flat late fee.',
      );
      expect(
        LateFeeRule.problem(kind: 'PER_DAY', amountMinor: 100, graceDays: 400),
        'Grace period: 0 to 365 days.',
      );
    });

    test('round-trips through the stored map', () {
      const r = LateFeeRule(kind: 'PER_DAY', amountMinor: 100, graceDays: 1);
      final back = LateFeeRule.fromMap(r.toMap())!;
      expect(
        (back.kind, back.amountMinor, back.graceDays, back.maxMinor),
        ('PER_DAY', 100, 1, null),
      );
      expect(LateFeeRule.fromMap({'kind': 'FLAT', 'amountMinor': 0}), isNull);
    });
  });
}
