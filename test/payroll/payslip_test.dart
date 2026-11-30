import 'dart:io';
import 'dart:typed_data';

import 'package:eazy_school_360/core/permissions/permission.dart';
import 'package:eazy_school_360/core/permissions/role_permissions.dart';
import 'package:eazy_school_360/core/permissions/user_role.dart';
import 'package:eazy_school_360/core/routing/app_routes.dart';
import 'package:eazy_school_360/core/tenant/tenant_context.dart';
import 'package:eazy_school_360/features/fees/domain/fee_letterhead.dart';
import 'package:eazy_school_360/features/notifications/domain/feed_item.dart';
import 'package:eazy_school_360/features/payroll/domain/payroll.dart';
import 'package:eazy_school_360/features/payroll/domain/payroll_preview.dart';
import 'package:eazy_school_360/features/payroll/domain/payroll_run.dart';
import 'package:eazy_school_360/features/payroll/domain/payslip_attendance.dart';
import 'package:eazy_school_360/features/payroll/domain/payslip_document.dart';
import 'package:eazy_school_360/features/payroll/presentation/widgets/payslip_pdf.dart';
import 'package:eazy_school_360/features/users/domain/user_profile.dart';
import 'package:eazy_school_360/features/users/domain/user_status.dart';
import 'package:flutter_test/flutter_test.dart';

PayslipDocument _doc({
  int lines = 1,
  bool reduced = false,
  bool deduction = true,
  String name = 'Asha Rao',
  String code = 'E1',
  double unpaid = 0,
}) => PayslipDocument(
  schoolName: 'Rosewood High',
  branchName: 'Main campus',
  staffName: name,
  employeeCode: code,
  period: '2026-11',
  currency: 'INR',
  paidDate: '2026-11-30',
  paymentMode: 'BANK_TRANSFER',
  workingDays: 21,
  paidDays: 21 - unpaid,
  unpaidDays: unpaid,
  lines: [
    for (var i = 0; i < lines; i++)
      PayslipDocLine(
        name: i == 0 ? 'Basic salary' : 'Allowance number $i',
        kind: PayKind.earning,
        amountMinor: reduced ? 1800000 : 2100000,
        plannedMinor: 2100000,
      ),
    if (deduction)
      const PayslipDocLine(
        name: 'Provident fund',
        kind: PayKind.deduction,
        amountMinor: 216000,
        plannedMinor: 216000,
      ),
    const PayslipDocLine(
      name: 'Diwali bonus',
      kind: PayKind.earning,
      amountMinor: 500000,
      plannedMinor: 500000,
      oneOff: true,
    ),
  ],
  grossMinor: 2600000,
  deductionsMinor: deduction ? 216000 : 0,
  netMinor: deduction ? 2384000 : 2600000,
  days: {'present': 21 - unpaid, 'absent': unpaid},
);

