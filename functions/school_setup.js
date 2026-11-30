'use strict';

// School Setup (Settings) writes that need a server-side rule (docs/school-setup-validation.md).
//
// Each check here either needs other documents (overlapping years, the last
// active branch, students in a class) or a format the Firestore rules cannot
// afford at the release size limit, so these writes are callables and the
// rules deny the matching client writes:
//
//   saveSchoolProfile    schools/{s} profile fields (phone, PIN, website, email)
//   saveBranch           create / edit a branch (same contact checks)
//   setBranchStatus      (de)activate a branch: never the last active one; a reason; dry run = impact
//   createSchoolYear     registry year: no overlap with a non-archived year, end > start, <= 13 months
//   setSchoolYearArchived archive / restore a registry year (restoring re-checks overlap)
//   updateAcademicYear   a branch year: dates (legacy years only) and status; ONE current (ACTIVE)
//                        year per branch, switched in one transaction after the user confirms
//   saveHoliday          inside the academic year, end on/after start
//   setClassStatus       (de)activate a class or section: never while it has active students
//
// Every call is written to the central audit trail by call_audit.js (who, when,
// the request with its reason); status changes also keep who/when/why on the document.

const access = require('./access');
const { isEmail, normalizePhone, isPostalCode, isWebsite } = require('./contact_validation');

const ok = (result) => ({ result });
const invalid = (reason, keys) => ({ error: 'INVALID_ARGUMENT', reason, ...(keys ? { keys } : {}) });
const blocked = (reason, keys) => ({ error: 'FAILED_PRECONDITION', reason, ...(keys ? { keys } : {}) });
const denied = () => ({ error: 'PERMISSION_DENIED' });

const ID = /^[A-Za-z0-9_-]{1,128}$/;
const isId = (v) => typeof v === 'string' && ID.test(v);
const DATE_KEY = /^\d{4}-\d{2}-\d{2}$/;

// ---- dates ------------------------------------------------------------------

/** A `yyyy-MM-dd` key as UTC midnight, or null when it is not a real date. */
function parseKey(key) {
  if (typeof key !== 'string' || !DATE_KEY.test(key)) return null;
  const [y, m, d] = key.split('-').map(Number);
  const date = new Date(Date.UTC(y, m - 1, d));
  return date.getUTCFullYear() === y && date.getUTCMonth() === m - 1 && date.getUTCDate() === d ? date : null;
}

const keyOf = (date) => date.toISOString().slice(0, 10);

/** A stored boundary (key preferred, else the Timestamp/Date) as UTC midnight. */
function storedDate(key, stamp) {
  const fromKey = parseKey(key);
  if (fromKey) return fromKey;
  if (!stamp) return null;
  const d = stamp instanceof Date ? stamp : typeof stamp.toDate === 'function' ? stamp.toDate() : new Date(stamp);
  return new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
}

/** The same calendar day `months` later (clamped to the month's last day). */
function addMonths(date, months) {
  const y = date.getUTCFullYear();
  const m = date.getUTCMonth() + months;
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  return new Date(Date.UTC(y, m, Math.min(date.getUTCDate(), last)));
}

/** A date in the school's display format (Regional settings), dd/MM/yyyy by default. */
function formatDate(date, pattern) {
  const p = typeof pattern === 'string' && /^(dd|MM|yyyy)([./ -])(dd|MM|yyyy)\2(dd|MM|yyyy)$/.test(pattern) ? pattern : 'dd/MM/yyyy';
  const dd = String(date.getUTCDate()).padStart(2, '0');
  const mm = String(date.getUTCMonth() + 1).padStart(2, '0');
  return p.replace('yyyy', String(date.getUTCFullYear())).replace('MM', mm).replace('dd', dd);
}

const MAX_YEAR_MONTHS = 13;

/**
 * Problems with a year's own dates: end after start, at most 13 months long.
 * Returns a message or null.
 */
