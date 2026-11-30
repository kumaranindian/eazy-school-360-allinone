'use strict';

const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getMessaging } = require('firebase-admin/messaging');
const { setGlobalOptions } = require('firebase-functions/v2');
const { onDocumentCreated, onDocumentUpdated, onDocumentWritten } = require('firebase-functions/v2/firestore');
const { onCall: rawOnCall, HttpsError } = require('firebase-functions/v2/https');
const { getAuth } = require('firebase-admin/auth');
const { FieldValue } = require('firebase-admin/firestore');
const logger = require('firebase-functions/logger');

const { errorCategory } = require('./delivery_log');
const { makeDelivery } = require('./deliver');
const devices = require('./devices');
const notifyEvents = require('./notify_events');
const feeReminders = require('./fee_reminders');
const branding = require('./branding');
const schoolSetup = require('./school_setup');
const admission = require('./admission');
const admissionActivities = require('./admission_activities');
const admissionApplications = require('./admission_applications');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { onObjectFinalized } = require('firebase-functions/v2/storage');
const { defineSecret, defineString } = require('firebase-functions/params');
const { createSchoolAdmin, provisionLogins, changeInitialPassword, resetLoginPassword, ensureAuthUser, enablePortalLinks } = require('./provision');
const access = require('./access');
const { diagnoseAccess } = require('./diagnose');
const teacherAccess = require('./teacher_access');
const parentAccess = require('./parent_access');
const examScope = require('./exam_scope');
const branchAccess = require('./branch_access');
const deviceCleanup = require('./device_cleanup');
const currencyLock = require('./currency_lock');
const { requestOtp, verifyOtp } = require('./otp');
const { createWhatsAppSender } = require('./whatsapp');
const { callOptions } = require('./call_options');
const accountDeletion = require('./account_deletion');
const deletionProcessor = require('./deletion_processor');
const { bucketStorage } = require('./storage_adapter');
const { getStorage } = require('firebase-admin/storage');

initializeApp();
// Must match the Firestore database region (Firestore triggers are regional).
setGlobalOptions({ region: process.env.FUNCTIONS_REGION || 'asia-south1', maxInstances: 10 });

const db = getFirestore();

// Scheduled work: each task registers its body here and runs inside one of the three Cloud Scheduler
// ticks defined at the end of this file (scheduled_jobs.js has the plan, cadences and budget).
const scheduledJobs = require('./scheduled_jobs');
const jobs = {};

// EVERY callable goes through here: its action name, caller, request, response or error and timing are
// written to the central audit trail (call_audit.js). Late-bound (adminCtx is defined further down).
const auditedCall = require('./call_audit').makeAuditedCall({ ctx: () => adminCtx(), log: (m, d) => logger.warn(m, d) });
const onCall = (options, handler) => rawOnCall(options, auditedCall(handler));
const messaging = getMessaging();

// Pushes one notification document. Idempotent and retryable: see deliver.js
// (claims in `pushDeliveries`, device-level de-duplication on re-runs, and the
// `pushRedrive` sweep below for anything that did not finish).
const delivery = makeDelivery({ db, messaging, logger });
const PUSH_TIMEOUT_S = 300;

const deliverEvent = (kind) => (event) => {
  const snap = event.data;
  if (!snap) return;
  const { schoolId, branchId } = event.params;
  return delivery.runDelivery({
    eventId: event.id,
    schoolId,
    branchId,
    ref: snap.ref,
    id: snap.id,
    data: snap.data(),
    kind,
  });
};

// Announcements, homework, results, holidays: audience-addressed notices.
exports.pushBroadcastNotice = onDocumentCreated(
  { document: 'schools/{schoolId}/branches/{branchId}/broadcastNotices/{noticeId}', timeoutSeconds: PUSH_TIMEOUT_S },
  deliverEvent('broadcastNotices'),
);

// Leave decisions, messages, payments, attendance, fee reminders: per-user.
exports.pushNotification = onDocumentCreated(
  { document: 'schools/{schoolId}/branches/{branchId}/notifications/{notificationId}', timeoutSeconds: PUSH_TIMEOUT_S },
  deliverEvent('notifications'),
);

// Finishes deliveries that failed, were cut short or were abandoned by a
// crashed invocation. Frequent and cheap when there is nothing to do.
// Runs in the `frequent` tick (every 5 minutes).
jobs.pushRedrive = async () => {
  try {
    const r = await delivery.redrive();
    if (r.due > 0) logger.info('push redrive', r);
  } catch (e) {
    logger.error('push redrive failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

// ---- Device registration (push tokens) -------------------------------------
// Clients cannot write device documents (firestore.rules); they register here
// and the server records the token under the CALLER's account and school.

exports.registerDevice = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await devices.registerDevice({ db, now: () => new Date() }, a.uid, request.data);
  if (out.error) fail(out);
  return out.result;
});

exports.unregisterDevice = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await devices.unregisterDevice({ db }, a.uid, request.data);
  if (out.error) fail(out);
  return out.result;
});

// ---- Business events that notify people -----------------------------------

const events = () => ({ db, now: () => new Date() });
const swallow = (what) => (e) => logger.error(`${what} failed`, { category: errorCategory(e) });

exports.notifyPaymentRecorded = onDocumentCreated(
  'schools/{schoolId}/branches/{branchId}/payments/{paymentId}',
  (event) =>
    notifyEvents
      .onPaymentRecorded(events(), event.params, event.data && event.data.data())
      .catch(swallow('payment notice')),
);

exports.notifyRegisterFinalized = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/attendanceSessions/{sessionId}',
  (event) =>
    notifyEvents
      .onRegisterFinalized(
        events(),
        event.params,
        event.data.before.exists ? event.data.before.data() : undefined,
        event.data.after.exists ? event.data.after.data() : undefined,
      )
      .catch(swallow('attendance notice')),
);

exports.notifyHolidayWritten = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/holidays/{holidayId}',
  (event) =>
    notifyEvents
      .onHolidayWritten(
        events(),
        event.params,
        event.data.before.exists ? event.data.before.data() : undefined,
        event.data.after.exists ? event.data.after.data() : undefined,
      )
      .catch(swallow('holiday notice')),
);

// Hourly; each school is handled at ITS OWN delivery time in ITS OWN time zone
// (Regional settings), following its Fee reminder settings (days before / on /
// after the due date; defaults 3 and 0 before, 1, 7 and 15 after). Idempotent,
// so a re-run (or the next hour's retry) sends nothing new. Runs in the `hourly` tick.
jobs.feeDueReminders = async () => {
  try {
    const r = await notifyEvents.runFeeDueReminders({ ...events(), log: (event, f) => logger.info(event, f) });
    if (r.failed || r.truncated) logger.warn('fee due reminders finished with problems', r);
    else logger.info('fee due reminders', r);
  } catch (e) {
    logger.error('fee due reminders failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

// FEE-01-OBS-01: late fees (fees_ops.js) on overdue invoices, once a day, each
// school on its own calendar day. Idempotent (a late-fee line only grows).
jobs.applyLateFees = async () => {
  try {
    const r = await require('./fees_ops').applyLateFees({
      db,
      now: FieldValue.serverTimestamp(),
      todayKeyFor: async (schoolId) => {
        const s = (await db.collection('schools').doc(schoolId).get()).data() || {};
        return require('./fee_reminders').civilToday(new Date(), s.timezone || 'Asia/Kolkata');
      },
    });
    logger.info('late fees', r);
  } catch (e) {
    logger.error('late fees failed', { category: errorCategory(e) });
    throw e;
  }
};

// Fee operations with server rules (fees_ops.js, FEE-01): concession on an
// existing fee, cancel / re-activate a fee, cheque cleared / bounced.
const feesOps = require('./fees_ops');
const feesCall = (name) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    const out = await feesOps[name](adminCtx(), a.uid, a.token, request.data);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid, school: request.data && request.data.schoolId });
    return out.result;
  });
exports.setFeeConcession = feesCall('setFeeConcession');
exports.setFeeAssignmentStatus = feesCall('setFeeAssignmentStatus');
exports.setChequeStatus = feesCall('setChequeStatus');

// LV-01-OBS-01: leave balances from policy (leave_ops.js); by an admin for one
// branch and year, and daily for every active year (new joiners, a new year).
const leaveOps = require('./leave_ops');
exports.initialiseLeaveBalances = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await leaveOps.initialiseLeaveBalances(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('initialiseLeaveBalances', { by: a.uid, school: request.data && request.data.schoolId, created: out.result.created });
  return out.result;
});
jobs.initialiseLeaveBalances = async () => {
  try {
    const r = await leaveOps.initialiseAllLeaveBalances({ db, now: FieldValue.serverTimestamp() });
    logger.info('leave balances initialised', r);
  } catch (e) {
    logger.error('leave balance init failed', { category: errorCategory(e) });
    throw e;
  }
};

