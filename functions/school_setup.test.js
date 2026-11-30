'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { fakeDb } = require('./test_support');
const s = require('./school_setup');
const cv = require('./contact_validation');

const now = new Date('2026-11-28T10:00:00Z');
const d = (key) => new Date(`${key}T00:00:00Z`);
const B = 'schools/sA/branches';
const seed = (extra = {}) => ({
  'schools/sA': { name: 'A', status: 'ACTIVE', countryCode: 'IN', dateFormat: 'dd/MM/yyyy' },
  'schools/sU': { name: 'U', status: 'ACTIVE', countryCode: 'US', dateFormat: 'MM/dd/yyyy' },
  'users/adminA': { schoolId: 'sA', status: 'ACTIVE', role: 'SCHOOL_ADMIN' },
  'users/adminU': { schoolId: 'sU', status: 'ACTIVE', role: 'SCHOOL_ADMIN' },
  'users/branchA': { schoolId: 'sA', branchId: 'b1', status: 'ACTIVE', role: 'BRANCH_ADMIN' },
  'users/teacherA': { schoolId: 'sA', branchId: 'b1', status: 'ACTIVE', role: 'TEACHER' },
  [`${B}/b1`]: { schoolId: 'sA', name: 'Main', status: 'ACTIVE' },
  ...extra,
});
const ctx = (db) => ({ db, now });
const call = (fn, db, uid, data) => s[fn](ctx(db), uid, undefined, data);

// ---- contact validation (SET-01-DEF-05 / DEF-09) ------------------------------

test('Indian phones: 10 digits, optional +91 and spaces, stored normalised', () => {
  assert.strictEqual(cv.indianPhone('98765 43210'), '+919876543210');
  assert.strictEqual(cv.indianPhone('+91 98765-43210'), '+919876543210');
  assert.strictEqual(cv.indianPhone('044 2345 6789'), '+914423456789', 'the trunk 0 before 10 digits is dropped');
  assert.strictEqual(cv.indianPhone('0442345678'), null, 'ten digits starting with 0');
  assert.strictEqual(cv.indianPhone('4423456789'), '+914423456789', 'landline with STD code');
  assert.strictEqual(cv.indianPhone('98765432101'), null, '11 digits');
  assert.strictEqual(cv.indianPhone('98765abcde'), null, 'letters');
  assert.strictEqual(cv.indianPhone('+1 9876543210'), null, 'another country code');
  assert.deepStrictEqual(cv.normalizePhone('', 'IN'), { value: null });
  assert.ok(cv.normalizePhone('12345', 'IN').error);
  // Other countries keep the loose check.
  assert.deepStrictEqual(cv.normalizePhone('+1 (415) 555-0100', 'US'), { value: '+1 (415) 555-0100' });
});

test('PIN codes and websites', () => {
  assert.ok(cv.isPostalCode('600001', 'IN'));
  for (const bad of ['12ab', '012345', '60000', '6000011']) assert.ok(!cv.isPostalCode(bad, 'IN'), bad);
  assert.ok(cv.isPostalCode('SW1A 1AA', 'GB'));
  assert.ok(!cv.isPostalCode('abc$', 'GB'));
  assert.ok(cv.isWebsite('https://school.example.in/about'));
  assert.ok(cv.isWebsite('http://www.school.org'));
  for (const bad of ['school', 'www.school.org', 'ftp://school.org', 'https://bad host.com', 'https://localhost']) assert.ok(!cv.isWebsite(bad), bad);
});

test('saveSchoolProfile rejects an 11-digit phone, a bad website and PIN "12ab"; stores a normalised phone', async () => {
  const db = fakeDb(seed());
  const base = { name: 'Green Valley', email: 'office@gv.in' };
  for (const [profile, key] of [
    [{ ...base, phone: '98765432101' }, 'phone'],
    [{ ...base, website: 'not a site' }, 'website'],
    [{ ...base, postalCode: '12ab' }, 'postalCode'],
    [{ ...base, email: 'office@' }, 'email'],
    [{ ...base, alternatePhone: '98765abcde' }, 'alternatePhone'],
  ]) {
    const r = await call('saveSchoolProfile', db, 'adminA', { schoolId: 'sA', profile });
    assert.strictEqual(r.error, 'INVALID_ARGUMENT', key);
    assert.deepStrictEqual(r.keys, [key]);
  }
  const r = await call('saveSchoolProfile', db, 'adminA', {
    schoolId: 'sA', profile: { ...base, phone: '+91 98765 43210', website: 'https://gv.in', postalCode: '600001' },
  });
  assert.ok(r.result);
  const doc = db.store.get('schools/sA');
  assert.strictEqual(doc.phone, '+919876543210');
  assert.strictEqual(doc.postalCode, '600001');
  assert.strictEqual(doc.countryCode, 'IN', 'regional settings untouched');
});

