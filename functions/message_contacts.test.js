'use strict';
// PAR-01-TC-22: class teachers accept parent messages by default (school
// setting, default on); a teacher can opt out, or opt in for their subjects.
const test = require('node:test');
const assert = require('node:assert');
const { fakeDb } = require('./test_support');
const ta = require('./teacher_access');
const ss = require('./school_setup');

const B = 'schools/s1/branches/b1';
const seed = (extra = {}) => ({
  'schools/s1': { name: 'S', status: 'ACTIVE', countryCode: 'IN' },
  'users/admin': { schoolId: 's1', status: 'ACTIVE', role: 'SCHOOL_ADMIN' },
  [B]: { name: 'Main' },
  [`${B}/staff/t1`]: { firstName: 'Lata', lastName: 'Rao', status: 'ACTIVE', isTeacher: true, userId: 'uidT1' },
  [`${B}/academicYears/y1/subjects/math`]: { name: 'Mathematics' },
  [`${B}/teacherAssignments/a1`]: { teacherStaffId: 't1', status: 'ACTIVE', academicYearId: 'y1', classId: 'g1', sectionId: 'a', isClassTeacher: true },
  [`${B}/teacherAssignments/a2`]: { teacherStaffId: 't1', status: 'ACTIVE', academicYearId: 'y1', classId: 'g2', sectionId: 'b', subjectId: 'math' },
  ...extra,
});
const contact = (db) => db.store.get(`${B}/messageContacts/t1`);
const refresh = (db) => ta.refreshStaffAccess({ db, now: 'NOW' }, 's1', 'b1', 't1');

test('a class teacher accepts parent messages by default, for the class they lead', async () => {
  const db = fakeDb(seed());
  await refresh(db);
  const c = contact(db);
  assert.strictEqual(c.enabled, true);
  assert.strictEqual(c.byDefault, true);
  assert.deepStrictEqual(c.sectionKeys, ['y1__g1__a']);
  assert.deepStrictEqual(c.scopes, ['y1__g1__a__CLASS_TEACHER']);
  assert.strictEqual(c.name, 'Lata Rao');
});

test('a teacher who opted out stays off; one who opted in gets their subjects too', async () => {
  const off = fakeDb(seed({ [`${B}/messageContacts/t1`]: { choice: 'OFF', enabled: false } }));
  await refresh(off);
  assert.strictEqual(contact(off).enabled, false);
  assert.strictEqual(contact(off).choice, 'OFF');

  const on = fakeDb(seed({ [`${B}/messageContacts/t1`]: { choice: 'ON', enabled: true } }));
  await refresh(on);
  assert.deepStrictEqual(contact(on).scopes, ['y1__g1__a__CLASS_TEACHER', 'y1__g2__b__math']);
  assert.strictEqual(contact(on).subjectNames['y1__g2__b__math'], 'Mathematics');
});

test('the school can switch the default off; teachers who opted in stay on', async () => {
  const db = fakeDb(seed());
  await refresh(db);
  const r = await ss.saveSchoolProfile({ db, now: 'NOW' }, 'admin', undefined, {
    schoolId: 's1',
    profile: { name: 'S', email: 'office@s.in', parentsMessageClassTeachers: false },
  });
  assert.ifError(r.error);
  assert.strictEqual(contact(db).enabled, false, 'rebuilt when the setting changed');

  const optedIn = fakeDb(seed({ 'schools/s1': { name: 'S', status: 'ACTIVE', parentsMessageClassTeachers: false }, [`${B}/messageContacts/t1`]: { choice: 'ON' } }));
  await refresh(optedIn);
  assert.strictEqual(contact(optedIn).enabled, true);
});

test('a teacher with no class and no choice gets no messages', () => {
  const c = ta.buildMessageContact({
    schoolId: 's1', branchId: 'b1', staffId: 't2', now: 'NOW', defaultOn: true, existing: null,
    staff: { status: 'ACTIVE', isTeacher: true, userId: 'u2', firstName: 'X' },
    assignments: [{ status: 'ACTIVE', academicYearId: 'y1', classId: 'g2', sectionId: 'b', subjectId: 'math' }],
  });
  assert.strictEqual(c.enabled, false);
  assert.strictEqual(ta.buildMessageContact({ staff: { status: 'ACTIVE', isTeacher: true }, assignments: [] }), null, 'no login: no contact');
});
