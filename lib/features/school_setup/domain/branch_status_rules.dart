import 'branch.dart';
import 'branch_status.dart';

/// What deactivating a branch affects (the server counts them:
/// `setBranchStatus` with `dryRun`).
class BranchImpact {
  final int classes;
  final int staff;
  final int students;
  const BranchImpact({this.classes = 0, this.staff = 0, this.students = 0});

  factory BranchImpact.fromMap(Map<String, dynamic>? m) => BranchImpact(
    classes: (m?['classes'] as num?)?.toInt() ?? 0,
    staff: (m?['staff'] as num?)?.toInt() ?? 0,
    students: (m?['students'] as num?)?.toInt() ?? 0,
  );

  bool get isEmpty => classes == 0 && staff == 0 && students == 0;

  /// "4 active classes, 12 staff and 230 students", or null when nothing.
  String? get summary {
    String n(int v, String one, String many) => '$v ${v == 1 ? one : many}';
    final parts = [
      if (classes > 0) n(classes, 'active class', 'active classes'),
      if (staff > 0) n(staff, 'staff member', 'staff members'),
      if (students > 0) n(students, 'student', 'students'),
    ];
    if (parts.isEmpty) return null;
    if (parts.length == 1) return parts.single;
    return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  }
}

/// Pure checks for (de)activating a branch (SET-01-DEF-03), mirrored by
/// `setBranchStatus` in functions/school_setup.js.
abstract final class BranchStatusRules {
  static const String lastActiveMessage =
      'A school needs at least one active branch.';
  static const int minReasonLength = 3;
  static const int maxReasonLength = 500;

  /// Why [branch] cannot be deactivated among [all] branches, or null.
  static String? deactivationBlock(Branch branch, Iterable<Branch> all) {
    if (branch.status != BranchStatus.active) return null;
    final othersActive = all.any(
      (b) => b.branchId != branch.branchId && b.status == BranchStatus.active,
    );
    return othersActive ? null : lastActiveMessage;
  }

  /// A problem with a status-change reason, or null.
  static String? reasonProblem(String? reason) {
    final r = reason?.trim() ?? '';
    if (r.length < minReasonLength) {
      return 'Enter a reason (at least $minReasonLength characters).';
    }
    if (r.length > maxReasonLength) {
      return 'Keep the reason under $maxReasonLength characters.';
    }
    return null;
  }
}
