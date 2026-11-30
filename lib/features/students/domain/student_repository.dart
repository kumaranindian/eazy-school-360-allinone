import 'academic_record_status.dart';
import 'paged_result.dart';
import 'parent_student_link.dart';
import 'relationship_type.dart';
import 'student.dart';
import 'student_academic_record.dart';
import 'student_status.dart';

/// Students and everything that nests under a student:
/// `academicRecords` (the real academic-history source of truth) and
/// `parentLinks` (the student side of the parent-student relationship —
/// see `ParentRepository` for the parent side and the cross-student
/// lookup). See `docs/milestone-3-student-parent-management.md`.
abstract class StudentRepository {
  /// Default roster view: one Firestore equality filter (status, or no
  /// filter) plus `orderBy displayNameLower`, cursor-paginated — never an
  /// unbounded fetch. Combining a class/section filter at the same time is
  /// intentionally not supported here (see docs — avoids a combinatorial
  /// set of composite indexes); use [fetchStudentsByPlacement] for that.
  Future<PagedResult<Student>> fetchStudents({
    required String schoolId,
    required String branchId,
    StudentStatus? status,
    int pageSize = 25,
    Object? cursor,
  });

  /// How many students have [status] (all of them when null), counted by
  /// the server: one aggregate read, never a download of the documents.
  Future<int> countStudents({
    required String schoolId,
    required String branchId,
    StudentStatus? status,
  });

  /// Students currently placed in a specific class (and, optionally,
  /// section) — reads the current-placement cache on [Student], not the
  /// academic-history subcollection, so this stays cheap.
  Future<PagedResult<Student>> fetchStudentsByPlacement({
    required String schoolId,
    required String branchId,
    required String academicYearId,
    required String classId,
    String? sectionId,
    int pageSize = 25,
    Object? cursor,
  });

  /// Prefix search on name — see docs for why this (not class/section
  /// filters) is the one dimension combined with free text.
  Future<PagedResult<Student>> searchStudentsByName({
    required String schoolId,
    required String branchId,
    required String query,
    int pageSize = 25,
    Object? cursor,
  });

  Future<PagedResult<Student>> searchStudentsByAdmissionNumber({
    required String schoolId,
    required String branchId,
    required String query,
    int pageSize = 25,
    Object? cursor,
  });

  Future<Student?> getStudent(
    String schoolId,
    String branchId,
    String studentId,
  );

  Stream<Student?> watchStudent(
    String schoolId,
    String branchId,
    String studentId,
  );

  Future<bool> isAdmissionNumberAvailable(
    String schoolId,
    String branchId,
    String admissionNumber, {
    String? excludingStudentId,
  });

  /// Admission (brief §13): creates the student profile AND its first
  /// academic-enrollment record in one atomic batch — a student is never
  /// left in a state where one exists without the other.
  Future<String> admitStudent({
    required Student student,
    required String academicYearId,
    required String classId,
    required String sectionId,
    String? rollNumber,
    String? ageOverrideReason,
    required String createdBy,
  });

  /// Students of the branch with this full name and date of birth, to warn
  /// about a likely duplicate admission (STU-01-OBS-01).
  Future<List<Student>> findByNameAndBirthDate({
    required String schoolId,
    required String branchId,
    required String fullName,
    required DateTime dateOfBirth,
  });

  Future<void> updateStudentProfile(
    Student student, {
    required String updatedBy,
  });

  Future<String> uploadStudentPhoto({
    required String schoolId,
    required String branchId,
    required String studentId,
    required List<int> fileBytes,
    required String fileExtension,
    required String updatedBy,
  });

