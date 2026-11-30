import 'dart:typed_data';

import '../../../core/regional/regional_settings.dart';
import 'branch.dart';
import 'branch_status_rules.dart';
import 'school.dart';

/// Boundary between the rest of the app and wherever school/branch data is
/// actually stored (Firestore + Storage today). Throws an `AppFailure`
/// (via error_mapper) on failure.
abstract class SchoolRepository {
  Future<School?> getSchool(String schoolId);

  /// Updates the editable profile fields of a school — see
  /// `School.toFirestoreProfileUpdate` for exactly which fields that is.
  Future<void> updateSchoolProfile(School school, {required String updatedBy});

  /// Saves the school's country, currency, time zone and date format. The
  /// rules refuse a currency change once the server has locked it.
  Future<void> updateSchoolRegional(School school, {required String updatedBy});

  /// Uploads [fileBytes] as the school's logo to Firebase Storage and
  /// updates `School.logoUrl` to point at it, replacing any existing logo.
  /// Returns the new logo URL. Validate file type/size before calling —
  /// see `Validators.imageFile`.
  Future<String> uploadSchoolLogo({
    required String schoolId,
    required List<int> fileBytes,
    required String fileExtension,
    required String updatedBy,
  });

  /// The bytes of the school's logo at [logoUrl] (`School.logoUrl`), for
  /// documents built on the device (the payslip PDF). Never throws: null when
  /// it cannot be read in time (offline, removed, blocked), so a document is
  /// never held up by its logo.
  Future<Uint8List?> schoolLogoBytes(String logoUrl);

  Future<Branch?> getBranch(String schoolId, String branchId);

  Stream<List<Branch>> watchBranches(String schoolId);

  /// Creates a branch through the `saveBranch` callable (contact checks,
  /// unique name). Returns its id.
  Future<String> createBranch(Branch branch, {required String createdBy});

  /// Saves a branch's details (never its status: see [setBranchStatus]).
  Future<void> updateBranch(Branch branch, {required String updatedBy});

  /// What deactivating the branch would affect (SET-01-DEF-03). Throws a
  /// `ValidationFailure` when it is the school's last active branch.
  Future<BranchImpact> branchDeactivationImpact(
    String schoolId,
    String branchId,
  );

  /// (De)activates a branch with a recorded [reason] (`setBranchStatus`).
  Future<void> setBranchStatus(
    String schoolId,
    String branchId, {
    required bool active,
    required String reason,
  });

  /// Creates a brand-new school with the caller as its first
  /// [UserRole.schoolAdmin], plus a default branch. Safe to call again if
  /// a previous attempt partially failed — see
  /// FIRESTORE_ARCHITECTURE.md → "School creation" for why.
  ///
  /// Returns the new school's id.
  Future<String> createSchoolForCurrentUser({
    required String userId,
    required String userName,
    required String userEmail,
    required String schoolName,
    required String schoolEmail,
    String? schoolPhone,
    required RegionalSettings regional,
  });
}
