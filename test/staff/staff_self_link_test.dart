import 'package:eazy_school_360/core/permissions/user_role.dart';
import 'package:eazy_school_360/features/staff/domain/staff_self_link.dart';
import 'package:eazy_school_360/features/staff/domain/staff_status.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/staff_fakes.dart';

void main() {
  SelfLinkAction act({
    String? userId,
    StaffStatus status = StaffStatus.active,
    UserRole role = UserRole.schoolAdmin,
    String uid = 'me',
    bool canManage = true,
  }) => StaffSelfLink.actionFor(
    staff: fakeStaff('s1', userId: userId, status: status),
    callerRole: role,
    callerUid: uid,
    canManageStaff: canManage,
  );

  test('a school admin may link an unlinked active record', () {
    expect(act(), SelfLinkAction.link);
  });

  test('their own record offers unlink', () {
    expect(act(userId: 'me'), SelfLinkAction.unlink);
  });

  test('someone else\'s login is never replaced', () {
    expect(act(userId: 'other'), SelfLinkAction.none);
  });

  test('only a school admin who can manage staff', () {
    for (final r in UserRole.values.where((r) => r != UserRole.schoolAdmin)) {
      expect(act(role: r), SelfLinkAction.none, reason: r.name);
    }
    expect(act(canManage: false), SelfLinkAction.none, reason: 'support view');
    expect(act(uid: ''), SelfLinkAction.none);
  });

  test('not on a record that has left', () {
    for (final s in StaffStatus.values.where((s) => s != StaffStatus.active)) {
      expect(act(status: s), SelfLinkAction.none, reason: s.name);
    }
    // ...but you can always unlink yourself
    expect(
      act(userId: 'me', status: StaffStatus.resigned),
      SelfLinkAction.unlink,
    );
  });

  test('isMine', () {
    expect(StaffSelfLink.isMine(fakeStaff('s1', userId: 'me'), 'me'), isTrue);
    expect(StaffSelfLink.isMine(fakeStaff('s1'), ''), isFalse);
    expect(StaffSelfLink.isMine(fakeStaff('s1', userId: 'x'), 'me'), isFalse);
  });
}