function yearRangeProblem(start, end) {
  if (!start || !end) return 'Choose both a start and an end date.';
  if (end.getTime() <= start.getTime()) return 'End date must be after the start date.';
  if (end.getTime() >= addMonths(start, MAX_YEAR_MONTHS).getTime()) {
    return `An academic year can be at most ${MAX_YEAR_MONTHS} months long.`;
  }
  return null;
}

/** The first of `others` ({ name, start, end }) whose range overlaps [start, end], or null. */
function overlapping(start, end, others) {
  return others.find((o) => o.start && o.end && o.start.getTime() <= end.getTime() && start.getTime() <= o.end.getTime()) || null;
}

const overlapMessage = (o, fmt) => `These dates overlap ${o.name} (${formatDate(o.start, fmt)} – ${formatDate(o.end, fmt)}).`;

// ---- callers ----------------------------------------------------------------

const schoolRef = (db, s) => db.collection('schools').doc(s);
const branchRef = (db, s, b) => schoolRef(db, s).collection('branches').doc(b);
const yearRef = (db, s, b, y) => branchRef(db, s, b).collection('academicYears').doc(y);

/** A school admin of `schoolId` (sign-in allowed, school usable), or null. */
async function schoolAdmin(db, uid, token, schoolId) {
  const caller = await access.assertAdmin(db, uid, schoolId, null, token);
  return caller && caller.role === 'SCHOOL_ADMIN' ? caller : null;
}

/** A school admin, or an admin of `branchId` (academic setup is theirs too). */
const branchManager = (db, uid, token, schoolId, branchId) => access.assertAdmin(db, uid, schoolId, branchId, token);

async function schoolData(db, schoolId) {
  const snap = await schoolRef(db, schoolId).get();
  return snap.exists ? snap.data() : null;
}

/** The school's country (Regional settings; legacy schools are Indian). */
const countryOf = (school) => (school && typeof school.countryCode === 'string' && school.countryCode) || 'IN';
const dateFormatOf = (school) => school && school.dateFormat;

const text = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const optionalText = (v, max) => {
  const t = text(v, max);
  return t ? t : null;
};

const REASON_MIN = 3;
const REASON_MAX = 500;
function reasonOf(v) {
  const r = text(v, REASON_MAX + 1);
  if (r.length < REASON_MIN) return { error: 'Enter a reason (at least 3 characters).' };
  if (r.length > REASON_MAX) return { error: `Keep the reason under ${REASON_MAX} characters.` };
  return { value: r };
}

// ---- contact details (school profile, branch) -------------------------------

/**
 * Validates and normalises the contact/address fields shared by the school
 * profile and a branch. `fields` lists which phone keys exist. Returns
 * { value } or { errors: { key: message } }.
 */
function contactFields(input, countryCode, { phones, emailRequired }) {
  const errors = {};
  const value = {};
  const email = text(input.email, 255);
  if (!email) {
    if (emailRequired) errors.email = 'Email is required.';
    value.email = null;
  } else if (!isEmail(email)) errors.email = 'Enter a valid email address.';
  else value.email = email;
  for (const key of phones) {
    const p = normalizePhone(input[key], countryCode);
    if (p.error) errors[key] = p.error;
    else value[key] = p.value;
  }
  const postal = text(input.postalCode, 20);
  if (!postal) value.postalCode = null;
  else if (!isPostalCode(postal, countryCode)) {
    errors.postalCode = countryCode === 'IN' ? 'Enter a 6-digit PIN code that does not start with 0.' : 'Enter a valid postal code.';
  } else value.postalCode = postal;
  for (const key of ['addressLine1', 'addressLine2', 'city', 'state']) value[key] = optionalText(input[key], 200);
  return Object.keys(errors).length ? { errors } : { value };
}

const firstProblem = (errors) => Object.values(errors)[0];

const PROFILE_KEYS = ['name', 'shortName', 'code', 'email', 'phone', 'alternatePhone', 'website', 'addressLine1', 'addressLine2', 'city', 'state', 'postalCode', 'ageCutoffMonth', 'ageCutoffDay', 'parentsMessageClassTeachers'];

