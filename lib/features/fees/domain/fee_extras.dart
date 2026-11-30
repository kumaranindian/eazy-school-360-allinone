import 'invoice.dart';

/// FEE-01-DEF-04: a reused cheque / UPI / bank-transfer reference. The key of
/// `schools/{s}/paymentRefs/{key}` (the rules compute the same).
abstract final class PaymentReference {
  static const checkedMethods = {'UPI', 'BANK_TRANSFER', 'CHEQUE'};

  static bool isChecked(String methodWire) =>
      checkedMethods.contains(methodWire);

  static String key(String methodWire, String referenceNo) =>
      '${methodWire}_${referenceNo.trim().toLowerCase().replaceAll('/', '%2F')}';

  /// "QA123456 is already on RCT-2026-000001 (₹1,000, 28/11/2026). Record
  /// anyway?"
  static String duplicateWarning({
    required String referenceNo,
    required String receiptNumber,
    required String amount,
    required String date,
  }) =>
      '${referenceNo.trim()} is already on $receiptNumber ($amount, $date). '
      'Record anyway?';
}

/// One fee head a payment pays towards (receipt breakdown, FEE-01-OBS-03).
class ReceiptLine {
  final String name;
  final int amountMinor;
  const ReceiptLine(this.name, this.amountMinor);

  Map<String, dynamic> toMap() => {'name': name, 'amountMinor': amountMinor};

  factory ReceiptLine.fromMap(Map<String, dynamic> m) => ReceiptLine(
    m['name'] as String? ?? '',
    (m['amountMinor'] as num?)?.toInt() ?? 0,
  );
}

/// What a payment covers: the invoice lines in order, after what was already
/// paid or waived (FEE-01-OBS-03). Integer paise, nothing lost or invented:
/// the parts add up to the payment.
abstract final class ReceiptCoverage {
  static List<ReceiptLine> allocate(
    List<InvoiceLine> lines, {
    required int alreadySettledMinor,
    required int amountMinor,
  }) {
    var skip = alreadySettledMinor < 0 ? 0 : alreadySettledMinor;
    var left = amountMinor;
    final out = <ReceiptLine>[];
    for (final l in lines) {
      if (left <= 0) break;
      var net = l.netMinor;
      if (net <= 0) continue;
      if (skip >= net) {
        skip -= net;
        continue;
      }
      net -= skip;
      skip = 0;
      final take = net < left ? net : left;
      out.add(ReceiptLine(l.name, take));
      left -= take;
    }
    if (left > 0) out.add(ReceiptLine('Other', left));
    return out;
  }
}

/// "Rupees One Thousand only" (Indian numbering: thousand, lakh, crore).
abstract final class AmountInWords {
  static const _ones = [
    '',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen',
  ];
  static const _tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety',
  ];

  static String _below100(int n) => n < 20
      ? _ones[n]
      : '${_tens[n ~/ 10]}${n % 10 == 0 ? '' : ' ${_ones[n % 10]}'}';

  static String _below1000(int n) {
    final h = n ~/ 100;
    final r = n % 100;
    return [
      if (h > 0) '${_ones[h]} Hundred',
      if (r > 0) _below100(r),
    ].join(' ');
  }

  /// A whole number in words, Indian grouping.
  static String number(int n) {
    if (n == 0) return 'Zero';
    final parts = <String>[];
    final crore = n ~/ 10000000;
    n %= 10000000;
    final lakh = n ~/ 100000;
    n %= 100000;
    final thousand = n ~/ 1000;
    n %= 1000;
    if (crore > 0) parts.add('${number(crore)} Crore');
    if (lakh > 0) parts.add('${_below100(lakh)} Lakh');
    if (thousand > 0) parts.add('${_below100(thousand)} Thousand');
    if (n > 0) parts.add(_below1000(n));
    return parts.join(' ');
  }

  /// INR paise as "Rupees ... [and ... Paise] only"; other currencies get the
  /// number in words with their code.
  static String money(int minor, {String currency = 'INR'}) {
    final whole = minor ~/ 100;
    final fraction = minor % 100;
    if (currency != 'INR') {
      return '$currency ${number(whole)}'
          '${fraction > 0 ? ' and ${number(fraction)} cents' : ''} only';
    }
    return 'Rupees ${number(whole)}'
        '${fraction > 0 ? ' and ${number(fraction)} Paise' : ''} only';
  }
}