// Creates sign-in accounts for existing staff / parent records and links them.
// Callable by school/branch admins only (checked server-side).
exports.provisionLogins = onCall(callOptions(), async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Sign in first.');
  const out = await provisionLogins(
    { db, auth: getAuth(), now: FieldValue.serverTimestamp() },
    request.auth.uid,
    request.data,
    request.auth.token,
  );
  if (out.error === 'PERMISSION_DENIED') throw new HttpsError('permission-denied', 'Not allowed.');
  if (out.error) throw new HttpsError('invalid-argument', 'Invalid request.');
  logger.info('provisionLogins', {
    by: request.auth.uid,
    kind: request.data.kind,
    created: out.results.filter((r) => r.outcome === 'CREATED').length,
    total: out.results.length,
    // Per-record outcomes only (ids and flags, never emails or passwords) so a
    // parent who "has a login but cannot sign in" can be traced.
    outcomes: out.results.map((r) => ({
      id: r.id,
      outcome: r.outcome,
      newAccount: r.newAccount === true,
      mapped: r.mapped === true,
      passwordSet: r.passwordSet === true,
    })),
  });
  return out;
});

// Adds another school admin to the caller's own school. Only an existing
// school admin may call it; the Firestore rules forbid this to clients.
exports.createSchoolAdmin = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await createSchoolAdmin({ db, auth: getAuth(), now: FieldValue.serverTimestamp() }, a.uid, request.data, a.token);
  if (out.error) fail(out);
  // Ids and the chosen option only: never the email, name or password.
  logger.info('createSchoolAdmin', { by: a.uid, target: out.uid, passwordSet: out.passwordSet === true });
  return out;
});

/**
 * Checks a password by signing in with it through the Identity Toolkit REST
 * API (WEB_API_KEY in functions/.env, the app's web API key). True / false,
 * 'RATE_LIMITED', or null when it cannot be checked (no key configured).
 */
async function verifyPasswordWithAuth(email, password) {
  const key = process.env.WEB_API_KEY;
  if (!key) {
    logger.warn('changeInitialPassword: WEB_API_KEY not set; the temporary password is not verified');
    return null;
  }
  const r = await fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=${encodeURIComponent(key)}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password, returnSecureToken: false }),
  });
  if (r.ok) return true;
  const body = await r.json().catch(() => ({}));
  const msg = String((body.error && body.error.message) || '');
  if (msg.startsWith('TOO_MANY_ATTEMPTS')) return 'RATE_LIMITED';
  if (/INVALID_PASSWORD|INVALID_LOGIN_CREDENTIALS|EMAIL_NOT_FOUND/.test(msg)) return false;
  logger.warn('changeInitialPassword: password check failed', { status: r.status, msg });
  return null;
}

// First sign-in after an admin-set / derived password: the person replaces it.
// Allowed only while their profile is flagged; nothing about the password is logged.
exports.changeInitialPassword = onCall(callOptions(), async (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Sign in first.');
  const out = await changeInitialPassword(
    { db, auth: getAuth(), now: FieldValue.serverTimestamp(), verifyPassword: verifyPasswordWithAuth },
    request.auth.uid,
    request.data,
  );
  const PASSWORD_ERRORS = {
    NOT_REQUIRED: ['failed-precondition', 'Your password does not need to be changed.'],
    SAME_AS_TEMPORARY: ['invalid-argument', 'Choose a password different from the temporary one.'],
    WRONG_CURRENT: ['invalid-argument', 'The temporary password is not correct.'],
    CURRENT_REQUIRED: ['invalid-argument', 'Enter the temporary password.'],
    RATE_LIMITED: ['resource-exhausted', 'Too many attempts, try again later.'],
    INVALID_ARGUMENT: ['invalid-argument', 'Use at least 8 characters with a letter and a number.'],
  };
  if (out.error) {
    const [code, cause] = PASSWORD_ERRORS[out.error] || ['invalid-argument', 'Invalid request.'];
    const key = out.error === 'WRONG_CURRENT' || out.error === 'CURRENT_REQUIRED' ? 'currentPassword' : 'newPassword';
    throw new HttpsError(code, out.error, { reason: out.error, cause, keys: [key] });
  }
  logger.info('changeInitialPassword', { by: request.auth.uid });
  return { ok: true };
});

// Admin sets a new password for an existing staff / parent login (same
// options as when creating logins). Nothing about the password is logged.
exports.resetLoginPassword = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await resetLoginPassword({ db, auth: getAuth(), now: FieldValue.serverTimestamp() }, a.uid, request.data, a.token);
  if (out.error) fail(out);
  logger.info('resetLoginPassword', {
    by: a.uid,
    kind: request.data.kind,
    count: Array.isArray(request.data.ids) ? request.data.ids.length : 1,
  });
  return out.result;
});

// ---- Authentication & login access management -----------------------------
//
// Meta WhatsApp Cloud API settings. The token and the OTP pepper live in
// Secret Manager (firebase functions:secrets:set); the rest is plain config.
// None of these ever reaches the client. See
// docs/authentication-access-management.md for the manual setup.
const META_WA_ACCESS_TOKEN = defineSecret('META_WA_ACCESS_TOKEN');
const OTP_PEPPER = defineSecret('OTP_PEPPER');
const META_WA_PHONE_NUMBER_ID = defineString('META_WA_PHONE_NUMBER_ID', { default: '' });
const META_WA_TEMPLATE_NAME = defineString('META_WA_TEMPLATE_NAME', { default: '' });
const META_WA_TEMPLATE_LANG = defineString('META_WA_TEMPLATE_LANG', { default: 'en' });
const META_WA_API_VERSION = defineString('META_WA_API_VERSION', { default: 'v21.0' });
const META_WA_TEMPLATE_BUTTON = defineString('META_WA_TEMPLATE_BUTTON', { default: 'true' });

const whatsAppConfig = () => ({
  accessToken: META_WA_ACCESS_TOKEN.value(),
  phoneNumberId: META_WA_PHONE_NUMBER_ID.value(),
  templateName: META_WA_TEMPLATE_NAME.value(),
  languageCode: META_WA_TEMPLATE_LANG.value(),
  apiVersion: META_WA_API_VERSION.value(),
  templateHasButton: META_WA_TEMPLATE_BUTTON.value() !== 'false',
});
const phoneOtpConfigured = () => createWhatsAppSender(whatsAppConfig()).configured && !!OTP_PEPPER.value();

const STATUS = {
  PERMISSION_DENIED: 'permission-denied',
  INVALID_ARGUMENT: 'invalid-argument',
  NOT_FOUND: 'not-found',
  ABORTED: 'aborted',
  EMAIL_IN_USE: 'already-exists',
  ALREADY_EXISTS: 'already-exists',
  UNAUTHENTICATED: 'unauthenticated',
  RATE_LIMITED: 'resource-exhausted',
  RESOURCE_EXHAUSTED: 'resource-exhausted',
  RESEND_COOLDOWN: 'resource-exhausted',
  DELIVERY_FAILED: 'unavailable',
  OTP_UNAVAILABLE: 'failed-precondition',
  VERIFICATION_FAILED: 'permission-denied',
  MFA_REQUIRED: 'permission-denied',
  FAILED_PRECONDITION: 'failed-precondition',
};
// Turns a core { error, ... } into an HttpsError whose details.reason the app
// maps to a message. No identifiers or secrets are included.
function fail(out) {
  throw new HttpsError(STATUS[out.error] || 'failed-precondition', out.error, {
    reason: out.error,
    ...(out.retryAfterSec ? { retryAfterSec: out.retryAfterSec } : {}),
    ...(out.reason ? { cause: out.reason } : {}),
    ...(out.keys ? { keys: out.keys } : {}),
    ...(out.attemptsLeft !== undefined ? { attemptsLeft: out.attemptsLeft } : {}),
  });
}
const signedIn = (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Sign in first.');
  return request.auth;
};
const adminCtx = () => ({
  db,
  auth: getAuth(),
  now: FieldValue.serverTimestamp(),
  nowDate: () => new Date(),
  deleteField: FieldValue.delete(),
  ensureAuthUser,
  enablePortalLinks,
  configured: { phoneOtp: phoneOtpConfigured() },
});

const schoolNotifications = require('./school_notifications');
const subscriptions = require('./subscriptions');
const subscriptionEnforcement = require('./subscription_enforcement');
const features = require('./features');
const featureGuard = require('./feature_guard');

const audit = require('./audit');

// Audit writes from triggers are idempotent, so a failure is retried; an event that can never be valid is
// logged and dropped (retrying it would loop forever).
const auditFromTrigger = async (build) => {
  let input;
  try {
    input = build();
    if (!input) return;
    await audit.record(adminCtx(), input);
  } catch (e) {
    if (e && e.code === 'invalid-audit-event') {
      logger.warn('audit event dropped', { error: String(e.message).slice(0, 200) });
      return;
    }
    throw e;
  }
};

