// Widget tests for the School Setup fixes (SET-01-DEF-03/-04/-05/-06/-07/
// -08/-09, OBS-05): each form shows the problem under the field, the server's
// refusal lands in the same place, and the guarded changes ask first.
import 'package:eazy_school_360/core/constants/activation_status.dart';
import 'package:eazy_school_360/core/errors/app_failure.dart';
import 'package:eazy_school_360/core/regional/regional_providers.dart';
import 'package:eazy_school_360/core/regional/regional_settings.dart';
import 'package:eazy_school_360/features/academic_setup/domain/academic_year.dart';
import 'package:eazy_school_360/features/academic_setup/domain/academic_year_status.dart';
import 'package:eazy_school_360/features/academic_setup/domain/class_status_rules.dart';
import 'package:eazy_school_360/features/academic_setup/domain/school_class.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/providers/academic_structure_providers.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/providers/calendar_providers.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/widgets/academic_year_form_dialog.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/widgets/class_form_dialog.dart';
import 'package:eazy_school_360/features/academic_setup/presentation/widgets/holiday_form_dialog.dart';
import 'package:eazy_school_360/features/school_setup/domain/branch.dart';
import 'package:eazy_school_360/features/school_setup/domain/branch_status.dart';
import 'package:eazy_school_360/features/school_setup/domain/branch_status_rules.dart';
import 'package:eazy_school_360/features/school_setup/domain/school.dart';
import 'package:eazy_school_360/features/school_setup/domain/school_status.dart';
import 'package:eazy_school_360/features/school_setup/presentation/providers/school_providers.dart';
import 'package:eazy_school_360/features/school_setup/presentation/widgets/branch_form_dialog.dart';
import 'package:eazy_school_360/features/school_setup/presentation/widgets/branch_status_dialog.dart';
import 'package:eazy_school_360/features/school_setup/presentation/widgets/school_profile_form.dart';
import 'package:eazy_school_360/shared/layouts/section_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/attendance_fakes.dart';
import '../support/fakes.dart';
import '../support/staff_fakes.dart';

const _school = School(
  schoolId: 's1',
  name: 'Rosewood',
  email: 'office@rosewood.example',
  status: SchoolStatus.active,
);

Branch _branch(String id, {BranchStatus status = BranchStatus.active}) =>
    Branch(branchId: id, schoolId: 's1', name: 'Campus $id', status: status);

