// ATT-01-OBS-03 / -04 and the cross-cutting "names, not emails".
import 'package:eazy_school_360/core/audit/actor.dart';
import 'package:eazy_school_360/features/attendance/domain/attendance_history_entry.dart';
import 'package:eazy_school_360/features/attendance/domain/attendance_status.dart';
import 'package:eazy_school_360/features/dashboard/domain/dashboard_summaries.dart';
import 'package:flutter_test/flutter_test.dart';

String _at(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

void main() {
  test('ATT-01-OBS-03: a correction reads old → new · reason · who · when', () {
    final h = AttendanceHistoryEntry(
      revision: 2,
      previousStatus: AttendanceStatus.absent,
      newStatus: AttendanceStatus.present,
      reason: 'Came late with a note',
      changedBy: 'uid-1',
      changedByName: 'Priya Raman',
      changedByRole: 'TEACHER',
      changedAt: DateTime(2026, 11, 27, 9, 14),
    );
    expect(
      h.describe(_at),
      'Absent → Present · Came late with a note · Priya Raman (Teacher) · '
      '27/11/2026 09:14',
    );
    const old = AttendanceHistoryEntry(
      revision: 1,
      newStatus: AttendanceStatus.present,
      changedBy: 'uid-1',
    );
    expect(old.describe(_at), 'Not marked → Present · Unknown user');
  });

  test('names, not emails: "Name (Role)"', () {
    expect(Actor.label('Priya Raman', 'FINANCE'), 'Priya Raman (Finance)');
    expect(Actor.label(null, 'SCHOOL_ADMIN'), isNot(contains('@')));
    expect(Actor.label('', null), 'Someone');
  });

  test('ATT-01-OBS-04: on a holiday nobody is "not marked"', () {
    final today = AttendanceToday.from(
      expectedStudents: 40,
      registers: const [],
      noSchoolLabel: 'Holiday: Founders Day',
    );
    expect(today.isSchoolDay, isFalse);
    expect(today.notMarked, 0);
    final working = AttendanceToday.from(
      expectedStudents: 40,
      registers: const [],
    );
    expect(working.notMarked, 40);
  });
}
