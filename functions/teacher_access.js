'use strict';

// teacherAccess/{uid}: the rules-readable summary of which sections a teacher
// is assigned to (ACTIVE assignments only), the teacher counterpart of
// parentAccess. firestore.rules call get() on it to decide which students a
// teacher may read; Firestore rules cannot query teacherAssignments, so this
// index is the relationship the rules trust. It is written ONLY here
// (Admin SDK) — never by a client — and rebuilt whenever an assignment or the
// staff↔login link changes (triggers in index.js) or on demand (backfill).
//
//   schools/{s}/branches/{b}/teacherAccess/{uid} = {
//     schoolId, branchId, staffId, userId,
//     sectionKeys: ['classId__sectionId', ...],           // what the rules check
//     scopes: [{ academicYearId, classId, sectionId }],   // what the app shows
//     updatedAt
//   }

const branchRef = (db, s, b) => db.collection('schools').doc(s).collection('branches').doc(b);

/** Pure: the document for one staff member, or null when they get no access. */
function buildTeacherAccess({ schoolId, branchId, staffId, staff, assignments, now }) {
  if (!staff || !staff.userId || staff.status !== 'ACTIVE' || staff.isTeacher !== true) return null;
  const seen = new Set();
  const scopes = [];
  for (const a of assignments) {
    if (a.status !== 'ACTIVE' || !a.classId || !a.sectionId) continue;
    const key = `${a.classId}__${a.sectionId}`;
    if (seen.has(key)) continue;
    seen.add(key);
    scopes.push({ academicYearId: a.academicYearId || null, classId: a.classId, sectionId: a.sectionId });
  }
  scopes.sort((x, y) => `${x.classId}__${x.sectionId}`.localeCompare(`${y.classId}__${y.sectionId}`));
  return {
    uid: staff.userId,
    data: {
      schoolId,
      branchId,
      staffId,
      userId: staff.userId,
      sectionKeys: scopes.map((s) => `${s.classId}__${s.sectionId}`),
      scopes,
      updatedAt: now,
    },
  };
}

// ---- parent messages (PAR-01-TC-22) ------------------------------------------
//
// messageContacts/{staffId} is how a parent finds a teacher to message. Class
// teachers accept parent messages BY DEFAULT (school setting
// `schools/{s}.parentsMessageClassTeachers`, default on); a teacher can opt
// out (`choice: 'OFF'`) or opt in for their subjects too (`choice: 'ON'`) from
// the Messages screen or their profile. Rebuilt here with teacherAccess, so it
// follows the assignments without the teacher ever opening Messages.

const sectionKeyOf = (a) => `${a.academicYearId}__${a.classId}__${a.sectionId}`;

/**
 * Pure: the contact document for a teacher, or null when they have none.
 * [existing] is the current document (its `choice` is the teacher's own).
 */
function buildMessageContact({ schoolId, branchId, staffId, staff, assignments, existing, defaultOn, subjectNames = {}, now }) {
  if (!staff || !staff.userId || staff.status !== 'ACTIVE' || staff.isTeacher !== true) return null;
  const choice = existing && (existing.choice === 'ON' || existing.choice === 'OFF') ? existing.choice : null;
  const live = assignments.filter((a) => a.status === 'ACTIVE' && a.academicYearId && a.classId && a.sectionId);
  const classTeacher = live.filter((a) => a.isClassTeacher === true);
  // Opted in: every class taught; by default: only the classes they lead.
  const chosen = choice === 'ON' ? live : classTeacher;
  const scopes = [];
  const sections = new Set();
  const names = {};
  for (const a of chosen) {
    const sk = sectionKeyOf(a);
    const subject = a.isClassTeacher === true ? 'CLASS_TEACHER' : a.subjectId;
    if (!subject) continue;
    sections.add(sk);
    const key = `${sk}__${subject}`;
    if (!scopes.includes(key)) scopes.push(key);
    if (subject !== 'CLASS_TEACHER') names[key] = subjectNames[`${a.academicYearId}/${subject}`] || subject;
  }
  const enabled = choice === 'OFF' ? false : choice === 'ON' ? scopes.length > 0 : defaultOn && scopes.length > 0;
  const name = [staff.firstName, staff.middleName, staff.lastName].filter(Boolean).join(' ') || staff.displayName || '';
  return {
    schoolId, branchId, staffId, userId: staff.userId, name,
    enabled, choice, byDefault: choice === null,
    sectionKeys: [...sections].sort(), scopes: scopes.sort(), subjectNames: names,
    updatedAt: now,
  };
}

