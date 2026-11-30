// STF-01-DEF-02 / DEF-03: staff dates and one phone / email per staff member.
import 'package:eazy_school_360/core/regional/dial_codes.dart';
import 'package:eazy_school_360/features/staff/domain/staff_rules.dart';
import 'package:flutter_test/flutter_test.dart';

String _fmt(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

void main() {
  final today = DateTime(2026, 11, 29);

  group('STF-01-DEF-03 age on joining', () {
    test('an 11-year-old is refused; 18 on the joining date is fine', () {
      expect(
        StaffRules.dateOfBirthProblem(
          DateTime(2015, 3, 1),
          joining: DateTime(2026, 11, 1),
          today: today,
          format: _fmt,
        ),
        'A staff member must be at least 18 on the joining date (born on or '
        'before 01/11/2008).',
      );
      expect(
        StaffRules.dateOfBirthProblem(
          DateTime(2008, 11, 1),
          joining: DateTime(2026, 11, 1),
          today: today,
          format: _fmt,
        ),
        isNull,
      );
      expect(
        StaffRules.dateOfBirthProblem(
          DateTime(2027, 1, 1),
          today: today,
          format: _fmt,
        ),
        contains('future'),
      );
    });

    test('joining: not before 18, at most 3 months ahead', () {
      expect(
        StaffRules.joiningProblem(
          DateTime(2027, 3, 1),
          today: today,
          format: _fmt,
        ),
        'The joining date can be at most 3 months ahead (28/02/2027).',
      );
      expect(
        StaffRules.joiningProblem(
          DateTime(2020, 1, 1),
          dob: DateTime(2005, 6, 1),
          today: today,
          format: _fmt,
        ),
        'The joining date cannot be before the staff member turns 18 '
        '(01/06/2023).',
      );
      expect(
        StaffRules.joiningProblem(
          DateTime(2027, 2, 28),
          today: today,
          format: _fmt,
        ),
        isNull,
      );
    });

    test('above 70 is a warning', () {
      expect(
        StaffRules.ageWarning(DateTime(1950, 1, 1), on: today),
        contains('76'),
      );
      expect(StaffRules.ageWarning(DateTime(1990, 1, 1), on: today), isNull);
    });
  });

  group('STF-01-DEF-02 one key per phone and email', () {
    test('E.164: every way of writing one number gives one key', () {
      for (final p in ['98765 43210', '+91 98765-43210', '098765 43210']) {
        expect(toE164(p, countryCode: 'IN'), '+919876543210', reason: p);
      }
      expect(toE164('020 7946 0958', countryCode: 'GB'), '+442079460958');
      expect(StaffRules.phoneKey('+919876543210'), 'p_919876543210');
      expect(StaffRules.emailKey(' Priya@School.in '), 'e_priya@school.in');
      expect(
        StaffRules.duplicateMessage('Priya QATeacher', 'EMP-0001'),
        'Already used by Priya QATeacher (EMP-0001).',
      );
    });
  });
}