/** The school profile form (SET-01-DEF-05). The country is Regional settings' (SET-01-OBS-05). */
function validateSchoolProfile(input, countryCode) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return { errors: { profile: 'is required' } };
  const unknown = Object.keys(input).filter((k) => !PROFILE_KEYS.includes(k));
  if (unknown.length) return { errors: { [unknown[0]]: 'is not a profile field' } };
  const errors = {};
  const name = text(input.name, 201);
  if (!name) errors.name = 'School name is required.';
  else if (name.length > 200) errors.name = 'Keep the name under 200 characters.';
  const contact = contactFields(input, countryCode, { phones: ['phone', 'alternatePhone'], emailRequired: true });
  if (contact.errors) Object.assign(errors, contact.errors);
  const website = text(input.website, 2049);
  if (website && !isWebsite(website)) errors.website = 'Enter a website starting with http:// or https://.';
  // STU-01-DEF-03: the admission age cut-off (default 31 March).
  const cut = {};
  if (input.ageCutoffMonth !== undefined || input.ageCutoffDay !== undefined) {
    const m = input.ageCutoffMonth;
    const d = input.ageCutoffDay;
    const lastDay = Number.isInteger(m) && m >= 1 && m <= 12 ? new Date(Date.UTC(2024, m, 0)).getUTCDate() : 0;
    if (m === null && d === null) Object.assign(cut, { ageCutoffMonth: null, ageCutoffDay: null });
    else if (!lastDay || !Number.isInteger(d) || d < 1 || d > lastDay) errors.ageCutoffDay = 'Choose a real day and month for the age cut-off.';
    else Object.assign(cut, { ageCutoffMonth: m, ageCutoffDay: d });
  }
  // PAR-01-TC-22: parents can message class teachers (default on).
  if (input.parentsMessageClassTeachers !== undefined && typeof input.parentsMessageClassTeachers !== 'boolean') {
    errors.parentsMessageClassTeachers = 'Choose on or off.';
  }
  if (typeof input.parentsMessageClassTeachers === 'boolean') cut.parentsMessageClassTeachers = input.parentsMessageClassTeachers;
  if (Object.keys(errors).length) return { errors };
  return {
    value: {
      name,
      shortName: optionalText(input.shortName, 50),
      code: optionalText(input.code, 50),
      website: website || null,
      ...contact.value,
      ...cut,
    },
  };
}

const BRANCH_KEYS = ['name', 'code', 'email', 'phone', 'addressLine1', 'addressLine2', 'city', 'state', 'postalCode'];

/** A branch's details (SET-01-DEF-09: the same phone rule as the profile). */
function validateBranch(input, countryCode) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) return { errors: { branch: 'is required' } };
  const unknown = Object.keys(input).filter((k) => !BRANCH_KEYS.includes(k));
  if (unknown.length) return { errors: { [unknown[0]]: 'is not a branch field' } };
  const errors = {};
  const name = text(input.name, 101);
  if (!name) errors.name = 'Branch name is required.';
  else if (name.length > 100) errors.name = 'Keep the name under 100 characters.';
  const contact = contactFields(input, countryCode, { phones: ['phone'], emailRequired: false });
  if (contact.errors) Object.assign(errors, contact.errors);
  if (Object.keys(errors).length) return { errors };
  return { value: { name, code: optionalText(input.code, 20), ...contact.value } };
}

async function saveSchoolProfile(ctx, uid, token, data) {
  const { db, now } = ctx;
  const schoolId = data && data.schoolId;
  if (!isId(schoolId)) return invalid('schoolId');
  if (!(await schoolAdmin(db, uid, token, schoolId))) return denied();
  const school = await schoolData(db, schoolId);
  if (!school) return { error: 'NOT_FOUND' };
  const parsed = validateSchoolProfile(data.profile, countryOf(school));
  if (parsed.errors) return invalid(firstProblem(parsed.errors), Object.keys(parsed.errors));
  await schoolRef(db, schoolId).update({ ...parsed.value, updatedAt: now, updatedBy: uid });
  // The class-teacher default changed: rebuild every teacher's message contact.
  const before = school.parentsMessageClassTeachers !== false;
  const after = parsed.value.parentsMessageClassTeachers === undefined ? before : parsed.value.parentsMessageClassTeachers;
  if (before !== after) {
    const teacherAccess = require('./teacher_access');
    for (const b of (await schoolRef(db, schoolId).collection('branches').get()).docs) {
      await teacherAccess.refreshBranchAccess({ db, now }, schoolId, b.id);
    }
  }
  return ok({ saved: true, phone: parsed.value.phone, alternatePhone: parsed.value.alternatePhone });
}

