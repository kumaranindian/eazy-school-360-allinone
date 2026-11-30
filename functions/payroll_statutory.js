'use strict';

// FEE-05-OBS-01 / OBS-02: statutory deductions and the rounding of net pay, applied to a month's calculation
// (payroll_calculator.calculateMonth) by payroll_preview.payFor, so a preview, a run and a payslip agree.
// PURE: no database, no clock.
//
// Statutory (each switched on per school in payrollSettings.statutory; all off by default):
//   PF   employee share: 12% of the EARNED basic (the 'pc_basic' line), on at most 15,000 a month
//        (the EPF wage ceiling), rounded to the nearest whole unit.
//   ESI  employee share: 0.75% of the earned gross, when the structure's monthly gross is at most 21,000,
//        rounded UP to the next whole unit (as ESIC does).
//   PT   professional tax by state: Tamil Nadu (TN) or Puducherry (PY). Both are levied on half-yearly
//        income; the monthly deduction is the half-yearly tax for (gross x 6), divided by 6, rounded to the
//        nearest whole unit. The slabs below are the defaults this code ships with; a school can replace
//        them (payrollSettings.statutory.pt.slabs). Verify them against the current notification.
//   TDS  is NOT computed (it depends on each person's declaration). The school marks one of its own fixed
//        deduction components as TDS (statutory.tdsComponentId) and enters the monthly amount in the
//        structure; it then appears in the statutory report.
// Each statutory amount is its own payslip line (kind DEDUCTION, calc STATUTORY, statutory PF|ESI|PT).
// Like any deduction it never makes the net negative: the LAST deductions are reduced first and the
// shortfall is added to unrecoveredDeductionMinor.
//
// Rounding (payrollSettings.netRounding): NONE (default) | UNIT (nearest whole rupee) | TEN (nearest 10),
// half up. The difference is ONE line "Rounding adjustment" (an EARNING when it adds, a DEDUCTION when it
// takes away), so gross - deductions = net still holds on every payslip.

const PF = Object.freeze({ rateBp: 1200, wageCeilingUnits: 15000, basisComponentId: 'pc_basic' });
const ESI = Object.freeze({ rateBp: 75, grossCeilingUnits: 21000 });
// Half-yearly income (in whole units, upper bound inclusive; null = no upper bound) -> half-yearly tax.
const PT_SLABS = Object.freeze({
  TN: [[21000, 0], [30000, 180], [45000, 425], [60000, 930], [75000, 1025], [null, 1250]],
  PY: [[99999, 0], [200000, 250], [300000, 500], [400000, 750], [500000, 1000], [null, 1250]],
});
const PT_STATES = Object.freeze(Object.keys(PT_SLABS));
const ROUNDING = Object.freeze(['NONE', 'UNIT', 'TEN']);

/** Minor units in one whole unit of [currency] (100 for INR). */
function unitMinorOf(currency) {
  try {
    const d = new Intl.NumberFormat('en', { style: 'currency', currency: currency || 'INR' }).resolvedOptions().maximumFractionDigits;
    return 10 ** d;
  } catch (_) {
    return 100;
  }
}

const roundHalfUp = (minor, step) => Math.floor((minor + step / 2) / step) * step;
const ceilTo = (minor, step) => Math.ceil(minor / step) * step;
const bp = (minor, rateBp) => (minor * rateBp) / 10000;

/** Half-yearly PT for [halfYearlyUnits] under [slabs]. */
function ptHalfYearly(halfYearlyUnits, slabs) {
  for (const [upTo, tax] of slabs) if (upTo === null || halfYearlyUnits <= upTo) return tax;
  return 0;
}

/** Validates payrollSettings.statutory; returns { value } or { errors }. */
function validateStatutory(input) {
  const s = input && typeof input === 'object' ? input : {};
  const errors = {};
  const flag = (o, k) => {
    const v = o && o[k];
    if (v !== undefined && typeof v !== 'boolean') errors[k] = 'must be true or false';
    return v === true;
  };
  const pt = s.pt && typeof s.pt === 'object' ? s.pt : {};
  const ptOn = flag(pt, 'enabled');
  if (ptOn && !PT_STATES.includes(pt.state)) errors['pt.state'] = `one of ${PT_STATES.join(', ')}`;
  let slabs = null;
  if (pt.slabs !== undefined && pt.slabs !== null) {
    const ok = Array.isArray(pt.slabs) && pt.slabs.length >= 1 && pt.slabs.length <= 12
      && pt.slabs.every((r, i) => Array.isArray(r) && r.length === 2 && Number.isSafeInteger(r[1]) && r[1] >= 0
        && (r[0] === null ? i === pt.slabs.length - 1 : Number.isSafeInteger(r[0]) && r[0] >= 0));
    if (!ok) errors['pt.slabs'] = 'pairs of [upTo, tax], the last upTo null';
    else slabs = pt.slabs;
  }
  const tds = s.tdsComponentId;
  if (tds !== undefined && tds !== null && (typeof tds !== 'string' || !/^[A-Za-z0-9_-]{1,100}$/.test(tds))) errors.tdsComponentId = 'a component id';
  if (Object.keys(errors).length) return { errors };
  return {
    value: {
      pf: { enabled: flag(s.pf, 'enabled') },
      esi: { enabled: flag(s.esi, 'enabled') },
      pt: { enabled: ptOn, state: ptOn ? pt.state : (PT_STATES.includes(pt.state) ? pt.state : null), slabs },
      tdsComponentId: tds || null,
    },
  };
}

