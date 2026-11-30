'use strict';

// Fee operations with server rules (QA batch FEE-01). Money is integer minor
// units (paise for INR); every change runs in ONE transaction with an entry in
// branches/{b}/financialAuditLogs (who, when, before/after, reason) - the same
// log the app writes for payments, waivers and voids.
//
//   setFeeConcession        add / change a concession on an EXISTING fee
//                           (FEE-01-DEF-01): percent (basis points, 0-10000)
//                           or a fixed amount up to the fee, with a reason,
//                           who approved it and the date it applies from. It
//                           applies to invoices issued on/after that date
//                           (issued invoices keep theirs: use Waive). Every
//                           change is kept in concessionHistory.
//   setFeeAssignmentStatus  cancel / re-activate a student's fee
//                           (FEE-01-DEF-02): a reason; refused while an
//                           issued, unpaid invoice still bills it.
//   setChequeStatus         a cheque payment RECEIVED -> CLEARED | BOUNCED
//                           (FEE-01-OBS-04). Bounced reverses the payment
//                           ("Cheque bounced", the app's reversal records) and
//                           may add a bounce charge to the invoice.
//   applyLateFees           daily job (FEE-01-OBS-01): a fee head's late fee
//                           (flat or per day, after a grace period, up to a
//                           maximum) as its own invoice line once the invoice
//                           is overdue. Waived with the ordinary waiver.
//
// The rules deny the matching client writes (assignment concession / status).

const access = require('./access');

const ok = (result) => ({ result });
const invalid = (reason, keys) => ({ error: 'INVALID_ARGUMENT', reason, ...(keys ? { keys } : {}) });
const blocked = (reason, keys) => ({ error: 'FAILED_PRECONDITION', reason, ...(keys ? { keys } : {}) });
const denied = () => ({ error: 'PERMISSION_DENIED' });

const ID = /^[A-Za-z0-9_-]{1,200}$/;
const isId = (v) => typeof v === 'string' && ID.test(v);
const DATE_KEY = /^\d{4}-\d{2}-\d{2}$/;
const isKey = (v) => typeof v === 'string' && DATE_KEY.test(v) && !Number.isNaN(Date.parse(`${v}T00:00:00Z`));
const text = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const isMinor = (v) => Number.isInteger(v) && v >= 0 && v <= 1e12;

const branchRef = (db, s, b) => db.collection('schools').doc(s).collection('branches').doc(b);

/** A reason of 3-300 characters (as validFeeReason in firestore.rules). */
function reasonOf(v) {
  const r = text(v, 301);
  if (r.length < 3) return { error: 'Enter a reason (at least 3 characters).' };
  if (r.length > 300) return { error: 'Keep the reason under 300 characters.' };
  return { value: r };
}

/** The caller when they may handle fees here: admin (school/branch) or, unless [adminOnly], finance. */
async function feeCaller(db, uid, token, schoolId, branchId, { adminOnly = false } = {}) {
  const admin = await access.assertAdmin(db, uid, schoolId, branchId, token);
  if (admin) return admin;
  if (adminOnly) return null;
  const snap = await db.collection('users').doc(uid).get();
  const u = snap.data();
  if (!u || u.schoolId !== schoolId || !access.loginAllowed(u, token)) return null;
  const roleHere = u.branchId === branchId ? u.role : (u.branchRoles || {})[branchId];
  if (roleHere !== 'FINANCE') return null;
  if (!(await access.schoolGate(db, schoolId)).allowed) return null;
  return { ...u, role: 'FINANCE' };
}

const nameOf = (u) => text(u && (u.name || u.displayName), 120) || null;

function audit(tx, db, schoolId, branchId, now, { type, caller, uid, details }) {
  tx.set(branchRef(db, schoolId, branchId).collection('financialAuditLogs').doc(), {
    schoolId, branchId, type, actorId: uid, actorName: nameOf(caller), actorRole: caller.role, at: now, details,
  });
}

// ---- FEE-01-DEF-01 concession -------------------------------------------------

const CONCESSION_TYPES = ['NONE', 'PERCENT', 'FIXED'];

