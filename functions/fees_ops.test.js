'use strict';
// FEE-01-DEF-01 / DEF-02 / OBS-01 / OBS-04: fee operations with server rules.
// Money is integer paise throughout.
const test = require('node:test');
const assert = require('node:assert');
const { fakeDb } = require('./test_support');
const f = require('./fees_ops');

const B = 'schools/s1/branches/b1';
const seed = (extra = {}) => ({
  'schools/s1': { name: 'S', status: 'ACTIVE', timezone: 'Asia/Kolkata' },
  'users/admin': { schoolId: 's1', status: 'ACTIVE', role: 'SCHOOL_ADMIN', name: 'Anita Rao' },
  'users/fin': { schoolId: 's1', branchId: 'b1', status: 'ACTIVE', role: 'FINANCE', name: 'Farid Khan' },
  'users/teacher': { schoolId: 's1', branchId: 'b1', status: 'ACTIVE', role: 'TEACHER' },
  [`${B}/feeStructures/tuition`]: { name: 'Tuition', amountMinor: 500000, status: 'ACTIVE', lateFee: { kind: 'PER_DAY', amountMinor: 1000, graceDays: 5, maxMinor: 10000 } },
  [`${B}/studentFeeAssignments/kid__tuition`]: { studentId: 'kid', structureId: 'tuition', academicYearId: 'y26', status: 'ACTIVE', concessionType: 'NONE', concessionValue: 0 },
  ...extra,
});
const ctx = (db) => ({ db, now: 'NOW' });
const audits = (db) => [...db.store.entries()].filter(([k]) => k.startsWith(`${B}/financialAuditLogs/`)).map(([, v]) => v);
const base = { schoolId: 's1', branchId: 'b1' };

test('FEE-01-DEF-01: a concession on an existing fee, with reason, approver and date; history kept', async () => {
  const db = fakeDb(seed());
  const set = (data, uid = 'admin') => f.setFeeConcession(ctx(db), uid, undefined, { ...base, assignmentId: 'kid__tuition', ...data });
  assert.strictEqual((await set({ type: 'PERCENT', value: 1000, reason: 'Sibling', effectiveFromKey: '2026-12-01' }, 'fin')).error, 'PERMISSION_DENIED', 'admins only');
  assert.deepStrictEqual((await set({ type: 'PERCENT', value: 12000, reason: 'Sibling', effectiveFromKey: '2026-12-01' })).keys, ['value']);
  assert.match((await set({ type: 'FIXED', value: 600000, reason: 'Sibling', effectiveFromKey: '2026-12-01' })).reason, /more than the fee/);
  assert.deepStrictEqual((await set({ type: 'PERCENT', value: 1000, reason: '', effectiveFromKey: '2026-12-01' })).keys, ['reason']);
  assert.deepStrictEqual((await set({ type: 'PERCENT', value: 1000, reason: 'Sibling', effectiveFromKey: 'soon' })).keys, ['effectiveFrom']);

  assert.ifError((await set({ type: 'PERCENT', value: 1000, reason: 'Sibling discount', effectiveFromKey: '2026-12-01', approvedByName: 'Principal' })).error);
  assert.ifError((await set({ type: 'FIXED', value: 50000, reason: 'Revised', effectiveFromKey: '2027-01-01' })).error);
  const a = db.store.get(`${B}/studentFeeAssignments/kid__tuition`);
  assert.deepStrictEqual([a.concessionType, a.concessionValue, a.concessionEffectiveFromKey], ['FIXED', 50000, '2027-01-01']);
  assert.strictEqual(a.concessionHistory.length, 2);
  assert.deepStrictEqual(a.concessionHistory[1].previous, { type: 'PERCENT', value: 1000, effectiveFromKey: '2026-12-01' });
  assert.strictEqual(a.concessionHistory[0].approvedByName, 'Principal');
  const log = audits(db).filter((x) => x.type === 'CONCESSION_CHANGED');
  assert.strictEqual(log.length, 2);
  assert.deepStrictEqual([log[1].actorName, log[1].details.before.type, log[1].details.after.type], ['Anita Rao', 'PERCENT', 'FIXED']);
});

