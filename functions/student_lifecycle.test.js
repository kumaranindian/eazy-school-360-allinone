'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { fakeDb } = require('./test_support');
const life = require('./student_lifecycle');
const age = require('./age_rules');

// 29/11/2026 15:00 in India.
const nowDate = () => new Date('2026-11-29T09:30:00Z');
const B = 'schools/sA/branches/b1';
const ist = (key) => life.zonedMidnight(key, 'Asia/Kolkata');
const seed = (extra = {}) => ({
  'schools/sA': { name: 'A', status: 'ACTIVE', countryCode: 'IN', timezone: 'Asia/Kolkata', dateFormat: 'dd/MM/yyyy' },
  'users/adminA': { schoolId: 'sA', status: 'ACTIVE', role: 'SCHOOL_ADMIN' },
  'users/branchA': { schoolId: 'sA', branchId: 'b1', status: 'ACTIVE', role: 'BRANCH_ADMIN' },
  'users/teacherA': { schoolId: 'sA', branchId: 'b1', status: 'ACTIVE', role: 'TEACHER' },
  [`${B}/academicYears/y26`]: { name: '2026-27', status: 'ACTIVE', startDateKey: '2026-06-01', endDateKey: '2027-05-31' },
  [`${B}/academicYears/y26/classes/g1`]: { name: 'Grade 1', status: 'ACTIVE' },
  [`${B}/academicYears/y26/classes/g1/sections/a`]: { name: 'A', status: 'ACTIVE' },
  [`${B}/academicYears/y26/classes/g1/sections/b`]: { name: 'B', status: 'ACTIVE' },
  [`${B}/academicYears/y26/classes/g1/sections/c`]: { name: 'C', status: 'INACTIVE' },
  [`${B}/students/arjun`]: {
    displayName: 'Arjun Kumar', status: 'ACTIVE', admissionDate: ist('2026-06-01'),
    currentAcademicYearId: 'y26', currentClassId: 'g1', currentSectionId: 'a', currentRollNumber: '7',
    extraPlacements: [], extraPlacementKeys: [], extraSectionKeys: [],
  },
  [`${B}/students/arjun/academicRecords/r1`]: {
    academicYearId: 'y26', classId: 'g1', sectionId: 'a', rollNumber: '7', startDate: ist('2026-06-01'), endDate: null, status: 'ACTIVE',
  },
  [`${B}/students/meera`]: { displayName: 'Meera', status: 'ACTIVE', currentAcademicYearId: 'y26', currentClassId: 'g1', currentSectionId: 'b', currentRollNumber: '1' },
  [`${B}/students/ravi`]: { displayName: 'Ravi', status: 'ACTIVE', currentAcademicYearId: 'y26', currentClassId: 'g1', currentSectionId: 'b', currentRollNumber: '2' },
  ...extra,
});
const call = (fn, db, uid, data) => life[fn]({ db, now: 'NOW', nowDate }, uid, undefined, data);
const leave = (extra = {}) => ({ schoolId: 'sA', branchId: 'b1', studentId: 'arjun', status: 'LEFT', effectiveDate: '2026-11-20', reasonCode: 'RELOCATION', ...extra });

test('zonedMidnight is midnight in the school zone', () => {
  assert.strictEqual(ist('2026-11-20').toISOString(), '2026-11-19T18:30:00.000Z');
  assert.strictEqual(life.zonedMidnight('2026-07-01', 'America/New_York').toISOString(), '2026-07-01T04:00:00.000Z');
  assert.strictEqual(life.civilKey(ist('2026-11-20'), 'Asia/Kolkata'), '2026-11-20');
});