async function saveBranch(ctx, uid, token, data) {
  const { db, now } = ctx;
  const schoolId = data && data.schoolId;
  const branchId = data && data.branchId;
  if (!isId(schoolId) || (branchId !== undefined && branchId !== null && !isId(branchId))) return invalid('ids');
  const creating = !branchId;
  // Creating a branch is the school admin's; a branch admin may edit their own branch.
  const caller = creating ? await schoolAdmin(db, uid, token, schoolId) : await branchManager(db, uid, token, schoolId, branchId);
  if (!caller) return denied();
  const school = await schoolData(db, schoolId);
  if (!school) return { error: 'NOT_FOUND' };
  const parsed = validateBranch(data.branch, countryOf(school));
  if (parsed.errors) return invalid(firstProblem(parsed.errors), Object.keys(parsed.errors));
  const v = parsed.value;
  const siblings = await schoolRef(db, schoolId).collection('branches').get();
  const clash = siblings.docs.find((d) => d.id !== branchId && (
    text(d.data().name, 200).toLowerCase() === v.name.toLowerCase()
    || (v.code && text(d.data().code, 50).toLowerCase() === v.code.toLowerCase())));
  if (clash) {
    const byName = text(clash.data().name, 200).toLowerCase() === v.name.toLowerCase();
    return invalid(byName ? `A branch named "${v.name}" already exists.` : `The code "${v.code}" is already used by another branch.`, [byName ? 'name' : 'code']);
  }
  if (creating) {
    const ref = schoolRef(db, schoolId).collection('branches').doc();
    await ref.set({ schoolId, ...v, country: null, status: 'ACTIVE', createdAt: now, updatedAt: now, createdBy: uid, updatedBy: uid });
    return ok({ branchId: ref.id, created: true });
  }
  const ref = branchRef(db, schoolId, branchId);
  if (!(await ref.get()).exists) return { error: 'NOT_FOUND' };
  await ref.update({ ...v, updatedAt: now, updatedBy: uid });
  return ok({ branchId, created: false });
}

// ---- branch status (SET-01-DEF-03) -------------------------------------------

async function countOf(query) {
  if (typeof query.count === 'function') return (await query.count().get()).data().count;
  return (await query.get()).size;
}

/** What deactivating a branch affects: its active classes (in its active years), staff and students. */
async function branchImpact(db, schoolId, branchId) {
  const b = branchRef(db, schoolId, branchId);
  const years = await b.collection('academicYears').where('status', '==', 'ACTIVE').get();
  let classes = 0;
  for (const y of years.docs) classes += await countOf(y.ref.collection('classes').where('status', '==', 'ACTIVE'));
  const staff = await countOf(b.collection('staff').where('status', '==', 'ACTIVE'));
  const students = await countOf(b.collection('students').where('status', '==', 'ACTIVE'));
  return { classes, staff, students };
}

