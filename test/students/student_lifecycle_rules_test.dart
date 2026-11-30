// STU-01-DEF-03/-05/-06: pure rules behind the status, transfer and age
// checks (functions/student_lifecycle.js and age_rules.js decide).
import 'package:eazy_school_360/features/academic_setup/domain/age_band_rules.dart';
import 'package:eazy_school_360/features/students/domain/student_lifecycle_rules.dart';
import 'package:eazy_school_360/features/students/domain/student_status.dart';
import 'package:flutter_test/flutter_test.dart';

String _fmt(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

void main() {
  group('STU-01-DEF-06 status', () {
    test(
      'Left / Withdrawn / Passed out are leaving statuses; only active moves',
      () {
        expect(StudentStatus.left.isLeaving, isTrue);
        expect(StudentStatus.withdrawn.isLeaving, isTrue);
        expect(StudentStatus.graduated.isLeaving, isTrue);
        expect(StudentStatus.graduated.displayName, 'Passed out');
        expect(StudentStatus.inactive.isLeaving, isFalse);
        expect(StudentStatus.withdrawn.wireValue, 'WITHDRAWN');
        expect(StudentStatus.active.canMove, isTrue);
        for (final s in StudentStatus.values.where(
          (s) => s != StudentStatus.active,
        )) {
          expect(s.canMove, isFalse, reason: s.name);
        }
      },
    );

    test('a student who left can only be re-admitted', () {
      expect(StudentLifecycleRules.choicesFrom(StudentStatus.left), [
        StudentStatus.active,
      ]);
      expect(
        StudentLifecycleRules.choicesFrom(StudentStatus.transferred),
        isEmpty,
      );
      expect(
        StudentLifecycleRules.choicesFrom(StudentStatus.active),
        containsAll([
          StudentStatus.left,
          StudentStatus.withdrawn,
          StudentStatus.graduated,
          StudentStatus.inactive,
        ]),
      );
    });

    test('the leaving date: not in the future, not before admission', () {
      String? p(DateTime d) => StudentLifecycleRules.dateProblem(
        d,
        today: DateTime(2026, 11, 29),
        admissionDate: DateTime(2026, 6, 1),
        format: _fmt,
      );
      expect(
        p(DateTime(2026, 12, 1)),
        'The date cannot be in the future (today is 29/11/2026).',
      );
      expect(
        p(DateTime(2026, 5, 20)),
        'The date cannot be before the admission date (01/06/2026).',
      );
      expect(p(DateTime(2026, 11, 29)), isNull);
      expect(p(DateTime(2026, 6, 1)), isNull);
    });

    test('a reason from the list; "Other" needs notes', () {
      expect(StudentLifecycleRules.reasonProblem(null, ''), 'Choose a reason.');
      expect(StudentLifecycleRules.reasonProblem('OTHER', ' '), isNotNull);
      expect(
        StudentLifecycleRules.reasonProblem('OTHER', 'Moved abroad'),
        isNull,
      );
      expect(StudentLifecycleRules.reasonProblem('RELOCATION', ''), isNull);
      expect(StudentLifecycleRules.freeReasonProblem('ok'), isNotNull);
    });

    test('unpaid invoices are a warning', () {
      expect(StudentLifecycleRules.unpaidWarning(0, '₹0'), isNull);
      expect(
        StudentLifecycleRules.unpaidWarning(2, '₹2,500.00'),
        contains('2 unpaid invoices (₹2,500.00 due)'),
      );
    });
  });

  test('STU-01-DEF-05: the current section is refused', () {
    String? p(String section) => StudentLifecycleRules.sameSectionProblem(
      studentName: 'Arjun',
      currentYearId: 'y1',
      currentClassId: 'g1',
      currentSectionId: 'a',
      yearId: 'y1',
      classId: 'g1',
      sectionId: section,
      placementLabel: 'Grade 1-A',
    );
    expect(p('a'), 'Arjun is already in Grade 1-A.');
    expect(p('b'), isNull);
  });

  group('STU-01-DEF-03 age band', () {
    test('defaults from the class name', () {
      expect(AgeBandRules.defaultBand('Grade 1'), const AgeBand(5, 7));
      expect(AgeBandRules.defaultBand('Class 10'), const AgeBand(14, 16));
      expect(AgeBandRules.defaultBand('VI'), const AgeBand(10, 12));
      expect(AgeBandRules.defaultBand('UKG'), const AgeBand(4, 6));
      expect(AgeBandRules.defaultBand('Robotics club'), isNull);
      expect(
        AgeBandRules.bandOf(minAge: 6, maxAge: 8, name: 'Grade 1'),
        const AgeBand(6, 8),
      );
    });

    test('the class settings: whole years, min <= max', () {
      expect(AgeBandRules.settingsProblem(null, null), isNull);
      expect(AgeBandRules.settingsProblem(5, null), isNotNull);
      expect(AgeBandRules.settingsProblem(8, 6), isNotNull);
      expect(AgeBandRules.settingsProblem(5, 40), isNotNull);
      expect(AgeBandRules.settingsProblem(5, 7), isNull);
    });

    test('the cut-off is 31 March of the start year unless set', () {
      expect(AgeBandRules.cutoff(2026), DateTime(2026, 3, 31));
      expect(
        AgeBandRules.cutoff(2027, month: 2, day: 29),
        DateTime(2027, 2, 28),
      );
      expect(
        AgeBandRules.ageOn(DateTime(2020, 3, 31), DateTime(2026, 3, 31)),
        6,
      );
      expect(
        AgeBandRules.ageOn(DateTime(2020, 4, 1), DateTime(2026, 3, 31)),
        5,
      );
    });

    AgeCheck check(DateTime dob) => AgeBandRules.check(
      dateOfBirth: dob,
      today: DateTime(2026, 11, 29),
      band: const AgeBand(5, 7),
      cutoffDate: DateTime(2026, 3, 31),
      className: 'Grade 1',
      studentName: 'Arjun',
      format: _fmt,
    );

    test('a child born today is refused (impossible); a future date too', () {
      expect(
        check(DateTime(2026, 11, 29)).hard,
        'A student must be at least 2 years old (born on or before 29/11/2024).',
      );
      expect(check(DateTime(2026, 12, 2)).hard, contains('future'));
    });

    test('outside the band is a warning that needs a reason', () {
      final c = check(DateTime(2023, 1, 10));
      expect(c.hard, isNull);
      expect(
        c.warning,
        'Arjun will be 3y 2m on 31/03/2026; Grade 1 needs 5–7 years.',
      );
      expect(check(DateTime(2020, 6, 15)).isOk, isTrue);
      expect(AgeBandRules.overrideReasonProblem(' '), isNotNull);
      expect(AgeBandRules.overrideReasonProblem('Skipped a year'), isNull);
    });
  });
}
