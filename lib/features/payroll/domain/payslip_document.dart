/// A payslip as printed and as a staff member reads it, phase P4. Built from
/// the server's answer; nothing is recomputed here.
library;

import '../../expenses/domain/expense.dart' show PaymentMode;
import 'payroll.dart';
import 'payroll_preview.dart' show UnmarkedDays, paidDaysText, totalDaysFrom;
import 'payroll_run.dart';
import 'payslip_attendance.dart';

class PayslipDocLine {
  final String name;
  final PayKind kind;
  final int amountMinor;

  /// What the structure said before attendance reduced it (equal to
  /// [amountMinor] when nothing was cut, and for one-off items).
  final int plannedMinor;
  final bool oneOff;

  const PayslipDocLine({
    required this.name,
    required this.kind,
    required this.amountMinor,
    required this.plannedMinor,
    this.oneOff = false,
  });

  bool get reduced => !oneOff && plannedMinor != amountMinor;
}

class PayslipDocument {
  final String schoolName;
  final String branchName;
  final String staffName;
  final String employeeCode;

  /// `yyyy-mm`.
  final String period;
  final String currency;
  final String? paidDate;
  final String? paymentMode;
  final int workingDays;

  /// The days pay was counted over: the calendar days of the month
  /// (holidays and weekly offs are paid), or the school days on older runs.
  final int totalDays;
  final double paidDays;
  final double unpaidDays;
  final List<PayslipDocLine> lines;
  final int grossMinor;
  final int deductionsMinor;
  final int netMinor;
  final int unrecoveredDeductionMinor;

  /// The calculator's day counts (present, late, halfDay, absent, unmarked,
  /// paidLeave, unpaidLeave, notEmployed, holiday, weeklyOff), as stored on
  /// the payslip.
  final Map<String, num> days;

  /// Whether days nobody marked were paid, as the run was calculated.
  final bool unmarkedPaid;

  const PayslipDocument({
    required this.schoolName,
    required this.branchName,
    required this.staffName,
    required this.employeeCode,
    required this.period,
    required this.currency,
    required this.paidDate,
    required this.paymentMode,
    required this.workingDays,
    int? totalDays,
    required this.paidDays,
    required this.unpaidDays,
    required this.lines,
    required this.grossMinor,
    required this.deductionsMinor,
    required this.netMinor,
    this.unrecoveredDeductionMinor = 0,
    this.days = const {},
    this.unmarkedPaid = true,
  }) : totalDays = totalDays ?? workingDays;

  /// "Paid 28 of 30 days" (or "... of 21 school days" on older runs).
  String get paidDaysLabel => paidDaysText(paidDays, totalDays, workingDays);

  /// The attendance table printed on the payslip.
  PayslipAttendance get attendance => PayslipAttendance.from(
    days: days,
    unmarkedPaid: unmarkedPaid,
    workingDays: workingDays,
    totalDays: totalDays,
    paidDays: paidDays,
    unpaidDays: unpaidDays,
  );

  static Map<String, num> daysFrom(Object? v) => {
    if (v is Map)
      for (final e in v.entries)
        if (e.key is String && e.value is num) e.key as String: e.value as num,
  };

  Iterable<PayslipDocLine> get earnings =>
      lines.where((l) => l.kind == PayKind.earning);
  Iterable<PayslipDocLine> get deductions =>
      lines.where((l) => l.kind == PayKind.deduction);

  String? get paymentModeLabel =>
      paymentMode == null ? null : PaymentMode.fromWire(paymentMode)?.label;

  /// A file name that is safe on every platform: `Payslip-2026-11-E1.pdf`.
  String get fileName {
    final code = employeeCode.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    return 'Payslip-$period${code.isEmpty ? '' : '-$code'}.pdf';
  }

