// School Setup writes that moved to callables (functions/school_setup.js):
// branch create/edit/status, class and section status. Each has a control
// (what a client may still write) and the refused write. Prefix: ss-.
import { readFileSync } from 'node:fs';
import { test, before, after } from 'node:test';
import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { doc, serverTimestamp, setDoc, updateDoc } from 'firebase/firestore';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-eazy-school-360',
    firestore: { rules: readFileSync(process.env.RULES_FILE || '../firestore.rules', 'utf8') },
  });
  await seed();
});
after(async () => env.cleanup());

const A = 'ss-a';
const N = 'north';
const Y = 'y1';
const base = { createdAt: serverTimestamp(), updatedAt: serverTimestamp(), createdBy: 'seed', updatedBy: 'seed' };
const as = (uid) => env.authenticatedContext(uid, { firebase: { sign_in_provider: 'password' } }).firestore();
const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: uid });
const branch = (d, b = N) => doc(d, 'schools', A, 'branches', b);
const cls = (d) => doc(d, 'schools', A, 'branches', N, 'academicYears', Y, 'classes', 'g1');
const sec = (d) => doc(d, 'schools', A, 'branches', N, 'academicYears', Y, 'classes', 'g1', 'sections', 'sa');

async function seed() {
  await env.withSecurityRulesDisabled(async (c) => {
    const d = c.firestore();
    await setDoc(doc(d, 'schools', A), { name: A, status: 'ACTIVE', countryCode: 'IN', ...base });
    for (const b of [N, 'south']) await setDoc(branch(d, b), { schoolId: A, name: b, status: 'ACTIVE', ...base });
    for (const [uid, u] of Object.entries({
      'ss-admin': { branchId: null, role: 'SCHOOL_ADMIN' },
      'ss-ba': { branchId: N, role: 'BRANCH_ADMIN' },
    })) {
      await setDoc(doc(d, 'users', uid), { name: 'T', email: `${uid}@example.com`, status: 'ACTIVE', schoolId: A, linkedParentId: null, ...u, ...base });
    }
    await setDoc(doc(d, 'schools', A, 'branches', N, 'academicYears', Y), { schoolId: A, branchId: N, name: '2026-27', status: 'ACTIVE', ...base });
    await setDoc(cls(d), { schoolId: A, branchId: N, academicYearId: Y, name: 'Grade 1', code: 'G1', displayOrder: 1, status: 'ACTIVE', ...base });
    await setDoc(sec(d), { schoolId: A, branchId: N, academicYearId: Y, classId: 'g1', name: 'A', code: 'A', capacity: 30, status: 'ACTIVE', ...base });
  });
}

test('SET-01-DEF-03/-09: a branch is never edited or (de)activated by a client', async () => {
  for (const uid of ['ss-admin', 'ss-ba']) {
    await assertFails(updateDoc(branch(as(uid)), { status: 'INACTIVE', ...stamp(uid) }));
    await assertFails(updateDoc(branch(as(uid)), { phone: '98ab765432', ...stamp(uid) }));
    await assertFails(updateDoc(branch(as(uid)), { name: 'Renamed', ...stamp(uid) }));
  }
  await assertFails(setDoc(branch(as('ss-admin'), 'east'), { schoolId: A, name: 'East', status: 'ACTIVE', ...base, createdBy: 'ss-admin', updatedBy: 'ss-admin' }));
});

test('SET-01-DEF-07: class and section details stay editable; their status is callable-only', async () => {
  for (const uid of ['ss-admin', 'ss-ba']) {
    await assertSucceeds(updateDoc(cls(as(uid)), { name: `Grade 1 (${uid})`, ...stamp(uid) }));
    await assertFails(updateDoc(cls(as(uid)), { status: 'INACTIVE', ...stamp(uid) }));
    await assertSucceeds(updateDoc(sec(as(uid)), { capacity: 32, ...stamp(uid) }));
    await assertFails(updateDoc(sec(as(uid)), { status: 'INACTIVE', ...stamp(uid) }));
  }
});