async function setBranchStatus(ctx, uid, token, data) {
  const { db, now } = ctx;
  const schoolId = data && data.schoolId;
  const branchId = data && data.branchId;
  if (!isId(schoolId) || !isId(branchId) || typeof data.active !== 'boolean') return invalid('arguments');
  if (!(await schoolAdmin(db, uid, token, schoolId))) return denied();
  const ref = branchRef(db, schoolId, branchId);
  const snap = await ref.get();
  if (!snap.exists) return { error: 'NOT_FOUND' };
  const wanted = data.active ? 'ACTIVE' : 'INACTIVE';
  if (snap.data().status === wanted) return ok({ status: wanted, unchanged: true });

  if (!data.active) {
    const others = await schoolRef(db, schoolId).collection('branches').where('status', '==', 'ACTIVE').get();
    if (!others.docs.some((d) => d.id !== branchId)) {
      return blocked('A school needs at least one active branch.', ['LAST_ACTIVE_BRANCH']);
    }
    // The confirmation dialog asks first what is affected.
    if (data.dryRun === true) return ok({ impact: await branchImpact(db, schoolId, branchId) });
  } else if (data.dryRun === true) return ok({ impact: { classes: 0, staff: 0, students: 0 } });

  const reason = reasonOf(data.reason);
  if (reason.error) return invalid(reason.error, ['reason']);
  return db.runTransaction(async (tx) => {
    const current = await tx.get(ref);
    if (!data.active) {
      const active = await tx.get(schoolRef(db, schoolId).collection('branches').where('status', '==', 'ACTIVE'));
      if (!active.docs.some((d) => d.id !== branchId)) return blocked('A school needs at least one active branch.', ['LAST_ACTIVE_BRANCH']);
    }
    if (current.data().status === wanted) return ok({ status: wanted, unchanged: true });
    tx.update(ref, { status: wanted, statusReason: reason.value, statusChangedAt: now, statusChangedBy: uid, updatedAt: now, updatedBy: uid });
    return ok({ status: wanted });
  });
}

// ---- school-wide years (SET-01-DEF-04, SET-01-OBS-05) ------------------------

const registryRef = (db, s) => schoolRef(db, s).collection('academicYears');

function yearOf(doc) {
  const d = doc.data();
  return { id: doc.id, name: d.name || doc.id, status: d.status, start: storedDate(d.startDateKey, d.startDate), end: storedDate(d.endDateKey, d.endDate) };
}

async function createSchoolYear(ctx, uid, token, data) {
  const { db, now } = ctx;
  const schoolId = data && data.schoolId;
  if (!isId(schoolId)) return invalid('schoolId');
  if (!(await schoolAdmin(db, uid, token, schoolId))) return denied();
  const school = await schoolData(db, schoolId);
  const name = text(data.name, 101);
  if (!name) return invalid('Enter a name, e.g. 2026-2027.', ['name']);
  if (name.length > 100) return invalid('The name is too long (100 characters at most).', ['name']);
  const start = parseKey(data.startDateKey);
  const end = parseKey(data.endDateKey);
  const range = yearRangeProblem(start, end);
  if (range) return invalid(range, ['endDate']);
  return db.runTransaction(async (tx) => {
    const all = (await tx.get(registryRef(db, schoolId))).docs.map(yearOf);
    if (all.some((y) => y.name.trim().toLowerCase() === name.toLowerCase())) return invalid(`A school year named "${name}" already exists.`, ['name']);
    const clash = overlapping(start, end, all.filter((y) => y.status !== 'ARCHIVED'));
    if (clash) return invalid(overlapMessage(clash, dateFormatOf(school)), ['startDate']);
    const ref = registryRef(db, schoolId).doc();
    tx.set(ref, {
      schoolId, name, startDate: start, endDate: end, startDateKey: keyOf(start), endDateKey: keyOf(end),
      status: 'ACTIVE', createdAt: now, updatedAt: now, createdBy: uid, updatedBy: uid,
    });
    return ok({ schoolYearId: ref.id });
  });
}