  /// A status change through the `changeStudentStatus` callable
  /// (STU-01-DEF-06). Leaving (Left / Withdrawn / Passed out) needs a
  /// [reasonCode] (+ [notes] for "Other") and closes the open placements on
  /// [effectiveDate]; Re-admit ([StudentStatus.active] from a leaving status)
  /// needs a free-text [reason] and a [placement]. [dryRun] only reports the
  /// unpaid invoices.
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
  });

  /// A placement change (brief §19) through the `transferStudentPlacement`
  /// callable (STU-01-DEF-05): never to the current section; closes the
  /// current record as [closeOldRecordAs] on [effectiveDate] and opens a new
  /// one with a roll number unique in the new section (the next free one when
  /// [newRollNumber] is empty) — one transaction, history is kept.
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
  });

  /// Moves an ACTIVE student to another branch of the same school (school admin
  /// only), as one atomic batch — see `BranchTransferWrites`. History stays in
  /// the old branch; the new branch gets the student already placed, plus the
  /// guardians. Returns the audit entry's id.
  Future<String> transferToBranch({
    required String schoolId,
    required String fromBranchId,
    required String studentId,
    required String toBranchId,
    required String admissionNumber,
    required String academicYearId,
    required String classId,
    required String sectionId,
    String? rollNumber,
    String? reason,
    required DateTime effectiveDate,
    required String updatedBy,
  });

  /// Adds an extra class (e.g. the afternoon day-care class of a child who is
  /// in pre-school in the morning) without touching the main class: one new
  /// ACTIVE `academicRecords` document of kind EXTRA plus the student's cache,
  /// in one transaction. Fails if it duplicates the main class or another
  /// extra, or when the student already has the maximum.
  Future<void> addExtraPlacement({
    required String schoolId,
    required String branchId,
    required String studentId,
    required String academicYearId,
    required String classId,
    required String sectionId,
    String label = '',
    String? rollNumber,
    required String updatedBy,
  });

  /// Ends an extra class: its record is closed (kept in the history) and it
  /// leaves the student's cache.
  Future<void> removeExtraPlacement({
    required String schoolId,
    required String branchId,
    required String studentId,
    required String recordId,
    required String updatedBy,
  });

  /// Chronological, oldest first — see
  /// `docs/milestone-3-student-parent-management.md` → "Academic History
  /// UI".
  Stream<List<StudentAcademicRecord>> watchAcademicHistory(
    String schoolId,
    String branchId,
    String studentId,
  );

  Stream<List<ParentStudentLink>> watchParentLinks(
    String schoolId,
    String branchId,
    String studentId,
  );

  Future<void> linkParentToStudent({
    required String schoolId,
    required String branchId,
    required String studentId,
    required String parentId,
    required RelationshipType relationshipType,
    bool isPrimary = false,
    bool isEmergencyContact = false,
    bool canAccessPortal = false,
    required String createdBy,
  });

  Future<void> updateParentLink(
    ParentStudentLink link, {
    required String updatedBy,
  });
}

/// Where a re-admitted student is placed.
class ReadmitPlacement {
  final String academicYearId;
  final String classId;
  final String sectionId;
  final String? rollNumber;
  const ReadmitPlacement({
    required this.academicYearId,
    required this.classId,
    required this.sectionId,
    this.rollNumber,
  });
}

/// What [StudentRepository.changeStudentStatus] reports back.
class StudentStatusResult {
  /// Open invoices (a warning; the change is never blocked by them).
  final int unpaidInvoices;
  final int unpaidMinor;
  final String? currency;

  /// The roll number given on Re-admit.
  final String? rollNumber;
  const StudentStatusResult({
    this.unpaidInvoices = 0,
    this.unpaidMinor = 0,
    this.currency,
    this.rollNumber,
  });

  factory StudentStatusResult.fromMap(Map<String, dynamic> m) {
    final unpaid = (m['unpaidInvoices'] as Map?) ?? const {};
    return StudentStatusResult(
      unpaidInvoices: (unpaid['count'] as num?)?.toInt() ?? 0,
      unpaidMinor: (unpaid['balanceMinor'] as num?)?.toInt() ?? 0,
      currency: unpaid['currency'] as String?,
      rollNumber: m['rollNumber'] as String?,
    );
  }
}

/// What [StudentRepository.transferStudent] reports back.
class PlacementMoveResult {
  final String rollNumber;

  /// True when the server chose the next free roll number.
  final bool rollAssigned;
  final String placement;
  const PlacementMoveResult({
    required this.rollNumber,
    this.rollAssigned = false,
    this.placement = '',
  });

  factory PlacementMoveResult.fromMap(Map<String, dynamic> m) =>
      PlacementMoveResult(
        rollNumber: m['rollNumber'] as String? ?? '',
        rollAssigned: m['rollAssigned'] == true,
        placement: m['placement'] as String? ?? '',
      );
}