test('saveSchoolProfile: only the school admin; unknown fields (status, country) refused', async () => {
  const db = fakeDb(seed());
  assert.strictEqual((await call('saveSchoolProfile', db, 'branchA', { schoolId: 'sA', profile: { name: 'X', email: 'a@b.in' } })).error, 'PERMISSION_DENIED');
  assert.strictEqual((await call('saveSchoolProfile', db, 'adminU', { schoolId: 'sA', profile: { name: 'X', email: 'a@b.in' } })).error, 'PERMISSION_DENIED');
  for (const extra of [{ status: 'ACTIVE' }, { country: 'Narnia' }, { currency: 'USD' }]) {
    const r = await call('saveSchoolProfile', db, 'adminA', { schoolId: 'sA', profile: { name: 'X', email: 'a@b.in', ...extra } });
    assert.strictEqual(r.error, 'INVALID_ARGUMENT');
  }
});

test('saveBranch: branch phone with letters is refused (shared validator); duplicate names refused', async () => {
  const db = fakeDb(seed());
  const bad = await call('saveBranch', db, 'adminA', { schoolId: 'sA', branch: { name: 'North', phone: '98ab765432' } });
  assert.deepStrictEqual([bad.error, bad.keys], ['INVALID_ARGUMENT', ['phone']]);
  const dup = await call('saveBranch', db, 'adminA', { schoolId: 'sA', branch: { name: 'main' } });
  assert.deepStrictEqual(dup.keys, ['name']);
  const ok = await call('saveBranch', db, 'adminA', { schoolId: 'sA', branch: { name: 'North', phone: '9876543210', postalCode: '600002' } });
  const created = db.store.get(`${B}/${ok.result.branchId}`);
  assert.strictEqual(created.status, 'ACTIVE');
  assert.strictEqual(created.phone, '+919876543210');
  // A branch admin edits their own branch, never creates one.
  assert.strictEqual((await call('saveBranch', db, 'branchA', { schoolId: 'sA', branch: { name: 'East' } })).error, 'PERMISSION_DENIED');
  assert.ok((await call('saveBranch', db, 'branchA', { schoolId: 'sA', branchId: 'b1', branch: { name: 'Main campus' } })).result);
  assert.strictEqual((await call('saveBranch', db, 'teacherA', { schoolId: 'sA', branchId: 'b1', branch: { name: 'T' } })).error, 'PERMISSION_DENIED');
});

// ---- branch status (SET-01-DEF-03) -------------------------------------------

test('the last active branch cannot be deactivated', async () => {
  const db = fakeDb(seed({ [`${B}/b2`]: { schoolId: 'sA', name: 'Old', status: 'INACTIVE' } }));
  const r = await call('setBranchStatus', db, 'adminA', { schoolId: 'sA', branchId: 'b1', active: false, reason: 'Closing down' });
  assert.strictEqual(r.error, 'FAILED_PRECONDITION');
  assert.strictEqual(r.reason, 'A school needs at least one active branch.');
  assert.strictEqual(db.store.get(`${B}/b1`).status, 'ACTIVE');
});

test('another branch: dry run lists the impact; deactivation needs a reason and records who/when/why', async () => {
  const db = fakeDb(seed({
    [`${B}/b2`]: { schoolId: 'sA', name: 'North', status: 'ACTIVE' },
    [`${B}/b2/academicYears/y1`]: { status: 'ACTIVE' },
    [`${B}/b2/academicYears/y1/classes/c1`]: { status: 'ACTIVE' },
    [`${B}/b2/academicYears/y1/classes/c2`]: { status: 'INACTIVE' },
    [`${B}/b2/staff/t1`]: { status: 'ACTIVE' },
    [`${B}/b2/students/st1`]: { status: 'ACTIVE' },
    [`${B}/b2/students/st2`]: { status: 'ACTIVE' },
    [`${B}/b2/students/st3`]: { status: 'LEFT' },
  }));
  const dry = await call('setBranchStatus', db, 'adminA', { schoolId: 'sA', branchId: 'b2', active: false, dryRun: true });
  assert.deepStrictEqual(dry.result.impact, { classes: 1, staff: 1, students: 2 });
  assert.strictEqual(db.store.get(`${B}/b2`).status, 'ACTIVE', 'a dry run writes nothing');
  const noReason = await call('setBranchStatus', db, 'adminA', { schoolId: 'sA', branchId: 'b2', active: false, reason: ' ' });
  assert.deepStrictEqual(noReason.keys, ['reason']);
  assert.strictEqual((await call('setBranchStatus', db, 'branchA', { schoolId: 'sA', branchId: 'b2', active: false, reason: 'Merged' })).error, 'PERMISSION_DENIED');
  const r = await call('setBranchStatus', db, 'adminA', { schoolId: 'sA', branchId: 'b2', active: false, reason: 'Merged into Main' });
  assert.deepStrictEqual(r.result, { status: 'INACTIVE' });
  const b2 = db.store.get(`${B}/b2`);
  assert.deepStrictEqual([b2.status, b2.statusReason, b2.statusChangedBy], ['INACTIVE', 'Merged into Main', 'adminA']);
  assert.strictEqual(b2.statusChangedAt, now);
});

