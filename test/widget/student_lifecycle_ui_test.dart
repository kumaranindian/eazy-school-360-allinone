// STU-01-DEF-03/-05/-06 and STU-01-OBS-03 in the UI: the status dialog asks
// for a reason and warns about unpaid invoices, the transfer dialog refuses
// the current section, the age override needs a reason, a class band is
// checked, and only one "Give login access" dialog can open.
import 'package:eazy_school_360/core/constants/activation_status.dart';
import 'package:eazy_school_360/core/errors/app_failure.dart';
import 'package:eazy_school_360/features/academic_setup/domain/academic_year.dart';
import 'package:eazy_school_360/features/academic_setup/domain/academic_year_status.dart';
import 'package:eazy_school_360/features/academic_setup/domain/school_class.dart';
import 'package:eazy_school_360/features/academic_setup/domain/section.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/providers/academic_structure_providers.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/widgets/age_override_dialog.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/widgets/class_form_dialog.dart';
import 'package:eazy_school_360/features/students/domain/academic_record_status.dart';
import 'package:eazy_school_360/features/students/domain/student.dart';
import 'package:eazy_school_360/features/students/domain/student_repository.dart';
import 'package:eazy_school_360/features/students/domain/student_status.dart';
import 'package:eazy_school_360/features/students/presentation/providers/student_providers.dart';
import 'package:eazy_school_360/features/students/presentation/widgets/student_status_dialog.dart';
import 'package:eazy_school_360/features/students/presentation/widgets/student_transfer_dialog.dart';
import 'package:eazy_school_360/features/users/domain/login_provisioning.dart';
import 'package:eazy_school_360/features/users/presentation/widgets/provision_logins_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/student_fakes.dart';

class _Repo implements StudentRepository {
  final statusCalls = <Map<String, Object?>>[];
  final transferCalls = <Map<String, Object?>>[];
  int unpaid = 0;
  Object? transferError;

  @override
  Future<StudentStatusResult> changeStudentStatus({
    required String schoolId,
    required String branchId,
    required String studentId,
    required StudentStatus status,
    required DateTime effectiveDate,
    String? reasonCode,
    String? reason,
    String? notes,
    ReadmitPlacement? placement,
    bool dryRun = false,
    required String updatedBy,
  }) async {
    statusCalls.add({
      'status': status,
      'reasonCode': reasonCode,
      'notes': notes,
      'dryRun': dryRun,
    });
    return StudentStatusResult(
      unpaidInvoices: unpaid,
      unpaidMinor: unpaid * 100000,
      currency: 'INR',
    );
  }