const statutoryView = (s) => {
  const v = validateStatutory(s);
  return v.value || { pf: { enabled: false }, esi: { enabled: false }, pt: { enabled: false, state: null, slabs: null }, tdsComponentId: null };
};

/**
 * Adds the statutory lines and the rounding line to [r] (a calculateMonth result) and recomputes its totals.
 * [plannedGrossMinor] is the structure's full monthly gross (decides ESI coverage).
 */
function applyStatutory(r, { statutory, netRounding = 'NONE', currency, plannedGrossMinor }) {
  const unit = unitMinorOf(currency);
  const s = statutoryView(statutory);
  const lines = r.lines.map((l) => ({ ...l }));
  const earned = (id) => (lines.find((l) => l.componentId === id && l.kind === 'EARNING') || {}).amountMinor || 0;
  const gross = lines.filter((l) => l.kind === 'EARNING').reduce((a, l) => a + l.amountMinor, 0);
  const add = (code, name, amountMinor, wageMinor) => {
    if (amountMinor > 0) lines.push({ componentId: `stat_${code.toLowerCase()}`, name, kind: 'DEDUCTION', calc: 'STATUTORY', statutory: code, wageMinor, plannedMinor: amountMinor, amountMinor });
  };
  if (s.pf.enabled) {
    const wage = Math.min(earned(PF.basisComponentId), PF.wageCeilingUnits * unit);
    add('PF', 'Provident fund (PF)', roundHalfUp(bp(wage, PF.rateBp), unit), wage);
  }
  if (s.esi.enabled && plannedGrossMinor <= ESI.grossCeilingUnits * unit) {
    add('ESI', 'Employee state insurance (ESI)', ceilTo(bp(gross, ESI.rateBp), unit), gross);
  }
  if (s.pt.enabled && s.pt.state) {
    const slabs = s.pt.slabs || PT_SLABS[s.pt.state];
    const half = ptHalfYearly(Math.floor((gross * 6) / unit), slabs);
    add('PT', `Professional tax (${s.pt.state === 'TN' ? 'Tamil Nadu' : 'Puducherry'})`, roundHalfUp((half * unit) / 6, unit), gross);
  }
  if (s.tdsComponentId) {
    for (const l of lines) if (l.componentId === s.tdsComponentId && l.kind === 'DEDUCTION') l.statutory = 'TDS';
  }

  // never negative: reduce the LAST deductions first
  let unrecovered = r.unrecoveredDeductionMinor || 0;
  const sum = (kind) => lines.filter((l) => l.kind === kind).reduce((a, l) => a + l.amountMinor, 0);
  let excess = sum('DEDUCTION') - sum('EARNING');
  if (excess > 0) {
    for (const l of [...lines].reverse()) {
      if (l.kind !== 'DEDUCTION' || excess === 0) continue;
      const cut = Math.min(l.amountMinor, excess);
      l.amountMinor -= cut;
      excess -= cut;
      unrecovered += cut;
    }
  }

  // rounding of the net, as one adjustment line
  const mode = ROUNDING.includes(netRounding) ? netRounding : 'NONE';
  const step = mode === 'UNIT' ? unit : mode === 'TEN' ? unit * 10 : 0;
  if (step) {
    const net = sum('EARNING') - sum('DEDUCTION');
    const diff = roundHalfUp(net, step) - net;
    if (diff !== 0) {
      lines.push({ componentId: 'round_off', name: 'Rounding adjustment', kind: diff > 0 ? 'EARNING' : 'DEDUCTION', calc: 'ROUNDING', plannedMinor: Math.abs(diff), amountMinor: Math.abs(diff) });
    }
  }
  const grossMinor = sum('EARNING');
  const deductionsMinor = sum('DEDUCTION');
  return { ...r, lines, grossMinor, deductionsMinor, netMinor: grossMinor - deductionsMinor, unrecoveredDeductionMinor: unrecovered };
}

module.exports = { PF, ESI, PT_SLABS, PT_STATES, ROUNDING, unitMinorOf, ptHalfYearly, validateStatutory, statutoryView, applyStatutory };
