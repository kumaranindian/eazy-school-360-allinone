// PAR-01-DEF-01 / STF-01-DEF-06: while a password session still has its
// temporary password (users/{uid}.login.mustChangePassword), the rules deny
// the school's data: students, fees, attendance, messages. Only the school
// and branch documents (to route to the change-password page) stay readable.
// Prefix: mcp-.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertSucceeds, assertFails } from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc, updateDoc, serverTimestamp } from 'firebase/firestore';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-eazy-school-360',
    firestore: { rules: readFileSync(process.env.RULES_FILE || '../firestore.rules', 'utf8') },
  });
});
after(async () => env.cleanup());

const S = 'mcp-s';
const audit = (uid) => ({ createdAt: serverTimestamp(), updatedAt: serverTimestamp(), createdBy: uid, updatedBy: uid });
const as = (uid, provider = 'password') =>
  env.authenticatedContext(uid, { firebase: { sign_in_provider: provider }, email: `${uid}@x.com`, email_verified: true }).firestore();
const P = (...rest) => ['schools', S, 'branches', 'north', ...rest];

async function flag(uid, value) {
  await env.withSecurityRulesDisabled(async (c) => {
    await updateDoc(doc(c.firestore(), 'users', uid), { 'login.mustChangePassword': value });
  });
}

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (c) => {
    const d = c.firestore();
    await setDoc(doc(d, 'schools', S), { name: S, status: 'ACTIVE', ...audit('seed') });
    await setDoc(doc(d, ...P()), { schoolId: S, name: 'north', status: 'ACTIVE', ...audit('seed') });
    const login = { enabled: true, methods: ['PASSWORD', 'GOOGLE'], effective: ['PASSWORD', 'GOOGLE'], mustChangePassword: true };
    await setDoc(doc(d, 'users', 'mcp-parent'), { schoolId: S, branchId: 'north', role: 'PARENT', status: 'ACTIVE', email: 'mcp-parent@x.com', linkedParentId: 'par1', login, ...audit('seed') });
    await setDoc(doc(d, 'users', 'mcp-teacher'), { schoolId: S, branchId: 'north', role: 'TEACHER', status: 'ACTIVE', email: 'mcp-teacher@x.com', linkedParentId: null, login, ...audit('seed') });
    await setDoc(doc(d, ...P('students', 'kid')), { schoolId: S, branchId: 'north', firstName: 'Kid', status: 'ACTIVE', currentClassId: 'c1', currentSectionId: 'a', ...audit('seed') });
    await setDoc(doc(d, ...P('students', 'kid', 'parentLinks', 'par1')), { schoolId: S, branchId: 'north', studentId: 'kid', parentId: 'par1', canAccessPortal: true, status: 'ACTIVE', ...audit('seed') });
    await setDoc(doc(d, ...P('invoices', 'kid__y1__T1')), { schoolId: S, branchId: 'north', studentId: 'kid', status: 'ISSUED', ...audit('seed') });
  });
});

test('with a temporary password the parent cannot read the child or the fees', async () => {
  const db = as('mcp-parent');
  await assertFails(getDoc(doc(db, ...P('students', 'kid'))));
  await assertFails(getDoc(doc(db, ...P('invoices', 'kid__y1__T1'))));
  // ...but the school, the branch and their own profile load (routing).
  await assertSucceeds(getDoc(doc(db, 'schools', S)));
  await assertSucceeds(getDoc(doc(db, ...P())));
  await assertSucceeds(getDoc(doc(db, 'users', 'mcp-parent')));
});

test('once the password is changed the same reads work', async () => {
  await flag('mcp-parent', false);
  const db = as('mcp-parent');
  await assertSucceeds(getDoc(doc(db, ...P('students', 'kid'))));
  await assertSucceeds(getDoc(doc(db, ...P('invoices', 'kid__y1__T1'))));
});

test('a Google sign-in never used the temporary password and is not held back', async () => {
  const db = as('mcp-parent', 'google.com');
  await assertSucceeds(getDoc(doc(db, ...P('students', 'kid'))));
});

test('STF-01-DEF-06: a teacher with a temporary password reads nothing of the school', async () => {
  const db = as('mcp-teacher');
  await assertFails(getDoc(doc(db, ...P('students', 'kid'))));
  await assertSucceeds(getDoc(doc(db, 'schools', S)));
});