/** Problems with a concession for a fee of [feeMinor]; null when it is fine. */
function concessionProblem(type, value, feeMinor) {
  if (!CONCESSION_TYPES.includes(type)) return { reason: 'Choose percentage, fixed amount or none.', key: 'type' };
  if (type === 'NONE') return value === 0 ? null : { reason: 'No concession has no value.', key: 'value' };
  if (!Number.isInteger(value) || value <= 0) return { reason: 'Enter a value above 0.', key: 'value' };
  if (type === 'PERCENT' && value > 10000) return { reason: 'Enter a percentage up to 100.', key: 'value' };
  if (type === 'FIXED' && value > feeMinor) return { reason: 'The concession cannot be more than the fee.', key: 'value' };
  return null;
}

async function setFeeConcession(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, assignmentId } = data || {};
  if (![schoolId, branchId, assignmentId].every(isId)) return invalid('arguments');
  const caller = await feeCaller(db, uid, token, schoolId, branchId, { adminOnly: true });
  if (!caller) return denied();
  const reason = reasonOf(data.reason);
  if (reason.error) return invalid(reason.error, ['reason']);
  if (!isKey(data.effectiveFromKey)) return invalid('Choose the date the concession applies from.', ['effectiveFrom']);
  const approvedByName = text(data.approvedByName, 121) || nameOf(caller);
  if (approvedByName && approvedByName.length > 120) return invalid('Keep the name under 120 characters.', ['approvedBy']);
  const b = branchRef(db, schoolId, branchId);
  const ref = b.collection('studentFeeAssignments').doc(assignmentId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return { error: 'NOT_FOUND' };
    const a = snap.data();
    if (a.status !== 'ACTIVE') return blocked('This fee is cancelled. Re-activate it first.', ['status']);
    const s = await tx.get(b.collection('feeStructures').doc(a.structureId));
    const feeMinor = s.exists ? s.data().amountMinor : 0;
    const p = concessionProblem(data.type, data.value, feeMinor);
    if (p) return invalid(p.reason, [p.key]);
    const before = { type: a.concessionType || 'NONE', value: a.concessionValue || 0, effectiveFromKey: a.concessionEffectiveFromKey || null };
    const entry = {
      type: data.type, value: data.value, reason: reason.value, effectiveFromKey: data.effectiveFromKey,
      approvedBy: uid, approvedByName, at: new Date(), previous: before,
    };
    const history = [...(Array.isArray(a.concessionHistory) ? a.concessionHistory : []), entry].slice(-50);
    tx.update(ref, {
      concessionType: data.type,
      concessionValue: data.value,
      concessionReason: data.type === 'NONE' ? null : reason.value,
      concessionApprovedBy: uid,
      concessionApprovedByName: approvedByName,
      concessionEffectiveFromKey: data.effectiveFromKey,
      concessionHistory: history,
      updatedAt: now,
      updatedBy: uid,
    });
    audit(tx, db, schoolId, branchId, now, {
      type: 'CONCESSION_CHANGED', caller, uid,
      details: { assignmentId, studentId: a.studentId, structureId: a.structureId, before, after: { type: data.type, value: data.value, effectiveFromKey: data.effectiveFromKey }, reason: reason.value, approvedByName },
    });
    return ok({ type: data.type, value: data.value, effectiveFromKey: data.effectiveFromKey });
  });
}

// ---- FEE-01-DEF-02 cancel / re-activate ---------------------------------------

