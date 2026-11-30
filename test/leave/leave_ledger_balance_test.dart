import 'package:eazy_school_360/features/leave/domain/leave_balance.dart';
import 'package:eazy_school_360/features/leave/domain/leave_enums.dart';
import 'package:flutter_test/flutter_test.dart';

LeaveLedgerEntry _e(String id, LedgerEntryType t, int units, DateTime? at) =>
    LeaveLedgerEntry(
      entryId: id,
      staffId: 's9',
      typeId: 'STAFF__cl',
      academicYearId: 'y1',
      type: t,
      units: units,
      applicationId: 'lv-1',
      actorId: 'u',
      actorName: 'Priya Admin',
      at: at,
    );

void main() {
  group('LV-01-DEF-01 the ledger keeps both lines', () {
    test('taken is −N and restored is +N, both kept in date order', () {
      final consume = _e(
        'lv-1__consume',
        LedgerEntryType.consume,
        2,
        DateTime.utc(2026, 11, 2, 9),
      );
      final restore = _e(
        'lv-1__restore',
        LedgerEntryType.restore,
        2,
        DateTime.utc(2026, 11, 3, 9),
      );
      final ordered = LeaveLedgerEntry.inOrder([consume, restore]);
      expect(ordered.map((e) => e.entryId), ['lv-1__restore', 'lv-1__consume']);
      expect(consume.signedUnits, -2);
      expect(restore.signedUnits, 2);
      expect(consume.label, 'Leave taken: −1 day');
      expect(restore.label, 'Leave restored: +1 day');
    });

    test('an entry still being written stays on top, nothing is dropped', () {
      final a = _e('a', LedgerEntryType.consume, 2, DateTime.utc(2026, 1, 1));
      final b = _e('b', LedgerEntryType.restore, 2, null);
      expect(LeaveLedgerEntry.inOrder([a, b]).map((e) => e.entryId), [
        'b',
        'a',
      ]);
    });
  });

  group(
    'LV-01-OBS-01 pro-rated entitlement (mirrors functions/leave_ops.js)',
    () {
      int pro(int units, String? joined) =>
          LeaveBalanceMath.proRatedEntitlement(
            annualUnits: units,
            startKey: '2026-04-01',
            endKey: '2027-03-31',
            joiningKey: joined,
          );

      test(
        'full when joined before the year; share of months left otherwise',
        () {
          expect(pro(24, '2020-01-01'), 24);
          expect(pro(24, null), 24);
          expect(pro(24, '2026-10-20'), 12);
          expect(pro(4, '2026-11-03'), 1);
          expect(pro(24, '2027-05-01'), 0);
        },
      );
    },
  );
}