// Every write to a client-written module: (1) a create in a module the school switched off is recorded as
// FEATURE_ACCESS_DENIED (not reverted: see feature_guard.js), (2) the change is recorded in the central
// audit trail with the actor the rules guarantee (createdBy/updatedBy) and only allow-listed values.
const WATCHED = [...new Set([...Object.keys(featureGuard.MODULE_COLLECTIONS), ...Object.keys(audit.MODULES)])];
for (const collection of WATCHED) {
  exports[`moduleWatch_${collection}`] = onDocumentWritten(
    { document: `schools/{schoolId}/branches/{branchId}/${collection}/{docId}`, timeoutSeconds: 60, retry: true },
    async (event) => {
      const { schoolId, branchId, docId } = event.params;
      const before = event.data && event.data.before.exists ? event.data.before.data() : null;
      const after = event.data && event.data.after.exists ? event.data.after.data() : null;
      if (!before && after && featureGuard.MODULE_COLLECTIONS[collection]) {
        const r = await featureGuard.checkCreate(adminCtx(), { schoolId, branchId, collection, docId, data: after });
        if (r.flagged) logger.warn('write to a disabled module', { school: schoolId, collection, feature: r.feature });
      }
      await auditFromTrigger(() => audit.fromModuleWrite({ eventId: event.id, schoolId, branchId, collection, docId, before, after }));
    },
  );
}

// The platform audit log and the sign-in trail feed the same central trail.
exports.auditMirrorPlatform = onDocumentCreated({ document: 'platformAuditLog/{id}', timeoutSeconds: 60, retry: true }, (event) =>
  auditFromTrigger(() => audit.fromPlatformAudit(event.params.id, event.data && event.data.data())),
);
exports.auditMirrorAuth = onDocumentCreated({ document: 'schools/{schoolId}/authAudit/{id}', timeoutSeconds: 60, retry: true }, (event) =>
  auditFromTrigger(() => audit.fromAuthAudit(event.params.schoolId, event.params.id, event.data && event.data.data())),
);

// Daily: months older than the retention window are exported to Cloud Storage. Nothing is deleted unless
// AUDIT_RETENTION_DELETE=true (default: keep everything online). Runs last in the `daily` tick.
jobs.auditRetention = async () => {
  try {
    const r = await audit.runAuditRetention(adminCtx(), bucketStorage(getStorage().bucket()), {
      retentionDays: Number(process.env.AUDIT_RETENTION_DAYS) || 400,
      deleteAfterArchive: process.env.AUDIT_RETENTION_DELETE === 'true',
      log: (e, f) => logger.warn(e, f),
    });
    logger.info('audit retention', r);
  } catch (e) {
    logger.error('audit retention failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

exports.getLoginAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await access.getLoginAccess(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  return out.result;
});

// Read-only: names the missing prerequisite behind a user's permission-denied.
exports.diagnoseAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await diagnoseAccess({ db }, a.uid, a.token, request.data);
  if (out.error) fail(out);
  return out.result;
});

// STU-02-DEF-02: "Change sign-in email" (Auth, profile, record, reservation, audit).
exports.changeSignInEmail = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await require('./sign_in_email').changeSignInEmail(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('changeSignInEmail', { by: a.uid, kind: request.data && request.data.kind });
  return out.result;
});

exports.setLoginAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await access.setLoginAccess(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('setLoginAccess', { by: a.uid, kind: request.data.kind, enabled: out.result.enabled });
  return out.result;
});

// Saves a school's fee reminder policy (school admin only; validated here, the
// rules deny client writes to the document).
exports.updateFeeReminderSettings = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await feeReminders.updateFeeReminderSettings(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('updateFeeReminderSettings', { by: a.uid });
  return out.result;
});

// Tenant-wide branding. School admins save their own school's theme (platform
// admins any school's); platform admins also manage the default and presets.
// The rules deny client writes to both documents.
exports.updateSchoolBranding = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await branding.updateSchoolBranding(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('updateSchoolBranding', { by: a.uid, version: out.result.version });
  return out.result;
});

// School Setup writes with server-side rules (school_setup.js): profile and
// branch contact checks, the last active branch, overlapping and current
// years, holidays inside the year, classes with students. The rules deny the
// matching client writes; details.cause carries the user-facing message.
const schoolSetupCall = (name) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    const out = await schoolSetup[name](adminCtx(), a.uid, a.token, request.data);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid, school: request.data && request.data.schoolId });
    return out.result;
  });
exports.saveSchoolProfile = schoolSetupCall('saveSchoolProfile');
exports.saveBranch = schoolSetupCall('saveBranch');
exports.setBranchStatus = schoolSetupCall('setBranchStatus');
exports.createSchoolYear = schoolSetupCall('createSchoolYear');
exports.setSchoolYearArchived = schoolSetupCall('setSchoolYearArchived');
exports.updateAcademicYear = schoolSetupCall('updateAcademicYear');
exports.saveHoliday = schoolSetupCall('saveHoliday');
exports.setClassStatus = schoolSetupCall('setClassStatus');

// Student status (Left / Withdrawn / Passed out, Re-admit) and in-branch moves
// (STU-01-DEF-06 / DEF-05; functions/student_lifecycle.js). The rules deny the
// client writes of a student's status and placement.
const studentLifecycle = require('./student_lifecycle');
const studentCall = (name) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    const out = await studentLifecycle[name](adminCtx(), a.uid, a.token, request.data);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid, school: request.data && request.data.schoolId });
    return out.result;
  });
exports.changeStudentStatus = studentCall('changeStudentStatus');
exports.transferStudentPlacement = studentCall('transferStudentPlacement');

// Admission enquiries (docs/admission-management/). Every write is a callable:
// the rules give clients read access only, so numbering, duplicate flagging,
// the status state machine and branch scoping cannot be bypassed from a client.
const admissionCall = (name, fn, pick) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    // The platform can switch the admission module off for a school.
    const sid = request.data && request.data.schoolId;
    if (typeof sid === 'string' && sid && !(await require('./school_lifecycle').featureEnabled(db, sid, 'admission'))) {
      throw new HttpsError('failed-precondition', 'FEATURE_DISABLED', { reason: 'FEATURE_DISABLED' });
    }
    const out = await fn({ ...adminCtx(), wall: () => new Date(), storage: bucketStorage(getStorage().bucket()) }, a.uid, a.token, request.data);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid, ...(pick ? pick(request.data, out.result) : {}) });
    return out.result;
  });
exports.saveAdmissionSettings = admissionCall('saveAdmissionSettings', admission.saveAdmissionSettings);
exports.createAdmissionEnquiry = admissionCall('createAdmissionEnquiry', admission.createEnquiry, (d, r) => ({ enquiry: r.id }));
exports.updateAdmissionEnquiry = admissionCall('updateAdmissionEnquiry', admission.updateEnquiry, (d) => ({ enquiry: d.enquiryId }));
exports.assignAdmissionEnquiry = admissionCall('assignAdmissionEnquiry', admission.assignEnquiry, (d) => ({ enquiry: d.enquiryId }));
exports.scheduleAdmissionActivity = admissionCall('scheduleAdmissionActivity', admissionActivities.scheduleActivity, (d, r) => ({ enquiry: d.enquiryId, activity: r.id }));
exports.createAdmissionApplication = admissionCall('createAdmissionApplication', admissionApplications.createApplication, (d, r) => ({ enquiry: d.enquiryId }));
exports.updateAdmissionApplication = admissionCall('updateAdmissionApplication', admissionApplications.updateApplication, (d) => ({ enquiry: d.enquiryId }));
exports.submitAdmissionApplication = admissionCall('submitAdmissionApplication', admissionApplications.submitApplication, (d) => ({ enquiry: d.enquiryId }));
exports.reviewAdmissionApplication = admissionCall('reviewAdmissionApplication', admissionApplications.reviewApplication, (d) => ({ enquiry: d.enquiryId, action: d.action }));
exports.decideAdmissionApplication = admissionCall('decideAdmissionApplication', admissionApplications.decideApplication, (d, r) => ({ enquiry: d.enquiryId, status: r.status }));
exports.requestAdmissionDocumentUpload = admissionCall('requestAdmissionDocumentUpload', admissionApplications.requestDocumentUpload, (d, r) => ({ enquiry: d.enquiryId, document: r.id }));
exports.confirmAdmissionDocumentUpload = admissionCall('confirmAdmissionDocumentUpload', admissionApplications.confirmDocumentUpload, (d) => ({ enquiry: d.enquiryId, document: d.documentId }));
exports.verifyAdmissionDocument = admissionCall('verifyAdmissionDocument', admissionApplications.verifyDocument, (d) => ({ enquiry: d.enquiryId, document: d.documentId, decision: d.decision }));
// ADM-01-OBS-02: an original checked at the desk (no file).
exports.recordAdmissionDocumentInPerson = admissionCall('recordAdmissionDocumentInPerson', admissionApplications.recordDocumentInPerson, (d) => ({ enquiry: d.enquiryId, type: d.documentType }));
exports.removeAdmissionDocument = admissionCall('removeAdmissionDocument', admissionApplications.removeDocument, (d) => ({ enquiry: d.enquiryId, document: d.documentId }));

