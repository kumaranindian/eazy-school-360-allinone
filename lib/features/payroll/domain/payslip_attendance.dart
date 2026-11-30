/// The attendance table printed on a payslip: one row per status with its
/// days, and how many of them were paid and not paid.
///
/// Built only from what the frozen payslip stores (the calculator's day
/// counts, `functions/payroll_calculator.js`) and the policy the run was
/// calculated with for days nobody marked. Nothing is recalculated: the totals
/// row is always the stored working / paid / not paid days.
library;

class PayslipAttendanceRow {
  /// Short code printed in the table (P, LT, HD, PL, UL, A, NM, H, WO, NE).
  final String code;
  final String label;
  final double days;
  final double paid;
  final double notPaid;

  const PayslipAttendanceRow({
    required this.code,
    required this.label,
    required this.days,
    required this.paid,
    required this.notPaid,
  });
}

class PayslipAttendance {
  /// Only the statuses that happened this month, in a fixed order.
  final List<PayslipAttendanceRow> rows;
  final int workingDays;

  /// The days pay was counted over: the calendar days of the month (holidays
  /// and weekly offs are paid days), or the school days on older payslips.
  final int totalDays;
  final double paidDays;
  final double unpaidDays;

  /// True when the rows add up to the stored totals. Payslips calculated
  /// before the day counts were made exact (a half-day leave on a marked day
  /// was not counted) may not; the table then shows only the days per status.
  final bool reconciles;

  const PayslipAttendance._({
    required this.rows,
    required this.workingDays,
    required this.totalDays,
    required this.paidDays,
    required this.unpaidDays,
    required this.reconciles,
  });

  bool get isEmpty => rows.isEmpty;

  /// The totals row label: "Days in month" when holidays and weekly offs
  /// were counted (and paid), "School days" on older payslips.
  String get totalLabel =>
      totalDays > workingDays ? 'Days in month' : 'School days';

  factory PayslipAttendance.from({
    required Map<String, num> days,
    required bool unmarkedPaid,
    required int workingDays,
    int? totalDays,
    required double paidDays,
    required double unpaidDays,
  }) {
    final total = totalDays ?? workingDays;
    double n(String k) {
      final v = days[k]?.toDouble() ?? 0;
      return v.isFinite && v > 0 ? v : 0;
    }

    final all = <PayslipAttendanceRow>[
      PayslipAttendanceRow(
        code: 'P',
        label: 'Present',
        days: n('present'),
        paid: n('present'),
        notPaid: 0,
      ),
      PayslipAttendanceRow(
        code: 'LT',
        label: 'Late',
        days: n('late'),
        paid: n('late'),
        notPaid: 0,
      ),
      PayslipAttendanceRow(
        code: 'HD',
        label: 'Half day',
        days: n('halfDay'),
        paid: n('halfDay') / 2,
        notPaid: n('halfDay') / 2,
      ),
      PayslipAttendanceRow(
        code: 'PL',
        label: 'Paid leave',
        days: n('paidLeave'),
        paid: n('paidLeave'),
        notPaid: 0,
      ),
      PayslipAttendanceRow(
        code: 'UL',
        label: 'Unpaid leave',
        days: n('unpaidLeave'),
        paid: 0,
        notPaid: n('unpaidLeave'),
      ),
      PayslipAttendanceRow(
        code: 'A',
        label: 'Absent',
        days: n('absent'),
        paid: 0,
        notPaid: n('absent'),
      ),
      PayslipAttendanceRow(
        code: 'NM',
        label: unmarkedPaid
            ? 'Not marked (paid, school policy)'
            : 'Not marked (not paid, school policy)',
        days: n('unmarked'),
        paid: unmarkedPaid ? n('unmarked') : 0,
        notPaid: unmarkedPaid ? 0 : n('unmarked'),
      ),
      PayslipAttendanceRow(
        code: 'H',
        label: 'Holiday (paid)',
        days: n('holiday'),
        paid: n('holiday'),
        notPaid: 0,
      ),
      PayslipAttendanceRow(
        code: 'WO',
        label: 'Weekly off (paid)',
        days: n('weeklyOff'),
        paid: n('weeklyOff'),
        notPaid: 0,
      ),
      PayslipAttendanceRow(
        code: 'NE',
        label: 'Not employed',
        days: n('notEmployed'),
        paid: 0,
        notPaid: n('notEmployed'),
      ),
    ];
    final rows = [
      for (final r in all)
        if (r.days > 0) r,
    ];
    bool same(double a, double b) => (a - b).abs() < 0.001;
    final sumDays = rows.fold<double>(0, (s, r) => s + r.days);
    final sumPaid = rows.fold<double>(0, (s, r) => s + r.paid);
    final sumNotPaid = rows.fold<double>(0, (s, r) => s + r.notPaid);
    return PayslipAttendance._(
      rows: rows,
      workingDays: workingDays,
      totalDays: total,
      paidDays: paidDays,
      unpaidDays: unpaidDays,
      reconciles:
          same(sumDays, total.toDouble()) &&
          same(sumPaid, paidDays) &&
          same(sumNotPaid, unpaidDays),
    );
  }
}