async function setSchoolYearArchived(ctx, uid, token, data) {
  const { db, now } = ctx;
  const schoolId = data && data.schoolId;
  const yearId = data && data.schoolYearId;
  if (!isId(schoolId) || !isId(yearId) || typeof data.archived !== 'boolean') return invalid('arguments');
  if (!(await schoolAdmin(db, uid, token, schoolId))) return denied();
  const school = await schoolData(db, schoolId);
  const ref = registryRef(db, schoolId).doc(yearId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return { error: 'NOT_FOUND' };
    const status = data.archived ? 'ARCHIVED' : 'ACTIVE';
    if (snap.data().status === status) return ok({ status, unchanged: true });
    if (!data.archived) {
      // Restoring must not bring back an overlap with a year added meanwhile.
      const me = yearOf(snap);
      const others = (await tx.get(registryRef(db, schoolId))).docs.map(yearOf).filter((y) => y.id !== yearId && y.status !== 'ARCHIVED');
      const clash = me.start && me.end ? overlapping(me.start, me.end, others) : null;
      if (clash) return blocked(overlapMessage(clash, dateFormatOf(school)), ['OVERLAP']);
    }
    tx.update(ref, { status, updatedAt: now, updatedBy: uid });
    return ok({ status });
  });
}

// ---- a branch's years: dates and the ONE current year ------------------------

const BRANCH_YEAR_STATUSES = ['DRAFT', 'ACTIVE', 'CLOSED'];

async function updateAcademicYear(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, academicYearId } = data || {};
  if (![schoolId, branchId, academicYearId].every(isId)) return invalid('ids');
  if (!BRANCH_YEAR_STATUSES.includes(data.status)) return invalid('status');
  if (!(await branchManager(db, uid, token, schoolId, branchId))) return denied();
  const school = await schoolData(db, schoolId);
  const fmt = dateFormatOf(school);
  const ref = yearRef(db, schoolId, branchId, academicYearId);
  const years = branchRef(db, schoolId, branchId).collection('academicYears');

  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return { error: 'NOT_FOUND' };
    const current = snap.data();
    const linked = typeof current.schoolYearId === 'string' && current.schoolYearId;
    const all = (await tx.get(years)).docs.map(yearOf).filter((y) => y.id !== academicYearId);

    const update = { status: data.status, updatedAt: now, updatedBy: uid };
    if (!linked) {
      // A branch-only (older) year keeps its own name and dates.
      const name = text(data.name, 101);
      if (!name) return invalid('Name is required.', ['name']);
      if (name.length > 100) return invalid('The name is too long (100 characters at most).', ['name']);
      if (all.some((y) => y.name.trim().toLowerCase() === name.toLowerCase())) {
        return invalid(`An academic year named "${name}" already exists for this branch.`, ['name']);
      }
      const start = parseKey(data.startDateKey);
      const end = parseKey(data.endDateKey);
      const range = yearRangeProblem(start, end);
      if (range) return invalid(range, ['endDate']);
      const before = yearOf(snap);
      const moved = !before.start || !before.end || before.start.getTime() !== start.getTime() || before.end.getTime() !== end.getTime();
      if (moved) {
        const clash = overlapping(start, end, all);
        if (clash) return invalid(overlapMessage(clash, fmt), ['startDate']);
      }
      Object.assign(update, { name, startDate: start, endDate: end, startDateKey: keyOf(start), endDateKey: keyOf(end) });
    }

    // One current year per branch. Making another one current changes the
    // previous one in the SAME transaction, and only once the user confirmed.
    const previous = data.status === 'ACTIVE' && current.status !== 'ACTIVE'
      ? all.filter((y) => y.status === 'ACTIVE') : [];
    if (previous.length && data.makeCurrent !== true) {
      const p = previous[0];
      return blocked(`${p.name} is the current year. Make ${text(current.name, 100) || 'this year'} current instead? ${p.name} will be closed.`, ['CURRENT_YEAR_EXISTS', p.id]);
    }
    for (const p of previous) tx.update(years.doc(p.id), { status: 'CLOSED', updatedAt: now, updatedBy: uid });
    tx.update(ref, update);
    return ok({ status: data.status, closed: previous.map((p) => p.id) });
  });
}

// ---- holidays (SET-01-DEF-06) -----------------------------------------------

const HOLIDAY_TYPES = ['PUBLIC', 'FESTIVAL', 'SCHOOL', 'VACATION', 'OTHER', 'LOCAL', 'SPECIAL', 'SPECIAL_WORKING_DAY'];
const MAX_HOLIDAY_DAYS = 366;