async function refreshMessageContact({ db, now }, schoolId, branchId, staffId, staff, assignments) {
  const b = branchRef(db, schoolId, branchId);
  const ref = b.collection('messageContacts').doc(staffId);
  const [existingSnap, schoolSnap] = await Promise.all([ref.get(), db.collection('schools').doc(schoolId).get()]);
  const existing = existingSnap.exists ? existingSnap.data() : null;
  const defaultOn = !(schoolSnap.exists && schoolSnap.data().parentsMessageClassTeachers === false);
  const subjectNames = {};
  if (existing && existing.choice === 'ON') {
    for (const a of assignments) {
      if (!a.subjectId || a.isClassTeacher === true || !a.academicYearId) continue;
      const k = `${a.academicYearId}/${a.subjectId}`;
      if (subjectNames[k]) continue;
      const s = await b.collection('academicYears').doc(a.academicYearId).collection('subjects').doc(a.subjectId).get();
      if (s.exists && s.data().name) subjectNames[k] = s.data().name;
    }
  }
  const built = buildMessageContact({ schoolId, branchId, staffId, staff, assignments, existing, defaultOn, subjectNames, now });
  if (built) await ref.set(built);
  else if (existing && existing.enabled) await ref.update({ enabled: false, updatedAt: now });
  return built;
}

/** Rebuilds (or removes) the access document of one staff member. */
async function refreshStaffAccess({ db, now }, schoolId, branchId, staffId) {
  const b = branchRef(db, schoolId, branchId);
  const staffSnap = await b.collection('staff').doc(staffId).get();
  const staff = staffSnap.exists ? staffSnap.data() : null;
  const assignments = staff
    ? (await b.collection('teacherAssignments').where('teacherStaffId', '==', staffId).where('status', '==', 'ACTIVE').get()).docs.map((d) => d.data())
    : [];
  const built = buildTeacherAccess({ schoolId, branchId, staffId, staff, assignments, now });
  await refreshMessageContact({ db, now }, schoolId, branchId, staffId, staff, assignments);
  if (built) {
    await b.collection('teacherAccess').doc(built.uid).set(built.data);
    return { uid: built.uid, sections: built.data.sectionKeys.length };
  }
  return { uid: null, sections: 0 };
}

/** Removes the access document of a login that no longer maps to this staff record. */
async function removeAccessFor(db, schoolId, branchId, uid, staffId) {
  const ref = branchRef(db, schoolId, branchId).collection('teacherAccess').doc(uid);
  const snap = await ref.get();
  if (snap.exists && snap.data().staffId === staffId) await ref.delete();
}

/** Admin backfill / repair for a whole branch. */
async function refreshBranchAccess(ctx, schoolId, branchId) {
  const staff = await branchRef(ctx.db, schoolId, branchId).collection('staff').where('isTeacher', '==', true).get();
  let written = 0;
  for (const s of staff.docs) {
    const r = await refreshStaffAccess(ctx, schoolId, branchId, s.id);
    if (r.uid) written++;
  }
  return { teachers: staff.docs.length, written };
}

module.exports = { buildTeacherAccess, buildMessageContact, refreshMessageContact, refreshStaffAccess, removeAccessFor, refreshBranchAccess };