  factory PayslipDocument.fromMap(Map<String, dynamic> m) {
    List<Map<String, dynamic>> list(Object? v) => [
      for (final x in (v as List? ?? const []))
        Map<String, dynamic>.from(x as Map),
    ];
    return PayslipDocument(
      schoolName: (m['schoolName'] as String?) ?? '',
      branchName: (m['branchName'] as String?) ?? '',
      staffName: (m['staffName'] as String?) ?? '',
      employeeCode: (m['employeeCode'] as String?) ?? '',
      period: (m['period'] as String?) ?? '',
      currency: (m['currency'] as String?) ?? '',
      paidDate: m['paidDate'] as String?,
      paymentMode: m['paymentMode'] as String?,
      workingDays: (m['workingDays'] as num?)?.toInt() ?? 0,
      totalDays: totalDaysFrom(m),
      paidDays: (m['paidDays'] as num?)?.toDouble() ?? 0,
      unpaidDays: (m['unpaidDays'] as num?)?.toDouble() ?? 0,
      lines: [
        for (final l in list(m['lines']))
          PayslipDocLine(
            name: (l['name'] as String?) ?? '',
            kind: PayKind.fromWire(l['kind']),
            amountMinor: (l['amountMinor'] as num?)?.toInt() ?? 0,
            plannedMinor: (l['plannedMinor'] as num?)?.toInt() ?? 0,
          ),
        for (final a in list(m['adjustments']))
          PayslipDocLine(
            name: (a['label'] as String?) ?? '',
            kind: PayKind.fromWire(a['kind']),
            amountMinor: (a['amountMinor'] as num?)?.toInt() ?? 0,
            plannedMinor: (a['amountMinor'] as num?)?.toInt() ?? 0,
            oneOff: true,
          ),
      ],
      grossMinor: (m['grossMinor'] as num?)?.toInt() ?? 0,
      deductionsMinor: (m['deductionsMinor'] as num?)?.toInt() ?? 0,
      netMinor: (m['netMinor'] as num?)?.toInt() ?? 0,
      unrecoveredDeductionMinor:
          (m['unrecoveredDeductionMinor'] as num?)?.toInt() ?? 0,
      days: daysFrom(m['days']),
      unmarkedPaid:
          UnmarkedDays.fromWire(m['unmarkedDays']) == UnmarkedDays.paid,
    );
  }

  /// An administrator's payslip of a PAID run, for printing a copy.
  factory PayslipDocument.fromAdmin(
    Payslip p,
    PayrollRun run, {
    required String schoolName,
    required String branchName,
  }) => PayslipDocument(
    schoolName: schoolName,
    branchName: branchName,
    staffName: p.row.name,
    employeeCode: p.row.employeeCode,
    period: run.period,
    currency: p.currency,
    paidDate: run.paidDate,
    paymentMode: run.paymentMode,
    workingDays: p.row.workingDays,
    totalDays: p.row.totalDays,
    paidDays: p.row.paidDays,
    unpaidDays: p.row.unpaidDays,
    lines: [
      for (final l in p.lines)
        PayslipDocLine(
          name: l.name,
          kind: l.kind,
          amountMinor: l.amountMinor,
          plannedMinor: l.plannedMinor,
        ),
      for (final a in p.adjustments)
        PayslipDocLine(
          name: a.label,
          kind: a.kind,
          amountMinor: a.amountMinor,
          plannedMinor: a.amountMinor,
          oneOff: true,
        ),
    ],
    grossMinor: p.row.grossMinor,
    deductionsMinor: p.row.deductionsMinor,
    netMinor: p.row.netMinor,
    unrecoveredDeductionMinor: p.unrecoveredDeductionMinor,
    days: p.days,
    unmarkedPaid: run.unmarkedDays == UnmarkedDays.paid,
  );
}

/// One month in a staff member's list of payslips.
class MyPayslipSummary {
  final String branchId;
  final String period;
  final String? paidDate;
  final int netMinor;
  final String currency;

  const MyPayslipSummary({
    required this.branchId,
    required this.period,
    required this.paidDate,
    required this.netMinor,
    required this.currency,
  });

  factory MyPayslipSummary.fromMap(Map<String, dynamic> m) => MyPayslipSummary(
    branchId: (m['branchId'] as String?) ?? '',
    period: (m['period'] as String?) ?? '',
    paidDate: m['paidDate'] as String?,
    netMinor: (m['netMinor'] as num?)?.toInt() ?? 0,
    currency: (m['currency'] as String?) ?? '',
  );
}

/// The signed-in staff member's payslips, and whether their sign-in is linked
/// to a staff record at all ([linked] false explains an empty list). A server
/// from before the flag existed reports nothing, read as linked.
class MyPayslips {
  final List<MyPayslipSummary> payslips;
  final bool linked;

  const MyPayslips({required this.payslips, this.linked = true});

  factory MyPayslips.fromMap(Map<String, dynamic> m) => MyPayslips(
    payslips: [
      for (final p in (m['payslips'] as List? ?? const []))
        MyPayslipSummary.fromMap(Map<String, dynamic>.from(p as Map)),
    ],
    linked: m['linked'] != false,
  );
}