test('STU-01-DEF-06: leaving needs a reason and a date that is not in the future or before the admission', async () => {
  const db = fakeDb(seed());
  for (const [data, key, msg] of [
    [leave({ reasonCode: undefined }), 'reasonCode', /Choose a reason/],
    [leave({ reasonCode: 'OTHER', notes: '' }), 'notes', /Describe the reason/],
    [leave({ effectiveDate: '2026-12-01' }), 'effectiveDate', /cannot be in the future \(today is 29\/11\/2026\)/],
    [leave({ effectiveDate: '2026-05-20' }), 'effectiveDate', /before the admission date \(01\/06\/2026\)/],
    [leave({ effectiveDate: '2026-02-30' }), 'effectiveDate', /valid date/],
  ]) {
    const r = await call('changeStudentStatus', db, 'adminA', data);
    assert.strictEqual(r.error, 'INVALID_ARGUMENT', JSON.stringify(data));
    assert.deepStrictEqual(r.keys, [key]);
    assert.match(r.reason, msg);
  }
  assert.strictEqual(db.store.get(`${B}/students/arjun`).status, 'ACTIVE', 'nothing written');
});

test('STU-01-DEF-06: Left closes the placement on that date, frees the roll number and keeps history', async () => {
  const db = fakeDb(seed());
  const r = await call('changeStudentStatus', db, 'branchA', leave({ notes: 'Moved to Pune' }));
  assert.ifError(r.error);
  assert.strictEqual(r.result.closedPlacements, 1);
  const st = db.store.get(`${B}/students/arjun`);
  assert.strictEqual(st.status, 'LEFT');
  assert.strictEqual(st.statusChangeReason, 'Moved to another city');
  assert.strictEqual(st.statusReasonCode, 'RELOCATION');
  assert.strictEqual(st.statusChangeNotes, 'Moved to Pune');
  assert.strictEqual(st.statusChangedBy, 'branchA');
  assert.strictEqual(st.statusChangeDate.toISOString(), ist('2026-11-20').toISOString());
  assert.strictEqual(st.currentRollNumber, null);
  assert.strictEqual(st.currentSectionId, 'a', 'the last placement stays readable');
  const rec = db.store.get(`${B}/students/arjun/academicRecords/r1`);
  assert.strictEqual(rec.status, 'WITHDRAWN');
  assert.strictEqual(rec.endDate.toISOString(), ist('2026-11-20').toISOString());
  assert.strictEqual(rec.rollNumber, '7', 'history keeps the roll number');
});

test('Passed out closes the placement as completed', async () => {
  const db = fakeDb(seed());
  const r = await call('changeStudentStatus', db, 'adminA', leave({ status: 'GRADUATED', reasonCode: 'COMPLETED' }));
  assert.ifError(r.error);
  assert.strictEqual(db.store.get(`${B}/students/arjun/academicRecords/r1`).status, 'COMPLETED');
});

test('unpaid invoices are a warning (dry run), never a block', async () => {
  const db = fakeDb(seed({
    [`${B}/invoices/arjun__y26__T1`]: { studentId: 'arjun', status: 'PARTIALLY_PAID', balanceMinor: 250000, currency: 'INR' },
    [`${B}/invoices/arjun__y26__T0`]: { studentId: 'arjun', status: 'PAID', balanceMinor: 0, currency: 'INR' },
  }));
  const dry = await call('changeStudentStatus', db, 'adminA', leave({ dryRun: true }));
  assert.deepStrictEqual(dry.result.unpaidInvoices, { count: 1, balanceMinor: 250000, currency: 'INR' });
  assert.strictEqual(db.store.get(`${B}/students/arjun`).status, 'ACTIVE', 'a dry run writes nothing');
  const r = await call('changeStudentStatus', db, 'adminA', leave());
  assert.ifError(r.error);
  assert.strictEqual(r.result.unpaidInvoices.count, 1);
});

