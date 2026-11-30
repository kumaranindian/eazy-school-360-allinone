/// Rules for a staff member's dates and contact details (STF-01-DEF-02/-03).
/// Pure, so the form can show exactly what `firestore.rules` enforces (age 18
/// on joining, joining not more than 3 months ahead, one phone and one email
/// per active staff member of the school).
abstract final class StaffRules {
  static const minAge = 18;
  static const warnAboveAge = 70;
  static const maxMonthsAhead = 3;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  static int ageOn(DateTime dob, DateTime on) {
    var age = on.year - dob.year;
    if (dob.month > on.month || (dob.month == on.month && dob.day > on.day)) {
      age -= 1;
    }
    return age;
  }

  static DateTime addMonths(DateTime d, int months) {
    final m = d.month + months;
    final y = d.year + (m - 1) ~/ 12;
    final mm = (m - 1) % 12 + 1;
    final last = DateTime(y, mm + 1, 0).day;
    return DateTime(y, mm, d.day > last ? last : d.day);
  }

  /// A hard problem with the date of birth (on [joining], or today).
  static String? dateOfBirthProblem(
    DateTime dob, {
    DateTime? joining,
    required DateTime today,
    required String Function(DateTime) format,
  }) {
    final on = _day(joining ?? today);
    if (_day(dob).isAfter(_day(today))) {
      return 'The date of birth cannot be in the future.';
    }
    if (ageOn(_day(dob), on) < minAge) {
      return 'A staff member must be at least $minAge on the joining date '
          '(born on or before '
          '${format(DateTime(on.year - minAge, on.month, on.day))}).';
    }
    return null;
  }

  /// A hard problem with the joining date.
  static String? joiningProblem(
    DateTime joining, {
    DateTime? dob,
    required DateTime today,
    required String Function(DateTime) format,
  }) {
    final j = _day(joining);
    final latest = addMonths(_day(today), maxMonthsAhead);
    if (j.isAfter(latest)) {
      return 'The joining date can be at most $maxMonthsAhead months ahead '
          '(${format(latest)}).';
    }
    if (dob != null) {
      final earliest = DateTime(dob.year + minAge, dob.month, dob.day);
      if (j.isBefore(_day(earliest))) {
        return 'The joining date cannot be before the staff member turns '
            '$minAge (${format(earliest)}).';
      }
    }
    return null;
  }

  /// Above 70: allowed after a confirmation.
  static String? ageWarning(DateTime dob, {required DateTime on}) {
    final age = ageOn(_day(dob), _day(on));
    return age > warnAboveAge
        ? 'This staff member will be $age on the joining date. Is the date of '
              'birth right?'
        : null;
  }

  /// The id of `schools/{s}/staffContacts/{key}` for a phone: its digits (the
  /// rules compute the same with `replace('[^0-9]', '')`).
  static String phoneKey(String phone) =>
      'p_${phone.replaceAll(RegExp(r'[^0-9]'), '')}';

  /// ... and for an email: lower-cased, '/' -> '%2F' (as parentEmailKey).
  static String emailKey(String email) =>
      'e_${email.trim().toLowerCase().replaceAll('/', '%2F')}';

  /// "Already used by Priya QATeacher (EMP-0001)."
  static String duplicateMessage(String name, String code) =>
      'Already used by $name${code.isEmpty ? '' : ' ($code)'}.';
}
