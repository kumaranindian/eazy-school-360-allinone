'use strict';

// Age band per class (STU-01-DEF-03, ADM-01-DEF-01).
//
// A class may store `minAge` / `maxAge` (whole years). Without them a band is
// derived from the class name (Grade 1 -> 5-7, UKG -> 4-6 ...), or there is no
// band. The age is counted in completed years on the school's cut-off date
// (`schools/{s}.ageCutoffMonth` / `ageCutoffDay`, default 31 March) of the
// academic year's start year.
//
// - Impossible values are refused: a birth date in the future, a child under 2.
// - Outside the band is a warning: the admin may go on with an override reason.
//
// Mirrored by lib/features/academic_setup/domain/age_band_rules.dart.

const MIN_AGE = 2;
const DATE_KEY = /^\d{4}-\d{2}-\d{2}$/;

function parseKey(key) {
  if (typeof key !== 'string' || !DATE_KEY.test(key)) return null;
  const [y, m, d] = key.split('-').map(Number);
  const date = new Date(Date.UTC(y, m - 1, d));
  return date.getUTCFullYear() === y && date.getUTCMonth() === m - 1 && date.getUTCDate() === d ? { y, m, d } : null;
}

const ROMAN = { i: 1, ii: 2, iii: 3, iv: 4, v: 5, vi: 6, vii: 7, viii: 8, ix: 9, x: 10, xi: 11, xii: 12 };

/** A sensible band from a class name, or null when the name says nothing. */
function defaultBand(name) {
  const n = String(name || '').trim().toLowerCase();
  if (!n) return null;
  if (/pre[- ]?nursery|play ?group|play ?school|toddler/.test(n)) return { minAge: 2, maxAge: 3 };
  if (/\bnursery\b|pre[- ]?kg\b|\bprekg\b|pre[- ]?primary/.test(n)) return { minAge: 2, maxAge: 4 };
  if (/\blkg\b|lower ?kg|jr\.? ?kg|junior ?kg|\bkg ?1\b|\bpp ?1\b/.test(n)) return { minAge: 3, maxAge: 5 };
  if (/\bukg\b|upper ?kg|sr\.? ?kg|senior ?kg|\bkg ?2\b|\bpp ?2\b|^kg$|kindergarten/.test(n)) return { minAge: 4, maxAge: 6 };
  let grade = null;
  const numbered = n.match(/^(?:grade|class|std\.?|standard|gr\.?|year)?\s*(\d{1,2})(?:st|nd|rd|th)?\b/);
  if (numbered) grade = Number(numbered[1]);
  else {
    const roman = n.match(/^(?:grade|class|std\.?|standard)?\s*([ivx]{1,4})\b/);
    if (roman && ROMAN[roman[1]]) grade = ROMAN[roman[1]];
  }
  if (!grade || grade < 1 || grade > 12) return null;
  return { minAge: grade + 4, maxAge: grade + 6 };
}

const isAge = (v) => Number.isInteger(v) && v >= 0 && v <= 30;

/** The class's band: its stored min/max, else the name's default, else null. */
function bandOf(classData) {
  const c = classData || {};
  if (isAge(c.minAge) && isAge(c.maxAge) && c.minAge <= c.maxAge) return { minAge: c.minAge, maxAge: c.maxAge };
  return defaultBand(c.name);
}

/** Problems with a class's own band settings, or null. */
function bandSettingsProblem(minAge, maxAge) {
  if (minAge == null && maxAge == null) return null;
  if (!isAge(minAge) || !isAge(maxAge)) return 'Enter ages between 0 and 30, or leave both empty.';
  if (minAge > maxAge) return 'The minimum age cannot be above the maximum age.';
  return null;
}

/** The school's cut-off as { month, day } (31 March by default). */
function cutoffOf(school) {
  const m = school && school.ageCutoffMonth;
  const d = school && school.ageCutoffDay;
  if (Number.isInteger(m) && m >= 1 && m <= 12 && Number.isInteger(d) && d >= 1 && d <= new Date(Date.UTC(2024, m, 0)).getUTCDate()) {
    return { month: m, day: d };
  }
  return { month: 3, day: 31 };
}