test('only an admin of the branch; a left student is re-admitted, not edited', async () => {
  const db = fakeDb(seed());
  assert.strictEqual((await call('changeStudentStatus', db, 'teacherA', leave())).error, 'PERMISSION_DENIED');
  await call('changeStudentStatus', db, 'adminA', leave());
  const again = await call('changeStudentStatus', db, 'adminA', leave({ status: 'INACTIVE' }));
  assert.strictEqual(again.error, 'FAILED_PRECONDITION');
  assert.match(again.reason, /Re-admit/);
  const move = await call('transferStudentPlacement', db, 'adminA', { schoolId: 'sA', branchId: 'b1', studentId: 'arjun', academicYearId: 'y26', classId: 'g1', sectionId: 'b', effectiveDate: '2026-11-25', reason: 'Parent request' });
  assert.strictEqual(move.error, 'FAILED_PRECONDITION', 'no transfer for a student who left');
});

test('Re-admit opens a new placement with a free roll number and needs a reason', async () => {
  const db = fakeDb(seed());
  await call('changeStudentStatus', db, 'adminA', leave());
  const base = { schoolId: 'sA', branchId: 'b1', studentId: 'arjun', status: 'ACTIVE', effectiveDate: '2026-11-25', placement: { academicYearId: 'y26', classId: 'g1', sectionId: 'b' } };
  assert.deepStrictEqual((await call('changeStudentStatus', db, 'adminA', base)).keys, ['reason']);
  const early = await call('changeStudentStatus', db, 'adminA', { ...base, reason: 'Family returned', effectiveDate: '2026-11-10' });
  assert.match(early.reason, /before Arjun Kumar left \(20\/11\/2026\)/);
  const taken = await call('changeStudentStatus', db, 'adminA', { ...base, reason: 'Family returned', placement: { ...base.placement, rollNumber: '2' } });
  assert.match(taken.reason, /Roll number 2 is already used in Grade 1-B/);
  const r = await call('changeStudentStatus', db, 'adminA', { ...base, reason: 'Family returned' });
  assert.ifError(r.error);
  assert.strictEqual(r.result.rollNumber, '3', 'next after 1 and 2');
  const st = db.store.get(`${B}/students/arjun`);
  assert.strictEqual(st.status, 'ACTIVE');
  assert.strictEqual(st.currentSectionId, 'b');
  assert.strictEqual(st.statusReasonCode, 'READMIT');
  const records = [...db.store.keys()].filter((k) => k.startsWith(`${B}/students/arjun/academicRecords/`));
  assert.strictEqual(records.length, 2, 'the old placement is kept');
});

test('STU-01-DEF-05: a move to the current section is refused', async () => {
  const db = fakeDb(seed());
  const r = await call('transferStudentPlacement', db, 'adminA', { schoolId: 'sA', branchId: 'b1', studentId: 'arjun', academicYearId: 'y26', classId: 'g1', sectionId: 'a', effectiveDate: '2026-11-25', reason: 'x y z' });
  assert.strictEqual(r.error, 'INVALID_ARGUMENT');
  assert.strictEqual(r.reason, 'Arjun Kumar is already in Grade 1-A.');
  assert.strictEqual(db.store.get(`${B}/students/arjun/academicRecords/r1`).status, 'ACTIVE', 'the placement stays open');
  assert.strictEqual(db.store.get(`${B}/students/arjun`).currentRollNumber, '7', 'the roll number stays');
});

