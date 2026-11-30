// Pure rules behind SET-01-DEF-03/-04/-06/-07 and OBS-04 (mirrored by
// functions/school_setup.js, which decides).
import 'package:eazy_school_360/features/academic_setup/domain/class_status_rules.dart';
import 'package:eazy_school_360/features/academic_setup/domain/holiday_rules.dart';
import 'package:eazy_school_360/features/academic_setup/domain/school_academic_year.dart';
import 'package:eazy_school_360/features/school_setup/domain/branch.dart';
import 'package:eazy_school_360/features/school_setup/domain/branch_status.dart';
import 'package:eazy_school_360/features/school_setup/domain/branch_status_rules.dart';
import 'package:flutter_test/flutter_test.dart';

String _fmt(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

SchoolAcademicYear _year(
  String name,
  DateTime start,
  DateTime end, {
  bool archived = false,
}) => SchoolAcademicYear(
  schoolYearId: name,
  schoolId: 's1',
  name: name,
  startDate: start,
  endDate: end,
  status: archived ? SchoolYearStatus.archived : SchoolYearStatus.active,
);

Branch _branch(String id, BranchStatus status) =>
    Branch(branchId: id, schoolId: 's1', name: id, status: status);

void main() {
  group('SET-01-DEF-04 school years', () {
    final y2627 = _year(
      '2026-27',
      DateTime.utc(2026, 6, 1),
      DateTime.utc(2027, 5, 31),
    );

    test('end after start, at most 13 months long', () {
      expect(
        SchoolYearRules.rangeProblem(
          DateTime.utc(2026, 6, 1),
          DateTime.utc(2026, 6, 1),
        ),
        'End date must be after the start date.',
      );
      expect(
        SchoolYearRules.rangeProblem(
          DateTime.utc(2026, 6, 1),
          DateTime.utc(2027, 6, 30),
        ),
        isNull,
      );
      expect(
        SchoolYearRules.rangeProblem(
          DateTime.utc(2026, 6, 1),
          DateTime.utc(2027, 7, 1),
        ),
        'An academic year can be at most 13 months long.',
      );
    });

    test('an overlap with a non-archived year is refused (dd/MM/yyyy)', () {
      final problem = SchoolYearRules.validate(
        name: '2027-28',
        start: DateTime.utc(2027, 4, 1),
        end: DateTime.utc(2028, 3, 31),
        existingNames: const ['2026-27'],
        existing: [y2627],
      );
      expect(problem, 'These dates overlap 2026-27 (01/06/2026 – 31/05/2027).');
    });

    test('touching years and archived years do not block', () {
      expect(
        SchoolYearRules.validate(
          name: '2027-28',
          start: DateTime.utc(2027, 6, 1),
          end: DateTime.utc(2028, 5, 31),
          existingNames: const ['2026-27'],
          existing: [y2627],
        ),
        isNull,
      );
      expect(
        SchoolYearRules.validate(
          name: '2026-27 B',
          start: DateTime.utc(2026, 7, 1),
          end: DateTime.utc(2027, 6, 30),
          existingNames: const ['2026-27'],
          existing: [
            _year(
              '2026-27',
              DateTime.utc(2026, 6, 1),
              DateTime.utc(2027, 5, 31),
              archived: true,
            ),
          ],
        ),
        isNull,
      );
    });
  });

  group('SET-01-DEF-06 / OBS-04 holidays', () {
    final start = DateTime.utc(2026, 6, 1);
    final end = DateTime.utc(2027, 5, 31);
    String? outside(DateTime s, [DateTime? e]) => HolidayRules.outsideYear(
      s,
      e,
      yearStart: start,
      yearEnd: end,
      yearName: '2026-27',
      format: _fmt,
    );

    test('a holiday after the year ends is refused', () {
      expect(
        outside(DateTime(2027, 7, 15)),
        'Holidays must fall inside 2026-27 (01/06/2026 – 31/05/2027).',
      );
      expect(outside(DateTime(2027, 5, 20), DateTime(2027, 6, 10)), isNotNull);
      expect(outside(DateTime(2026, 5, 31)), isNotNull);
      expect(outside(DateTime(2026, 11, 8)), isNull);
      expect(outside(DateTime(2027, 5, 31)), isNull);
    });

    test('the end must be on or after the start', () {
      expect(
        HolidayRules.checkRange(DateTime(2026, 8, 10), DateTime(2026, 8, 1)),
        'The last day cannot be before the first day.',
      );
    });

    String? saturdaysOff(DateTime d) =>
        d.weekday == DateTime.saturday ? 'Saturday' : null;

    test('a holiday wholly on weekly offs warns (but is allowed)', () {
      expect(
        HolidayRules.weeklyOffWarning(
          DateTime(2026, 11, 28),
          null,
          offLabel: saturdaysOff,
          format: _fmt,
        ),
        '28/11/2026 is already a weekly off (Saturday). Save anyway?',
      );
      // Friday-Saturday: the Friday is a working day, so no warning.
      expect(
        HolidayRules.weeklyOffWarning(
          DateTime(2026, 11, 27),
          DateTime(2026, 11, 28),
          offLabel: saturdaysOff,
          format: _fmt,
        ),
        isNull,
      );
    });
  });

  group('SET-01-DEF-03 branch status', () {
    test('the only active branch cannot be deactivated', () {
      final main = _branch('main', BranchStatus.active);
      expect(
        BranchStatusRules.deactivationBlock(main, [
          main,
          _branch('old', BranchStatus.inactive),
        ]),
        'A school needs at least one active branch.',
      );
      expect(
        BranchStatusRules.deactivationBlock(main, [
          main,
          _branch('north', BranchStatus.active),
        ]),
        isNull,
      );
    });

    test('a reason is required', () {
      expect(BranchStatusRules.reasonProblem(' '), isNotNull);
      expect(BranchStatusRules.reasonProblem('Merged into Main'), isNull);
    });

    test('the impact reads as a sentence', () {
      expect(
        const BranchImpact(classes: 4, staff: 1, students: 230).summary,
        '4 active classes, 1 staff member and 230 students',
      );
      expect(const BranchImpact().summary, isNull);
    });
  });

  test('SET-01-DEF-07 linked items of a class', () {
    final impact = ClassImpact.fromMap({
      'timetables': 1,
      'feeStructures': ['Term fee'],
      'exams': ['Mid-term'],
    });
    expect(
      impact.linksText,
      'Also linked: 1 timetable; fee structures: Term fee; exams: Mid-term.',
    );
    expect(const ClassImpact().linksText, isNull);
  });
}