// ---- school years (SET-01-DEF-04) --------------------------------------------

const year2627 = { 'schools/sA/academicYears/y2627': { name: '2026-27', status: 'ACTIVE', startDate: d('2026-06-01'), endDate: d('2027-05-31'), startDateKey: '2026-06-01', endDateKey: '2027-05-31' } };

test('year rules: end after start, at most 13 months', () => {
  assert.ok(s.yearRangeProblem(d('2026-06-01'), d('2026-06-01')));
  assert.ok(s.yearRangeProblem(d('2026-06-01'), d('2026-05-01')));
  assert.strictEqual(s.yearRangeProblem(d('2026-06-01'), d('2027-06-30')), null, '13 months less a day');
  assert.ok(s.yearRangeProblem(d('2026-06-01'), d('2027-07-01')));
  assert.strictEqual(s.formatDate(d('2027-05-31'), 'dd/MM/yyyy'), '31/05/2027');
  assert.strictEqual(s.formatDate(d('2027-05-31'), 'MM/dd/yyyy'), '05/31/2027');
});

test('an overlapping school year is rejected with the school-format message', async () => {
  const db = fakeDb(seed(year2627));
  const r = await call('createSchoolYear', db, 'adminA', { schoolId: 'sA', name: '2027-28', startDateKey: '2027-04-01', endDateKey: '2028-03-31' });
  assert.strictEqual(r.error, 'INVALID_ARGUMENT');
  assert.strictEqual(r.reason, 'These dates overlap 2026-27 (01/06/2026 – 31/05/2027).');
  const okYear = await call('createSchoolYear', db, 'adminA', { schoolId: 'sA', name: '2027-28', startDateKey: '2027-06-01', endDateKey: '2028-05-31' });
  assert.ok(okYear.result.schoolYearId);
  const stored = db.store.get(`schools/sA/academicYears/${okYear.result.schoolYearId}`);
  assert.deepStrictEqual([stored.startDateKey, stored.endDateKey, stored.status], ['2027-06-01', '2028-05-31', 'ACTIVE']);
  // Too long, and end before start.
  assert.ok((await call('createSchoolYear', db, 'adminA', { schoolId: 'sA', name: 'Long', startDateKey: '2030-01-01', endDateKey: '2031-03-01' })).error);
  assert.ok((await call('createSchoolYear', db, 'adminA', { schoolId: 'sA', name: 'Back', startDateKey: '2030-01-01', endDateKey: '2029-12-01' })).error);
  assert.strictEqual((await call('createSchoolYear', db, 'branchA', { schoolId: 'sA', name: 'X', startDateKey: '2035-01-01', endDateKey: '2035-12-01' })).error, 'PERMISSION_DENIED');
});

test('an archived year does not block an overlap; restoring it re-checks', async () => {
  const db = fakeDb(seed({ 'schools/sA/academicYears/y2627': { ...year2627['schools/sA/academicYears/y2627'], status: 'ARCHIVED' } }));
  const r = await call('createSchoolYear', db, 'adminA', { schoolId: 'sA', name: '2026-27 B', startDateKey: '2026-07-01', endDateKey: '2027-06-30' });
  assert.ok(r.result);
  const back = await call('setSchoolYearArchived', db, 'adminA', { schoolId: 'sA', schoolYearId: 'y2627', archived: false });
  assert.strictEqual(back.error, 'FAILED_PRECONDITION');
  assert.match(back.reason, /^These dates overlap 2026-27 B \(01\/07\/2026 – 30\/06\/2027\)\.$/);
  assert.ok((await call('setSchoolYearArchived', db, 'adminA', { schoolId: 'sA', schoolYearId: r.result.schoolYearId, archived: true })).result);
});