test('STU-01-DEF-05: a real move needs a reason and a date in the year, and gets a roll number unique there', async () => {
  const db = fakeDb(seed());
  const base = { schoolId: 'sA', branchId: 'b1', studentId: 'arjun', academicYearId: 'y26', classId: 'g1', sectionId: 'b', effectiveDate: '2026-11-25', reason: 'Parent request' };
  assert.deepStrictEqual((await call('transferStudentPlacement', db, 'adminA', { ...base, reason: '' })).keys, ['reason']);
  assert.match((await call('transferStudentPlacement', db, 'adminA', { ...base, effectiveDate: '2027-07-01' })).reason, /inside 2026-27 \(01\/06\/2026 – 31\/05\/2027\)/);
  assert.match((await call('transferStudentPlacement', db, 'adminA', { ...base, rollNumber: '1' })).reason, /Roll number 1 is already used in Grade 1-B/);
  assert.match((await call('transferStudentPlacement', db, 'adminA', { ...base, sectionId: 'c' })).reason, /inactive/);
  const r = await call('transferStudentPlacement', db, 'adminA', base);
  assert.ifError(r.error);
  assert.deepStrictEqual(r.result, { rollNumber: '3', rollAssigned: true, placement: 'Grade 1-B' });
  const st = db.store.get(`${B}/students/arjun`);
  assert.strictEqual(st.currentSectionId, 'b');
  assert.strictEqual(st.currentRollNumber, '3');
  const old = db.store.get(`${B}/students/arjun/academicRecords/r1`);
  assert.strictEqual(old.status, 'TRANSFERRED');
  assert.strictEqual(old.endDate.toISOString(), ist('2026-11-25').toISOString());
  const fresh = [...db.store.entries()].find(([k, v]) => k.includes('/academicRecords/') && k.includes('arjun') && v.status === 'ACTIVE');
  assert.strictEqual(fresh[1].moveReason, 'Parent request');
  assert.strictEqual(fresh[1].rollNumber, '3');
});

// ---- age band (STU-01-DEF-03, ADM-01-DEF-01) -------------------------------------

test('age bands: defaults from the class name, stored values win', () => {
  assert.deepStrictEqual(age.defaultBand('Grade 1'), { minAge: 5, maxAge: 7 });
  assert.deepStrictEqual(age.defaultBand('Class 10'), { minAge: 14, maxAge: 16 });
  assert.deepStrictEqual(age.defaultBand('VI'), { minAge: 10, maxAge: 12 });
  assert.deepStrictEqual(age.defaultBand('UKG'), { minAge: 4, maxAge: 6 });
  assert.deepStrictEqual(age.defaultBand('LKG'), { minAge: 3, maxAge: 5 });
  assert.deepStrictEqual(age.defaultBand('Nursery'), { minAge: 2, maxAge: 4 });
  assert.strictEqual(age.defaultBand('Robotics club'), null);
  assert.deepStrictEqual(age.bandOf({ name: 'Grade 1', minAge: 6, maxAge: 8 }), { minAge: 6, maxAge: 8 });
  assert.ok(age.bandSettingsProblem(8, 6));
  assert.strictEqual(age.bandSettingsProblem(null, null), null);
});

test('age: completed years on the cut-off (31 March of the start year by default)', () => {
  assert.strictEqual(age.cutoffKey(2026, age.cutoffOf({})), '2026-03-31');
  assert.strictEqual(age.cutoffKey(2027, { month: 2, day: 29 }), '2027-02-28');
  assert.strictEqual(age.ageOn('2020-03-31', '2026-03-31'), 6);
  assert.strictEqual(age.ageOn('2020-04-01', '2026-03-31'), 5);
});

test('age: impossible values are refused; outside the band is a warning', () => {
  const band = { minAge: 5, maxAge: 7 };
  const base = { todayKey: '2026-11-29', band, cutoff: '2026-03-31', className: 'Grade 1', studentName: 'Arjun' };
  assert.match(age.ageProblem({ ...base, dobKey: '2026-12-01' }).hard, /future/);
  assert.strictEqual(age.ageProblem({ ...base, dobKey: '2026-11-29' }).hard, 'A student must be at least 2 years old (born on or before 29/11/2024).');
  const w = age.ageProblem({ ...base, dobKey: '2023-01-10' });
  assert.strictEqual(w.warning, 'Arjun will be 3y 2m on 31/03/2026; Grade 1 needs 5–7 years.');
  assert.deepStrictEqual(age.ageParts('2022-01-15', '2026-03-31'), { years: 4, months: 2 });
  assert.strictEqual(age.ageProblem({ ...base, dobKey: '2020-06-15' }), null);
  assert.ok(age.overrideReasonOf(' ').error);
  assert.strictEqual(age.overrideReasonOf('Skipped a year').value, 'Skipped a year');
});
