// STU-01-DEF-03/-04/-05/-06: a student's status and class placement change
// only through the changeStudentStatus / transferStudentPlacement callables;
// a birth date is possible (not in the future, at least 2 years ago) and in
// the class age band unless an override reason is given; a PIN is 6 digits
// for Indian schools; a class band is whole years with min <= max.
// Prefix: sl-.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { doc, setDoc, updateDoc, serverTimestamp, writeBatch, Timestamp } from 'firebase/firestore';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-eazy-school-360',
    firestore: { rules: readFileSync(process.env.RULES_FILE || '../firestore.rules', 'utf8') },
  });
});
after(async () => env.cleanup());

const IN = 'sl-in';
const GB = 'sl-gb';
const audit = (uid) => ({ createdAt: serverTimestamp(), updatedAt: serverTimestamp(), createdBy: uid, updatedBy: uid });
const upd = (uid, more) => ({ ...more, updatedAt: serverTimestamp(), updatedBy: uid });
const as = (uid) => env.authenticatedContext(uid).firestore();
const P = (s, ...rest) => ['schools', s, 'branches', 'north', ...rest];
const Y = ['academicYears', 'y26'];
// Local midnight in India, as the app stores a picked date.
const day = (key) => Timestamp.fromDate(new Date(`${key}T00:00:00+05:30`));
const yearsAgo = (n) => {
  const d = new Date();
  d.setFullYear(d.getFullYear() - n);
  return Timestamp.fromDate(d);
};

const student = (s, extra = {}) => ({
  schoolId: s, branchId: 'north', admissionNumber: 'SL-1', firstName: 'Arjun', lastName: 'K', status: 'ACTIVE',
  dateOfBirth: day('2020-06-15'), admissionDate: day('2026-06-01'),
  currentAcademicYearId: 'y26', currentClassId: 'g1', currentSectionId: 'a', currentRollNumber: '1', ...extra,
});

/** The admission batch: the student and its admission-number reservation. */
function admit(s, id, data) {
  const db = as(`sl-admin-${s}`);
  const b = writeBatch(db);
  b.set(doc(db, ...P(s, 'students', id)), { ...data, ...audit(`sl-admin-${s}`) });
  b.set(doc(db, ...P(s, 'admissionNumbers', data.admissionNumber.toLowerCase())), {
    schoolId: s, branchId: 'north', studentId: id, createdAt: serverTimestamp(), createdBy: `sl-admin-${s}`,
  });
  return b.commit();
}

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (c) => {
    const d = c.firestore();
    for (const [s, country] of [[IN, 'IN'], [GB, 'GB']]) {
      await setDoc(doc(d, 'schools', s), { name: s, status: 'ACTIVE', countryCode: country, ...audit('seed') });
      await setDoc(doc(d, ...P(s)), { schoolId: s, name: 'north', status: 'ACTIVE', ...audit('seed') });
      await setDoc(doc(d, ...P(s, ...Y)), { schoolId: s, branchId: 'north', name: '2026-27', status: 'ACTIVE', startDate: Timestamp.fromDate(new Date('2026-06-01T00:00:00Z')), startDateKey: '2026-06-01', ...audit('seed') });
      // Grade 1 has a band; Robotics has none.
      await setDoc(doc(d, ...P(s, ...Y, 'classes', 'g1')), { schoolId: s, branchId: 'north', academicYearId: 'y26', name: 'Grade 1', status: 'ACTIVE', minAge: 5, maxAge: 7, ...audit('seed') });
      await setDoc(doc(d, ...P(s, ...Y, 'classes', 'club')), { schoolId: s, branchId: 'north', academicYearId: 'y26', name: 'Robotics', status: 'ACTIVE', ...audit('seed') });
      await setDoc(doc(d, 'users', `sl-admin-${s}`), { name: 'A', email: `a@${s}.example`, status: 'ACTIVE', schoolId: s, branchId: 'north', role: 'BRANCH_ADMIN', linkedParentId: null, ...audit('seed') });
      await setDoc(doc(d, ...P(s, 'students', 'arjun')), { ...student(s), ...audit('seed') });
      await setDoc(doc(d, ...P(s, 'students', 'arjun', 'academicRecords', 'r1')), {
        studentId: 'arjun', schoolId: s, branchId: 'north', academicYearId: 'y26', classId: 'g1', sectionId: 'a', rollNumber: '1',
        startDate: day('2026-06-01'), endDate: null, status: 'ACTIVE', ...audit('seed'),
      });
    }
  });
});

