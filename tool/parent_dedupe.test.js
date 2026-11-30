'use strict';
// STU-02 clean-up: duplicates sharing an email are merged into the record
// with the login (children re-linked, nothing deleted); orphaned logins get
// their email back; anything ambiguous is reported, not touched.
const test = require('node:test');
const assert = require('node:assert');
const { fakeDb } = require('../functions/test_support');
const d = require('./parent_dedupe');

const S = 'schools/s1';
const B = `${S}/branches/b1`;
const seed = () => ({
  [S]: { name: 'S', status: 'ACTIVE' },
  [B]: { name: 'Main' },
  // Two records for Meena from the double admit; the second has the login.
  [`${B}/parents/m1`]: { firstName: 'Meena', email: 'meena@x.com', status: 'ACTIVE', createdAt: new Date('2026-06-01') },
  [`${B}/parents/m2`]: { firstName: 'Meena', email: 'Meena@X.com', status: 'ACTIVE', linkedUserId: 'meena', createdAt: new Date('2026-06-02') },
  'users/meena': { role: 'PARENT', schoolId: 's1', email: 'meena@x.com', linkedParentId: 'm2' },
  [`${B}/students/kid1/parentLinks/m1`]: { schoolId: 's1', parentId: 'm1', studentId: 'kid1', relationshipType: 'MOTHER', isPrimary: true, status: 'ACTIVE' },
  [`${B}/students/kid2/parentLinks/m2`]: { schoolId: 's1', parentId: 'm2', studentId: 'kid2', relationshipType: 'MOTHER', isPrimary: true, status: 'ACTIVE' },
  [`${B}/parentAccess/m1`]: { parentId: 'm1', classKeys: ['g1'], sectionKeys: ['g1__a'] },
  [`${B}/parentAccess/m2`]: { parentId: 'm2', classKeys: ['g3'], sectionKeys: ['g3__b'] },
  [`${S}/parentEmails/meena@x.com`]: { parentId: 'm1', email: 'meena@x.com' },
  // Ravi's email was cleared while the login stayed (STU-02-DEF-02).
  [`${B}/parents/r1`]: { firstName: 'Ravi', email: null, status: 'ACTIVE', linkedUserId: 'ravi' },
  'users/ravi': { role: 'PARENT', schoolId: 's1', email: 'ravi@x.com', linkedParentId: 'r1' },
  // Two logins for one email: a person decides.
  [`${B}/parents/x1`]: { email: 'twin@x.com', status: 'ACTIVE', linkedUserId: 'tx1' },
  [`${B}/parents/x2`]: { email: 'twin@x.com', status: 'ACTIVE', linkedUserId: 'tx2' },
});

test('the dry run lists the merge and the restore, and leaves two-login sets alone', async () => {
  const db = fakeDb(seed());
  const p = d.plan(await d.load(db, 's1'));
  assert.deepStrictEqual(p.actions.map(d.describe), [
    'MERGE b1/parents/m1 -> m2 (meena@x.com); children re-linked: kid1',
    'RESTORE b1/parents/r1 email = ravi@x.com (login ravi)',
  ]);
  assert.deepStrictEqual(p.skipped.map((s) => [s.kind, s.parentIds]), [['TWO_LOGINS', ['x1', 'x2']]]);
  assert.strictEqual(db.store.get(`${B}/parents/m1`).status, 'ACTIVE', 'a dry run writes nothing');
});

test('apply merges into the record with the login, re-links children, keeps history, and audits', async () => {
  const db = fakeDb(seed());
  const p = d.plan(await d.load(db, 's1'));
  await d.apply(db, p, { now: 'NOW' });
  const dup = db.store.get(`${B}/parents/m1`);
  assert.deepStrictEqual([dup.status, dup.mergedInto, dup.mergedEmail, dup.email], ['INACTIVE', 'm2', 'meena@x.com', null]);
  assert.ok(db.store.has(`${B}/parents/m1`), 'never deleted');
  const moved = db.store.get(`${B}/students/kid1/parentLinks/m2`);
  assert.deepStrictEqual([moved.parentId, moved.relationshipType, moved.isPrimary, moved.mergedFrom], ['m2', 'MOTHER', true, 'm1']);
  assert.deepStrictEqual([db.store.get(`${B}/students/kid1/parentLinks/m1`).status, db.store.get(`${B}/students/kid1/parentLinks/m1`).mergedInto], ['INACTIVE', 'm2']);
  assert.deepStrictEqual(db.store.get(`${B}/parentAccess/m2`).sectionKeys, ['g1__a', 'g3__b']);
  assert.strictEqual(db.store.get(`${S}/parentEmails/meena@x.com`).parentId, 'm2');
  assert.strictEqual(db.store.get(`${B}/parents/r1`).email, 'ravi@x.com');
  assert.strictEqual(db.store.get(`${S}/parentEmails/ravi@x.com`).parentId, 'r1');
  const audits = [...db.store.entries()].filter(([k]) => k.startsWith(`${S}/authAudit/`)).map(([, v]) => v.type).sort();
  assert.deepStrictEqual(audits, ['PARENT_EMAIL_RESTORED', 'PARENT_MERGED']);
  // Re-running finds nothing more to do.
  assert.deepStrictEqual(d.plan(await d.load(db, 's1')).actions, []);
});
