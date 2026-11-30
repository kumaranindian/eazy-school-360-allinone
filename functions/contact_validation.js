'use strict';

// Email and phone checks shared by the platform callables. They mirror the
// app's `Validators.email` / `Validators.phone` (lib/core/validators) so the
// server refuses what the dialogs refuse, even from a modified client.

// Local part: RFC 5322 "atext" and single dots; domain: dot-separated labels
// of letters, digits and inner hyphens, ending in a 2+ letter TLD.
const EMAIL = /^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+(\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*@([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$/;

/** True for an address the app also accepts (RFC 5321: local part <= 64, whole <= 254). */
function isEmail(value) {
  if (typeof value !== 'string') return false;
  const e = value.trim();
  if (e.length > 254) return false;
  const at = e.lastIndexOf('@');
  if (at < 1 || at > 64) return false;
  return EMAIL.test(e);
}

const PHONE = /^\+?[0-9\-\s()]{7,20}$/;

/** True for a plausible phone number: digits, spaces, hyphens, brackets, one leading +, 7-15 digits. */
function isPhone(value) {
  if (typeof value !== 'string') return false;
  const p = value.trim();
  const digits = p.replace(/\D/g, '').length;
  return PHONE.test(p) && digits >= 7 && digits <= 15;
}

// ---- Country-aware checks (SET-01-DEF-05 / DEF-09, STU-01-DEF-04) ----------
// Mirrors `Validators.phone` / `Validators.normalizePhone` / `Validators.postalCode`
// / `Validators.website` in lib/core/validators/validators.dart. India (the school's
// countryCode, Regional settings) is strict; other countries keep the loose check.

const IN_PHONE_CHARS = /^\+?[0-9\s\-()]+$/;

/**
 * An Indian mobile or landline (with STD code): 10 digits not starting with 0,
 * optionally after +91; spaces, hyphens and brackets are ignored. Returns the
 * normalised `+91XXXXXXXXXX`, or null when it is not one.
 */
function indianPhone(value) {
  if (typeof value !== 'string') return null;
  const v = value.trim();
  if (!IN_PHONE_CHARS.test(v)) return null;
  let digits = v.replace(/\D/g, '');
  if (v.startsWith('+')) {
    if (!digits.startsWith('91')) return null;
    digits = digits.slice(2);
  } else if (digits.length === 11 && digits.startsWith('0')) {
    digits = digits.slice(1); // the trunk prefix: 098765 43210
  }
  return /^[1-9][0-9]{9}$/.test(digits) ? `+91${digits}` : null;
}

/**
 * A phone field as stored: `{ value }` (null for empty) or `{ error }`.
 * India: normalised to +91XXXXXXXXXX. Elsewhere: the loose isPhone check, trimmed.
 */
function normalizePhone(value, countryCode) {
  if (value === undefined || value === null || (typeof value === 'string' && !value.trim())) return { value: null };
  if (typeof value !== 'string') return { error: 'Enter a valid phone number.' };
  if (countryCode === 'IN') {
    const n = indianPhone(value);
    return n ? { value: n } : { error: 'Enter a 10-digit phone number (optionally starting with +91).' };
  }
  return isPhone(value) ? { value: value.trim() } : { error: 'Enter a valid phone number.' };
}

/** A postal code: India exactly 6 digits not starting with 0; elsewhere 3-10 letters, digits, spaces or hyphens. */
function isPostalCode(value, countryCode) {
  if (typeof value !== 'string') return false;
  const v = value.trim();
  if (countryCode === 'IN') return /^[1-9][0-9]{5}$/.test(v);
  return /^[A-Za-z0-9][A-Za-z0-9 -]{1,8}[A-Za-z0-9]$/.test(v);
}

/** An http(s) URL with a dotted host and no spaces. */
function isWebsite(value) {
  if (typeof value !== 'string') return false;
  const v = value.trim();
  if (v.length > 2048 || /\s/.test(v)) return false;
  let url;
  try {
    url = new URL(v);
  } catch (_) {
    return false;
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return false;
  return /^([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$/.test(url.hostname);
}

module.exports = { isEmail, isPhone, indianPhone, normalizePhone, isPostalCode, isWebsite };