/** `yyyy-MM-dd` of the cut-off in `startYear` (29 February falls back to the 28th). */
function cutoffKey(startYear, cutoff) {
  const last = new Date(Date.UTC(startYear, cutoff.month, 0)).getUTCDate();
  const day = Math.min(cutoff.day, last);
  return `${startYear}-${String(cutoff.month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

/** Completed years and months between two `yyyy-MM-dd` keys. */
function ageParts(dobKey, onKey) {
  const b = parseKey(dobKey);
  const o = parseKey(onKey);
  if (!b || !o) return null;
  let months = (o.y - b.y) * 12 + (o.m - b.m) - (o.d < b.d ? 1 : 0);
  if (months < 0) months = 0;
  return { years: Math.floor(months / 12), months: months % 12 };
}

/** Completed years between two `yyyy-MM-dd` keys (negative when born after). */
function ageOn(dobKey, onKey) {
  const b = parseKey(dobKey);
  const o = parseKey(onKey);
  if (!b || !o) return null;
  return o.y - b.y - (b.m > o.m || (b.m === o.m && b.d > o.d) ? 1 : 0);
}

function display(key, pattern) {
  const p = parseKey(key);
  const f = typeof pattern === 'string' && /^(dd|MM|yyyy)([./ -])(dd|MM|yyyy)\2(dd|MM|yyyy)$/.test(pattern) ? pattern : 'dd/MM/yyyy';
  return f.replace('yyyy', String(p.y)).replace('MM', String(p.m).padStart(2, '0')).replace('dd', String(p.d).padStart(2, '0'));
}

/**
 * Checks a date of birth for a class.
 * Returns { hard } (refused), { warning, age, band } (needs an override reason) or null.
 */
function ageProblem({ dobKey, todayKey, band, cutoff, className, studentName, dateFormat }) {
  if (!parseKey(dobKey)) return { hard: 'Enter a valid date of birth.' };
  if (dobKey > todayKey) return { hard: 'The date of birth cannot be in the future.' };
  const ageToday = ageOn(dobKey, todayKey);
  if (ageToday < MIN_AGE) {
    const t = parseKey(todayKey);
    const latest = `${t.y - MIN_AGE}-${String(t.m).padStart(2, '0')}-${String(t.d).padStart(2, '0')}`;
    return { hard: `A student must be at least ${MIN_AGE} years old (born on or before ${display(latest, dateFormat)}).` };
  }
  if (!band || !cutoff) return null;
  const age = ageOn(dobKey, cutoff);
  if (age >= band.minAge && age <= band.maxAge) return null;
  const who = studentName || 'The child';
  const cls = className || 'This class';
  const p = ageParts(dobKey, cutoff);
  return {
    // "Kavin will be 4y 2m on 31/03/2027; Grade 1 needs 5–7 years."
    warning: `${who} will be ${p.years}y ${p.months}m on ${display(cutoff, dateFormat)}; ${cls} needs ${band.minAge}–${band.maxAge} years.`,
    age,
    band,
  };
}

const OVERRIDE_MIN = 3;
const OVERRIDE_MAX = 500;

/** The trimmed override reason, or an error message. */
function overrideReasonOf(v) {
  const r = typeof v === 'string' ? v.trim() : '';
  if (r.length < OVERRIDE_MIN) return { error: 'This age is outside the class range. Give a reason (at least 3 characters).' };
  if (r.length > OVERRIDE_MAX) return { error: `Keep the reason under ${OVERRIDE_MAX} characters.` };
  return { value: r };
}

/**
 * Loads what [ageProblem] needs for a class of a branch year: the band, the
 * cut-off key and the class name. Missing class or year: no band.
 */
async function classAgeContext(db, schoolId, branchId, academicYearId, classId, school) {
  const yearRef = db.collection('schools').doc(schoolId).collection('branches').doc(branchId).collection('academicYears').doc(academicYearId);
  const [yearSnap, classSnap] = await Promise.all([yearRef.get(), yearRef.collection('classes').doc(classId).get()]);
  if (!yearSnap.exists || !classSnap.exists) return { band: null, cutoff: null, className: null };
  const y = yearSnap.data();
  let startYear = null;
  if (typeof y.startDateKey === 'string' && parseKey(y.startDateKey)) startYear = Number(y.startDateKey.slice(0, 4));
  else if (y.startDate) {
    const d = typeof y.startDate.toDate === 'function' ? y.startDate.toDate() : new Date(y.startDate);
    // Stored as civil midnight; noon UTC lands on the right day for zones within +-12h.
    startYear = new Date(d.getTime() + 12 * 3600 * 1000).getUTCFullYear();
  }
  const c = classSnap.data();
  return {
    band: bandOf(c),
    cutoff: startYear ? cutoffKey(startYear, cutoffOf(school)) : null,
    className: typeof c.name === 'string' ? c.name : null,
  };
}

module.exports = {
  MIN_AGE,
  defaultBand,
  bandOf,
  bandSettingsProblem,
  cutoffOf,
  cutoffKey,
  ageOn,
  ageParts,
  ageProblem,
  overrideReasonOf,
  classAgeContext,
};