test('FEE-01-DEF-02: cancelling needs a reason and is refused while an issued invoice is unpaid', async () => {
  const unpaid = { studentId: 'kid', academicYearId: 'y26', invoiceNumber: 'INV-2026-000007', status: 'ISSUED', balanceMinor: 500000, lines: [{ assignmentId: 'kid__tuition' }] };
  const db = fakeDb(seed({ [`${B}/invoices/kid__y26__M-2026-11`]: unpaid }));
  const cancel = (data) => f.setFeeAssignmentStatus(ctx(db), 'fin', undefined, { ...base, assignmentId: 'kid__tuition', active: false, ...data });
  assert.deepStrictEqual((await cancel({ reason: '' })).keys, ['reason']);
  const r = await cancel({ reason: 'Stopped the bus' });
  assert.strictEqual(r.error, 'FAILED_PRECONDITION');
  assert.strictEqual(r.reason, 'Void or settle INV-2026-000007 first.');
  db.store.set(`${B}/invoices/kid__y26__M-2026-11`, { ...unpaid, status: 'PAID', balanceMinor: 0 });
  assert.ifError((await cancel({ reason: 'Stopped the bus' })).error);
  const a = db.store.get(`${B}/studentFeeAssignments/kid__tuition`);
  assert.deepStrictEqual([a.status, a.statusReason, a.statusChangedByName], ['CANCELLED', 'Stopped the bus', 'Farid Khan']);
  assert.ok(audits(db).some((x) => x.type === 'FEE_CANCELLED' && x.details.reason === 'Stopped the bus'));
  assert.strictEqual((await f.setFeeAssignmentStatus(ctx(db), 'teacher', undefined, { ...base, assignmentId: 'kid__tuition', active: true, reason: 'Back' })).error, 'PERMISSION_DENIED');
});

const cheque = (extra = {}) => ({
  [`${B}/payments/pay1`]: { method: 'CHEQUE', referenceNo: 'CHQ-101', status: 'ACTIVE', amountMinor: 200000, invoiceId: 'inv1', studentId: 'kid', academicYearId: 'y26', receiptNumber: 'RCT-2026-000001', chequeStatus: 'RECEIVED' },
  [`${B}/receipts/pay1`]: { status: 'ACTIVE', amountMinor: 200000 },
  [`${B}/invoices/inv1`]: { status: 'PARTIALLY_PAID', lines: [{ assignmentId: 'kid__tuition', structureId: 'tuition', amountMinor: 500000 }], subtotalMinor: 500000, payableMinor: 500000, waivedMinor: 0, paidMinor: 200000, balanceMinor: 300000 },
  ...extra,
});

test('FEE-01-OBS-04: a cheque is cleared by finance; only an admin records a bounce', async () => {
  const db = fakeDb(seed(cheque()));
  assert.strictEqual((await f.setChequeStatus(ctx(db), 'fin', undefined, { ...base, paymentId: 'pay1', status: 'BOUNCED' })).error, 'PERMISSION_DENIED');
  assert.ifError((await f.setChequeStatus(ctx(db), 'fin', undefined, { ...base, paymentId: 'pay1', status: 'CLEARED' })).error);
  assert.strictEqual(db.store.get(`${B}/payments/pay1`).chequeStatus, 'CLEARED');
  assert.strictEqual((await f.setChequeStatus(ctx(db), 'admin', undefined, { ...base, paymentId: 'pay1', status: 'BOUNCED' })).error, 'FAILED_PRECONDITION', 'cleared is final');
});