async function setFeeAssignmentStatus(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, assignmentId } = data || {};
  if (![schoolId, branchId, assignmentId].every(isId) || typeof data.active !== 'boolean') return invalid('arguments');
  const caller = await feeCaller(db, uid, token, schoolId, branchId);
  if (!caller) return denied();
  const reason = reasonOf(data.reason);
  if (reason.error) return invalid(reason.error, ['reason']);
  const b = branchRef(db, schoolId, branchId);
  const ref = b.collection('studentFeeAssignments').doc(assignmentId);
  const snap = await ref.get();
  if (!snap.exists) return { error: 'NOT_FOUND' };
  const a = snap.data();
  const wanted = data.active ? 'ACTIVE' : 'CANCELLED';
  if (a.status === wanted) return ok({ status: wanted, unchanged: true });
  if (!data.active) {
    // An issued, unpaid invoice still bills this fee: settle or void it first.
    const open = await b.collection('invoices').where('studentId', '==', a.studentId).where('academicYearId', '==', a.academicYearId).get();
    const owing = open.docs
      .map((d) => d.data())
      .filter((i) => ['ISSUED', 'PARTIALLY_PAID'].includes(i.status) && Number(i.balanceMinor) > 0)
      .filter((i) => (i.lines || []).some((l) => l && l.assignmentId === assignmentId))
      .map((i) => i.invoiceNumber || '')
      .filter(Boolean);
    if (owing.length) {
      return blocked(`Void or settle ${owing.slice(0, 3).join(', ')}${owing.length > 3 ? ` and ${owing.length - 3} more` : ''} first.`, ['UNPAID_INVOICES']);
    }
  }
  return db.runTransaction(async (tx) => {
    const fresh = await tx.get(ref);
    if (fresh.data().status === wanted) return ok({ status: wanted, unchanged: true });
    tx.update(ref, {
      status: wanted,
      statusReason: reason.value,
      statusChangedBy: uid,
      statusChangedByName: nameOf(caller),
      statusChangedAt: now,
      updatedAt: now,
      updatedBy: uid,
    });
    audit(tx, db, schoolId, branchId, now, {
      type: data.active ? 'FEE_REACTIVATED' : 'FEE_CANCELLED', caller, uid,
      details: { assignmentId, studentId: a.studentId, structureId: a.structureId, before: { status: a.status }, after: { status: wanted }, reason: reason.value },
    });
    return ok({ status: wanted });
  });
}

// ---- FEE-01-OBS-04 cheques ----------------------------------------------------

/** Balance and status after a change (as InvoiceMath in the app). */
function invoiceMoney(payable, waived, paid) {
  const balance = payable - waived - paid;
  const status = balance <= 0 ? 'PAID' : paid + waived > 0 ? 'PARTIALLY_PAID' : 'ISSUED';
  return { balance, status };
}

async function setChequeStatus(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, paymentId } = data || {};
  if (![schoolId, branchId, paymentId].every(isId) || !['CLEARED', 'BOUNCED'].includes(data.status)) return invalid('arguments');
  const bouncing = data.status === 'BOUNCED';
  const caller = await feeCaller(db, uid, token, schoolId, branchId, { adminOnly: bouncing });
  if (!caller) return denied();
  const charge = data.bounceChargeMinor === undefined || data.bounceChargeMinor === null ? 0 : data.bounceChargeMinor;
  if (!isMinor(charge)) return invalid('Enter the bounce charge as an amount of 0 or more.', ['bounceCharge']);
  const note = text(data.note, 300) || null;
  const todayKey = isKey(data.todayKey) ? data.todayKey : new Date().toISOString().slice(0, 10);
  const b = branchRef(db, schoolId, branchId);
  const payRef = b.collection('payments').doc(paymentId);
  return db.runTransaction(async (tx) => {
    const ps = await tx.get(payRef);
    if (!ps.exists) return { error: 'NOT_FOUND' };
    const p = ps.data();
    if (p.method !== 'CHEQUE') return blocked('Only a cheque payment has a clearance status.', ['method']);
    const current = p.chequeStatus || 'RECEIVED';
    if (current !== 'RECEIVED') return blocked(`This cheque is already ${current.toLowerCase()}.`, ['status']);
    if (p.status !== 'ACTIVE') return blocked('This payment is already reversed.', ['status']);
    const invRef = b.collection('invoices').doc(p.invoiceId);
    const inv = (await tx.get(invRef)).data();
    if (!inv) return { error: 'NOT_FOUND' };
    const stamp = { chequeStatusAt: now, chequeStatusBy: uid, chequeStatusByName: nameOf(caller) };
    if (!bouncing) {
      tx.update(payRef, { chequeStatus: 'CLEARED', ...stamp, updatedAt: now, updatedBy: uid });
      audit(tx, db, schoolId, branchId, now, { type: 'CHEQUE_CLEARED', caller, uid, details: { paymentId, receiptNumber: p.receiptNumber || null, amountMinor: p.amountMinor, before: { chequeStatus: current }, after: { chequeStatus: 'CLEARED' } } });
      return ok({ chequeStatus: 'CLEARED' });
    }
    // Bounced: the app's reversal, reason "Cheque bounced".
    const reason = note ? `Cheque bounced: ${note}` : 'Cheque bounced';
    const paid = (inv.paidMinor || 0) - p.amountMinor;
    if (paid < 0) return blocked('This payment no longer matches the invoice. Reload and try again.');
    const lines = Array.isArray(inv.lines) ? [...inv.lines] : [];
    let subtotal = inv.subtotalMinor || 0;
    let payable = inv.payableMinor || 0;
    if (charge > 0) {
      lines.push({ assignmentId: '', structureId: '', name: 'Cheque bounce charge', category: 'OTHER', description: `Cheque ${p.referenceNo || ''}`.trim(), amountMinor: charge, discountMinor: 0, concessionNote: null, chargeId: `BOUNCE__${paymentId}` });
      subtotal += charge;
      payable += charge;
    }
    const money = invoiceMoney(payable, inv.waivedMinor || 0, paid);
    tx.set(b.collection('paymentReversals').doc(paymentId), {
      schoolId, branchId, paymentId, kind: 'REVERSAL', reason, amountMinor: p.amountMinor, invoiceId: p.invoiceId,
      studentId: p.studentId, academicYearId: p.academicYearId, reversalDateKey: todayKey, reversedBy: uid,
      reversedByName: nameOf(caller), createdAt: now,
    });
    tx.update(payRef, { status: 'REVERSED', chequeStatus: 'BOUNCED', ...stamp, updatedAt: now, updatedBy: uid });
    tx.update(b.collection('receipts').doc(paymentId), { status: 'REVERSED', updatedAt: now, updatedBy: uid });
    tx.update(invRef, {
      lines, subtotalMinor: subtotal, payableMinor: payable, paidMinor: paid, balanceMinor: money.balance, status: money.status,
      lastEventType: 'REVERSAL', lastEventId: paymentId, updatedAt: now, updatedBy: uid,
    });
    audit(tx, db, schoolId, branchId, now, {
      type: 'CHEQUE_BOUNCED', caller, uid,
      details: { paymentId, receiptNumber: p.receiptNumber || null, invoiceId: p.invoiceId, amountMinor: p.amountMinor, bounceChargeMinor: charge, reason, before: { status: 'ACTIVE', paidMinor: inv.paidMinor, balanceMinor: inv.balanceMinor }, after: { status: 'REVERSED', paidMinor: paid, balanceMinor: money.balance } },
    });
    return ok({ chequeStatus: 'BOUNCED', balanceMinor: money.balance });
  });
}