/** Problems with a holiday against its year: { key, message } or null. */
function holidayProblem({ start, end, yearStart, yearEnd, yearName }, fmt) {
  if (!start) return { key: 'date', message: 'Choose the holiday date.' };
  if (end && end.getTime() < start.getTime()) return { key: 'endDate', message: 'The last day cannot be before the first day.' };
  const last = end || start;
  if (Math.round((last - start) / 86400000) + 1 > MAX_HOLIDAY_DAYS) return { key: 'endDate', message: 'A holiday can cover at most 366 days.' };
  if (yearStart && yearEnd && (start < yearStart || last > yearEnd)) {
    return {
      key: start < yearStart || start > yearEnd ? 'date' : 'endDate',
      message: `Holidays must fall inside ${yearName} (${formatDate(yearStart, fmt)} – ${formatDate(yearEnd, fmt)}).`,
    };
  }
  return null;
}

async function saveHoliday(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, academicYearId, holidayId } = data || {};
  if (![schoolId, branchId, academicYearId].every(isId) || (holidayId != null && !isId(holidayId))) return invalid('ids');
  if (!(await branchManager(db, uid, token, schoolId, branchId))) return denied();
  const h = data.holiday;
  if (!h || typeof h !== 'object') return invalid('holiday');
  const name = text(h.name, 101);
  if (!name) return invalid('Holiday name is required.', ['name']);
  if (name.length > 100) return invalid('Keep the name under 100 characters.', ['name']);
  if (!HOLIDAY_TYPES.includes(h.type)) return invalid('Choose a holiday type.', ['type']);
  const description = h.description == null ? null : text(h.description, 501);
  if (description && description.length > 500) return invalid('Keep the description under 500 characters.', ['description']);
  const status = h.status === undefined ? 'ACTIVE' : h.status;
  if (!['ACTIVE', 'INACTIVE'].includes(status)) return invalid('status');
  const start = parseKey(h.dateKey);
  const endRaw = h.endDateKey == null ? null : parseKey(h.endDateKey);
  if (h.endDateKey != null && !endRaw) return invalid('Choose a valid end date.', ['endDate']);
  const end = endRaw && start && endRaw.getTime() === start.getTime() ? null : endRaw;

  const school = await schoolData(db, schoolId);
  const yearSnap = await yearRef(db, schoolId, branchId, academicYearId).get();
  if (!yearSnap.exists) return { error: 'NOT_FOUND' };
  const year = yearOf(yearSnap);
  const problem = holidayProblem({ start, end, yearStart: year.start, yearEnd: year.end, yearName: year.name }, dateFormatOf(school));
  if (problem) return invalid(problem.message, [problem.key]);

  const col = yearSnap.ref.collection('holidays');
  // Only the same name on the same first day is a duplicate (a festival may sit inside a vacation).
  const siblings = await col.get();
  const dup = siblings.docs.find((d) => {
    const first = storedDate(null, d.data().date);
    return d.id !== holidayId && first && first.getTime() === start.getTime() && text(d.data().name, 100).toLowerCase() === name.toLowerCase();
  });
  if (dup) return invalid(`A holiday named "${text(dup.data().name, 100)}" is already recorded for this date.`, ['name']);

  const fields = { date: start, endDate: end, name, type: h.type, description: description || null, status, updatedAt: now, updatedBy: uid };
  if (!holidayId) {
    const ref = col.doc();
    await ref.set({ schoolId, branchId, academicYearId, ...fields, createdAt: now, createdBy: uid });
    return ok({ holidayId: ref.id, created: true });
  }
  const ref = col.doc(holidayId);
  if (!(await ref.get()).exists) return { error: 'NOT_FOUND' };
  await ref.update(fields);
  return ok({ holidayId, created: false });
}

// ---- classes and sections (SET-01-DEF-07) -------------------------------------

