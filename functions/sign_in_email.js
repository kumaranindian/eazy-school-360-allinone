'use strict';

// "Change sign-in email" (STU-02-DEF-02): the only way to change the email of
// a parent or staff member who has a login. In one call the new address is
// checked (valid, not another parent's in the school, not another account's),
// the Auth user's email, the profile and the record change together
// (provision.changeLinkedEmail: same account, old sessions revoked, the old
// address kept in previousEmails), the parent's email reservation moves, and
// the change is written to the school's authAudit log. The Firestore rules
// refuse changing or clearing that email directly while the login is on.

const access = require('./access');
const { isEmail } = require('./contact_validation');
const { changeLinkedEmail } = require('./provision');

const STAFF_ROLES = ['TEACHER', 'FINANCE', 'BRANCH_ADMIN'];

/** The parentEmails reservation id (as firestore.rules parentEmailKey). */
const emailKey = (email) => email.trim().toLowerCase().split('/').join('%2F');

const fail = (error, reason, keys) => ({ error, ...(reason ? { reason } : {}), ...(keys ? { keys } : {}) });

async function changeSignInEmail(ctx, callerUid, token, data) {
  const { db, auth, now } = ctx;
  const { schoolId, branchId, kind, id } = data || {};
  if (!['PARENT', 'STAFF'].includes(kind) || ![schoolId, branchId, id].every((v) => typeof v === 'string' && v && v.length <= 128)) {
    return fail('INVALID_ARGUMENT');
  }
  const newEmail = typeof data.newEmail === 'string' ? data.newEmail.trim().toLowerCase() : '';
  if (!newEmail || newEmail.length > 120 || !isEmail(newEmail)) return fail('INVALID_ARGUMENT', 'Enter a valid email address.', ['newEmail']);
  const caller = await access.assertAdmin(db, callerUid, schoolId, branchId, token);
  if (!caller) return fail('PERMISSION_DENIED');
  const rec = await access.loadRecord(db, { schoolId, branchId, kind, id });
  if (!rec) return fail('NOT_FOUND');
  if (!rec.uid) return fail('FAILED_PRECONDITION', `${rec.name || 'This person'} has no login yet; edit the email on the record instead.`, ['NO_LOGIN']);
  if (rec.email === newEmail) return fail('INVALID_ARGUMENT', 'This is already the sign-in email.', ['newEmail']);

  // One email per parent in the school (STU-02-DEF-01).
  if (kind === 'PARENT') {
    const held = await db.collection('schools').doc(schoolId).collection('parentEmails').doc(emailKey(newEmail)).get();
    if (held.exists && held.data().parentId && held.data().parentId !== id) {
      return fail('FAILED_PRECONDITION', 'Another parent of this school already uses this email.', ['newEmail']);
    }
  }
  const out = await changeLinkedEmail(
    { db, auth, by: callerUid, now, schoolId },
    { recordRef: rec.ref, uid: rec.uid, newEmail, allowedRoles: kind === 'PARENT' ? ['PARENT'] : STAFF_ROLES, id, name: rec.name },
  );
  if (out.outcome === 'EMAIL_IN_USE') return fail('FAILED_PRECONDITION', 'Another account already signs in with this email.', ['newEmail']);
  if (out.outcome !== 'EMAIL_UPDATED') return fail('FAILED_PRECONDITION', 'The sign-in email could not be changed.');

  const batch = db.batch();
  if (kind === 'PARENT') {
    const parentEmails = db.collection('schools').doc(schoolId).collection('parentEmails');
    if (rec.email) {
      const oldRef = parentEmails.doc(emailKey(rec.email));
      const old = await oldRef.get();
      if (old.exists && old.data().parentId === id) batch.delete(oldRef);
    }
    batch.set(parentEmails.doc(emailKey(newEmail)), { schoolId, branchId, parentId: id, email: newEmail, createdAt: now, createdBy: callerUid });
  }
  const a = access.audit(ctx, schoolId, {
    type: 'SIGN_IN_EMAIL_CHANGED',
    actorUid: callerUid,
    targetUid: rec.uid,
    targetKind: kind,
    targetId: id,
    before: { email: out.previousEmail || rec.email || null },
    after: { email: newEmail },
  });
  batch.set(a.ref, a.rec);
  await batch.commit();
  return { result: { email: newEmail, previousEmail: out.previousEmail || rec.email || null, sessionsRevoked: true } };
}

module.exports = { changeSignInEmail, emailKey };