const arjun = (s = IN) => doc(as(`sl-admin-${s}`), ...P(s, 'students', 'arjun'));

test('STU-01-DEF-06: status changes are refused from the app; profile edits still work', async () => {
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { status: 'LEFT' })));
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { statusChangeReason: 'Moved', statusChangeDate: day('2026-11-20') })));
  await assertSucceeds(updateDoc(arjun(), upd('sl-admin-sl-in', { firstName: 'Arjun Kumar', displayName: 'Arjun Kumar' })));
});

test('STU-01-DEF-05: the class placement is refused from the app (transferStudentPlacement)', async () => {
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { currentSectionId: 'b' })));
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { currentRollNumber: null })));
  const rec = doc(as('sl-admin-sl-in'), ...P(IN, 'students', 'arjun', 'academicRecords', 'r1'));
  await assertFails(updateDoc(rec, upd('sl-admin-sl-in', { status: 'TRANSFERRED', endDate: day('2026-11-20') })));
});

test('STU-01-DEF-04: a PIN is 6 digits not starting with 0 in India; other countries keep a loose check', async () => {
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { postalCode: 'abc' })));
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { postalCode: '012345' })));
  await assertSucceeds(updateDoc(arjun(), upd('sl-admin-sl-in', { postalCode: '600001' })));
  await assertSucceeds(updateDoc(arjun(GB), upd('sl-admin-sl-gb', { postalCode: 'SW1A 1AA' })));
  await assertFails(updateDoc(arjun(GB), upd('sl-admin-sl-gb', { postalCode: 'abc$' })));
  await assertFails(admit(IN, 's-pin', student(IN, { admissionNumber: 'SL-PIN', postalCode: '12ab' })));
});

test('STU-01-DEF-03: impossible birth dates are refused', async () => {
  await assertFails(admit(IN, 's-future', student(IN, { admissionNumber: 'SL-F', dateOfBirth: Timestamp.fromDate(new Date(Date.now() + 86400000)), currentClassId: 'club' })));
  await assertFails(admit(IN, 's-today', student(IN, { admissionNumber: 'SL-T', dateOfBirth: Timestamp.now(), currentClassId: 'club' })));
  await assertFails(updateDoc(arjun(), upd('sl-admin-sl-in', { dateOfBirth: Timestamp.now() })));
  // A class with no band only has the hard limits.
  await assertSucceeds(admit(IN, 's-club', student(IN, { admissionNumber: 'SL-C', dateOfBirth: yearsAgo(3), currentClassId: 'club' })));
});

test('STU-01-DEF-03: outside the class band needs an override reason', async () => {
  // 3 on 31/03/2026 for Grade 1 (5-7).
  const young = student(IN, { admissionNumber: 'SL-Y', dateOfBirth: day('2023-01-10') });
  await assertFails(admit(IN, 's-young', young));
  await assertFails(admit(IN, 's-young', { ...young, ageOverrideReason: 'x' }));
  await assertSucceeds(admit(IN, 's-young', { ...young, ageOverrideReason: 'Assessed as ready by the principal' }));
  // Inside the band (5 on the cut-off).
  await assertSucceeds(admit(IN, 's-ok', student(IN, { admissionNumber: 'SL-OK', dateOfBirth: day('2020-06-15') })));
});

test('a class age band is whole years with min <= max', async () => {
  const g1 = doc(as('sl-admin-sl-in'), ...P(IN, ...Y, 'classes', 'g1'));
  await assertSucceeds(updateDoc(g1, upd('sl-admin-sl-in', { minAge: 6, maxAge: 8 })));
  await assertFails(updateDoc(g1, upd('sl-admin-sl-in', { minAge: 8, maxAge: 6 })));
  await assertFails(updateDoc(g1, upd('sl-admin-sl-in', { minAge: '5', maxAge: 7 })));
  await assertFails(updateDoc(g1, upd('sl-admin-sl-in', { minAge: 5, maxAge: 40 })));
});
