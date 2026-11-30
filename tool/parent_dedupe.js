'use strict';
// STU-02 clean-up: parent records left by the Run 1 double-admit bug.
//
//  1. DUPLICATES: parents of one branch sharing an email (case-insensitive)
//     are merged into ONE record. The keeper is the one with a login (never
//     two logins: such a set is reported, not touched), else the oldest.
//     Every child linked to a duplicate is linked to the keeper (same
//     relationship / primary / emergency / portal flags), the duplicate's
//     links are set INACTIVE with `mergedInto`, the duplicate itself becomes
//     INACTIVE with `mergedInto` and its email moved to `mergedEmail`, the
//     family access index (parentAccess) of the keeper takes the union of
//     both, and the email reservation names the keeper. Nothing is deleted.
//  2. ORPHANS (STU-02-DEF-02): a parent with a login but no email gets the
//     email the login signs in with back (from users/{uid}), and its
//     reservation, unless another parent holds that email (reported).
//
// plan() is pure (tests); load() reads one school; apply() writes the plan,
// one batch per action, each with an authAudit entry (source SCRIPT).
// See tool/dedupe_parents.js for the command line (dry run by default).

const norm = (e) => (typeof e === 'string' ? e.trim().toLowerCase() : '');
const emailKey = (e) => norm(e).split('/').join('%2F');
const millis = (v) => (!v ? Infinity : v instanceof Date ? v.getTime() : typeof v.toMillis === 'function' ? v.toMillis() : new Date(v).getTime());

/** Reads what plan() needs for one school. */
async function load(db, schoolId) {
  const school = db.collection('schools').doc(schoolId);
  const parents = [];
  const links = [];
  const access = {};
  for (const b of (await school.collection('branches').get()).docs) {
    for (const p of (await b.ref.collection('parents').get()).docs) {
      parents.push({ branchId: b.id, id: p.id, data: p.data() });
    }
    for (const a of (await b.ref.collection('parentAccess').get()).docs) access[`${b.id}/${a.id}`] = a.data();
  }
  // Every child link of the school (schools/{s}/branches/{b}/students/{st}/parentLinks/{p}).
  // The (schoolId, parentId) collection-group index serves this; without it,
  // fall back to every link and keep this school's by path.
  let linkDocs;
  try {
    linkDocs = (await db.collectionGroup('parentLinks').where('schoolId', '==', schoolId).get()).docs;
  } catch (_) {
    linkDocs = (await db.collectionGroup('parentLinks').get()).docs;
  }
  for (const l of linkDocs) {
    const seg = l.ref.path.split('/');
    if (seg[0] !== 'schools' || seg[1] !== schoolId || seg[2] !== 'branches' || seg[4] !== 'students') continue;
    links.push({ branchId: seg[3], studentId: seg[5], parentId: l.id, data: l.data() });
  }
  const users = {};
  for (const p of parents) {
    const uid = p.data.linkedUserId;
    if (uid && !users[uid]) {
      const u = await db.collection('users').doc(uid).get();
      users[uid] = u.exists ? u.data() : null;
    }
  }
  const reservations = {};
  for (const r of (await school.collection('parentEmails').get()).docs) reservations[r.id] = r.data();
  return { schoolId, parents, links, access, users, reservations };
}