// ---- a branch's current year --------------------------------------------------

const Y = `${B}/b1/academicYears`;
const branchYears = {
  [`${Y}/a`]: { name: '2025-26', status: 'ACTIVE', startDateKey: '2025-06-01', endDateKey: '2026-05-31', startDate: d('2025-06-01'), endDate: d('2026-05-31') },
  [`${Y}/b`]: { name: '2026-27', status: 'DRAFT', schoolYearId: 'b', startDateKey: '2026-06-01', endDateKey: '2027-05-31', startDate: d('2026-06-01'), endDate: d('2027-05-31') },
  [`${Y}/legacy`]: { name: 'Old', status: 'CLOSED', startDateKey: '2024-06-01', endDateKey: '2025-05-31', startDate: d('2024-06-01'), endDate: d('2025-05-31') },
};

test('only one current year: switching asks first, then changes both in one transaction', async () => {
  const db = fakeDb(seed(branchYears));
  const ask = await call('updateAcademicYear', db, 'branchA', { schoolId: 'sA', branchId: 'b1', academicYearId: 'b', status: 'ACTIVE' });
  assert.strictEqual(ask.error, 'FAILED_PRECONDITION');
  assert.deepStrictEqual(ask.keys, ['CURRENT_YEAR_EXISTS', 'a']);
  assert.strictEqual(db.store.get(`${Y}/b`).status, 'DRAFT');
  const r = await call('updateAcademicYear', db, 'branchA', { schoolId: 'sA', branchId: 'b1', academicYearId: 'b', status: 'ACTIVE', makeCurrent: true });
  assert.deepStrictEqual(r.result, { status: 'ACTIVE', closed: ['a'] });
  assert.strictEqual(db.store.get(`${Y}/a`).status, 'CLOSED');
  assert.strictEqual(db.store.get(`${Y}/b`).status, 'ACTIVE');
  assert.strictEqual(db.store.get(`${Y}/b`).name, '2026-27', 'a linked year keeps the school name');
});

test('a legacy branch year cannot be moved onto another year, nor past 13 months', async () => {
  const db = fakeDb(seed(branchYears));
  const base = { schoolId: 'sA', branchId: 'b1', academicYearId: 'legacy', name: 'Old', status: 'CLOSED' };
  const r = await call('updateAcademicYear', db, 'adminA', { ...base, startDateKey: '2025-01-01', endDateKey: '2025-12-31' });
  assert.strictEqual(r.reason, 'These dates overlap 2025-26 (01/06/2025 – 31/05/2026).');
  assert.ok((await call('updateAcademicYear', db, 'adminA', { ...base, startDateKey: '2023-01-01', endDateKey: '2024-05-01' })).error);
  assert.ok((await call('updateAcademicYear', db, 'adminA', { ...base, startDateKey: '2024-06-01', endDateKey: '2025-04-30' })).result);
  assert.strictEqual((await call('updateAcademicYear', db, 'teacherA', { ...base, startDateKey: '2024-06-01', endDateKey: '2025-04-30' })).error, 'PERMISSION_DENIED');
});

// ---- holidays (SET-01-DEF-06) ---------------------------------------------------

test('a holiday outside the academic year is rejected; end must be on/after start', async () => {
  const db = fakeDb(seed(branchYears));
  const base = { schoolId: 'sA', branchId: 'b1', academicYearId: 'b' };
  const out = await call('saveHoliday', db, 'branchA', { ...base, holiday: { name: 'Trip', type: 'SCHOOL', dateKey: '2027-07-15' } });
  assert.strictEqual(out.reason, 'Holidays must fall inside 2026-27 (01/06/2026 – 31/05/2027).');
  assert.deepStrictEqual(out.keys, ['date']);
  const tail = await call('saveHoliday', db, 'branchA', { ...base, holiday: { name: 'Summer', type: 'VACATION', dateKey: '2027-05-20', endDateKey: '2027-06-10' } });
  assert.deepStrictEqual(tail.keys, ['endDate']);
  const back = await call('saveHoliday', db, 'branchA', { ...base, holiday: { name: 'Back', type: 'SCHOOL', dateKey: '2026-08-10', endDateKey: '2026-08-01' } });
  assert.strictEqual(back.reason, 'The last day cannot be before the first day.');
  const ok = await call('saveHoliday', db, 'branchA', { ...base, holiday: { name: 'Diwali', type: 'FESTIVAL', dateKey: '2026-11-08' } });
  const h = db.store.get(`${Y}/b/holidays/${ok.result.holidayId}`);
  assert.deepStrictEqual([h.date.toISOString(), h.endDate, h.status, h.academicYearId], ['2026-11-08T00:00:00.000Z', null, 'ACTIVE', 'b']);
  const dup = await call('saveHoliday', db, 'branchA', { ...base, holiday: { name: 'diwali', type: 'FESTIVAL', dateKey: '2026-11-08' } });
  assert.deepStrictEqual(dup.keys, ['name']);
  // Editing the same holiday is not a duplicate of itself.
  assert.ok((await call('saveHoliday', db, 'branchA', { ...base, holidayId: ok.result.holidayId, holiday: { name: 'Diwali', type: 'FESTIVAL', dateKey: '2026-11-08', status: 'INACTIVE' } })).result);
  assert.strictEqual((await call('saveHoliday', db, 'teacherA', { ...base, holiday: { name: 'T', type: 'SCHOOL', dateKey: '2026-11-09' } })).error, 'PERMISSION_DENIED');
});

