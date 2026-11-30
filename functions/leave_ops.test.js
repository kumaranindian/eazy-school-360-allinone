'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { proRatedEntitlement, typeApplies, keyOf } = require('./leave_ops');

test('LV-01-OBS-01: full entitlement when joined before the year starts', () => {
  assert.equal(proRatedEntitlement(24, '2026-04-01', '2027-03-31', '2020-06-15'), 24);
  assert.equal(proRatedEntitlement(24, '2026-04-01', '2027-03-31', null), 24);
});

test('LV-01-OBS-01: a joiner gets the months left (joining month counted), rounded down to a half day', () => {
  // joined in October: Oct..Mar = 6 of 12 months
  assert.equal(proRatedEntitlement(24, '2026-04-01', '2027-03-31', '2026-10-20'), 12);
  // 4 units (2 days) x 5/12 = 1.67 -> 1 unit (half a day)
  assert.equal(proRatedEntitlement(4, '2026-04-01', '2027-03-31', '2026-11-03'), 1);
  assert.equal(proRatedEntitlement(24, '2026-04-01', '2027-03-31', '2027-05-01'), 0);
});

test('LV-01-OBS-01: only active, tracked staff types that apply to the person', () => {
  const base = { kind: 'STAFF', status: 'ACTIVE', payType: 'PAID', annualEntitlementUnits: 4 };
  assert.equal(typeApplies(base, { employmentType: 'FULL_TIME' }), true);
  assert.equal(typeApplies({ ...base, payType: 'UNPAID' }, {}), false);
  assert.equal(typeApplies({ ...base, annualEntitlementUnits: null }, {}), false);
  assert.equal(typeApplies({ ...base, kind: 'STUDENT' }, {}), false);
  assert.equal(typeApplies({ ...base, applicableEmploymentTypes: ['CONTRACT'] }, { employmentType: 'FULL_TIME' }), false);
  assert.equal(typeApplies({ ...base, applicableRoles: ['TEACHER'] }, { isTeacher: true }), true);
});

test('stored dates (school-zone midnight) read as the right civil day', () => {
  // 01/04/2026 00:00 IST is 31/03/2026 18:30 UTC
  assert.equal(keyOf(new Date('2026-03-31T18:30:00Z')), '2026-04-01');
  assert.equal(keyOf(new Date('2026-04-01T00:00:00Z')), '2026-04-01');
  assert.equal(keyOf('2026-04-01'), '2026-04-01');
});