// ---- FEE-01-OBS-01 late fee ---------------------------------------------------

const DAY = 86400000;
const keyMs = (k) => Date.parse(`${k}T00:00:00Z`);

/** A fee head's late-fee rule, or null when it has none / it is invalid. */
function lateFeeRule(v) {
  if (!v || typeof v !== 'object') return null;
  if (!['FLAT', 'PER_DAY'].includes(v.kind) || !isMinor(v.amountMinor) || v.amountMinor <= 0) return null;
  const graceDays = Number.isInteger(v.graceDays) && v.graceDays >= 0 && v.graceDays <= 365 ? v.graceDays : 0;
  const maxMinor = isMinor(v.maxMinor) && v.maxMinor > 0 ? v.maxMinor : null;
  return { kind: v.kind, amountMinor: v.amountMinor, graceDays, maxMinor };
}

/**
 * The late fee due on [todayKey] for an invoice due on [dueKey] (pure; the
 * app's LateFeeRules mirrors it). Nothing until the grace days have passed;
 * FLAT: the amount once; PER_DAY: the amount for every day after the grace
 * period; never above [maxMinor].
 */
function lateFeeFor(rule, dueKey, todayKey) {
  const r = lateFeeRule(rule);
  if (!r || !isKey(dueKey) || !isKey(todayKey)) return 0;
  const daysLate = Math.floor((keyMs(todayKey) - keyMs(dueKey)) / DAY);
  if (daysLate <= r.graceDays) return 0;
  const fee = r.kind === 'FLAT' ? r.amountMinor : r.amountMinor * (daysLate - r.graceDays);
  return r.maxMinor == null ? fee : Math.min(fee, r.maxMinor);
}

/**
 * Adds or raises the late-fee lines of one invoice in [tx]. Returns the
 * added amount (0 when nothing changed). One line per fee head
 * (`chargeId: LATE__<assignmentId>`); a line only ever grows.
 */
