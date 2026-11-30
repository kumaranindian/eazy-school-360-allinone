'use strict';

// Student status and in-branch moves with server rules (STU-01-DEF-06, STU-01-DEF-05).
//
//   changeStudentStatus     Left / Withdrawn / Passed out (GRADUATED) / Inactive, and Re-admit.
//                           Leaving needs a date (not in the future, not before the admission
//                           or the current placement) and a reason (list + notes). In ONE
//                           transaction the open placements are closed with that end date and
//                           the roll number is freed; history is kept. From that date the
//                           student is off the class registers (EnrollmentEligibility reads
//                           the placement end and statusChangeDate). Unpaid invoices are a
//                           warning (dryRun), never a block. Re-admit opens a new placement
//                           with a roll number unique in its section.
//   transferStudentPlacement a new class/section/year for an ACTIVE student: never the same
//                           section; an effective date inside the target year and a reason;
//                           the roll number is unique in the new section (or the next free one).
//
// The rules deny client writes of a student's status and placement fields, so
// these rules cannot be bypassed. Who/when/why is kept on the student
// (statusChangedBy/At, statusChangeReason/Notes) and in the central audit
// trail (call_audit.js records every call with its request).

const access = require('./access');
const { parseKey, formatDate } = require('./school_setup');

const ok = (result) => ({ result });
const invalid = (reason, keys) => ({ error: 'INVALID_ARGUMENT', reason, ...(keys ? { keys } : {}) });
const blocked = (reason, keys) => ({ error: 'FAILED_PRECONDITION', reason, ...(keys ? { keys } : {}) });
const denied = () => ({ error: 'PERMISSION_DENIED' });

const ID = /^[A-Za-z0-9_-]{1,128}$/;
const isId = (v) => typeof v === 'string' && ID.test(v);
const text = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

// ---- statuses and reasons ---------------------------------------------------

/** Leaving statuses and how their open placements are closed. */
const LEAVING = { LEFT: 'WITHDRAWN', WITHDRAWN: 'WITHDRAWN', GRADUATED: 'COMPLETED' };
const SETTABLE = ['ACTIVE', 'INACTIVE', ...Object.keys(LEAVING)];

/** The reason list (code -> label). OTHER needs notes. */
const REASONS = {
  RELOCATION: 'Moved to another city',
  OTHER_SCHOOL: 'Joined another school',
  FINANCIAL: 'Financial reasons',
  HEALTH: 'Health reasons',
  DISCIPLINARY: 'Disciplinary',
  PERSONAL: 'Personal or family reasons',
  COMPLETED: 'Completed the final class',
  LONG_ABSENCE: 'Long absence',
  OTHER: 'Other',
};

const NOTES_MAX = 500;

/** { code, label, notes } or { error, keys }. */
function reasonFrom(data) {
  const code = data && data.reasonCode;
  if (!Object.prototype.hasOwnProperty.call(REASONS, code)) return { error: 'Choose a reason.', keys: ['reasonCode'] };
  const notes = text(data.notes, NOTES_MAX + 1);
  if (notes.length > NOTES_MAX) return { error: `Keep the notes under ${NOTES_MAX} characters.`, keys: ['notes'] };
  if (code === 'OTHER' && notes.length < 3) return { error: 'Describe the reason in the notes (at least 3 characters).', keys: ['notes'] };
  return { code, label: REASONS[code], notes: notes || null };
}

/** A free-text reason of 3-500 characters (re-admit, transfer). */
function freeReason(v) {
  const r = text(v, NOTES_MAX + 1);
  if (r.length < 3) return { error: 'Enter a reason (at least 3 characters).' };
  if (r.length > NOTES_MAX) return { error: `Keep the reason under ${NOTES_MAX} characters.` };
  return { value: r };
}

// ---- dates in the school's zone -----------------------------------------------

function civilKey(instant, timeZone) {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(instant);
  } catch (_) {
    return instant.toISOString().slice(0, 10);
  }
}