// HW-01-OBS-01: every homework / announcement attachment is checked once it
// lands: contents that do not match the type are deleted, the rest marked
// PASSED (storage.rules keep a PENDING file from parents and teachers).
const uploadCheck = require('./upload_check');
// The default bucket (dev: eazy-school-360-dev.firebasestorage.app, in the
// functions' region). The CLI sets FIREBASE_CONFIG when it reads this code.
const uploadBucket = (() => {
  try {
    const c = JSON.parse(process.env.FIREBASE_CONFIG || '{}');
    if (c.storageBucket) return c.storageBucket;
  } catch (_) { /* fall through */ }
  return `${process.env.GCLOUD_PROJECT || 'demo-eazy-school-360'}.firebasestorage.app`;
})();
exports.checkUploadedFile = onObjectFinalized({ bucket: uploadBucket, memory: '256MiB', timeoutSeconds: 60, retry: true }, async (event) => {
  const name = event.data.name;
  if (!uploadCheck.kindOf(name)) return;
  try {
    const r = await uploadCheck.checkUploadedObject({
      bucket: getStorage().bucket(event.data.bucket),
      name,
      log: (msg, f) => logger.warn(msg, f),
    });
    logger.info('upload check', { kind: uploadCheck.kindOf(name), ...r });
  } catch (e) {
    // A file deleted meanwhile is fine; anything else is retried.
    if (e && (e.code === 404 || e.code === '404')) return;
    logger.error('upload check failed', { category: errorCategory(e) });
    throw e;
  }
});

// Uploads that were requested but never confirmed are cleaned up daily (`daily` tick).
jobs.admissionDocumentCleanup = async () => {
  try {
    const r = await admissionApplications.cleanupAbandonedUploads({ db, storage: bucketStorage(getStorage().bucket()), now: () => new Date(), log: (event, f) => logger.info(event, f) });
    logger.info('admission document cleanup', r);
  } catch (e) {
    logger.error('admission document cleanup failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

exports.scheduleAdmissionVisit = admissionCall('scheduleAdmissionVisit', admissionActivities.scheduleVisit, (d, r) => ({ enquiry: d.enquiryId, visit: r.id }));
exports.rescheduleAdmissionActivity = admissionCall('rescheduleAdmissionActivity', admissionActivities.rescheduleActivity, (d) => ({ enquiry: d.enquiryId, activity: d.activityId }));
exports.reassignAdmissionActivity = admissionCall('reassignAdmissionActivity', admissionActivities.reassignActivity, (d) => ({ enquiry: d.enquiryId, activity: d.activityId }));
exports.completeAdmissionActivity = admissionCall('completeAdmissionActivity', admissionActivities.completeActivity, (d) => ({ enquiry: d.enquiryId, activity: d.activityId }));
exports.cancelAdmissionActivity = admissionCall('cancelAdmissionActivity', admissionActivities.cancelActivity, (d) => ({ enquiry: d.enquiryId, activity: d.activityId }));

// Follow-up reminders: hourly, at each school's own local reminder time.
// Idempotent (derived ids + create()), so a retry or re-run sends nothing new. Runs in the `hourly` tick.
jobs.admissionFollowUpReminders = async () => {
  try {
    const r = await admissionActivities.runFollowUpReminders({ ...events(), log: (event, f) => logger.info(event, f) });
    if (r.failed) logger.warn('admission follow-up reminders finished with problems', r);
    else logger.info('admission follow-up reminders', r);
  } catch (e) {
    logger.error('admission follow-up reminders failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

const admissionFees = require('./admission_fees');
exports.setAdmissionFee = admissionCall('setAdmissionFee', admissionFees.setAdmissionFee, (d) => ({ enquiry: d.enquiryId, category: d.category }));
exports.cancelAdmissionFee = admissionCall('cancelAdmissionFee', admissionFees.cancelAdmissionFee, (d) => ({ enquiry: d.enquiryId, category: d.category }));
exports.waiveAdmissionFee = admissionCall('waiveAdmissionFee', admissionFees.waiveAdmissionFee, (d) => ({ enquiry: d.enquiryId, category: d.category }));
exports.recordAdmissionFeePayment = admissionCall('recordAdmissionFeePayment', admissionFees.recordAdmissionFeePayment, (d, r) => ({ enquiry: d.enquiryId, category: d.category, receipt: r.receiptNumber }));
exports.refundAdmissionFee = admissionCall('refundAdmissionFee', admissionFees.refundAdmissionFee, (d) => ({ enquiry: d.enquiryId, category: d.category }));
const admissionConversion = require('./admission_conversion');
exports.convertAdmissionToStudent = admissionCall('convertAdmissionToStudent', admissionConversion.convertToStudent, (d, r) => ({ enquiry: d.enquiryId, student: r.studentId }));

// The public enquiry page: callable by anyone, so it never reads the caller's
// identity; school and branch come from the registered page address only.
const admissionPublic = require('./admission_public');
const publicCall = (name, fn) =>
  onCall(callOptions(), async (request) => {
    const raw = request.rawRequest || {};
    const out = await fn(
      { ...adminCtx(), wall: () => new Date(), clientIp: raw.ip || null, turnstileSecret: process.env.TURNSTILE_SECRET_KEY || null },
      null,
      null,
      request.data,
    );
    if (out.error) fail(out);
    logger.info(name, { slug: request.data && request.data.slug });
    return out.result;
  });
exports.getAdmissionPortal = publicCall('getAdmissionPortal', admissionPublic.getPublicPortal);
exports.submitPublicAdmissionEnquiry = publicCall('submitPublicAdmissionEnquiry', admissionPublic.submitPublicEnquiry);

// Admission notifications (admission_notify.js). One status-history entry or one assignee
// change makes at most one notice per person; ids are derived and created with create(), so
// `retry: true` is safe: a failed run is repeated and only the missing notices are written.
const admissionNotify = require('./admission_notify');
const notifyCtx = () => ({ db, now: () => new Date() });
exports.notifyAdmissionStatus = onDocumentCreated(
  { document: 'schools/{schoolId}/branches/{branchId}/admissionStatusHistory/{entryId}', retry: true },
  async (event) => {
    try {
      await admissionNotify.onStatusHistory(notifyCtx(), event.params, event.data && event.data.data());
    } catch (e) {
      logger.error('admission status notice failed', { category: errorCategory(e) });
      throw e;
    }
  },
);
exports.notifyAdmissionAssignment = onDocumentUpdated(
  { document: 'schools/{schoolId}/branches/{branchId}/admissionEnquiries/{enquiryId}', retry: true },
  async (event) => {
    try {
      await admissionNotify.onEnquiryUpdated(
        notifyCtx(),
        event.params,
        event.data.before.exists ? event.data.before.data() : undefined,
        event.data.after.exists ? event.data.after.data() : undefined,
      );
    } catch (e) {
      logger.error('admission assignment notice failed', { category: errorCategory(e) });
      throw e;
    }
  },
);
exports.getAdmissionReport = admissionCall('getAdmissionReport', require('./admission_reports').getAdmissionReport, (d) => ({ scope: d.branchId ? 'branch' : 'school' }));
exports.changeAdmissionEnquiryStatus = admissionCall('changeAdmissionEnquiryStatus', admission.changeEnquiryStatus, (d, r) => ({ enquiry: d.enquiryId, status: r.status }));

// Expense management (docs/expense-management/). Every call checks the caller's role, branch scope and the
// school's module switch inside expenses.js (one capability table), so these only authenticate and report.
const expenses = require('./expenses');
const expenseCall = (name, fn) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    const out = await fn(adminCtx(), a.uid, a.token, request.data);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid });
    return out.result === undefined ? out : out.result;
  });
exports.getExpenseSettings = expenseCall('getExpenseSettings', expenses.getExpenseSettings);
exports.saveExpenseSettings = expenseCall('saveExpenseSettings', expenses.saveExpenseSettings);
exports.listExpenseCategories = expenseCall('listExpenseCategories', expenses.listExpenseCategories);
exports.saveExpenseCategory = expenseCall('saveExpenseCategory', expenses.saveExpenseCategory);
exports.createExpense = expenseCall('createExpense', expenses.createExpense);
exports.updateExpense = expenseCall('updateExpense', expenses.updateExpense);
exports.getExpense = expenseCall('getExpense', expenses.getExpense);
exports.listExpenses = expenseCall('listExpenses', expenses.listExpenses);
const expenseWorkflow = require('./expense_workflow');
exports.submitExpense = expenseCall('submitExpense', expenseWorkflow.submitExpense);
exports.decideExpense = expenseCall('decideExpense', expenseWorkflow.decideExpense);
exports.payExpense = expenseCall('payExpense', expenseWorkflow.payExpense);
exports.cancelExpense = expenseCall('cancelExpense', expenseWorkflow.cancelExpense);
exports.reopenExpense = expenseCall('reopenExpense', expenseWorkflow.reopenExpense);
exports.getExpenseHistory = expenseCall('getExpenseHistory', expenseWorkflow.getExpenseHistory);
const expenseReports = require('./expense_reports');
exports.getExpenseReport = expenseCall('getExpenseReport', expenseReports.getExpenseReport);
exports.exportExpenses = expenseCall('exportExpenses', expenseReports.exportExpenses);
// Staff payroll (docs/expense-management/ section 6). Salary data: only the callable's own role checks decide, and nothing about a salary is written to the logs (only who called).
const payroll = require('./payroll');
const payrollCall = (name, fn) => expenseCall(name, fn);
exports.listPayComponents = payrollCall('listPayComponents', payroll.listPayComponents);
exports.savePayComponent = payrollCall('savePayComponent', payroll.savePayComponent);
exports.getSalaryStructure = payrollCall('getSalaryStructure', payroll.getSalaryStructure);
exports.saveSalaryStructure = payrollCall('saveSalaryStructure', payroll.saveSalaryStructure);
exports.listSalaryStructures = payrollCall('listSalaryStructures', payroll.listSalaryStructures);
const payrollPreview = require('./payroll_preview');
exports.getPayrollSettings = payrollCall('getPayrollSettings', payrollPreview.getPayrollSettings);
exports.savePayrollSettings = payrollCall('savePayrollSettings', payrollPreview.savePayrollSettings);
exports.previewPayroll = payrollCall('previewPayroll', payrollPreview.previewPayroll);
const payrollRuns = require('./payroll_runs');
exports.createPayrollRun = payrollCall('createPayrollRun', payrollRuns.createPayrollRun);
exports.calculatePayrollRun = payrollCall('calculatePayrollRun', payrollRuns.calculatePayrollRun);
exports.adjustPayslip = payrollCall('adjustPayslip', payrollRuns.adjustPayslip);
exports.removePayslipAdjustment = payrollCall('removePayslipAdjustment', payrollRuns.removePayslipAdjustment);
exports.approvePayrollRun = payrollCall('approvePayrollRun', payrollRuns.approvePayrollRun);
exports.payPayrollRun = payrollCall('payPayrollRun', payrollRuns.payPayrollRun);
exports.cancelPayrollRun = payrollCall('cancelPayrollRun', payrollRuns.cancelPayrollRun);
exports.listPayrollRuns = payrollCall('listPayrollRuns', payrollRuns.listPayrollRuns);
exports.getPayrollRun = payrollCall('getPayrollRun', payrollRuns.getPayrollRun);
exports.getPayslip = payrollCall('getPayslip', payrollRuns.getPayslip);
exports.getPayrollRunHistory = payrollCall('getPayrollRunHistory', payrollRuns.getPayrollRunHistory);
const payrollPayslips = require('./payroll_payslips');
exports.listMyPayslips = payrollCall('listMyPayslips', payrollPayslips.listMyPayslips);
exports.getMyPayslip = payrollCall('getMyPayslip', payrollPayslips.getMyPayslip);
const payrollRegister = require('./payroll_register');
exports.getPayrollRegister = payrollCall('getPayrollRegister', payrollRegister.getPayrollRegister);
exports.exportPayrollRegister = payrollCall('exportPayrollRegister', payrollRegister.exportPayrollRegister);
const expenseReceipts = require('./expense_receipts');
const receiptCall = (name, fn) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    const out = await fn({ ...adminCtx(), wall: () => new Date(), storage: bucketStorage(getStorage().bucket()) }, a.uid, a.token, request.data);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid });
    return out.result;
  });