/** Linked timetables, fee structures and exams of a class (or one section), by name. */
async function classLinks(db, schoolId, branchId, academicYearId, classId, sectionId) {
  const b = branchRef(db, schoolId, branchId);
  const scoped = (col) => {
    let q = b.collection(col).where('academicYearId', '==', academicYearId).where('classId', '==', classId);
    if (sectionId) q = q.where('sectionId', '==', sectionId);
    return q.limit(20).get();
  };
  const [timetables, fees, exams] = await Promise.all([scoped('timetables'), scoped('feeStructures'), scoped('examinations')]);
  const live = (docs, dead) => docs.filter((d) => !dead.includes(d.data().status));
  return {
    timetables: live(timetables.docs, ['SUPERSEDED', 'ARCHIVED', 'INACTIVE']).length,
    feeStructures: live(fees.docs, ['INACTIVE', 'ARCHIVED']).map((d) => text(d.data().name, 100) || d.id),
    exams: live(exams.docs, ['CANCELLED', 'WITHDRAWN', 'ARCHIVED']).map((d) => text(d.data().name, 100) || d.id),
  };
}

function linksText(l) {
  const parts = [];
  if (l.timetables) parts.push(`${l.timetables} timetable${l.timetables === 1 ? '' : 's'}`);
  if (l.feeStructures.length) parts.push(`fee structures: ${l.feeStructures.join(', ')}`);
  if (l.exams.length) parts.push(`exams: ${l.exams.join(', ')}`);
  return parts.length ? ` Also linked: ${parts.join('; ')}.` : '';
}

async function setClassStatus(ctx, uid, token, data) {
  const { db, now } = ctx;
  const { schoolId, branchId, academicYearId, classId, sectionId } = data || {};
  if (![schoolId, branchId, academicYearId, classId].every(isId) || (sectionId != null && !isId(sectionId)) || typeof data.active !== 'boolean') {
    return invalid('arguments');
  }
  if (!(await branchManager(db, uid, token, schoolId, branchId))) return denied();
  const classRef = yearRef(db, schoolId, branchId, academicYearId).collection('classes').doc(classId);
  const ref = sectionId ? classRef.collection('sections').doc(sectionId) : classRef;
  const snap = await ref.get();
  if (!snap.exists) return { error: 'NOT_FOUND' };
  const wanted = data.active ? 'ACTIVE' : 'INACTIVE';
  if (snap.data().status === wanted) return ok({ status: wanted, unchanged: true });

  if (!data.active) {
    let label = text(snap.data().name, 100) || 'This class';
    if (sectionId) {
      const cls = await classRef.get();
      label = `${text(cls.exists && cls.data().name, 100) || 'Class'}-${label}`;
    }
    let students = branchRef(db, schoolId, branchId).collection('students')
      .where('status', '==', 'ACTIVE').where('currentAcademicYearId', '==', academicYearId).where('currentClassId', '==', classId);
    if (sectionId) students = students.where('currentSectionId', '==', sectionId);
    const count = await countOf(students);
    const links = await classLinks(db, schoolId, branchId, academicYearId, classId, sectionId);
    if (count > 0) {
      return blocked(`${label} has ${count} active student${count === 1 ? '' : 's'}. Move them to another class first.${linksText(links)}`, ['HAS_STUDENTS']);
    }
    if (data.dryRun === true) return ok({ impact: { students: 0, ...links, message: linksText(links).trim() } });
  } else if (data.dryRun === true) return ok({ impact: { students: 0, timetables: 0, feeStructures: [], exams: [], message: '' } });

  await ref.update({ status: wanted, updatedAt: now, updatedBy: uid });
  return ok({ status: wanted });
}

module.exports = {
  // pure (tests, and mirrored by the Dart rules)
  parseKey,
  addMonths,
  formatDate,
  yearRangeProblem,
  overlapping,
  overlapMessage,
  holidayProblem,
  validateSchoolProfile,
  validateBranch,
  // callables
  saveSchoolProfile,
  saveBranch,
  setBranchStatus,
  createSchoolYear,
  setSchoolYearArchived,
  updateAcademicYear,
  saveHoliday,
  setClassStatus,
};
