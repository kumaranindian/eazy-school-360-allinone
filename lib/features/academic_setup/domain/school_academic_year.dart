import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/constants/firestore_fields.dart';
import 'academic_year.dart';
import '../../../core/utils/date_formatting.dart';
import 'academic_year_status.dart';

enum SchoolYearStatus {
  active('ACTIVE', 'Active'),
  archived('ARCHIVED', 'Archived');

  final String wireValue;
  final String label;
  const SchoolYearStatus(this.wireValue, this.label);

  static SchoolYearStatus fromWire(Object? v) =>
      v == 'ARCHIVED' ? archived : active;
}

/// A school-wide academic year: `/schools/{schoolId}/academicYears/{id}`.
///
/// Only the definition (name and dates) lives here. Each branch opens it,
/// which creates that branch's own `academicYears/{sameId}` document; classes,
/// students, fees and results stay branch-owned. Immutable except for
/// archiving (firestore.rules).
class SchoolAcademicYear {
  final String schoolYearId;
  final String schoolId;
  final String name;
  final DateTime startDate;
  final DateTime endDate;
  final SchoolYearStatus status;

  const SchoolAcademicYear({
    required this.schoolYearId,
    required this.schoolId,
    required this.name,
    required this.startDate,
    required this.endDate,
    this.status = SchoolYearStatus.active,
  });

  bool get isOpenable => status == SchoolYearStatus.active;

  factory SchoolAcademicYear.fromFirestore(
    String schoolId,
    String id,
    Map<String, dynamic> data,
  ) => SchoolAcademicYear(
    schoolYearId: id,
    schoolId: schoolId,
    name: data[FirestoreFields.name] as String? ?? '',
    startDate: AcademicDates.read(
      data['startDate'] as Timestamp,
      data['startDateKey'] as String?,
    ),
    endDate: AcademicDates.read(
      data['endDate'] as Timestamp,
      data['endDateKey'] as String?,
    ),
    status: SchoolYearStatus.fromWire(data[FirestoreFields.status]),
  );

  Map<String, dynamic> toFirestoreCreate({required String createdBy}) => {
    FirestoreFields.schoolId: schoolId,
    FirestoreFields.name: name,
    'startDate': Timestamp.fromDate(AcademicDates.civil(startDate)),
    'endDate': Timestamp.fromDate(AcademicDates.civil(endDate)),
    'startDateKey': AcademicDates.key(startDate),
    'endDateKey': AcademicDates.key(endDate),
    FirestoreFields.status: SchoolYearStatus.active.wireValue,
    FirestoreFields.createdAt: FieldValue.serverTimestamp(),
    FirestoreFields.updatedAt: FieldValue.serverTimestamp(),
    FirestoreFields.createdBy: createdBy,
    FirestoreFields.updatedBy: createdBy,
  };

  /// The branch's copy of this year (what opening creates). Starts as a DRAFT:
  /// the branch decides when it becomes its active year.
  AcademicYear forBranch(String branchId) => AcademicYear(
    academicYearId: schoolYearId,
    schoolId: schoolId,
    branchId: branchId,
    name: name,
    startDate: startDate,
    endDate: endDate,
    status: AcademicYearStatus.draft,
    schoolYearId: schoolYearId,
  );
}

enum OpenYearOutcome { opened, alreadyOpen, failed }

class OpenYearResult {
  final String branchId;
  final OpenYearOutcome outcome;
  final String? message;
  const OpenYearResult(this.branchId, this.outcome, [this.message]);
}

typedef YearSpan = ({String name, DateTime start, DateTime end});

/// Pure checks shared by the form and the repository, mirrored by
/// `createSchoolYear` / `updateAcademicYear` in functions/school_setup.js
/// (SET-01-DEF-04), which decide.
abstract final class SchoolYearRules {
  static const int maxMonths = 13;

  /// A problem with a year's own dates (end after start, at most
  /// [maxMonths] months long), or null.
  static String? rangeProblem(DateTime? start, DateTime? end) {
    if (start == null || end == null) {
      return 'Choose both a start and an end date.';
    }
    final s = AcademicDates.civil(start);
    final e = AcademicDates.civil(end);
    if (!e.isAfter(s)) return 'End date must be after the start date.';
    if (!e.isBefore(addMonths(s, maxMonths))) {
      return 'An academic year can be at most $maxMonths months long.';
    }
    return null;
  }

  /// The same calendar day [months] later (clamped to that month's end).
  static DateTime addMonths(DateTime date, int months) {
    final first = DateTime.utc(date.year, date.month + months);
    final lastDay = DateTime.utc(first.year, first.month + 1, 0).day;
    return DateTime.utc(
      first.year,
      first.month,
      date.day > lastDay ? lastDay : date.day,
    );
  }

  /// The first of [others] whose dates overlap [start]..[end] (inclusive).
  static YearSpan? overlapping(
    DateTime start,
    DateTime end,
    Iterable<YearSpan> others,
  ) {
    final s = AcademicDates.civil(start);
    final e = AcademicDates.civil(end);
    for (final o in others) {
      if (!AcademicDates.civil(o.start).isAfter(e) &&
          !s.isAfter(AcademicDates.civil(o.end))) {
        return o;
      }
    }
    return null;
  }

  /// "These dates overlap 2026-27 (01/06/2026 – 31/05/2027)." in the
  /// school's date format.
  static String overlapMessage(YearSpan o) =>
      'These dates overlap ${o.name} '
      '(${formatDisplayDate(o.start)} – ${formatDisplayDate(o.end)}).';

  /// A user-facing problem with a new year definition, or null. [existing]
  /// are the school's years; an archived one never blocks an overlap.
  static String? validate({
    required String name,
    required DateTime? start,
    required DateTime? end,
    required Iterable<String> existingNames,
    Iterable<SchoolAcademicYear> existing = const [],
  }) {
    final n = name.trim();
    if (n.isEmpty) return 'Enter a name, e.g. 2026-2027.';
    if (n.length > 100) return 'The name is too long (100 characters at most).';
    final range = rangeProblem(start, end);
    if (range != null) return range;
    final lower = n.toLowerCase();
    if (existingNames.any((e) => e.trim().toLowerCase() == lower)) {
      return 'A school year named "$n" already exists.';
    }
    final clash = overlapping(start!, end!, [
      for (final y in existing)
        if (y.status != SchoolYearStatus.archived)
          (name: y.name, start: y.startDate, end: y.endDate),
    ]);
    return clash == null ? null : overlapMessage(clash);
  }

  /// The registry years a branch can still open: active, and not yet opened
  /// there (matched by id).
  static List<SchoolAcademicYear> openableIn(
    Iterable<SchoolAcademicYear> registry,
    Iterable<String> openedYearIds,
  ) {
    final opened = openedYearIds.toSet();
    return [
      for (final y in registry)
        if (y.isOpenable && !opened.contains(y.schoolYearId)) y,
    ];
  }
}