exports.requestExpenseReceiptUpload = receiptCall('requestExpenseReceiptUpload', expenseReceipts.requestUpload);
exports.confirmExpenseReceiptUpload = receiptCall('confirmExpenseReceiptUpload', expenseReceipts.confirmUpload);
exports.removeExpenseReceipt = receiptCall('removeExpenseReceipt', expenseReceipts.removeReceipt);
exports.listExpenseReceipts = receiptCall('listExpenseReceipts', expenseReceipts.listReceipts);
// Receipt uploads that were requested but never confirmed are cleaned up daily (`daily` tick).
jobs.expenseReceiptCleanup = async () => {
  try {
    const r = await expenseReceipts.cleanupAbandonedUploads({ db, storage: bucketStorage(getStorage().bucket()), now: () => new Date(), log: (event, f) => logger.info(event, f) });
    logger.info('expense receipt cleanup', r);
  } catch (e) {
    logger.error('expense receipt cleanup failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

exports.updatePlatformBranding = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await branding.updatePlatformBranding(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('updatePlatformBranding', { by: a.uid, version: out.result.version });
  return out.result;
});

// ---- Platform administrators (Avail404) ------------------------------------
// Owner-only, second factor required, every change audited. The new person's
// password is never known to anyone: the app sends them a reset email.
const platformAdmin = require('./platform_admin');
const supportAccess = require('./support_access');
const platformCall = (name, fn, logOf, options = {}) =>
  onCall(callOptions(options), async (request) => {
    const a = signedIn(request);
    const out = await fn(adminCtx(), a.uid, a.token, request.data, process.env);
    if (out.error) fail(out);
    logger.info(name, { by: a.uid, ...(logOf ? logOf(out) : {}) });
    return out;
  });
exports.createPlatformAdmin = platformCall('createPlatformAdmin', platformAdmin.createPlatformAdmin, (o) => ({ target: o.uid, platformRole: o.platformRole }));
exports.listPlatformAdmins = platformCall('listPlatformAdmins', platformAdmin.listPlatformAdmins);
exports.setPlatformRole = platformCall('setPlatformRole', platformAdmin.setPlatformRole, (o) => ({ platformRole: o.platformRole }));
exports.setPlatformAdminStatus = platformCall('setPlatformAdminStatus', platformAdmin.setPlatformAdminStatus, (o) => ({ status: o.status }));

// Reading the trail is limited to platform owners and compliance (every use is itself audited).
exports.queryAuditEvents = platformCall('queryAuditEvents', audit.queryAuditEvents);
exports.exportAuditEvents = platformCall('exportAuditEvents', audit.exportAuditEvents, (o) => ({ rows: o.rows }));
exports.getAuditSummary = platformCall('getAuditSummary', audit.getAuditSummary);
exports.getAuditEvent = platformCall('getAuditEvent', audit.getAuditEvent);
// What only the app can see (sign-out, expired session, a screen refused). Untrusted, allow-listed, rate limited.
exports.reportClientEvent = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await audit.reportClientEvent(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  return out;
});

// ---- Platform lifecycle, billing and operations (Phase 3-4) -----------------------
const schoolLifecycle = require('./school_lifecycle');
const platformBilling = require('./platform_billing');
const platformOps = require('./platform_ops');
const LONG = { timeoutSeconds: 120 };
exports.setSchoolStatus = platformCall('setSchoolStatus', schoolLifecycle.setSchoolStatus, (o) => ({ status: o.status, users: o.usersUpdated }), LONG);
exports.transitionSchool = platformCall('transitionSchool', schoolLifecycle.transitionSchool, (o) => ({ from: o.from, to: o.to, users: o.usersUpdated }), LONG);
exports.requestSchoolRecovery = platformCall('requestSchoolRecovery', schoolLifecycle.requestSchoolRecovery);
exports.approveSchoolRecovery = platformCall('approveSchoolRecovery', schoolLifecycle.approveSchoolRecovery, undefined, LONG);
exports.cancelSchoolRecovery = platformCall('cancelSchoolRecovery', schoolLifecycle.cancelSchoolRecovery);
exports.refreshSchoolAccess = platformCall('refreshSchoolAccess', schoolLifecycle.refreshSchoolAccess, (o) => ({ users: o.usersUpdated }), LONG);
exports.createSchoolWithAdmin = platformCall('createSchoolWithAdmin', schoolLifecycle.createSchoolWithAdmin, (o) => ({ school: o.schoolId }));
exports.addSchoolAdmin = platformCall('addSchoolAdmin', schoolLifecycle.addSchoolAdmin);
exports.resetSchoolAdminAccess = platformCall('resetSchoolAdminAccess', schoolLifecycle.resetSchoolAdminAccess);
exports.setSchoolFeatures = platformCall('setSchoolFeatures', features.setSchoolFeatures);
exports.getFeatureConfig = platformCall('getFeatureConfig', features.getFeatureConfig);
exports.setFeatureDefaults = platformCall('setFeatureDefaults', features.setFeatureDefaults);
exports.getFeatureHistory = platformCall('getFeatureHistory', features.getFeatureHistory);
exports.requestSchoolOffboarding = platformCall('requestSchoolOffboarding', schoolLifecycle.requestSchoolOffboarding, undefined, LONG);
exports.approveSchoolOffboarding = platformCall('approveSchoolOffboarding', schoolLifecycle.approveSchoolOffboarding);
exports.cancelSchoolOffboarding = platformCall('cancelSchoolOffboarding', schoolLifecycle.cancelSchoolOffboarding, undefined, LONG);
exports.saveBillingRecord = platformCall('saveBillingRecord', platformBilling.saveBillingRecord);
exports.setBillingStatus = platformCall('setBillingStatus', platformBilling.setBillingStatus, (o) => ({ status: o.status }));
exports.listBillingRecords = platformCall('listBillingRecords', platformBilling.listBillingRecords);
exports.refreshPlatformStats = platformCall('refreshPlatformStats', platformOps.refreshPlatformStats, undefined, { timeoutSeconds: 300, memory: '512MiB' });
exports.publishPlatformNotice = platformCall('publishPlatformNotice', platformOps.publishPlatformNotice);
exports.withdrawPlatformNotice = platformCall('withdrawPlatformNotice', platformOps.withdrawPlatformNotice);
exports.listPlatformNotices = platformCall('listPlatformNotices', platformOps.listPlatformNotices);
exports.setAppRequirements = platformCall('setAppRequirements', platformOps.setAppRequirements);

// Nightly dashboard numbers and per-school usage (also on demand: refreshPlatformStats). `daily` tick.
jobs.platformStatsRollup = async () => {
  try {
    const r = await platformOps.computeStats(adminCtx());
    logger.info('platform stats rolled up', r);
  } catch (e) {
    logger.error('platform stats rollup failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

// A school's status changed (by setSchoolStatus, offboarding, or a console edit):
// mirror it onto its users so the rules and callables enforce it. Idempotent.
exports.schoolStatusChanged = onDocumentUpdated({ document: 'schools/{schoolId}', timeoutSeconds: 300, retry: true }, async (event) => {
  const before = event.data && event.data.before.data();
  const after = event.data && event.data.after.data();
  if (!before || !after || (before.status === after.status && before.subscriptionStatus === after.subscriptionStatus)) return;
  const want = subscriptions.mirrorFor(after);
  if (after.accessMirror === want) return; // already mirrored by the callable that made the change
  const r = await schoolLifecycle.applySchoolAccess(adminCtx(), event.params.schoolId, want, Date.now() + 240000);
  if (r.done) await event.data.after.ref.update({ accessMirror: want });
  logger.info('school access applied', { school: event.params.schoolId, status: after.status, updated: r.updated, done: r.done });
  if (!r.done) throw new Error('not finished; retry');
});

// Platform data is read only through these (the Firestore rules give clients no access).
const platformReads = require('./platform_reads');

const sub = (fn) => subscriptionEnforcement.withReconcile(fn);
exports.savePlan = platformCall('savePlan', subscriptions.savePlan, (o) => ({ plan: o.planId }));
exports.listPlans = platformCall('listPlans', subscriptions.listPlans);
exports.setSubscription = platformCall('setSubscription', sub(subscriptions.setSubscription), (o) => ({ status: o.status }));
exports.extendSubscription = platformCall('extendSubscription', sub(subscriptions.extendSubscription), (o) => ({ status: o.status }));
exports.renewSubscription = platformCall('renewSubscription', sub(subscriptions.renewSubscription), (o) => ({ status: o.status }));
exports.cancelSubscription = platformCall('cancelSubscription', sub(subscriptions.cancelSubscription), (o) => ({ status: o.status }));
exports.grantTrial = platformCall('grantTrial', sub(subscriptions.grantTrial), (o) => ({ status: o.status }));
exports.getSubscriptionHistory = platformCall('getSubscriptionHistory', subscriptions.getSubscriptionHistory);

// Every 15 minutes (every third `frequent` tick): time-based subscription changes (start, end, grace) reach
// the lifecycle and the access mirror.
jobs.subscriptionMonitor = async () => {
  try {
    const r = await subscriptionEnforcement.runSubscriptionMonitor(adminCtx(), { log: (e, f) => logger.warn(e, f) });
    if (r.failed) logger.warn('subscription monitor finished with problems', r);
    else logger.info('subscription monitor', r);
  } catch (e) {
    logger.error('subscription monitor failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};
const schoolCall = (name, fn) =>
  onCall(callOptions(), async (request) => {
    const a = signedIn(request);
    const out = await fn(adminCtx(), a.uid, a.token, request.data);
    if (out.error) fail(out);
    return out;
  });
exports.listMySupportGrants = platformCall('listMySupportGrants', platformReads.listMySupportGrants);
exports.getPlatformStats = platformCall('getPlatformStats', platformReads.getPlatformStats);
exports.listAuditLog = platformCall('listAuditLog', platformReads.listAuditLog);
exports.listSchoolSupportAccess = schoolCall('listSchoolSupportAccess', platformReads.listSchoolSupportAccess);
exports.listMyNotices = schoolCall('listMyNotices', platformReads.listMyNotices);
exports.listMyPlatformNotifications = schoolCall('listMyPlatformNotifications', schoolNotifications.listMyPlatformNotifications);
exports.acknowledgeNotification = schoolCall('acknowledgeNotification', schoolNotifications.acknowledgeNotification);
exports.dismissNotification = schoolCall('dismissNotification', schoolNotifications.dismissNotification);

// A school created while not ACTIVE (self-registration starts INACTIVE) pauses its users at once.
exports.schoolCreated = onDocumentCreated({ document: 'schools/{schoolId}', timeoutSeconds: 120, retry: true }, async (event) => {
  const after = event.data && event.data.data();
  if (!after) return;
  // A self-registered school is a CLIENT-written document: normalise what only the server may set (module
  // switches from the platform defaults, lifecycle counters, subscription/mirror bookkeeping).
  const fixes = schoolLifecycle.newSchoolFixes(after, await features.snapshotDefaults(adminCtx().db));
  if (Object.keys(fixes.set).length || fixes.remove.length) {
    const patch = { ...fixes.set };
    for (const k of fixes.remove) patch[k] = FieldValue.delete();
    await event.data.ref.update(patch);
    logger.info('new school normalised', { school: event.params.schoolId, set: Object.keys(fixes.set), removed: fixes.remove });
  }
  const state = schoolLifecycle.statusOf(after);
  if (state === 'ACTIVE') return;
  const r = await schoolLifecycle.applySchoolAccess(adminCtx(), event.params.schoolId, state, Date.now() + 100000);
  logger.info('new school paused', { school: event.params.schoolId, state, updated: r.updated });
  if (!r.done) throw new Error('not finished; retry');
});

exports.requestSupportAccess = platformCall('requestSupportAccess', supportAccess.requestSupportAccess, (o) => ({ school: o.schoolId }));
exports.revokeSupportAccess = platformCall('revokeSupportAccess', supportAccess.revokeSupportAccess);
exports.getSchoolOverview = platformCall('getSchoolOverview', supportAccess.getSchoolOverview);

exports.getSchoolAuthSettings = onCall(callOptions({ secrets: [META_WA_ACCESS_TOKEN, OTP_PEPPER] }), async (request) => {
  const a = signedIn(request);
  const out = await access.getSchoolAuthSettings(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  return out.result;
});

exports.updateSchoolAuthSettings = onCall(callOptions({ secrets: [META_WA_ACCESS_TOKEN, OTP_PEPPER] }), async (request) => {
  const a = signedIn(request);
  const out = await access.updateSchoolAuthSettings(adminCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  logger.info('updateSchoolAuthSettings', { by: a.uid, methods: out.result.methods });
  return out.result;
});

// Unauthenticated by design (the caller is signing in). Abuse is bounded by
// the per-phone / per-IP limits in otp.js.
const otpCtx = () => ({
  db,
  sender: createWhatsAppSender(whatsAppConfig()),
  pepper: OTP_PEPPER.value(),
  nowMs: () => Date.now(),
  newId: access.newId,
});

exports.requestPhoneOtp = onCall(callOptions({ secrets: [META_WA_ACCESS_TOKEN, OTP_PEPPER] }), async (request) => {
  if (!OTP_PEPPER.value()) throw new HttpsError('failed-precondition', 'OTP_UNAVAILABLE', { reason: 'OTP_UNAVAILABLE' });
  const d = request.data || {};
  const out = await requestOtp(otpCtx(), { phone: d.phone, ip: request.rawRequest && request.rawRequest.ip });
  if (out.error) {
    logger.warn('requestPhoneOtp refused', { reason: out.error, cause: out.reason });
    fail(out);
  }
  return out;
});

exports.verifyPhoneOtp = onCall(callOptions({ secrets: [OTP_PEPPER] }), async (request) => {
  const d = request.data || {};
  const out = await verifyOtp(otpCtx(), { challengeId: d.challengeId, code: d.code });
  if (out.error) {
    // Locked-out challenges are worth an audit record; routine typos are not.
    if (out.error === 'OTP_LOCKED') logger.warn('otp challenge locked');
    fail(out);
  }
  const auth = getAuth();
  const token = await auth.createCustomToken(out.uid, { via: 'PHONE_OTP' });
  await db.collection('users').doc(out.uid).update({
    'login.phoneVerifiedAt': FieldValue.serverTimestamp(),
    'login.lastOtpLoginAt': FieldValue.serverTimestamp(),
  });
  return { token };
});

// ---- teacherAccess index (see teacher_access.js) ---------------------------
// Rebuilt whenever an assignment changes or a staff record's login link /
// status changes, so the rules' view of "which sections is this teacher
// assigned to" follows the data without any client having to maintain it.
const accessCtx = () => ({ db, now: FieldValue.serverTimestamp() });

exports.teacherAssignmentChanged = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/teacherAssignments/{assignmentId}',
  async (event) => {
    const { schoolId, branchId } = event.params;
    const ids = new Set();
    for (const snap of [event.data && event.data.before, event.data && event.data.after]) {
      if (snap && snap.exists && snap.data().teacherStaffId) ids.add(snap.data().teacherStaffId);
    }
    for (const staffId of ids) {
      try {
        await teacherAccess.refreshStaffAccess(accessCtx(), schoolId, branchId, staffId);
      } catch (e) {
        logger.error('teacherAccess refresh failed', { schoolId, branchId, staffId, error: String(e) });
        throw e; // let the platform retry
      }
    }
  },
);

exports.teacherStaffChanged = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/staff/{staffId}',
  async (event) => {
    const { schoolId, branchId, staffId } = event.params;
    const before = event.data && event.data.before && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after && event.data.after.exists ? event.data.after.data() : null;
    const relevant = (s) => (s ? [s.userId, s.status, s.isTeacher] : null);
    if (JSON.stringify(relevant(before)) === JSON.stringify(relevant(after))) return; // unrelated edit
    if (before && before.userId && (!after || after.userId !== before.userId)) {
      await teacherAccess.removeAccessFor(db, schoolId, branchId, before.userId, staffId);
    }
    if (after) await teacherAccess.refreshStaffAccess(accessCtx(), schoolId, branchId, staffId);
  },
);

// Backfill / repair: rebuilds every teacher's access document in a branch.
// Run once after deploying (before the rules that require it), and any time
// "Check access" reports a missing or stale teacherAccess.
exports.refreshTeacherAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const { schoolId, branchId } = request.data || {};
  if ([schoolId, branchId].some((v) => typeof v !== 'string' || !v)) fail({ error: 'INVALID_ARGUMENT' });
  const caller = await access.assertAdmin(db, a.uid, schoolId, branchId, a.token);
  if (!caller) fail({ error: 'PERMISSION_DENIED' });
  const out = await teacherAccess.refreshBranchAccess(accessCtx(), schoolId, branchId);
  logger.info('refreshTeacherAccess', { by: a.uid, ...out });
  return out;
});

// ---- currency lock (see currency_lock.js) ----------------------------------
// The first fee structure, invoice or payment of a school fixes its currency.
for (const [name, collection] of [
  ['lockCurrencyOnFeeStructure', 'feeStructures'],
  ['lockCurrencyOnInvoice', 'invoices'],
  ['lockCurrencyOnPayment', 'payments'],
]) {
  exports[name] = onDocumentCreated(`schools/{schoolId}/branches/{branchId}/${collection}/{docId}`, async (event) => {
    try {
      await currencyLock.lockCurrency(db, event.params.schoolId);
    } catch (e) {
      logger.error('currency lock failed', { category: errorCategory(e) });
      throw e; // let the platform retry
    }
  });
}

// ---- parentAccess index (see parent_access.js) -----------------------------
// Rebuilt when a parent link or a child's placement/status changes, so a
// family's class-level screens never depend on someone remembering to refresh.

exports.parentLinkChanged = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/students/{studentId}/parentLinks/{parentId}',
  async (event) => {
    const { schoolId, branchId, parentId } = event.params;
    const before = event.data && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after.exists ? event.data.after.data() : null;
    if (!parentAccess.linkChanged(before, after)) return;
    try {
      await parentAccess.refreshParents(accessCtx(), schoolId, branchId, [parentId, before && before.parentId, after && after.parentId]);
    } catch (e) {
      logger.error('parentAccess refresh failed', { schoolId, branchId, parentId, error: String(e) });
      throw e; // let the platform retry
    }
  },
);

exports.parentStudentChanged = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/students/{studentId}',
  async (event) => {
    const { schoolId, branchId, studentId } = event.params;
    const before = event.data && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after.exists ? event.data.after.data() : null;
    if (!parentAccess.placementChanged(before, after)) return;
    try {
      await parentAccess.refreshFamiliesOfStudent(accessCtx(), schoolId, branchId, studentId);
    } catch (e) {
      logger.error('parentAccess refresh failed', { schoolId, branchId, studentId, error: String(e) });
      throw e;
    }
  },
);

// Backfill / repair: rebuilds every family's index in a branch. Run once after
// deploying, for parents whose index was never built.
exports.refreshParentAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const { schoolId, branchId } = request.data || {};
  if ([schoolId, branchId].some((v) => typeof v !== 'string' || !v)) fail({ error: 'INVALID_ARGUMENT' });
  const caller = await access.assertAdmin(db, a.uid, schoolId, branchId, a.token);
  if (!caller) fail({ error: 'PERMISSION_DENIED' });
  const out = await parentAccess.refreshBranchParents(accessCtx(), schoolId, branchId);
  logger.info('refreshParentAccess', { by: a.uid, ...out });
  return out;
});

// Every examination carries `sectionScope` (section id or 'ALL'): see exam_scope.js.
exports.examScopeStamp = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/examinations/{examId}',
  async (event) => {
    const after = event.data && event.data.after.exists ? event.data.after : null;
    if (!after) return;
    try {
      await examScope.stampExam(after.ref, after.data());
    } catch (e) {
      logger.error('examScope stamp failed', { path: after.ref.path, error: String(e) });
      throw e; // let the platform retry
    }
  },
);

