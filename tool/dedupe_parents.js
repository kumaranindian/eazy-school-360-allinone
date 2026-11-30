#!/usr/bin/env node
'use strict';
// One-off STU-02 clean-up (tool/parent_dedupe.js): merges parent records that
// share an email in a branch and restores the email of parents whose login
// was orphaned (STU-02-DEF-02).
//
//   node tool/dedupe_parents.js --project <id> [--school <id>]            # DRY RUN: prints the plan
//   node tool/dedupe_parents.js --project <id> [--school <id>] --apply    # writes
//   add --report <file.json> to save the plan / outcome
//
// Nothing is deleted: duplicates become INACTIVE with `mergedInto`, their
// children are linked to the kept record, and each change is in authAudit
// (source SCRIPT). Sets with two logins, or an email now held by someone
// else, are reported and left alone. Safe to re-run. Against a project whose
// id contains "prod", --apply also needs --yes. Needs Application Default
// Credentials (`gcloud auth application-default login`) or
// FIRESTORE_EMULATOR_HOST.
const fs = require('fs');
const path = require('path');
const { load, plan, apply, describe } = require('./parent_dedupe');

function arg(name, fallback) {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 && process.argv[i + 1] && !process.argv[i + 1].startsWith('--') ? process.argv[i + 1] : fallback;
}

async function main() {
  const doApply = process.argv.includes('--apply');
  const project = arg('project', process.env.GCLOUD_PROJECT);
  if (!project) throw new Error('--project is required');
  if (doApply && /prod/.test(project) && !process.argv.includes('--yes')) {
    throw new Error(`refusing to write to ${project} without --yes (run the dry run first)`);
  }
  const only = arg('school', null);
  const reportFile = arg('report', null);
  const admin = (m) => require(path.join(__dirname, '..', 'functions', 'node_modules', 'firebase-admin', 'lib', m));
  admin('app').initializeApp({ projectId: project });
  const { getFirestore, FieldValue } = admin('firestore');
  const db = getFirestore();

  const schools = only ? [only] : (await db.collection('schools').get()).docs.map((d) => d.id);
  const report = { project, mode: doApply ? 'APPLY' : 'DRY_RUN', at: new Date().toISOString(), schools: [] };
  for (const schoolId of schools) {
    const p = plan(await load(db, schoolId));
    const entry = { schoolId, actions: p.actions.map(describe), skipped: p.skipped };
    for (const line of entry.actions) console.log(`${schoolId}: ${doApply ? '' : '(dry run) '}${line}`);
    for (const s of p.skipped) console.error(`${schoolId}: SKIPPED ${s.kind} ${s.parentIds.join(', ')}: ${s.why}`);
    if (doApply && p.actions.length) entry.applied = await apply(db, p, { now: FieldValue.serverTimestamp() });
    report.schools.push(entry);
  }
  const total = report.schools.reduce((n, s) => n + s.actions.length, 0);
  const skipped = report.schools.reduce((n, s) => n + s.skipped.length, 0);
  console.log(`${doApply ? 'applied' : 'dry run'}: ${total} change(s), ${skipped} set(s) left for a person to decide`);
  if (!doApply && total) console.log('Re-run with --apply to write.');
  if (reportFile) fs.writeFileSync(reportFile, JSON.stringify(report, null, 2));
}

main().catch((e) => {
  console.error(e.message || e);
  process.exit(1);
});
