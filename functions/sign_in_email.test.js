'use strict';
// STU-02-DEF-02: the email of a parent with a login changes only through
// "Change sign-in email"; disabling a login disables the Auth user too.
const test = require('node:test');
const assert = require('node:assert');
const { fakeDb, fakeAuth } = require('./test_support');
const a = require('./access');
const s = require('./sign_in_email');
const { ensureAuthUser } = require('./provision');

const B = 'schools/s1/branches/b1';
const TOKEN = { firebase: { sign_in_provider: 'password' } };
const seed = () => ({
  'users/admin': { schoolId: 's1', branchId: 'b1', role: 'SCHOOL_ADMIN', status: 'ACTIVE' },
  'users/teacher': { schoolId: 's1', branchId: 'b1', role: 'TEACHER', status: 'ACTIVE' },
  'users/ravi': { schoolId: 's1', branchId: 'b1', role: 'PARENT', status: 'ACTIVE', email: 'ravi@x.com', linkedParentId: 'p1', login: { enabled: true, methods: ['PASSWORD'], effective: ['PASSWORD'] } },
  [`${B}/parents/p1`]: { firstName: 'Ravi', lastName: 'QAParent', email: 'ravi@x.com', phone: '9000000002', status: 'ACTIVE', linkedUserId: 'ravi' },
  [`${B}/parents/p2`]: { firstName: 'Other', lastName: 'Parent', email: 'other@x.com', phone: '9000000003', status: 'ACTIVE' },
  [`${B}/parents/p3`]: { firstName: 'No', lastName: 'Login', email: 'nologin@x.com', phone: '9000000004', status: 'ACTIVE' },
  'schools/s1/parentEmails/ravi@x.com': { parentId: 'p1', email: 'ravi@x.com' },
  'schools/s1/parentEmails/other@x.com': { parentId: 'p2', email: 'other@x.com' },
});
const mk = () => {
  const db = fakeDb(seed());
  const auth = fakeAuth({ 'ravi@x.com': 'ravi' });
  return { db, auth, ctx: { db, auth, now: 'NOW', ensureAuthUser } };
};
const change = (ctx, data, uid = 'admin') =>
  s.changeSignInEmail(ctx, uid, TOKEN, { schoolId: 's1', branchId: 'b1', kind: 'PARENT', id: 'p1', ...data });

test('the new email is valid, unique in the school and not another account', async () => {
  const { ctx } = mk();
  assert.deepStrictEqual((await change(ctx, { newEmail: 'not-an-email' })).keys, ['newEmail']);
  const taken = await change(ctx, { newEmail: 'Other@x.com' });
  assert.strictEqual(taken.error, 'FAILED_PRECONDITION');
  assert.match(taken.reason, /Another parent of this school already uses this email/);
  assert.strictEqual((await change(ctx, { newEmail: 'ravi.new@x.com' }, 'teacher')).error, 'PERMISSION_DENIED');
  const none = await s.changeSignInEmail(ctx, 'admin', TOKEN, { schoolId: 's1', branchId: 'b1', kind: 'PARENT', id: 'p3', newEmail: 'a@b.com' });
  assert.deepStrictEqual(none.keys, ['NO_LOGIN']);
});

test('Auth, profile, record and reservation change together; audited; sessions revoked', async () => {
  const { db, auth, ctx } = mk();
  const r = await change(ctx, { newEmail: ' Ravi.New@x.com ' });
  assert.ifError(r.error);
  assert.deepStrictEqual(r.result, { email: 'ravi.new@x.com', previousEmail: 'ravi@x.com', sessionsRevoked: true });
  assert.strictEqual(auth.users.ravi.email, 'ravi.new@x.com');
  assert.ok(auth.revoked.includes('ravi'));
  assert.strictEqual(db.store.get('users/ravi').email, 'ravi.new@x.com');
  assert.strictEqual(db.store.get(`${B}/parents/p1`).email, 'ravi.new@x.com');
  assert.ok(!db.store.has('schools/s1/parentEmails/ravi@x.com'), 'old reservation freed');
  assert.strictEqual(db.store.get('schools/s1/parentEmails/ravi.new@x.com').parentId, 'p1');
  const audit = [...db.store.entries()].find(([k, v]) => k.startsWith('schools/s1/authAudit/') && v.type === 'SIGN_IN_EMAIL_CHANGED');
  assert.ok(audit, 'audited');
  assert.deepStrictEqual([audit[1].before.email, audit[1].after.email, audit[1].actorUid], ['ravi@x.com', 'ravi.new@x.com', 'admin']);
});

test('disabling a login disables the Auth user; enabling turns it back on', async () => {
  const { auth, ctx } = mk();
  const base = { schoolId: 's1', branchId: 'b1', kind: 'PARENT', id: 'p1' };
  const off = await a.setLoginAccess(ctx, 'admin', TOKEN, { ...base, enabled: false, methods: [] });
  assert.ifError(off.error);
  assert.strictEqual(auth.users.ravi.disabled, true);
  const on = await a.setLoginAccess(ctx, 'admin', TOKEN, { ...base, enabled: true, methods: ['PASSWORD'] });
  assert.ifError(on.error);
  assert.strictEqual(auth.users.ravi.disabled, false);
});