// A parent's own screens (leave for a child, results, homework, timetable) are
// authorised by their parentAccess index. The app calls this when it finds the
// index missing, so a family is never locked out waiting for an admin.
exports.refreshMyParentAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await parentAccess.refreshOwnFamily(accessCtx(), a.uid);
  if (out.error) fail(out);
  return out;
});

// ---- Multi-branch staff ----------------------------------------------------

// A school admin grants / changes / revokes a staff login's role in ANOTHER
// branch (users.branchRoles — written only here; see branch_access.js).
exports.setBranchAccess = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await branchAccess.setBranchAccess(
    { db, now: FieldValue.serverTimestamp() },
    a.uid,
    request.data,
    a.token,
  );
  if (out.error) fail(out);
  logger.info('setBranchAccess', { by: a.uid, branchId: request.data.branchId, role: request.data.role });
  return { branchRoles: out.branchRoles };
});

// A per-branch role is only as good as the staff record behind it: when that
// record is deactivated (or unlinked) in the branch, the role is removed.
exports.staffBranchAccessSync = onDocumentWritten(
  'schools/{schoolId}/branches/{branchId}/staff/{staffId}',
  async (event) => {
    const { schoolId, branchId } = event.params;
    const before = event.data && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after.exists ? event.data.after.data() : null;
    try {
      await branchAccess.revokeIfStaffInactive(
        { db, now: FieldValue.serverTimestamp() },
        { schoolId, branchId, before, after },
      );
    } catch (e) {
      logger.error('staffBranchAccessSync failed', { schoolId, branchId, message: String(e.message || e) });
    }
  },
);