/// FEE-01-OBS-01: a fee head's late fee (mirrors `lateFeeFor` in
/// functions/fees_ops.js, which applies it daily).
class LateFeeRule {
  /// FLAT or PER_DAY.
  final String kind;
  final int amountMinor;
  final int graceDays;
  final int? maxMinor;

  const LateFeeRule({
    required this.kind,
    required this.amountMinor,
    this.graceDays = 0,
    this.maxMinor,
  });

  static LateFeeRule? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final amount = (raw['amountMinor'] as num?)?.toInt() ?? 0;
    if ((kind != 'FLAT' && kind != 'PER_DAY') || amount <= 0) return null;
    return LateFeeRule(
      kind: kind as String,
      amountMinor: amount,
      graceDays: (raw['graceDays'] as num?)?.toInt() ?? 0,
      maxMinor: (raw['maxMinor'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toMap() => {
    'kind': kind,
    'amountMinor': amountMinor,
    'graceDays': graceDays,
    'maxMinor': maxMinor,
  };

  /// Problems with the settings (structure form), or null.
  static String? problem({
    required String kind,
    required int? amountMinor,
    required int? graceDays,
    int? maxMinor,
  }) {
    if (amountMinor == null || amountMinor <= 0) {
      return 'Enter the late fee amount.';
    }
    if (graceDays == null || graceDays < 0 || graceDays > 365) {
      return 'Grace period: 0 to 365 days.';
    }
    if (maxMinor != null && maxMinor <= 0) {
      return 'The maximum must be above 0.';
    }
    if (maxMinor != null && kind == 'FLAT' && maxMinor < amountMinor) {
      return 'The maximum cannot be below the flat late fee.';
    }
    return null;
  }

  /// The late fee on [todayKey] for an invoice due on [dueKey].
  int feeOn(String dueKey, String todayKey) {
    final due = DateTime.tryParse('${dueKey}T00:00:00Z');
    final today = DateTime.tryParse('${todayKey}T00:00:00Z');
    if (due == null || today == null) return 0;
    final daysLate = today.difference(due).inDays;
    if (daysLate <= graceDays) return 0;
    final fee = kind == 'FLAT'
        ? amountMinor
        : amountMinor * (daysLate - graceDays);
    final cap = maxMinor;
    return cap == null || fee < cap ? fee : cap;
  }
}

/// One change of a fee's concession (FEE-01-DEF-01), kept on the assignment.
class ConcessionChange {
  final String type;
  final int value;
  final String? reason;
  final String effectiveFromKey;
  final String? approvedByName;
  final DateTime? at;

  /// The concession before this change.
  final String previousType;
  final int previousValue;

  const ConcessionChange({
    required this.type,
    required this.value,
    this.reason,
    required this.effectiveFromKey,
    this.approvedByName,
    this.at,
    this.previousType = 'NONE',
    this.previousValue = 0,
  });

  factory ConcessionChange.fromMap(Map<String, dynamic> m) {
    final prev = (m['previous'] as Map?) ?? const {};
    final at = m['at'];
    return ConcessionChange(
      type: m['type'] as String? ?? 'NONE',
      value: (m['value'] as num?)?.toInt() ?? 0,
      reason: m['reason'] as String?,
      effectiveFromKey: m['effectiveFromKey'] as String? ?? '0000-00-00',
      approvedByName: m['approvedByName'] as String?,
      at: at is DateTime ? at : (at == null ? null : (at as dynamic).toDate()),
      previousType: prev['type'] as String? ?? 'NONE',
      previousValue: (prev['value'] as num?)?.toInt() ?? 0,
    );
  }
}