/// Pumps [child] as a dialog over a host page (dialogs pop themselves).
Future<void> _pumpDialog(
  WidgetTester tester,
  Widget child, {
  List<Override> overrides = const [],
  Size size = const Size(900, 1400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => Dialog(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: child,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// Records what the class / year forms ask of the server.
class _RecordingAcademicRepo extends FakeAcademicStructureRepository {
  _RecordingAcademicRepo();

  Object? impactError;
  Object? firstYearError;
  final List<({String classId, bool active})> statusCalls = [];
  final List<({AcademicYear year, bool makeCurrent})> yearCalls = [];

  @override
  Future<ClassImpact> classDeactivationImpact(ClassRef target) async {
    if (impactError != null) throw impactError!;
    return const ClassImpact();
  }

  @override
  Future<void> setClassStatus(ClassRef target, {required bool active}) async {
    statusCalls.add((classId: target.classId, active: active));
  }

  @override
  Future<void> updateClass(
    SchoolClass schoolClass, {
    required String updatedBy,
  }) async {}

  @override
  Future<void> updateAcademicYear(
    AcademicYear year, {
    required String updatedBy,
    bool makeCurrent = false,
  }) async {
    yearCalls.add((year: year, makeCurrent: makeCurrent));
    if (!makeCurrent && firstYearError != null) throw firstYearError!;
  }
}

void main() {
  group('SET-01-DEF-05 school profile', () {
    Future<FakeSchoolRepository> pumpForm(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = FakeSchoolRepository(schools: {'s1': _school});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [schoolRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SchoolProfileForm(
                  school: _school,
                  updatedBy: 'u1',
                  onSaved: () {},
                  onCancel: () {},
                ),
              ),
            ),
          ),
        ),
      );
      return repo;
    }

    testWidgets('an 11-digit phone, a bad website and PIN "12ab" are '
        'refused under their fields', (tester) async {
      final repo = await pumpForm(tester);
      await tester.enterText(
        find.byKey(const ValueKey('profile-phone')),
        '98765432101',
      );
      await tester.enterText(
        find.byKey(const ValueKey('profile-website')),
        'not a site',
      );
      await tester.enterText(
        find.byKey(const ValueKey('profile-postalCode')),
        '12ab',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Enter a 10-digit phone number (optionally starting with +91).',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Enter a website starting with http:// or https://.'),
        findsOneWidget,
      );
      expect(
        find.text('Enter a 6-digit PIN code that does not start with 0.'),
        findsOneWidget,
      );
      expect(repo.schools['s1']!.phone, isNull, reason: 'nothing saved');
    });

    testWidgets('a valid profile saves the phone normalised', (tester) async {
      final repo = await pumpForm(tester);
      await tester.enterText(
        find.byKey(const ValueKey('profile-phone')),
        '+91 98765 43210',
      );
      await tester.enterText(
        find.byKey(const ValueKey('profile-postalCode')),
        '600001',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(repo.schools['s1']!.phone, '+919876543210');
      expect(repo.schools['s1']!.postalCode, '600001');
    });

    testWidgets('SET-01-OBS-05: the country is read-only (Regional settings)', (
      tester,
    ) async {
      await pumpForm(tester);
      final country = tester.widget<TextField>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Country'),
          matching: find.byType(TextField),
        ),
      );
      expect(country.readOnly, isTrue);
      expect(find.text('India'), findsOneWidget);
      expect(find.text('Set in Regional settings'), findsOneWidget);
    });
  });

  testWidgets('SET-01-DEF-09 a branch phone with letters is refused', (
    tester,
  ) async {
    final repo = FakeSchoolRepository(schools: {'s1': _school});
    await _pumpDialog(
      tester,
      BranchFormDialog(
        schoolId: 's1',
        currentUserId: 'u1',
        siblingsForValidation: const [],
      ),
      overrides: [
        schoolRepositoryProvider.overrideWithValue(repo),
        regionalSettingsProvider.overrideWithValue(RegionalSettings.legacy),
      ],
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Branch name'),
      'North',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Branch code'),
      'N1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('branch-phone')),
      '98ab765432',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Enter a 10-digit phone number (optionally starting with +91).',
      ),
      findsOneWidget,
    );
    expect(repo.branches, isEmpty);
    // The status is not on the form any more: it needs the guarded flow.
    expect(find.text('Status'), findsNothing);
  });

  group('SET-01-DEF-03 branch status dialog', () {
    testWidgets('shows what the branch holds and needs a reason', (
      tester,
    ) async {
      final repo = FakeSchoolRepository(
        schools: {'s1': _school},
        branches: {'s1/main': _branch('main'), 's1/north': _branch('north')},
      )..impact = const BranchImpact(classes: 4, staff: 12, students: 230);
      await _pumpDialog(
        tester,
        BranchStatusDialog(branch: _branch('north')),
        overrides: [schoolRepositoryProvider.overrideWithValue(repo)],
      );
      expect(
        find.textContaining(
          '4 active classes, 12 staff members and 230 students',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('branch-status-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a reason (at least 3 characters).'),
        findsOneWidget,
      );
      expect(repo.statusChanges, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('branch-status-reason')),
        'Merged into Main',
      );
      await tester.tap(find.byKey(const ValueKey('branch-status-confirm')));
      await tester.pumpAndSettle();
      expect(repo.statusChanges.single.reason, 'Merged into Main');
      expect(repo.statusChanges.single.active, isFalse);
    });

    testWidgets('the last active branch is refused by the server too', (
      tester,
    ) async {
      final repo = FakeSchoolRepository(
        schools: {'s1': _school},
        branches: {
          's1/main': _branch('main'),
          's1/old': _branch('old', status: BranchStatus.inactive),
        },
      );
      await _pumpDialog(
        tester,
        BranchStatusDialog(branch: _branch('main')),
        overrides: [schoolRepositoryProvider.overrideWithValue(repo)],
      );
      expect(
        find.text('A school needs at least one active branch.'),
        findsOneWidget,
      );
      final confirm = tester.widget<FilledButton>(
        find.byKey(const ValueKey('branch-status-confirm')),
      );
      expect(confirm.onPressed, isNull);
    });
  });

  group('SET-01-DEF-07 class deactivation', () {
    final grade1 = SchoolClass(
      classId: 'g1',
      schoolId: 's1',
      branchId: 'main',
      academicYearId: 'y1',
      name: 'Grade 1',
      displayOrder: 1,
      status: ActivationStatus.active,
    );

    Future<_RecordingAcademicRepo> pumpClass(
      WidgetTester tester, {
      Object? impactError,
    }) async {
      final repo = _RecordingAcademicRepo()..impactError = impactError;
      await _pumpDialog(
        tester,
        ClassFormDialog(
          schoolId: 's1',
          branchId: 'main',
          academicYearId: 'y1',
          currentUserId: 'u1',
          nextDisplayOrder: 2,
          existing: grade1,
        ),
        overrides: [
          academicStructureRepositoryProvider.overrideWithValue(repo),
        ],
      );
      await tester.tap(find.byKey(const ValueKey('class-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inactive').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('with active students it is refused under Status', (
      tester,
    ) async {
      const message =
          'Grade 1 has 3 active students. Move them to another class first. '
          'Also linked: fee structures: Term fee.';
      final repo = await pumpClass(
        tester,
        impactError: const ValidationFailure(message, keys: ['HAS_STUDENTS']),
      );
      expect(find.text(message), findsOneWidget);
      expect(repo.statusCalls, isEmpty);
    });

    testWidgets('without students it asks first, then deactivates', (
      tester,
    ) async {
      final repo = await pumpClass(tester);
      expect(find.text('Deactivate Grade 1?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-deactivate-class')));
      await tester.pumpAndSettle();
      expect(repo.statusCalls, [(classId: 'g1', active: false)]);
    });
  });

  testWidgets('SET-01-DEF-04 making a year current asks, then switches', (
    tester,
  ) async {
    final draft = AcademicYear(
      academicYearId: 'y27',
      schoolId: 's1',
      branchId: 'main',
      name: '2027-28',
      startDate: DateTime.utc(2027, 6, 1),
      endDate: DateTime.utc(2028, 5, 31),
      status: AcademicYearStatus.draft,
      schoolYearId: 'y27',
    );
    final repo = _RecordingAcademicRepo()
      ..firstYearError = const ValidationFailure(
        '2026-27 is the current year. Make 2027-28 current instead? 2026-27 '
        'will be closed.',
        keys: ['CURRENT_YEAR_EXISTS', 'y26'],
      );
    await _pumpDialog(
      tester,
      AcademicYearFormDialog(
        schoolId: 's1',
        branchId: 'main',
        currentUserId: 'u1',
        existing: draft,
      ),
      overrides: [academicStructureRepositoryProvider.overrideWithValue(repo)],
    );
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Change the current year?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-make-current')));
    await tester.pumpAndSettle();
    expect(repo.yearCalls.map((c) => c.makeCurrent).toList(), [false, true]);
    expect(repo.yearCalls.last.year.status, AcademicYearStatus.active);
  });

  testWidgets('SET-01-DEF-06 a holiday after the year ends is refused '
      'under the dates', (tester) async {
    final year = AcademicYear(
      academicYearId: 'y1',
      schoolId: 's1',
      branchId: 'main',
      name: '2026-27',
      startDate: DateTime.utc(2026, 6, 1),
      endDate: DateTime.utc(2027, 5, 31),
      status: AcademicYearStatus.active,
    );
    final calendar = FakeCalendarRepository();
    await _pumpDialog(
      tester,
      HolidayFormDialog(
        schoolId: 's1',
        branchId: 'main',
        academicYearId: 'y1',
        currentUserId: 'u1',
        initialDate: DateTime(2027, 7, 15),
      ),
      overrides: [
        academicStructureRepositoryProvider.overrideWithValue(
          FakeAcademicStructureRepository(years: [year]),
        ),
        calendarRepositoryProvider.overrideWithValue(calendar),
      ],
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Holiday name'),
      'Trip',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Holidays must fall inside 2026-27 (01/06/2026 – 31/05/2027).'),
      findsOneWidget,
    );
    expect(calendar.holidays, isEmpty);
  });

  testWidgets('SET-01-DEF-08 the page action and the Help icon never share '
      'a tap target', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var added = 0;
    var help = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              IconButton(
                key: const ValueKey('help'),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  fixedSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => help++,
                icon: const Icon(Icons.help_outline),
              ),
            ],
          ),
          body: SectionPage(
            title: 'Holidays',
            primaryAction: SectionAction(
              label: 'Add holiday',
              icon: Icons.add,
              onPressed: () => added++,
            ),
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final action = tester.getRect(
      find.byKey(const ValueKey('section-primary-action')),
    );
    final helpRect = tester.getRect(find.byKey(const ValueKey('help')));
    expect(action.height, greaterThanOrEqualTo(48));
    expect(helpRect.width, greaterThanOrEqualTo(48));
    expect(helpRect.height, greaterThanOrEqualTo(48));
    expect(action.overlaps(helpRect), isFalse);
    // The right half of "Add holiday" (where QA saw Help open).
    await tester.tapAt(Offset(action.right - 6, action.center.dy));
    await tester.tapAt(Offset(action.right - 6, action.top + 2));
    await tester.pumpAndSettle();
    expect(added, 2);
    expect(help, 0);
  });
}