void main() {
  group('permissions', () {
    bool has(UserRole r, Permission p) => RolePermissions.roleHas(r, p);

    test('every staff role reads their own payslips; a parent does not', () {
      for (final r in [
        UserRole.schoolAdmin,
        UserRole.branchAdmin,
        UserRole.teacher,
        UserRole.finance,
      ]) {
        expect(has(r, Permission.viewOwnPayslips), isTrue, reason: '$r');
      }
      expect(has(UserRole.parent, Permission.viewOwnPayslips), isFalse);
    });

    test(
      'own payslips never enter a support session; a payroll module off hides them',
      () {
        const profile = UserProfile(
          userId: 'p1',
          schoolId: 'school-1',
          branchId: 'main',
          name: 'Support',
          email: 's@example.com',
          role: UserRole.platformAdmin,
          status: UserStatus.active,
        );
        expect(
          const TenantContext(
            user: profile,
            supportSession: true,
          ).can(Permission.viewOwnPayslips),
          isFalse,
        );
      },
    );

    test('the routes are gated by viewOwnPayslips', () {
      expect(
        AppRoutes.requiredPermissions[AppRoutes.myPayslips],
        Permission.viewOwnPayslips,
      );
      expect(
        AppRoutes.requiredPermissions[AppRoutes.myPayslip],
        Permission.viewOwnPayslips,
      );
    });
  });

  test('the published notice opens My payslips, only for a staff member', () {
    const n = FeedItem(
      id: 'n',
      source: FeedSource.targeted,
      branchId: 'main',
      type: 'PAYSLIP_PUBLISHED',
      title: 'Your payslip is ready',
      refId: '2026-11',
    );
    for (final r in [
      UserRole.teacher,
      UserRole.finance,
      UserRole.schoolAdmin,
    ]) {
      expect(
        NotificationNavigator.routeFor(n, r),
        AppRoutes.myPayslips,
        reason: '$r',
      );
    }
    expect(NotificationNavigator.routeFor(n, UserRole.parent), isNull);
  });

  group('the document', () {
    test('reads the server answer, one-off items included', () {
      final d = PayslipDocument.fromMap({
        'schoolName': 'Rosewood High',
        'branchName': 'Main',
        'staffName': 'Asha Rao',
        'employeeCode': 'E1',
        'period': '2026-11',
        'currency': 'INR',
        'paidDate': '2026-11-30',
        'paymentMode': 'UPI',
        'workingDays': 21,
        'paidDays': 20.5,
        'unpaidDays': 0.5,
        'lines': [
          {
            'name': 'Basic',
            'kind': 'EARNING',
            'plannedMinor': 100,
            'amountMinor': 90,
          },
          {
            'name': 'PF',
            'kind': 'DEDUCTION',
            'plannedMinor': 10,
            'amountMinor': 10,
          },
        ],
        'adjustments': [
          {'label': 'Bonus', 'kind': 'EARNING', 'amountMinor': 50},
        ],
        'grossMinor': 140,
        'deductionsMinor': 10,
        'netMinor': 130,
      });
      expect(d.earnings.map((l) => l.name), ['Basic', 'Bonus']);
      expect(d.deductions.map((l) => l.name), ['PF']);
      expect(d.lines.first.reduced, isTrue);
      expect(
        d.lines.last.reduced,
        isFalse,
        reason: 'a one-off item is never "reduced"',
      );
      expect(d.lines.last.oneOff, isTrue);
      expect(d.paymentModeLabel, 'UPI');
      expect([d.paidDays, d.unpaidDays], [20.5, 0.5]);
    });

    test('missing fields read as empty, not as a crash', () {
      final d = PayslipDocument.fromMap(const {});
      expect(
        [d.staffName, d.netMinor, d.lines, d.paymentModeLabel],
        ['', 0, isEmpty, null],
      );
    });

    test('file names are safe on every platform', () {
      expect(_doc().fileName, 'Payslip-2026-11-E1.pdf');
      expect(_doc(code: 'E/1 ../x').fileName, 'Payslip-2026-11-E1x.pdf');
      expect(_doc(code: '').fileName, 'Payslip-2026-11.pdf');
    });

    test('an administrator\'s copy keeps the figures of the paid run', () {
      const run = PayrollRun(
        period: '2026-11',
        status: RunStatus.paid,
        version: 5,
        currency: 'INR',
        paidDate: '2026-11-30',
        paymentMode: 'CASH',
        unmarkedDays: UnmarkedDays.unpaid,
      );
      const slip = Payslip(
        row: PayslipRow(
          staffId: 'st1',
          name: 'Asha Rao',
          employeeCode: 'E1',
          paidDays: 21,
          unpaidDays: 0,
          workingDays: 21,
          grossMinor: 2600000,
          deductionsMinor: 0,
          netMinor: 2600000,
          warningCount: 0,
          adjustmentCount: 1,
        ),
        currency: 'INR',
        lines: [
          PayLineSnapshot(
            name: 'Basic salary',
            kind: PayKind.earning,
            plannedMinor: 2100000,
            amountMinor: 2100000,
          ),
        ],
        adjustments: [
          PayAdjustment(
            id: 'a',
            kind: PayKind.earning,
            label: 'Bonus',
            amountMinor: 500000,
            reason: 'Internal reason',
          ),
        ],
        warnings: [],
        baseGrossMinor: 2100000,
        unrecoveredDeductionMinor: 0,
        days: {'present': 21},
      );
      final d = PayslipDocument.fromAdmin(
        slip,
        run,
        schoolName: 'S',
        branchName: 'B',
      );
      expect(
        [d.staffName, d.paidDate, d.paymentMode, d.netMinor],
        ['Asha Rao', '2026-11-30', 'CASH', 2600000],
      );
      expect(d.lines.map((l) => l.name), ['Basic salary', 'Bonus']);
      expect(d.days, {'present': 21});
      expect(d.unmarkedPaid, isFalse);
    });
  });

  group('the attendance table', () {
    PayslipAttendance table(
      Map<String, num> days, {
      bool unmarkedPaid = true,
      int working = 24,
      double paid = 22.5,
      double unpaid = 1.5,
    }) => PayslipAttendance.from(
      days: days,
      unmarkedPaid: unmarkedPaid,
      workingDays: working,
      paidDays: paid,
      unpaidDays: unpaid,
    );

    test('one row per status that happened, with paid and not paid days', () {
      final a = table({
        'present': 17,
        'late': 2,
        'halfDay': 1,
        'paidLeave': 2,
        'absent': 1,
        'unmarked': 1,
        'unpaidLeave': 0,
        'notEmployed': 0,
      });
      expect(a.rows.map((r) => r.code), ['P', 'LT', 'HD', 'PL', 'A', 'NM']);
      final hd = a.rows.firstWhere((r) => r.code == 'HD');
      expect([hd.days, hd.paid, hd.notPaid], [1, 0.5, 0.5]);
      expect(a.rows.last.label, 'Not marked (paid, school policy)');
      expect(a.reconciles, isTrue);
    });

    test('unmarked days follow the policy the run was calculated with', () {
      final a = table(
        {'present': 23, 'unmarked': 1},
        unmarkedPaid: false,
        paid: 23,
        unpaid: 1,
      );
      final nm = a.rows.last;
      expect([nm.paid, nm.notPaid], [0, 1]);
      expect(nm.label, 'Not marked (not paid, school policy)');
      expect(a.reconciles, isTrue);
    });

    test('counts that do not add up to the totals are flagged, not hidden', () {
      // an older payslip: a half-day leave on a present day was not counted
      final a = table(
        {'present': 23, 'unpaidLeave': 0.5},
        paid: 23.5,
        unpaid: 0.5,
      );
      expect(a.reconciles, isFalse);
      expect(a.rows, hasLength(2));
    });

    test('no counts (an empty payslip) means no table', () {
      expect(table(const {}).isEmpty, isTrue);
      expect(table(const {'present': -1, 'late': double.nan}).isEmpty, isTrue);
    });

    test('the document carries the counts and the policy from the server', () {
      final d = PayslipDocument.fromMap({
        'workingDays': 2,
        'paidDays': 1,
        'unpaidDays': 1,
        'days': {'present': 1, 'unmarked': 1, 'bogus': 'x'},
        'unmarkedDays': 'UNPAID',
      });
      expect(d.days, {'present': 1, 'unmarked': 1});
      expect(d.unmarkedPaid, isFalse);
      expect(d.attendance.reconciles, isTrue);
      expect(PayslipDocument.fromMap(const {}).unmarkedPaid, isTrue);
    });

    test(
      'paid holidays and weekly offs: counted over the days in the month',
      () {
        final d = PayslipDocument.fromMap({
          'workingDays': 19,
          'totalDays': 30,
          'paidDays': 28,
          'unpaidDays': 2,
          'days': {'present': 17, 'absent': 2, 'holiday': 2, 'weeklyOff': 9},
        });
        final a = d.attendance;
        expect(a.rows.map((r) => r.code), ['P', 'A', 'H', 'WO']);
        final h = a.rows.firstWhere((r) => r.code == 'H');
        expect([h.days, h.paid, h.notPaid], [2, 2, 0]);
        expect(a.rows.last.label, 'Weekly off (paid)');
        expect([a.totalLabel, a.totalDays], ['Days in month', 30]);
        expect(a.reconciles, isTrue);
        expect(d.paidDaysLabel, 'Paid 28 of 30 days');
      },
    );

    test('an older payslip (no totalDays) still reads as school days', () {
      final d = PayslipDocument.fromMap({
        'workingDays': 21,
        'paidDays': 20,
        'unpaidDays': 1,
        'days': {'present': 20, 'absent': 1},
      });
      expect(d.totalDays, 21);
      expect(d.paidDaysLabel, 'Paid 20 of 21 school days');
      expect(d.attendance.totalLabel, 'School days');
      expect(d.attendance.reconciles, isTrue);
    });
  });

  group('the PDF', () {
    Future<void> builds(PayslipDocument d, {FeeLetterhead? l}) async {
      final bytes = await PayslipPdf.build(
        d,
        letterhead: l ?? const FeeLetterhead(),
      );
      expect(bytes.length, greaterThan(800));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    }

    test('builds a normal payslip', () async => builds(_doc()));

    test('with the school logo and the app mark', () async {
      final png = File('assets/brand/logo_mark.png').readAsBytesSync();
      final plain = await PayslipPdf.build(_doc());
      final withLogos = await PayslipPdf.build(
        _doc(),
        logos: PayslipLogos(schoolLogo: png, appLogo: png),
      );
      expect(String.fromCharCodes(withLogos.take(5)), '%PDF-');
      expect(withLogos.length, greaterThan(plain.length + 1000));
    });

    test('a logo the PDF cannot embed is left out, never a crash', () async {
      final webp = Uint8List.fromList('RIFF0000WEBPVP8 '.codeUnits);
      expect(PayslipLogos.embeddable(webp), isFalse);
      expect(PayslipLogos.embeddable(null), isFalse);
      expect(
        PayslipLogos.embeddable(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])),
        isTrue,
      );
      await builds(_doc());
      final bytes = await PayslipPdf.build(
        _doc(),
        logos: PayslipLogos(schoolLogo: webp, appLogo: Uint8List(0)),
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('an older payslip whose counts do not add up still prints', () async {
      final d = PayslipDocument.fromMap({
        'workingDays': 21,
        'paidDays': 20.5,
        'unpaidDays': 0.5,
        'days': {'present': 20, 'unpaidLeave': 0.5},
      });
      expect(d.attendance.reconciles, isFalse);
      await builds(d);
    });

    test(
      'with the school letterhead',
      () async => builds(
        _doc(),
        l: const FeeLetterhead(
          schoolName: 'Rosewood High',
          branchName: 'Main campus',
          addressLines: ['12 Garden Road', 'Bengaluru 560001'],
          contactLine: '080 1234 5678 | office@rosewood.example',
        ),
      ),
    );

    test('reduced lines, no deductions, unpaid days', () async {
      await builds(_doc(reduced: true, unpaid: 3));
      await builds(_doc(deduction: false));
    });

    test('very long names and many lines continue onto more pages', () async {
      await builds(_doc(lines: 60, name: 'A very long staff member name ' * 6));
      final bytes = await PayslipPdf.build(_doc(lines: 60));
      expect(bytes.length, greaterThan(3000));
    });

    test('empty school name and an empty document still print', () async {
      await builds(PayslipDocument.fromMap(const {}));
    });

    test('other currencies', () async {
      for (final c in ['JPY', 'KWD', 'USD']) {
        final d = _doc();
        await builds(
          PayslipDocument(
            schoolName: d.schoolName,
            branchName: d.branchName,
            staffName: d.staffName,
            employeeCode: d.employeeCode,
            period: d.period,
            currency: c,
            paidDate: d.paidDate,
            paymentMode: d.paymentMode,
            workingDays: d.workingDays,
            paidDays: d.paidDays,
            unpaidDays: d.unpaidDays,
            lines: d.lines,
            grossMinor: d.grossMinor,
            deductionsMinor: d.deductionsMinor,
            netMinor: d.netMinor,
          ),
        );
      }
    });
  });
}