test('FEE-01-OBS-04: a bounced cheque reverses the payment and may add a bounce charge', async () => {
  const db = fakeDb(seed(cheque()));
  const r = await f.setChequeStatus(ctx(db), 'admin', undefined, { ...base, paymentId: 'pay1', status: 'BOUNCED', bounceChargeMinor: 50000, todayKey: '2026-11-29' });
  assert.ifError(r.error);
  const p = db.store.get(`${B}/payments/pay1`);
  assert.deepStrictEqual([p.status, p.chequeStatus], ['REVERSED', 'BOUNCED']);
  assert.strictEqual(db.store.get(`${B}/receipts/pay1`).status, 'REVERSED');
  const rev = db.store.get(`${B}/paymentReversals/pay1`);
  assert.deepStrictEqual([rev.reason, rev.amountMinor, rev.reversalDateKey], ['Cheque bounced', 200000, '2026-11-29']);
  const inv = db.store.get(`${B}/invoices/inv1`);
  // 5,000 + 500 bounce charge payable, nothing paid any more.
  assert.deepStrictEqual([inv.payableMinor, inv.paidMinor, inv.balanceMinor, inv.status], [550000, 0, 550000, 'ISSUED']);
  assert.strictEqual(inv.lines[1].name, 'Cheque bounce charge');
  assert.deepStrictEqual([inv.lastEventType, inv.lastEventId], ['REVERSAL', 'pay1']);
  const log = audits(db).find((x) => x.type === 'CHEQUE_BOUNCED');
  assert.deepStrictEqual([log.details.before.balanceMinor, log.details.after.balanceMinor], [300000, 550000]);
});

test('FEE-01-OBS-01: late fee maths (flat or per day, grace, maximum)', () => {
  const perDay = { kind: 'PER_DAY', amountMinor: 1000, graceDays: 5, maxMinor: 10000 };
  assert.strictEqual(f.lateFeeFor(perDay, '2026-11-10', '2026-11-15'), 0, 'inside the grace period');
  assert.strictEqual(f.lateFeeFor(perDay, '2026-11-10', '2026-11-18'), 3000, '3 days after grace');
  assert.strictEqual(f.lateFeeFor(perDay, '2026-11-10', '2027-01-10'), 10000, 'capped');
  const flat = { kind: 'FLAT', amountMinor: 25000, graceDays: 0 };
  assert.strictEqual(f.lateFeeFor(flat, '2026-11-10', '2026-11-10'), 0, 'on the due date');
  assert.strictEqual(f.lateFeeFor(flat, '2026-11-10', '2026-11-11'), 25000);
  assert.strictEqual(f.lateFeeFor({ kind: 'X', amountMinor: 1 }, '2026-11-10', '2026-12-11'), 0, 'an invalid rule charges nothing');
});

test('FEE-01-OBS-01: the daily job adds one late-fee line per fee head, grows it, and audits', async () => {
  const inv = { invoiceNumber: 'INV-2026-000009', status: 'ISSUED', dueDateKey: '2026-11-10', lines: [{ assignmentId: 'kid__tuition', structureId: 'tuition', name: 'Tuition', amountMinor: 500000, chargeId: 'kid__tuition__M-2026-11' }], subtotalMinor: 500000, payableMinor: 500000, waivedMinor: 0, paidMinor: 0, balanceMinor: 500000 };
  const db = fakeDb(seed({ [`${B}/invoices/inv9`]: inv }));
  let today = '2026-11-18';
  const run = () => f.applyLateFees({ db, now: 'NOW', todayKeyFor: async () => today });
  assert.deepStrictEqual(await run(), { invoices: 1, addedMinor: 3000 });
  assert.deepStrictEqual(await run(), { invoices: 0, addedMinor: 0 }, 'idempotent the same day');
  today = '2026-11-20';
  await run();
  const out = db.store.get(`${B}/invoices/inv9`);
  const late = out.lines.find((l) => l.chargeId === 'LATE__kid__tuition');
  assert.deepStrictEqual([late.name, late.amountMinor], ['Late fee - Tuition', 5000]);
  assert.deepStrictEqual([out.payableMinor, out.balanceMinor], [505000, 505000]);
  assert.strictEqual(audits(db).filter((x) => x.type === 'LATE_FEE_ADDED').length, 2);
  // A paid invoice gets nothing more.
  db.store.set(`${B}/invoices/inv9`, { ...out, status: 'PAID', balanceMinor: 0 });
  today = '2026-11-25';
  assert.deepStrictEqual(await run(), { invoices: 0, addedMinor: 0 });
});