/** The merge and restore actions for one school's data, plus what was left alone. */
function plan({ schoolId, parents, links, access, users, reservations }) {
  const actions = [];
  const skipped = [];
  const live = parents.filter((p) => p.data.status !== 'INACTIVE' || !p.data.mergedInto);

  // ---- 1. duplicates ----
  const groups = new Map();
  for (const p of live) {
    const e = norm(p.data.email);
    if (!e) continue;
    const k = `${p.branchId}|${e}`;
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(p);
  }
  for (const [k, members] of groups) {
    if (members.length < 2) continue;
    const email = k.split('|')[1];
    const withLogin = members.filter((m) => m.data.linkedUserId);
    if (withLogin.length > 1) {
      skipped.push({ kind: 'TWO_LOGINS', branchId: members[0].branchId, email, parentIds: members.map((m) => m.id), why: 'more than one record has a login; merge by hand' });
      continue;
    }
    const sorted = [...members].sort((a, b) => millis(a.data.createdAt) - millis(b.data.createdAt) || (a.id < b.id ? -1 : 1));
    const keeper = withLogin[0] || sorted[0];
    for (const dup of sorted.filter((m) => m.id !== keeper.id)) {
      const relink = [];
      for (const l of links.filter((x) => x.branchId === dup.branchId && x.parentId === dup.id && x.data.status !== 'INACTIVE')) {
        const already = links.some((x) => x.branchId === dup.branchId && x.studentId === l.studentId && x.parentId === keeper.id && x.data.status !== 'INACTIVE');
        relink.push({ studentId: l.studentId, keeperHasLink: already, data: l.data });
      }
      const accessKeeper = access[`${keeper.branchId}/${keeper.id}`] || null;
      const accessDup = access[`${dup.branchId}/${dup.id}`] || null;
      actions.push({
        kind: 'MERGE',
        schoolId,
        branchId: dup.branchId,
        email,
        keeperId: keeper.id,
        duplicateId: dup.id,
        relink,
        access: accessDup
          ? {
              classKeys: [...new Set([...((accessKeeper && accessKeeper.classKeys) || []), ...(accessDup.classKeys || [])])].sort(),
              sectionKeys: [...new Set([...((accessKeeper && accessKeeper.sectionKeys) || []), ...(accessDup.sectionKeys || [])])].sort(),
            }
          : null,
        reservation: (reservations[emailKey(email)] || {}).parentId === keeper.id ? null : emailKey(email),
      });
    }
  }

  // ---- 2. orphaned logins (email cleared while the login stayed) ----
  for (const p of live) {
    if (norm(p.data.email) || !p.data.linkedUserId) continue;
    const u = users[p.data.linkedUserId];
    const email = norm(u && u.email);
    if (!email) {
      skipped.push({ kind: 'NO_LOGIN_EMAIL', branchId: p.branchId, parentIds: [p.id], why: 'the login has no email to restore' });
      continue;
    }
    const held = reservations[emailKey(email)];
    const holder = held && held.parentId && held.parentId !== p.id ? live.find((x) => x.id === held.parentId && norm(x.data.email) === email) : null;
    if (holder) {
      skipped.push({ kind: 'EMAIL_TAKEN', branchId: p.branchId, email, parentIds: [p.id, holder.id], why: 'another parent now has this email; merge or change by hand' });
      continue;
    }
    actions.push({ kind: 'RESTORE_EMAIL', schoolId, branchId: p.branchId, parentId: p.id, uid: p.data.linkedUserId, email, reservation: emailKey(email) });
  }
  return { actions, skipped };
}

/** One readable line per action (the dry-run report). */
function describe(a) {
  if (a.kind === 'MERGE') {
    return `MERGE ${a.branchId}/parents/${a.duplicateId} -> ${a.keeperId} (${a.email}); children re-linked: ${a.relink.map((r) => r.studentId).join(', ') || 'none'}`;
  }
  return `RESTORE ${a.branchId}/parents/${a.parentId} email = ${a.email} (login ${a.uid})`;
}

/** Writes the plan. Each action is one batch with its audit entry. */
async function apply(db, plan, { now, by = 'script:dedupe_parents' }) {
  const done = [];
  for (const a of plan.actions) {
    const school = db.collection('schools').doc(a.schoolId);
    const branch = school.collection('branches').doc(a.branchId);
    const batch = db.batch();
    if (a.kind === 'MERGE') {
      for (const r of a.relink) {
        const student = branch.collection('students').doc(r.studentId);
        if (!r.keeperHasLink) {
          batch.set(student.collection('parentLinks').doc(a.keeperId), { ...r.data, parentId: a.keeperId, mergedFrom: a.duplicateId, updatedAt: now, updatedBy: by });
        }
        batch.update(student.collection('parentLinks').doc(a.duplicateId), { status: 'INACTIVE', mergedInto: a.keeperId, updatedAt: now, updatedBy: by });
      }
      batch.update(branch.collection('parents').doc(a.duplicateId), {
        status: 'INACTIVE', mergedInto: a.keeperId, mergedAt: now, mergedEmail: a.email, email: null, updatedAt: now, updatedBy: by,
      });
      if (a.access) {
        batch.set(branch.collection('parentAccess').doc(a.keeperId), { schoolId: a.schoolId, branchId: a.branchId, parentId: a.keeperId, ...a.access, updatedAt: now, updatedBy: by }, { merge: true });
      }
      if (a.reservation) {
        batch.set(school.collection('parentEmails').doc(a.reservation), { schoolId: a.schoolId, branchId: a.branchId, parentId: a.keeperId, email: a.email, createdAt: now, createdBy: by });
      }
    } else {
      batch.update(branch.collection('parents').doc(a.parentId), { email: a.email, updatedAt: now, updatedBy: by });
      batch.set(school.collection('parentEmails').doc(a.reservation), { schoolId: a.schoolId, branchId: a.branchId, parentId: a.parentId, email: a.email, createdAt: now, createdBy: by });
    }
    batch.set(school.collection('authAudit').doc(), {
      schoolId: a.schoolId,
      type: a.kind === 'MERGE' ? 'PARENT_MERGED' : 'PARENT_EMAIL_RESTORED',
      source: 'SCRIPT',
      actorUid: by,
      targetKind: 'PARENT',
      targetId: a.kind === 'MERGE' ? a.duplicateId : a.parentId,
      ...(a.kind === 'MERGE' ? { keeperId: a.keeperId, children: a.relink.map((r) => r.studentId) } : { email: a.email }),
      createdAt: now,
    });
    await batch.commit();
    done.push(describe(a));
  }
  return done;
}

module.exports = { load, plan, apply, describe, emailKey };
