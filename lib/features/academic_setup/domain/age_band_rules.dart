/// A class's age range in whole years (STU-01-DEF-03).
class AgeBand {
  final int minAge;
  final int maxAge;
  const AgeBand(this.minAge, this.maxAge);

  @override
  bool operator ==(Object other) =>
      other is AgeBand && other.minAge == minAge && other.maxAge == maxAge;

  @override
  int get hashCode => Object.hash(minAge, maxAge);

  @override
  String toString() => '$minAge–$maxAge';
}

/// The outcome of checking a date of birth for a class.
class AgeCheck {
  /// Refused outright (future, under 2).
  final String? hard;

  /// Outside the class band: allowed with an override reason.
  final String? warning;
  final int? age;
  final AgeBand? band;
  const AgeCheck({this.hard, this.warning, this.age, this.band});

  static const ok = AgeCheck();
  bool get isOk => hard == null && warning == null;
}

/// The age-band rule (STU-01-DEF-03, ADM-01-DEF-01), mirroring
/// `functions/age_rules.js` (the admission callables) and `ageBandOk` in
/// `firestore.rules` (the admission wizard). Ages are completed years on the
/// school's cut-off date (default 31 March) of the academic year's start
/// year. Impossible values are refused; outside the band needs a reason.
abstract final class AgeBandRules {
  static const minAge = 2;
  static const maxStoredAge = 30;
  static const defaultCutoffMonth = 3;
  static const defaultCutoffDay = 31;

  static const _roman = {
    'i': 1,
    'ii': 2,
    'iii': 3,
    'iv': 4,
    'v': 5,
    'vi': 6,
    'vii': 7,
    'viii': 8,
    'ix': 9,
    'x': 10,
    'xi': 11,
    'xii': 12,
  };

  /// A sensible band from a class name (Grade 1 → 5–7), or null.
  static AgeBand? defaultBand(String name) {
    final n = name.trim().toLowerCase();
    if (n.isEmpty) return null;
    bool has(String pattern) => RegExp(pattern).hasMatch(n);
    if (has(r'pre[- ]?nursery|play ?group|play ?school|toddler')) {
      return const AgeBand(2, 3);
    }
    if (has(r'\bnursery\b|pre[- ]?kg\b|\bprekg\b|pre[- ]?primary')) {
      return const AgeBand(2, 4);
    }
    if (has(r'\blkg\b|lower ?kg|jr\.? ?kg|junior ?kg|\bkg ?1\b|\bpp ?1\b')) {
      return const AgeBand(3, 5);
    }
    if (has(
      r'\bukg\b|upper ?kg|sr\.? ?kg|senior ?kg|\bkg ?2\b|\bpp ?2\b|^kg$|kindergarten',
    )) {
      return const AgeBand(4, 6);
    }
    int? grade;
    final numbered = RegExp(
      r'^(?:grade|class|std\.?|standard|gr\.?|year)?\s*(\d{1,2})(?:st|nd|rd|th)?\b',
    ).firstMatch(n);
    if (numbered != null) {
      grade = int.parse(numbered.group(1)!);
    } else {
      final roman = RegExp(
        r'^(?:grade|class|std\.?|standard)?\s*([ivx]{1,4})\b',
      ).firstMatch(n);
      if (roman != null) grade = _roman[roman.group(1)];
    }
    if (grade == null || grade < 1 || grade > 12) return null;
    return AgeBand(grade + 4, grade + 6);
  }

  /// The stored band, else the name's default, else null.
  static AgeBand? bandOf({int? minAge, int? maxAge, required String name}) {
    if (minAge != null && maxAge != null && minAge <= maxAge) {
      return AgeBand(minAge, maxAge);
    }
    return defaultBand(name);
  }

  /// Problems with a class's own band settings (class form), or null.
  static String? settingsProblem(int? minAge, int? maxAge) {
    if (minAge == null && maxAge == null) return null;
    if (minAge == null || maxAge == null) {
      return 'Enter both ages, or leave both empty.';
    }
    if (minAge < 0 || maxAge > maxStoredAge) {
      return 'Enter ages between 0 and $maxStoredAge.';
    }
    if (minAge > maxAge) {
      return 'The minimum age cannot be above the maximum age.';
    }
    return null;
  }

  /// The cut-off in [startYear] (29 February falls back to the 28th).
  static DateTime cutoff(int startYear, {int? month, int? day}) {
    final m = (month != null && month >= 1 && month <= 12)
        ? month
        : defaultCutoffMonth;
    final last = DateTime(startYear, m + 1, 0).day;
    final d = (day != null && day >= 1) ? day : defaultCutoffDay;
    return DateTime(startYear, m, d > last ? last : d);
  }

  /// Completed years and months on [on].
  static ({int years, int months}) ageParts(DateTime dob, DateTime on) {
    var months =
        (on.year - dob.year) * 12 +
        (on.month - dob.month) -
        (on.day < dob.day ? 1 : 0);
    if (months < 0) months = 0;
    return (years: months ~/ 12, months: months % 12);
  }

  /// Completed years on [on].
  static int ageOn(DateTime dob, DateTime on) {
    var age = on.year - dob.year;
    if (dob.month > on.month || (dob.month == on.month && dob.day > on.day)) {
      age -= 1;
    }
    return age;
  }

  static AgeCheck check({
    required DateTime dateOfBirth,
    required DateTime today,
    AgeBand? band,
    DateTime? cutoffDate,
    String? className,
    String? studentName,
    required String Function(DateTime) format,
  }) {
    final dob = DateTime(dateOfBirth.year, dateOfBirth.month, dateOfBirth.day);
    final t = DateTime(today.year, today.month, today.day);
    if (dob.isAfter(t)) {
      return const AgeCheck(hard: 'The date of birth cannot be in the future.');
    }
    if (ageOn(dob, t) < minAge) {
      return AgeCheck(
        hard:
            'A student must be at least $minAge years old (born on or before '
            '${format(DateTime(t.year - minAge, t.month, t.day))}).',
      );
    }
    if (band == null || cutoffDate == null) return AgeCheck.ok;
    final age = ageOn(dob, cutoffDate);
    if (age >= band.minAge && age <= band.maxAge) return AgeCheck.ok;
    final who = (studentName ?? '').trim().isEmpty
        ? 'The child'
        : studentName!.trim();
    final p = ageParts(dob, cutoffDate);
    return AgeCheck(
      // "Kavin will be 4y 2m on 31/03/2027; Grade 1 needs 5–7 years."
      warning:
          '$who will be ${p.years}y ${p.months}m on ${format(cutoffDate)}; '
          '${className ?? 'This class'} needs ${band.minAge}–${band.maxAge} years.',
      age: age,
      band: band,
    );
  }

  /// An override reason of 3-500 characters.
  static String? overrideReasonProblem(String reason) {
    final r = reason.trim();
    if (r.length < 3) return 'Give a reason (at least 3 characters).';
    if (r.length > 500) return 'Keep the reason under 500 characters.';
    return null;
  }
}
