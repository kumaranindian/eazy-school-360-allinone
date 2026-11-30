'use strict';

// LV-01-OBS-01: every staff member's leave balances exist from the start of
// the leave year (= academic year), initialised from the leave type's policy,
// so My leave shows "Casual: 2 of 2 available" before any leave is taken.
// Someone who joins during the year gets a pro-rated entitlement when the type
// says so (`proRateOnJoining`).
//
// Written with the Admin SDK: a balance created here has nothing consumed and
// no ledger entry (there is no movement yet). Existing balances are never
// changed, so a run can be repeated safely. The Dart LeaveBalanceMath
// .proRatedEntitlement mirrors [proRatedEntitlement].

const access = require('./access');

const ok = (result) => ({ result });
const invalid = (reason, keys) => ({ error: 'INVALID_ARGUMENT', reason, ...(keys ? { keys } : {}) });
const denied = () => ({ error: 'PERMISSION_DENIED' });

const ID = /^[A-Za-z0-9_-]{1,200}$/;
const isId = (v) => typeof v === 'string' && ID.test(v);
const DATE_KEY = /^\d{4}-\d{2}-\d{2}$/;

/**
 * A stored date as a `yyyy-MM-dd` key. Dates are saved as midnight in the
 * school's zone (up to ±14 h from UTC), so the instant is moved by 12 h
 * towards the middle of the day before the UTC date is read.
 */
function keyOf(value) {
  if (!value) return null;
  if (typeof value === 'string') return DATE_KEY.test(value) ? value : null;
  const d = typeof value.toDate === 'function' ? value.toDate() : value instanceof Date ? value : null;
  if (!d || Number.isNaN(d.getTime())) return null;
  const shifted = new Date(d.getTime() + 12 * 3600 * 1000);
  return shifted.toISOString().slice(0, 10);
}

const monthIndex = (key) => Number(key.slice(0, 4)) * 12 + Number(key.slice(5, 7)) - 1;

/**
 * The entitlement (half-day units) for someone who joined on [joiningKey] in
 * the year [startKey]..[endKey]: the full amount when they joined on or
 * before the start; otherwise the share of whole months left, counting the
 * joining month, rounded DOWN to a half day; 0 after the year ends.
 */
function proRatedEntitlement(annualUnits, startKey, endKey, joiningKey) {
  if (!Number.isInteger(annualUnits) || annualUnits <= 0) return 0;
  if (!joiningKey || joiningKey <= startKey) return annualUnits;
  if (joiningKey > endKey) return 0;
  const total = monthIndex(endKey) - monthIndex(startKey) + 1;
  const left = monthIndex(endKey) - monthIndex(joiningKey) + 1;
  if (total <= 0) return annualUnits;
  return Math.floor((annualUnits * left) / total);
}

/** Whether a tracked staff leave type applies to this staff member. */
function typeApplies(type, staff) {
  if (type.kind !== 'STAFF' || type.status !== 'ACTIVE') return false;
  if (!Number.isInteger(type.annualEntitlementUnits) || type.payType === 'UNPAID') return false;
  const emp = type.applicableEmploymentTypes || [];
  if (emp.length && !emp.includes(staff.employmentType)) return false;
  const roles = type.applicableRoles || [];
  if (roles.length && !roles.includes(staff.isTeacher ? 'TEACHER' : staff.role || '')) return false;
  return true;
}

/**
 * Creates the missing balances of one branch for one academic year. Returns
 * { created, existing }. [actorId] is the admin, or 'system:leave-init'.
 */
