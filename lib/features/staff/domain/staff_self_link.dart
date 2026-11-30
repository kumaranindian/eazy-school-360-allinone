import '../../../core/permissions/user_role.dart';
import 'staff.dart';
import 'staff_status.dart';

/// What the signed-in user may do with their OWN account on a staff record
/// ("This is me"). A school admin's account cannot be attached through "Give
/// login access" (that call never maps a school admin), so a school admin who
/// is also on the payroll — a principal or owner — links their account here;
/// their payslips, leave and staff profile then reach them through it.
///
/// The write itself is the ordinary staff `userId` update, which the rules
/// already allow a staff manager to make for an account of the same school.
enum SelfLinkAction {
  /// Nothing to offer.
  none,

  /// The record has no account yet: offer "This is me — link my account".
  link,

  /// The record is linked to the caller: offer "Unlink my account".
  unlink,
}

abstract final class StaffSelfLink {
  static SelfLinkAction actionFor({
    required Staff staff,
    required UserRole callerRole,
    required String callerUid,
    required bool canManageStaff,
  }) {
    if (!canManageStaff || callerRole != UserRole.schoolAdmin) {
      return SelfLinkAction.none;
    }
    if (callerUid.isEmpty) return SelfLinkAction.none;
    if (staff.userId == callerUid) return SelfLinkAction.unlink;
    if (staff.userId == null && staff.status == StaffStatus.active) {
      return SelfLinkAction.link;
    }
    return SelfLinkAction.none;
  }

  /// True when the record is the caller's own: its login settings are not
  /// changed from here (the server refuses changing one's own login).
  static bool isMine(Staff staff, String callerUid) =>
      callerUid.isNotEmpty && staff.userId == callerUid;
}