// ---- classes and sections (SET-01-DEF-07) ----------------------------------------

test('a class with active students cannot be deactivated; the message lists linked items', async () => {
  const C = `${Y}/b/classes`;
  const db = fakeDb(seed({
    ...branchYears,
    [`${C}/g1`]: { name: 'Grade 1', status: 'ACTIVE' },
    [`${C}/g1/sections/A`]: { name: 'A', status: 'ACTIVE' },
    [`${C}/g2`]: { name: 'Grade 2', status: 'ACTIVE' },
    ...Object.fromEntries([1, 2, 3].map((i) => [`${B}/b1/students/s${i}`, { status: 'ACTIVE', currentAcademicYearId: 'b', currentClassId: 'g1', currentSectionId: 'A' }])),
    [`${B}/b1/students/s4`]: { status: 'LEFT', currentAcademicYearId: 'b', currentClassId: 'g2', currentSectionId: 'A' },
    [`${B}/b1/feeStructures/f1`]: { name: 'Term fee', academicYearId: 'b', classId: 'g1', status: 'ACTIVE' },
    [`${B}/b1/examinations/e1`]: { name: 'Mid-term', academicYearId: 'b', classId: 'g2', status: 'SCHEDULED' },
  }));
  const base = { schoolId: 'sA', branchId: 'b1', academicYearId: 'b' };
  const r = await call('setClassStatus', db, 'branchA', { ...base, classId: 'g1', active: false });
  assert.strictEqual(r.error, 'FAILED_PRECONDITION');
  assert.strictEqual(r.reason, 'Grade 1 has 3 active students. Move them to another class first. Also linked: fee structures: Term fee.');
  const sec = await call('setClassStatus', db, 'branchA', { ...base, classId: 'g1', sectionId: 'A', active: false });
  assert.match(sec.reason, /^Grade 1-A has 3 active students\./);
  assert.strictEqual(db.store.get(`${C}/g1`).status, 'ACTIVE');
  // No students (only one who left): a dry run lists the links, then it deactivates.
  const dry = await call('setClassStatus', db, 'branchA', { ...base, classId: 'g2', active: false, dryRun: true });
  assert.deepStrictEqual(dry.result.impact.exams, ['Mid-term']);
  assert.deepStrictEqual((await call('setClassStatus', db, 'branchA', { ...base, classId: 'g2', active: false })).result, { status: 'INACTIVE' });
  assert.strictEqual(db.store.get(`${C}/g2`).status, 'INACTIVE');
  assert.strictEqual((await call('setClassStatus', db, 'teacherA', { ...base, classId: 'g2', active: true })).error, 'PERMISSION_DENIED');
});

test('STU-01-DEF-03: the admission age cut-off is a profile setting (a real day and month)', async () => {
  const db = fakeDb(seed());
  const base = { name: 'Green Valley', email: 'office@gv.in' };
  const bad = await call('saveSchoolProfile', db, 'adminA', { schoolId: 'sA', profile: { ...base, ageCutoffMonth: 2, ageCutoffDay: 30 } });
  assert.strictEqual(bad.error, 'INVALID_ARGUMENT');
  assert.deepStrictEqual(bad.keys, ['ageCutoffDay']);
  const r = await call('saveSchoolProfile', db, 'adminA', { schoolId: 'sA', profile: { ...base, ageCutoffMonth: 6, ageCutoffDay: 1 } });
  assert.ifError(r.error);
  assert.strictEqual(db.store.get('schools/sA').ageCutoffMonth, 6);
  assert.strictEqual(db.store.get('schools/sA').ageCutoffDay, 1);
});