async function initBranch(db, now, schoolId, branchId, academicYearId, actorId) {
  const b = db.collection('schools').doc(schoolId).collection('branches').doc(branchId);
  const year = (await b.collection('academicYears').doc(academicYearId).get()).data();
  if (!year) return { error: 'NOT_FOUND' };
  const startKey = keyOf(year.startDate);
  const endKey = keyOf(year.endDate);
  if (!startKey || !endKey) return { error: 'NOT_FOUND' };

  const types = (await b.collection('leaveTypes').where('kind', '==', 'STAFF').get()).docs
    .map((d) => ({ typeId: d.id, ...d.data() }))
    .filter((t) => t.status === 'ACTIVE');
  if (!types.length) return { created: 0, existing: 0 };
  const staff = (await b.collection('staff').where('status', '==', 'ACTIVE').get()).docs;

  let created = 0;
  let existing = 0;
  let batch = db.batch();
  let pending = 0;
  for (const s of staff) {
    const person = s.data();
    const joiningKey = keyOf(person.joiningDate);
    if (joiningKey && joiningKey > endKey) continue;
    for (const t of types) {
      if (!typeApplies(t, person)) continue;
      const id = `${s.id}__${t.typeId}__${academicYearId}`;
      const ref = b.collection('leaveBalances').doc(id);
      if ((await ref.get()).exists) {
        existing += 1;
        continue;
      }
      const entitlement = t.proRateOnJoining === true
        ? proRatedEntitlement(t.annualEntitlementUnits, startKey, endKey, joiningKey)
        : t.annualEntitlementUnits;
      batch.create(ref, {
        schoolId, branchId, staffId: s.id, typeId: t.typeId, academicYearId,
        leaveYearStartKey: startKey,
        entitlementUnits: entitlement,
        policyEntitlementUnits: t.annualEntitlementUnits,
        proRated: entitlement !== t.annualEntitlementUnits,
        accrual: t.accrual || 'UPFRONT',
        exceedPolicy: t.exceedPolicy || 'BLOCK',
        carryForwardUnits: 0, adjustmentUnits: 0, consumedUnits: 0,
        initialisedFromPolicy: true,
        createdAt: now, updatedAt: now, createdBy: actorId, updatedBy: actorId,
      });
      created += 1;
      pending += 1;
      if (pending >= 400) {
        await batch.commit();
        batch = db.batch();
        pending = 0;
      }
    }
  }
  if (pending) await batch.commit();
  return { created, existing };
}

/** Callable: a school or branch admin initialises one branch's year. */
async function initialiseLeaveBalances(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, academicYearId } = data || {};
  if (![schoolId, branchId, academicYearId].every(isId)) return invalid('arguments');
  const caller = await access.assertAdmin(db, uid, schoolId, branchId, token);
  if (!caller) return denied();
  const out = await initBranch(db, now, schoolId, branchId, academicYearId, uid);
  if (out.error) return invalid('That academic year was not found.', ['academicYear']);
  return ok(out);
}

/**
 * Daily job: the ACTIVE academic year of every branch of every ACTIVE school,
 * so new joiners and a new year get their balances without anyone pressing
 * a button.
 */
async function initialiseAllLeaveBalances({ db, now }) {
  let created = 0;
  let branches = 0;
  // No filter in the query: a collection-group filter would need its own index.
  const years = await db.collectionGroup('academicYears').get();
  for (const y of years.docs) {
    if (y.data().status !== 'ACTIVE') continue;
    const parts = y.ref.path.split('/');
    // schools/{s}/branches/{b}/academicYears/{y}; school-wide years are skipped
    if (parts.length !== 6 || parts[2] !== 'branches') continue;
    const [, schoolId, , branchId] = parts;
    const school = (await db.collection('schools').doc(schoolId).get()).data();
    if (!school || (school.status && school.status !== 'ACTIVE')) continue;
    const out = await initBranch(db, now, schoolId, branchId, y.id, 'system:leave-init');
    if (!out.error) {
      created += out.created;
      branches += 1;
    }
  }
  return { created, branches };
}

module.exports = {
  keyOf,
  proRatedEntitlement,
  typeApplies,
  initBranch,
  initialiseLeaveBalances,
  initialiseAllLeaveBalances,
};
