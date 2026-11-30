import 'package:eazy_school_360/features/fees/domain/fee_enums.dart';
import 'package:eazy_school_360/features/fees/domain/fee_extras.dart';
import 'package:eazy_school_360/features/fees/domain/student_fee_assignment.dart';
import 'package:eazy_school_360/features/fees/presentation/widgets/fee_assignment_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

StudentFeeAssignment _assignment({
  bool active = true,
  List<ConcessionChange> history = const [],
}) => StudentFeeAssignment(
  assignmentId: 'stu-1__y1_TUITION',
  schoolId: 's',
  branchId: 'b',
  academicYearId: 'y1',
  studentId: 'stu-1',
  structureId: 'y1_TUITION',
  structureName: 'Tuition',
  classId: 'c1',
  isActive: active,
  concessionHistory: history,
);

Future<void> _host(
  WidgetTester tester,
  Future<Object?> Function(BuildContext) open,
  List<Object?> out,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => out.add(await open(context)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('FEE-01-DEF-02 cancelling a fee asks first and needs a reason', () {
    testWidgets('no reason: refused in place; with one it is returned', (
      tester,
    ) async {
      final out = <Object?>[];
      await _host(
        tester,
        (c) => askFeeStatusReason(
          c,
          assignment: _assignment(),
          studentName: 'Asha',
        ),
        out,
      );
      expect(find.text('Cancel Tuition?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fee-status-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a reason (at least 3 characters).'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('fee-status-reason')),
        'Left the bus route',
      );
      await tester.tap(find.byKey(const ValueKey('fee-status-confirm')));
      await tester.pumpAndSettle();
      expect(out, ['Left the bus route']);
    });

    testWidgets('Go back sends nothing', (tester) async {
      final out = <Object?>[];
      await _host(
        tester,
        (c) => askFeeStatusReason(
          c,
          assignment: _assignment(),
          studentName: 'Asha',
        ),
        out,
      );
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(out, [null]);
    });
  });

  group('FEE-01-DEF-01 concession on an existing fee', () {
    Future<List<Object?>> open(
      WidgetTester tester, {
      List<ConcessionChange> history = const [],
    }) async {
      final out = <Object?>[];
      await _host(
        tester,
        (c) => showConcessionDialog(
          c,
          assignment: _assignment(history: history),
          feeAmountMinor: 500000,
          currency: 'INR',
          approverName: 'Priya Admin',
        ),
        out,
      );
      return out;
    }

    testWidgets('a percentage above 100 and a missing reason are refused', (
      tester,
    ) async {
      final out = await open(tester);
      await tester.enterText(
        find.byKey(const ValueKey('concession-value')),
        '120',
      );
      await tester.tap(find.byKey(const ValueKey('concession-save')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a percentage up to 100.'), findsOneWidget);
      expect(find.text('Give a reason for the concession.'), findsOneWidget);
      expect(out, isEmpty);
    });

    testWidgets('a fixed amount above the fee is refused', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('concession-type')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ConcessionType.fixed.displayName).last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('concession-value')),
        '6000',
      );
      await tester.tap(find.byKey(const ValueKey('concession-save')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('cannot be more than the fee (₹5,000.00)'),
        findsOneWidget,
      );
    });

    testWidgets('a valid change returns basis points, reason and approver', (
      tester,
    ) async {
      final out = await open(tester);
      await tester.enterText(
        find.byKey(const ValueKey('concession-value')),
        '25',
      );
      await tester.enterText(
        find.byKey(const ValueKey('concession-reason')),
        'Sibling discount',
      );
      await tester.tap(find.byKey(const ValueKey('concession-save')));
      await tester.pumpAndSettle();
      final r = out.single as ConcessionInput;
      expect(r.type, ConcessionType.percent);
      expect(r.value, 2500);
      expect(r.reason, 'Sibling discount');
      expect(r.approvedByName, 'Priya Admin');
      expect(r.effectiveFromKey, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    });

    testWidgets('earlier changes are listed as history', (tester) async {
      await open(
        tester,
        history: const [
          ConcessionChange(
            type: 'PERCENT',
            value: 1000,
            reason: 'Staff child',
            effectiveFromKey: '2026-06-01',
            approvedByName: 'Priya Admin',
          ),
        ],
      );
      expect(find.text('History'), findsOneWidget);
      expect(
        find.textContaining('None → 10.00% from 01/06/2026'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Staff child · approved by Priya Admin'),
        findsOneWidget,
      );
    });
  });
}