// When an account stops being allowed to sign in (status no longer ACTIVE, or
// its login switched off) its phones stop receiving its notices at once,
// whichever screen or function made the change (NOTIF-1 / NOTIF-2).
exports.dropDevicesOnAccessLoss = onDocumentUpdated('users/{uid}', async (event) => {
  const before = event.data && event.data.before.data();
  const after = event.data && event.data.after.data();
  if (!deviceCleanup.lostAccess(before, after)) return;
  try {
    const n = await deviceCleanup.removeAllDevices(db, event.params.uid);
    logger.info('devices removed after access loss', { removed: n });
  } catch (e) {
    logger.error('device cleanup failed', { error: String(e.message || e) });
    throw e; // let the platform retry the trigger
  }
});

// ---- Account deletion requests ---------------------------------------------
// Records, verifies and reviews requests (docs/account-deletion.md). Nothing
// here deletes an account: executing an approved request is a separate step.

const deletionCtx = () => ({ db, now: () => new Date() });
// First hop of X-Forwarded-For (Cloud Run puts the client there), else the socket.
const clientIp = (request) => {
  const req = request.rawRequest;
  const fwd = req && req.headers && req.headers['x-forwarded-for'];
  return (typeof fwd === 'string' && fwd.split(',')[0].trim()) || (req && req.ip) || 'unknown';
};
const deletionLog = (what, out) => logger.info(what, { reference: out.result && out.result.reference, status: out.result && out.result.status });