function lateFeeUpdate(inv, rulesByStructure, todayKey) {
  if (!['ISSUED', 'PARTIALLY_PAID'].includes(inv.status) || !(inv.balanceMinor > 0)) return null;
  const lines = Array.isArray(inv.lines) ? inv.lines.map((l) => ({ ...l })) : [];
  let added = 0;
  for (const l of inv.lines || []) {
    if (!l || String(l.chargeId || '').startsWith('LATE__') || String(l.chargeId || '').startsWith('BOUNCE__')) continue;
    const rule = rulesByStructure[l.structureId];
    const due = lateFeeFor(rule, inv.dueDateKey, todayKey);
    if (due <= 0) continue;
    const chargeId = `LATE__${l.assignmentId}`;
    const existing = lines.find((x) => x.chargeId === chargeId);
    if (existing) {
      if (existing.amountMinor >= due) continue;
      added += due - existing.amountMinor;
      existing.amountMinor = due;
    } else {
      lines.push({ assignmentId: l.assignmentId, structureId: l.structureId, name: `Late fee - ${l.name}`, category: 'OTHER', description: null, amountMinor: due, discountMinor: 0, concessionNote: null, chargeId });
      added += due;
    }
  }
  if (added === 0) return null;
  const subtotal = (inv.subtotalMinor || 0) + added;
  const payable = (inv.payableMinor || 0) + added;
  const money = invoiceMoney(payable, inv.waivedMinor || 0, inv.paidMinor || 0);
  return { added, lines, subtotalMinor: subtotal, payableMinor: payable, balanceMinor: money.balance, status: money.status };
}

/** Daily: late fees on every overdue invoice of every branch with a rule. */
async function applyLateFees({ db, now, todayKeyFor = (s) => new Date().toISOString().slice(0, 10) }) {
  let invoices = 0;
  let addedMinor = 0;
  const structures = await db.collectionGroup('feeStructures').get();
  // branch path -> structureId -> rule
  const byBranch = new Map();
  for (const s of structures.docs) {
    const rule = lateFeeRule(s.data().lateFee);
    if (!rule) continue;
    const branchPath = s.ref.path.split('/').slice(0, 4).join('/');
    if (!byBranch.has(branchPath)) byBranch.set(branchPath, {});
    byBranch.get(branchPath)[s.id] = rule;
  }
  for (const [branchPath, rules] of byBranch) {
    const [, schoolId, , branchId] = branchPath.split('/');
    const todayKey = await todayKeyFor(schoolId);
    const b = branchRef(db, schoolId, branchId);
    const open = await b.collection('invoices').where('status', 'in', ['ISSUED', 'PARTIALLY_PAID']).get();
    for (const d of open.docs) {
      if (!(d.data().dueDateKey < todayKey)) continue;
      const out = await db.runTransaction(async (tx) => {
        const fresh = (await tx.get(d.ref)).data();
        const u = fresh && lateFeeUpdate(fresh, rules, todayKey);
        if (!u) return 0;
        tx.update(d.ref, { lines: u.lines, subtotalMinor: u.subtotalMinor, payableMinor: u.payableMinor, balanceMinor: u.balanceMinor, status: u.status, lateFeeAppliedKey: todayKey, updatedAt: now, updatedBy: 'system:late-fees' });
        tx.set(b.collection('financialAuditLogs').doc(), {
          schoolId, branchId, type: 'LATE_FEE_ADDED', actorId: 'system:late-fees', actorName: 'Late fee job', actorRole: 'SYSTEM', at: now,
          details: { invoiceId: d.id, invoiceNumber: fresh.invoiceNumber || null, addedMinor: u.added, before: { payableMinor: fresh.payableMinor, balanceMinor: fresh.balanceMinor }, after: { payableMinor: u.payableMinor, balanceMinor: u.balanceMinor }, todayKey },
        });
        return u.added;
      });
      if (out > 0) {
        invoices++;
        addedMinor += out;
      }
    }
  }
  return { invoices, addedMinor };
}

module.exports = {
  // pure (tests; mirrored by the Dart LateFeeRules / concession history)
  concessionProblem,
  lateFeeRule,
  lateFeeFor,
  lateFeeUpdate,
  invoiceMoney,
  // callables
  setFeeConcession,
  setFeeAssignmentStatus,
  setChequeStatus,
  // job
  applyLateFees,
};
