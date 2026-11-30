# School Setup validation (server-enforced)

QA batch SET-01 (Settings). Each rule is checked in the form (the message sits
under the field and the form scrolls to it), and again on the server, so it
cannot be bypassed through the API. The checks need other documents or would
not fit in `firestore.rules` at the release size limit, so these writes are
**callables** (`functions/school_setup.js`) and the rules deny the matching
client writes.

| Callable | Replaces the client write to | Server rule |
|---|---|---|
| `saveSchoolProfile` | `schools/{s}` profile fields | Phone and alternate phone, PIN, website, email (SET-01-DEF-05). The country is not a profile field: it follows Regional settings (OBS-05). |
| `saveBranch` | `branches/{b}` create / edit | Same contact checks (DEF-09); unique name and code; never the status. |
| `setBranchStatus` | `branches/{b}.status` | Never the last active branch; a reason of 3-500 characters; `dryRun` returns the active classes, staff and students (DEF-03). Stores `statusReason`, `statusChangedBy`, `statusChangedAt`. |
| `createSchoolYear` / `setSchoolYearArchived` | `schools/{s}/academicYears` | End after start, at most 13 months, no overlap with a non-archived year; restoring a year re-checks overlap (DEF-04, OBS-05). |
| `updateAcademicYear` | `branches/{b}/academicYears/{y}` | One current (ACTIVE) year per branch. Making another year current is refused with `CURRENT_YEAR_EXISTS` until the user confirms (`makeCurrent: true`); the previous year is then CLOSED in the same transaction. Older branch-only years keep editable dates, checked for overlap and length. |
| `saveHoliday` | `.../academicYears/{y}/holidays` | Both days inside the year; the last day on or after the first; at most 366 days; no duplicate name on the same day (DEF-06). |
| `setClassStatus` | `classes/{c}.status`, `sections/{s}.status` | A class or section with active students cannot be deactivated. The message names the count and any linked timetables, fee structures and exams. `dryRun` gives the same list for the confirmation (DEF-07). |

Errors come back as `details.cause` (a user-facing message in the school's
date format) and `details.keys` (the field or condition). The app maps them in
`lib/core/errors/setup_callable.dart` to a `ValidationFailure(keys:)`, which
`ServerFieldErrors` (`lib/shared/forms`) places under the named field.

## Phone and postal-code rules (one validator)

`Validators.phone` / `normalizePhone` / `postalCode` / `website`
(`lib/core/validators/validators.dart`), mirrored by
`functions/contact_validation.js`:

- **School country IN:** 10 digits not starting with 0, optionally after
  `+91`; spaces, hyphens and brackets are ignored. Stored as
  `+91XXXXXXXXXX`. A PIN is exactly 6 digits and does not start with 0.
- **Other countries:** the loose international check (7-15 digits); a postal
  code is 3-10 letters, digits, spaces or hyphens.

## UI-only items

- **Weekly offs (OBS-03):** until the branch has saved its weekly offs, the
  button reads "Confirm defaults". Saving marks the setup checklist step Done.
- **Holiday on weekly offs (OBS-04):** a warning such as "28/11/2026 is
  already a weekly off (Saturday). Save anyway?". The holiday can still be
  saved.
- **Tap targets (DEF-08):** the contextual Help icon is a fixed 48x48 target
  and the `SectionPage` primary action is at least 48 px high, on every
  settings page.
- **No school years yet (OBS-01):** the "Open a school year" dialog waits for
  the school's years to load. It then says "No school years yet" and links to
  Add a school year, or explains that every year is archived.

## Deploy order

1. Deploy the functions first, so the callables exist.
2. Then release the app.
3. Then deploy the built rules (`tool/deploy_rules.sh`).

An app build from before this change still writes these documents directly,
so after the rules deploy those edits fail with a permission error.