exports.requestAccountDeletion = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await accountDeletion.requestOwn(deletionCtx(), a.uid, a.token, request.data);
  if (out.error) fail(out);
  deletionLog('account deletion requested', out);
  return { ...out.result, duplicate: out.duplicate === true };
});

exports.getMyDeletionRequests = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  return (await accountDeletion.listOwn(deletionCtx(), a.uid)).result;
});

exports.cancelAccountDeletion = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await accountDeletion.cancelOwn(deletionCtx(), a.uid, request.data);
  if (out.error) fail(out);
  deletionLog('account deletion cancelled', out);
  return out.result;
});

// Public (no sign-in): the web form. Same answer for any address; the e-mail
// link, not this call, proves ownership.
exports.requestAccountDeletionPublic = onCall(callOptions(), async (request) => {
  const out = await accountDeletion.requestPublic(deletionCtx(), request.data, clientIp(request));
  if (out.error) fail(out);
  deletionLog('public account deletion submitted', out);
  return out.result;
});

// Public: the category of a request, by its unguessable reference.
exports.getDeletionRequestStatus = onCall(callOptions(), async (request) => {
  const out = await accountDeletion.statusPublic(deletionCtx(), request.data);
  if (out.error) fail(out);
  return out.result;
});

// Signed in via the e-mail link: proves the address and opens the request.
exports.confirmAccountDeletionRequest = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  const out = await accountDeletion.confirmPublic(deletionCtx(), a.uid, a.token, request.data, getAuth());
  if (out.error) fail(out);
  deletionLog('public account deletion confirmed', out);
  return { ...out.result, duplicate: out.duplicate === true };
});

// Avail404 only: an ACTIVE platform admin with a second factor and the OWNER or
// COMPLIANCE platform role.
async function requireDeletionReviewer(a) {
  const c = await platformAdmin.platformCaller(db, a.uid, a.token, ['OWNER', 'COMPLIANCE']);
  if (c.error) throw new HttpsError('permission-denied', 'Not allowed.');
}

exports.listAccountDeletionRequests = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  await requireDeletionReviewer(a);
  const out = await accountDeletion.listForReview(deletionCtx(), a.uid, request.data);
  if (out.error) fail(out);
  return { requests: out.result };
});

exports.reviewAccountDeletion = onCall(callOptions(), async (request) => {
  const a = signedIn(request);
  await requireDeletionReviewer(a);
  const out = await accountDeletion.review(deletionCtx(), a.uid, request.data);
  if (out.error) fail(out);
  deletionLog('account deletion reviewed', out);
  return out.result;
});

// Daily (`daily` tick): unverified requests lapse.
jobs.expireDeletionRequests = async () => {
  try {
    const n = await accountDeletion.expireUnverified(deletionCtx());
    logger.info('unverified deletion requests expired', { expired: n });
  } catch (e) {
    logger.error('expire deletion requests failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

// ---- Carrying out approved requests -------------------------------------------
// Off unless ACCOUNT_DELETION_PROCESSING_ENABLED=true in the project's functions
// env. Deleting needs the pepper only to derive the non-identifying audit token.

const PROCESS_BUDGET_MS = 8 * 60 * 1000;
// [limit]: an earlier deadline set by the caller (the hourly tick shares its time with the reminders).
const processingCtx = (limit = Infinity) => ({
  db,
  auth: getAuth(),
  storage: bucketStorage(getStorage().bucket()),
  now: () => new Date(),
  key: OTP_PEPPER.value(),
  deadline: Math.min(Date.now() + PROCESS_BUDGET_MS, limit),
});

// Hourly, last in the `hourly` tick, within what is left of the tick's budget.
jobs.processDeletionRequests = async ({ deadline } = {}) => {
  try {
    const r = await deletionProcessor.sweep(processingCtx(deadline));
    logger.info('deletion sweep', r.skipped ? { skipped: true } : { processed: r.results.map((x) => ({ reference: x.reference, status: x.status })) });
  } catch (e) {
    logger.error('deletion sweep failed', { category: errorCategory(e) });
    throw e; // recorded as FAILED (schedulerState) and retried on the next tick
  }
};

// Avail404 only: run one approved request now instead of waiting for the sweep.
exports.processAccountDeletion = onCall(
  callOptions({ secrets: [OTP_PEPPER], timeoutSeconds: 540, memory: '512MiB' }),
  async (request) => {
    const a = signedIn(request);
    await requireDeletionReviewer(a);
    const reference = request.data && request.data.reference;
    if (typeof reference !== 'string' || !/^DEL-[A-Z2-7]{16}$/.test(reference)) {
      throw new HttpsError('invalid-argument', 'INVALID_ARGUMENT', { reason: 'INVALID_ARGUMENT' });
    }
    const out = await deletionProcessor.processRequest(processingCtx(), reference);
    if (out.error) fail(out);
    logger.info('account deletion processed', { reference, status: out.status });
    return { reference, status: out.status, done: out.done === true };
  },
);

// ---- Scheduled work: ONE Cloud Scheduler job ----------------------------------
// `masterScheduler` (every 15 minutes, prod only) dispatches every scheduled task; scheduled_jobs.js has the
// plan (tick / hourly / daily), the once-per-window claims in `schedulerState` and the shared deadline.
// Every Scheduler job beyond three per billing account is billed, so never add another onSchedule export:
// add a `jobs.<name>` body above and an entry in scheduledJobs.PLAN.

// A planned task without a body (or a body nothing runs) fails loading, so the tests and the deploy catch it.
{
  const missing = scheduledJobs.TASK_NAMES.filter((n) => typeof jobs[n] !== 'function');
  const unplanned = Object.keys(jobs).filter((n) => !scheduledJobs.TASK_NAMES.includes(n));
  if (missing.length || unplanned.length) throw new Error(`scheduled jobs out of step: missing ${missing}, unplanned ${unplanned}`);
}

const TICK_OPTIONS = { timeoutSeconds: scheduledJobs.TICK_TIMEOUT_S, memory: '512MiB', secrets: [OTP_PEPPER] };
const tickLog = (m, f) => logger.error(m, f);

if (scheduledJobs.schedulerEnabled()) {
  exports.masterScheduler = onSchedule(
    { schedule: scheduledJobs.SCHEDULE, timeZone: scheduledJobs.TIME_ZONE, maxInstances: 1, ...TICK_OPTIONS },
    async (event) => {
      const at = event && event.scheduleTime ? new Date(event.scheduleTime) : new Date();
      const r = await scheduledJobs.runTick(jobs, { db, at, log: tickLog });
      if (r.failed.length) logger.warn('scheduler tick finished with problems', r);
      else if (r.ran.some((n) => n !== 'pushRedrive' && n !== 'subscriptionMonitor')) logger.info('scheduler tick', r);
    },
  );
} else {
  // Projects without the scheduler (dev): a platform OWNER (second factor required) runs one task on demand.
  // `force` runs it now regardless of its window (and without claiming one).
  exports.runScheduledTask = onCall(callOptions(TICK_OPTIONS), async (request) => {
    const a = signedIn(request);
    const caller = await platformAdmin.platformCaller(db, a.uid, a.token, ['OWNER']);
    if (caller.error) throw new HttpsError('permission-denied', caller.error, { reason: caller.error });
    const task = request.data && request.data.task;
    if (!scheduledJobs.TASK_NAMES.includes(task)) {
      throw new HttpsError('invalid-argument', 'INVALID_ARGUMENT', { reason: 'INVALID_ARGUMENT', tasks: scheduledJobs.TASK_NAMES });
    }
    const force = !(request.data && request.data.force === false);
    const r = await scheduledJobs.runTick(jobs, { db, only: [task], force, log: tickLog });
    logger.info('scheduled task run on demand', { by: a.uid, task, force, ...r });
    return r;
  });
}