  @override
  Future<PlacementMoveResult> transferStudent({
    required String schoolId,
    required String branchId,
    required String studentId,
    required String newAcademicYearId,
    required String newClassId,
    required String newSectionId,
    String? newRollNumber,
    required AcademicRecordStatus closeOldRecordAs,
    required DateTime effectiveDate,
    required String reason,
    required String updatedBy,
  }) async {
    if (transferError != null) throw transferError!;
    transferCalls.add({'section': newSectionId, 'reason': reason});
    return const PlacementMoveResult(
      rollNumber: '3',
      rollAssigned: true,
      placement: 'Grade 1-B',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _now = DateTime.now();
Student _arjun({StudentStatus status = StudentStatus.active}) => fakeStudent(
  'arjun',
  first: 'Arjun',
  last: 'Kumar',
  status: status,
  yearId: 'y1',
  classId: 'g1',
  sectionId: 'a',
);

List<Override> _structure() => [
  academicYearsProvider.overrideWith(
    (ref, key) => Stream.value([
      AcademicYear(
        academicYearId: 'y1',
        schoolId: 'school-1',
        branchId: 'main',
        name: 'This year',
        startDate: DateTime(_now.year - 1, 1, 1),
        endDate: DateTime(_now.year + 1, 12, 31),
        status: AcademicYearStatus.active,
      ),
    ]),
  ),
  classesProvider.overrideWith(
    (ref, key) => Stream.value([
      const SchoolClass(
        classId: 'g1',
        schoolId: 'school-1',
        branchId: 'main',
        academicYearId: 'y1',
        name: 'Grade 1',
        displayOrder: 1,
        status: ActivationStatus.active,
      ),
    ]),
  ),
  sectionsProvider.overrideWith(
    (ref, key) => Stream.value([
      for (final s in ['a', 'b'])
        Section(
          sectionId: s,
          schoolId: 'school-1',
          branchId: 'main',
          academicYearId: 'y1',
          classId: 'g1',
          name: s.toUpperCase(),
          status: ActivationStatus.active,
        ),
    ]),
  ),
];

Future<void> _pump(WidgetTester tester, Widget dialog, _Repo repo) async {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        studentRepositoryProvider.overrideWithValue(repo),
        ..._structure(),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Padding(padding: const EdgeInsets.all(16), child: dialog),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, Key field, String item) async {
  await tester.tap(find.byKey(field));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'STU-01-DEF-06: Left needs a reason; unpaid invoices warn but do not block',
    (tester) async {
      final repo = _Repo()..unpaid = 2;
      await _pump(
        tester,
        StudentStatusDialog(student: _arjun(), currentUserId: 'admin'),
        repo,
      );
      await _choose(tester, const ValueKey('status-choice'), 'Left');
      expect(
        find.textContaining('the student leaves the class registers'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('status-save')));
      await tester.pumpAndSettle();
      expect(find.text('Choose a reason.'), findsOneWidget);
      expect(
        repo.statusCalls,
        isEmpty,
        reason: 'nothing is sent without a reason',
      );

      await _choose(tester, const ValueKey('status-reason'), 'Other');
      await tester.tap(find.byKey(const ValueKey('status-save')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Describe the reason in the notes'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('status-notes')),
        'Moved abroad',
      );
      await tester.tap(find.byKey(const ValueKey('status-save')));
      await tester.pumpAndSettle();
      // The dry run found two unpaid invoices: a warning, then the change.
      expect(find.textContaining('2 unpaid invoices'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-unpaid')));
      await tester.pumpAndSettle();
      expect(repo.statusCalls.map((c) => c['dryRun']), [true, false]);
      expect(repo.statusCalls.last['status'], StudentStatus.left);
      expect(repo.statusCalls.last['reasonCode'], 'OTHER');
      expect(repo.statusCalls.last['notes'], 'Moved abroad');
    },
  );

  testWidgets(
    'a student who left is offered Re-admit, which needs a reason and a class',
    (tester) async {
      final repo = _Repo();
      await _pump(
        tester,
        StudentStatusDialog(
          student: _arjun(status: StudentStatus.left),
          currentUserId: 'admin',
        ),
        repo,
      );
      expect(find.text('Re-admit Arjun Kumar'), findsOneWidget);
      expect(find.byKey(const ValueKey('status-reason')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('status-save')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a reason (at least 3 characters).'),
        findsOneWidget,
      );
      expect(
        find.text('Choose the class and section to re-admit into.'),
        findsOneWidget,
      );
      expect(repo.statusCalls, isEmpty);
    },
  );

  testWidgets(
    'STU-01-DEF-05: the current section is refused before anything is sent',
    (tester) async {
      final repo = _Repo();
      await _pump(
        tester,
        StudentTransferDialog(student: _arjun(), currentUserId: 'admin'),
        repo,
      );
      await _choose(tester, const ValueKey('placement-class'), 'Grade 1');
      await _choose(tester, const ValueKey('placement-section'), 'A');
      expect(find.text('Arjun Kumar is already in Grade 1-A.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('transfer-reason')),
        'Parent request',
      );
      await tester.tap(find.byKey(const ValueKey('transfer-save')));
      await tester.pumpAndSettle();
      expect(repo.transferCalls, isEmpty);

      await _choose(tester, const ValueKey('placement-section'), 'B');
      expect(find.text('Arjun Kumar is already in Grade 1-A.'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('transfer-save')));
      await tester.pumpAndSettle();
      expect(repo.transferCalls.single, {
        'section': 'b',
        'reason': 'Parent request',
      });
      // (The success message is shown as the dialog closes.)
    },
  );

  testWidgets('a roll number the server refuses shows under the roll field', (
    tester,
  ) async {
    final repo = _Repo()
      ..transferError = const ValidationFailure(
        'Roll number 1 is already used in Grade 1-B this year.',
        keys: ['rollNumber'],
      );
    await _pump(
      tester,
      StudentTransferDialog(student: _arjun(), currentUserId: 'admin'),
      repo,
    );
    await _choose(tester, const ValueKey('placement-class'), 'Grade 1');
    await _choose(tester, const ValueKey('placement-section'), 'B');
    await tester.enterText(find.byKey(const ValueKey('transfer-roll')), '1');
    await tester.enterText(
      find.byKey(const ValueKey('transfer-reason')),
      'Parent request',
    );
    await tester.tap(find.byKey(const ValueKey('transfer-save')));
    await tester.pumpAndSettle();
    expect(
      find.text('Roll number 1 is already used in Grade 1-B this year.'),
      findsOneWidget,
    );
  });

  testWidgets('STU-01-DEF-03: the age override needs a reason', (tester) async {
    String? result = 'unset';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showAgeOverrideDialog(
              context,
              warning:
                  'Grade 1 is for ages 5–7 on 31/03/2026. Arjun will be 3.',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('age-override-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Give a reason (at least 3 characters).'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('age-override-reason')),
      'Assessed as ready',
    );
    await tester.tap(find.byKey(const ValueKey('age-override-confirm')));
    await tester.pumpAndSettle();
    expect(result, 'Assessed as ready');
  });

  testWidgets(
    'STU-01-DEF-03: a new class suggests its band; min above max is refused',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ClassFormDialog(
                  schoolId: 'school-1',
                  branchId: 'main',
                  academicYearId: 'y1',
                  currentUserId: 'admin',
                  nextDisplayOrder: 1,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Class name'),
        'Grade 1',
      );
      await tester.pump();
      expect(find.widgetWithText(TextFormField, '5'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '7'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('class-min-age')), '8');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('The minimum age cannot be above the maximum age.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'STU-01-OBS-03: a second "Give login access" while one is open does nothing',
    (tester) async {
      bool? second = true;
      provisionLoginsDialogOpen = true;
      addTearDown(() => provisionLoginsDialogOpen = false);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => second = await showProvisionLoginsDialog(
                context: context,
                schoolId: 'school-1',
                branchId: 'main',
                kind: LoginKind.parent,
                people: const [(id: 'p1', name: 'Lakshmi', email: null)],
              ),
              child: const Text('give'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('give'));
      await tester.pumpAndSettle();
      expect(second, isNull);
      expect(find.text('Give login access'), findsNothing);
    },
  );
}