/** Milliseconds the zone is ahead of UTC at [instant]. */
function zoneOffset(instant, timeZone) {
  try {
    const parts = Object.fromEntries(
      new Intl.DateTimeFormat('en-US', { timeZone, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' })
        .formatToParts(instant).map((p) => [p.type, p.value]),
    );
    return Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour % 24, +parts.minute, +parts.second) - Math.floor(instant.getTime() / 1000) * 1000;
  } catch (_) {
    return 0;
  }
}

/**
 * Midnight of a `yyyy-MM-dd` day in the school's zone: what the app stores for
 * a picked date, so EnrollmentEligibility (which reads the local calendar day)
 * sees the same day.
 */
function zonedMidnight(key, timeZone) {
  const [y, m, d] = key.split('-').map(Number);
  const guess = Date.UTC(y, m - 1, d);
  let at = guess - zoneOffset(new Date(guess), timeZone);
  at = guess - zoneOffset(new Date(at), timeZone);
  return new Date(at);
}

/** The calendar day of a stored Timestamp/Date in the school's zone, or null. */
function storedKey(v, timeZone) {
  if (!v) return null;
  const d = v instanceof Date ? v : typeof v.toDate === 'function' ? v.toDate() : new Date(v);
  return Number.isNaN(d.getTime()) ? null : civilKey(d, timeZone);
}

const display = (key, fmt) => formatDate(parseKey(key), fmt);

// ---- context -------------------------------------------------------------

const branchRef = (db, s, b) => db.collection('schools').doc(s).collection('branches').doc(b);

async function schoolContext(db, schoolId, nowDate) {
  const snap = await db.collection('schools').doc(schoolId).get();
  const s = snap.exists ? snap.data() : {};
  const timeZone = (typeof s.timezone === 'string' && s.timezone) || 'Asia/Kolkata';
  return { school: s, timeZone, fmt: s.dateFormat, today: civilKey(nowDate, timeZone) };
}

const nameOf = (st) => text(st.displayName, 120) || [st.firstName, st.lastName].filter(Boolean).join(' ') || 'This student';

/** "Grade 1-A" for a placement (or a fallback when the documents are gone). */
async function placementLabel(db, schoolId, branchId, yearId, classId, sectionId) {
  if (![yearId, classId, sectionId].every(isId)) return 'this section';
  const cls = branchRef(db, schoolId, branchId).collection('academicYears').doc(yearId).collection('classes').doc(classId);
  const [c, s] = await Promise.all([cls.get(), cls.collection('sections').doc(sectionId).get()]);
  return `${(c.exists && text(c.data().name, 100)) || 'Class'}-${(s.exists && text(s.data().name, 100)) || 'section'}`;
}

/** Open invoices of a student: { count, balanceMinor, currency }. */
async function unpaidInvoices(db, schoolId, branchId, studentId) {
  const snap = await branchRef(db, schoolId, branchId).collection('invoices').where('studentId', '==', studentId).get();
  let count = 0;
  let balanceMinor = 0;
  let currency = null;
  for (const d of snap.docs) {
    const inv = d.data();
    if (!['ISSUED', 'PARTIALLY_PAID'].includes(inv.status) || !(Number(inv.balanceMinor) > 0)) continue;
    count += 1;
    balanceMinor += Number(inv.balanceMinor);
    currency = currency || inv.currency || null;
  }
  return { count, balanceMinor, currency };
}

/** The open main placement among academic record docs (the newest start). */
function mainOpen(records) {
  return records
    .filter((r) => r.data().status === 'ACTIVE' && r.data().kind !== 'EXTRA')
    .sort((a, b) => millis(b.data().startDate) - millis(a.data().startDate))[0] || null;
}
const millis = (v) => (!v ? 0 : v instanceof Date ? v.getTime() : typeof v.toMillis === 'function' ? v.toMillis() : new Date(v).getTime());

/**
 * Validates a target section and the roll number for it. Reads inside [tx].
 * Returns { roll, label } or an error result.
 */
async function placementTarget(tx, db, { schoolId, branchId, studentId, academicYearId, classId, sectionId, rollNumber }) {
  const yearRef = branchRef(db, schoolId, branchId).collection('academicYears').doc(academicYearId);
  const classRef = yearRef.collection('classes').doc(classId);
  const sectionRef = classRef.collection('sections').doc(sectionId);
  const [year, cls, section] = [await tx.get(yearRef), await tx.get(classRef), await tx.get(sectionRef)];
  if (!year.exists || !cls.exists) return { out: invalid('Choose a class of this academic year.', ['classId']) };
  if (!section.exists) return { out: invalid('The selected section does not belong to the selected class and academic year.', ['sectionId']) };
  if (cls.data().status && cls.data().status !== 'ACTIVE') return { out: invalid(`${text(cls.data().name, 100)} is inactive.`, ['classId']) };
  if (section.data().status && section.data().status !== 'ACTIVE') return { out: invalid('This section is inactive.', ['sectionId']) };
  const label = `${text(cls.data().name, 100) || 'Class'}-${text(section.data().name, 100) || 'section'}`;

  const inSection = await tx.get(
    branchRef(db, schoolId, branchId).collection('students')
      .where('currentAcademicYearId', '==', academicYearId).where('currentSectionId', '==', sectionId).where('status', '==', 'ACTIVE'),
  );
  const taken = new Set(inSection.docs.filter((d) => d.id !== studentId).map((d) => String(d.data().currentRollNumber || '').trim()).filter(Boolean));
  const asked = text(rollNumber, 21);
  if (asked) {
    if (asked.length > 20) return { out: invalid('Keep the roll number under 20 characters.', ['rollNumber']) };
    if (taken.has(asked)) return { out: invalid(`Roll number ${asked} is already used in ${label} this year.`, ['rollNumber']) };
    return { roll: asked, label, yearData: year.data() };
  }
  // The next free number after the highest numeric one.
  const highest = [...taken].map(Number).filter((n) => Number.isInteger(n) && n > 0).reduce((a, b) => Math.max(a, b), 0);
  let next = highest + 1;
  while (taken.has(String(next))) next += 1;
  return { roll: String(next), label, yearData: year.data(), assigned: true };
}

/** The year's own range as keys (stored keys preferred). */
function yearKeys(y) {
  const k = (key, stamp) => (parseKey(key) ? key : stamp ? new Date(millis(stamp) + 12 * 3600 * 1000).toISOString().slice(0, 10) : null);
  return { start: k(y.startDateKey, y.startDate), end: k(y.endDateKey, y.endDate), name: text(y.name, 100) || 'this academic year' };
}

// ---- changeStudentStatus ---------------------------------------------------------

async function changeStudentStatus(ctx, uid, token, data) {
  const { db, now } = ctx;
  const nowDate = ctx.nowDate ? ctx.nowDate() : new Date();
  const { schoolId, branchId, studentId } = data || {};
  if (![schoolId, branchId, studentId].every(isId)) return invalid('arguments');
  if (!SETTABLE.includes(data.status)) return invalid('Choose a status.', ['status']);
  if (!(await access.assertAdmin(db, uid, schoolId, branchId, token))) return denied();
  const { timeZone, fmt, today } = await schoolContext(db, schoolId, nowDate);

  const studentRef = branchRef(db, schoolId, branchId).collection('students').doc(studentId);
  const snap = await studentRef.get();
  if (!snap.exists) return { error: 'NOT_FOUND' };
  const st = snap.data();
  const name = nameOf(st);
  const from = st.status;
  const to = data.status;
  if (st.transferredTo || from === 'TRANSFERRED') return blocked(`${name} was moved to another branch; change the status there.`, ['status']);
  if (from === to) return invalid(`${name} is already ${to.toLowerCase()}.`, ['status']);
  const fromLeft = Object.prototype.hasOwnProperty.call(LEAVING, from);
  if (fromLeft && to !== 'ACTIVE') return blocked(`${name} has left. Re-admit ${name} first.`, ['status']);

  const dateKey = data.effectiveDate;
  if (!parseKey(dateKey)) return invalid('Choose a valid date.', ['effectiveDate']);
  if (dateKey > today) return invalid(`The date cannot be in the future (today is ${display(today, fmt)}).`, ['effectiveDate']);
  const admittedKey = storedKey(st.admissionDate, timeZone);
  if (admittedKey && dateKey < admittedKey) {
    return invalid(`The date cannot be before the admission date (${display(admittedKey, fmt)}).`, ['effectiveDate']);
  }

  const leaving = Object.prototype.hasOwnProperty.call(LEAVING, to);
  const readmit = to === 'ACTIVE' && fromLeft;
  const records = branchRef(db, schoolId, branchId).collection('students').doc(studentId).collection('academicRecords');

  let reason;
  if (readmit || to === 'ACTIVE') {
    const r = freeReason(data.reason);
    if (r.error) return invalid(r.error, ['reason']);
    reason = { code: readmit ? 'READMIT' : 'REACTIVATED', label: r.value, notes: text(data.notes, NOTES_MAX) || null };
    const leftKey = storedKey(st.statusChangeDate, timeZone);
    if (leftKey && dateKey < leftKey) {
      return invalid(`The date cannot be before ${name} ${fromLeft ? 'left' : 'was set inactive'} (${display(leftKey, fmt)}).`, ['effectiveDate']);
    }
  } else {
    const r = reasonFrom(data);
    if (r.error) return invalid(r.error, r.keys);
    reason = r;
  }

  if (leaving) {
    const open = mainOpen((await records.where('status', '==', 'ACTIVE').get()).docs);
    const startKey = open && storedKey(open.data().startDate, timeZone);
    if (startKey && dateKey < startKey) {
      const label = await placementLabel(db, schoolId, branchId, open.data().academicYearId, open.data().classId, open.data().sectionId);
      return invalid(`The leaving date cannot be before ${name} joined ${label} (${display(startKey, fmt)}).`, ['effectiveDate']);
    }
  }

  const fees = leaving ? await unpaidInvoices(db, schoolId, branchId, studentId) : { count: 0, balanceMinor: 0, currency: null };
  if (data.dryRun === true) return ok({ unpaidInvoices: fees });

  const placement = readmit ? data.placement || {} : null;
  if (readmit && ![placement.academicYearId, placement.classId, placement.sectionId].every(isId)) {
    return invalid('Choose the class and section to re-admit into.', ['sectionId']);
  }
  const effective = zonedMidnight(dateKey, timeZone);

  return db.runTransaction(async (tx) => {
    const fresh = await tx.get(studentRef);
    if (!fresh.exists || fresh.data().status !== from) {
      return { error: 'ABORTED', reason: `${name} was just changed by someone else. Reload and try again.` };
    }
    const openRecords = (await tx.get(records.where('status', '==', 'ACTIVE'))).docs;
    let target = null;
    if (readmit) {
      target = await placementTarget(tx, db, { schoolId, branchId, studentId, ...placement });
      if (target.out) return target.out;
    }

    const update = {
      status: to,
      statusChangeReason: reason.label,
      statusReasonCode: reason.code,
      statusChangeNotes: reason.notes,
      statusChangeDate: effective,
      statusChangedBy: uid,
      statusChangedAt: now,
      updatedAt: now,
      updatedBy: uid,
    };
    if (leaving) {
      // Close every open placement (main and extra) on the leaving date; keep them.
      for (const r of openRecords) {
        tx.update(r.ref, { status: LEAVING[to], endDate: effective, updatedAt: now, updatedBy: uid });
      }
      Object.assign(update, { currentRollNumber: null, extraPlacements: [], extraPlacementKeys: [], extraSectionKeys: [] });
    }
    if (readmit) {
      const recordRef = records.doc();
      tx.set(recordRef, {
        studentId, schoolId, branchId,
        academicYearId: placement.academicYearId, classId: placement.classId, sectionId: placement.sectionId,
        rollNumber: target.roll, startDate: effective, endDate: null, status: 'ACTIVE',
        createdAt: now, updatedAt: now, createdBy: uid, updatedBy: uid,
      });
      Object.assign(update, {
        currentAcademicYearId: placement.academicYearId,
        currentClassId: placement.classId,
        currentSectionId: placement.sectionId,
        currentRollNumber: target.roll,
      });
    }
    tx.update(studentRef, update);
    return ok({
      status: to,
      closedPlacements: leaving ? openRecords.length : 0,
      unpaidInvoices: fees,
      ...(target ? { rollNumber: target.roll, placement: target.label } : {}),
    });
  });
}

// ---- transferStudentPlacement ------------------------------------------------------

async function transferStudentPlacement(ctx, uid, token, data) {
  const { db, now } = ctx;
  const nowDate = ctx.nowDate ? ctx.nowDate() : new Date();
  const { schoolId, branchId, studentId, academicYearId, classId, sectionId } = data || {};
  if (![schoolId, branchId, studentId, academicYearId, classId, sectionId].every(isId)) return invalid('Choose an academic year, class and section.', ['sectionId']);
  const closeAs = data.closeAs === undefined ? 'TRANSFERRED' : data.closeAs;
  if (!['TRANSFERRED', 'COMPLETED'].includes(closeAs)) return invalid('closeAs');
  if (!(await access.assertAdmin(db, uid, schoolId, branchId, token))) return denied();
  const { timeZone, fmt } = await schoolContext(db, schoolId, nowDate);

  const studentRef = branchRef(db, schoolId, branchId).collection('students').doc(studentId);
  const snap = await studentRef.get();
  if (!snap.exists) return { error: 'NOT_FOUND' };
  const st = snap.data();
  const name = nameOf(st);
  if (st.status !== 'ACTIVE' || st.transferredTo) {
    return blocked(`Only an active student can be moved. ${name} is ${String(st.status || 'not active').toLowerCase()}.`, ['status']);
  }
  if (st.currentAcademicYearId === academicYearId && st.currentClassId === classId && st.currentSectionId === sectionId) {
    const label = await placementLabel(db, schoolId, branchId, academicYearId, classId, sectionId);
    return invalid(`${name} is already in ${label}.`, ['sectionId']);
  }
  const reason = freeReason(data.reason);
  if (reason.error) return invalid(reason.error, ['reason']);
  const dateKey = data.effectiveDate;
  if (!parseKey(dateKey)) return invalid('Choose the date of the move.', ['effectiveDate']);
  const admittedKey = storedKey(st.admissionDate, timeZone);
  if (admittedKey && dateKey < admittedKey) {
    return invalid(`The date cannot be before the admission date (${display(admittedKey, fmt)}).`, ['effectiveDate']);
  }
  const effective = zonedMidnight(dateKey, timeZone);
  const records = studentRef.collection('academicRecords');

  return db.runTransaction(async (tx) => {
    const fresh = await tx.get(studentRef);
    const f = fresh.data() || {};
    if (f.status !== 'ACTIVE' || f.currentSectionId !== st.currentSectionId || f.currentAcademicYearId !== st.currentAcademicYearId) {
      return { error: 'ABORTED', reason: 'This student was just moved or edited by someone else. Reload to see the latest placement and try again.' };
    }
    const openRecords = (await tx.get(records.where('status', '==', 'ACTIVE'))).docs;
    const target = await placementTarget(tx, db, { schoolId, branchId, studentId, academicYearId, classId, sectionId, rollNumber: data.rollNumber });
    if (target.out) return target.out;
    const y = yearKeys(target.yearData);
    if (y.start && y.end && (dateKey < y.start || dateKey > y.end)) {
      return invalid(`The date must fall inside ${y.name} (${display(y.start, fmt)} – ${display(y.end, fmt)}).`, ['effectiveDate']);
    }
    const current = mainOpen(openRecords);
    const startKey = current && storedKey(current.data().startDate, timeZone);
    if (startKey && dateKey < startKey) {
      return invalid(`The date cannot be before ${name} joined the current class (${display(startKey, fmt)}).`, ['effectiveDate']);
    }

    // Extra classes of the new year stay; those of another year end with the move.
    const closing = openRecords.filter((r) => r.data().kind !== 'EXTRA' || r.data().academicYearId !== academicYearId);
    for (const r of closing) {
      tx.update(r.ref, { status: r.data().kind === 'EXTRA' ? 'COMPLETED' : closeAs, endDate: effective, updatedAt: now, updatedBy: uid });
    }
    tx.set(records.doc(), {
      studentId, schoolId, branchId, academicYearId, classId, sectionId, rollNumber: target.roll,
      startDate: effective, endDate: null, status: 'ACTIVE', moveReason: reason.value,
      createdAt: now, updatedAt: now, createdBy: uid, updatedBy: uid,
    });
    const kept = (Array.isArray(f.extraPlacements) ? f.extraPlacements : []).filter((e) => e && e.academicYearId === academicYearId);
    tx.update(studentRef, {
      currentAcademicYearId: academicYearId,
      currentClassId: classId,
      currentSectionId: sectionId,
      currentRollNumber: target.roll,
      extraPlacements: kept,
      extraPlacementKeys: kept.flatMap((e) => [`${e.academicYearId}|${e.classId}`, `${e.academicYearId}|${e.classId}|${e.sectionId}`]),
      extraSectionKeys: kept.map((e) => `${e.classId}__${e.sectionId}`),
      updatedAt: now,
      updatedBy: uid,
    });
    return ok({ rollNumber: target.roll, rollAssigned: !!target.assigned, placement: target.label });
  });
}

module.exports = {
  // pure (tests; mirrored by the Dart StudentLifecycleRules)
  LEAVING,
  REASONS,
  reasonFrom,
  zonedMidnight,
  civilKey,
  // callables
  changeStudentStatus,
  transferStudentPlacement,
};
