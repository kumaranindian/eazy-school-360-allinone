import 'student_status.dart';

/// A reason a student leaves (STU-01-DEF-06). Mirrors `REASONS` in
/// `functions/student_lifecycle.js`; the server decides.
class LeavingReason {
  final String code;
  final String label;
  const LeavingReason(this.code, this.label);

  bool get needsNotes => code == 'OTHER';
}

/// What changing a student's status or class needs (STU-01-DEF-05/-06).
/// Pure, so the dialogs can show the same messages the callables
/// (`changeStudentStatus`, `transferStudentPlacement`) return.
abstract final class StudentLifecycleRules {
  static const reasons = <LeavingReason>[
    LeavingReason('RELOCATION', 'Moved to another city'),
    LeavingReason('OTHER_SCHOOL', 'Joined another school'),
    LeavingReason('FINANCIAL', 'Financial reasons'),
    LeavingReason('HEALTH', 'Health reasons'),
    LeavingReason('DISCIPLINARY', 'Disciplinary'),
    LeavingReason('PERSONAL', 'Personal or family reasons'),
    LeavingReason('COMPLETED', 'Completed the final class'),
    LeavingReason('LONG_ABSENCE', 'Long absence'),
    LeavingReason('OTHER', 'Other'),
  ];

  static LeavingReason? reasonFor(String? code) =>
      reasons.where((r) => r.code == code).firstOrNull;

  /// The statuses an admin may choose from [current]. A student who left
  /// comes back only through Re-admit; a move to another branch is its own
  /// action.
  static List<StudentStatus> choicesFrom(StudentStatus current) {
    if (current == StudentStatus.transferred) return const [];
    if (current.isLeaving) return const [StudentStatus.active];
    return [
      for (final s in const [
        StudentStatus.active,
        StudentStatus.inactive,
        StudentStatus.left,
        StudentStatus.withdrawn,
        StudentStatus.graduated,
      ])
        if (s != current) s,
    ];
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The leaving / effective date: not in the future, not before the
  /// admission, not before the current class started.
  static String? dateProblem(
    DateTime date, {
    required DateTime today,
    required DateTime admissionDate,
    DateTime? placementStart,
    DateTime? notBefore,
    String? notBeforeLabel,
    required String Function(DateTime) format,
  }) {
    final d = _day(date);
    if (d.isAfter(_day(today))) {
      return 'The date cannot be in the future (today is ${format(today)}).';
    }
    if (d.isBefore(_day(admissionDate))) {
      return 'The date cannot be before the admission date '
          '(${format(admissionDate)}).';
    }
    if (placementStart != null && d.isBefore(_day(placementStart))) {
      return 'The leaving date cannot be before the student joined the '
          'current class (${format(placementStart)}).';
    }
    if (notBefore != null && d.isBefore(_day(notBefore))) {
      return 'The date cannot be before ${notBeforeLabel ?? 'the last change'} '
          '(${format(notBefore)}).';
    }
    return null;
  }

  /// A reason from the list (+ notes, required for "Other").
  static String? reasonProblem(String? code, String notes) {
    final r = reasonFor(code);
    if (r == null) return 'Choose a reason.';
    if (r.needsNotes && notes.trim().length < 3) {
      return 'Describe the reason in the notes (at least 3 characters).';
    }
    if (notes.trim().length > 500) {
      return 'Keep the notes under 500 characters.';
    }
    return null;
  }

  /// A free-text reason (re-admit, transfer).
  static String? freeReasonProblem(String reason) {
    final r = reason.trim();
    if (r.length < 3) return 'Enter a reason (at least 3 characters).';
    if (r.length > 500) return 'Keep the reason under 500 characters.';
    return null;
  }

  /// STU-01-DEF-05: a move to the student's own section is not a move.
  static String? sameSectionProblem({
    required String studentName,
    required String? currentYearId,
    required String? currentClassId,
    required String? currentSectionId,
    required String yearId,
    required String classId,
    required String sectionId,
    required String placementLabel,
  }) {
    if (currentYearId == yearId &&
        currentClassId == classId &&
        currentSectionId == sectionId) {
      return '$studentName is already in $placementLabel.';
    }
    return null;
  }

  /// Unpaid invoices are a warning, never a block.
  static String? unpaidWarning(int count, String balance) => count == 0
      ? null
      : 'This student has $count unpaid invoice${count == 1 ? '' : 's'} '
            '($balance due). The status can still be changed; the invoices '
            'stay open.';
}
