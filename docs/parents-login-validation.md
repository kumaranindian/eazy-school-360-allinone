# Admissions, parents and parent login: validation and fixes

QA batch ADM-01, STU-02 and PAR-01, with STF-01-DEF-05 and STF-01-DEF-06. As
in `docs/school-setup-validation.md`, each rule is checked in the form (the
message sits under the field) and again on the server.

## Admissions

| ID | Rule | Where |
|---|---|---|
| ADM-01-DEF-01 | The class age band of Students, with the same functions: `functions/age_rules.js` and `AgeBandRules`. A future birth date or a child under 2 is refused; the date pickers also stop 2 years back. Outside the band the warning reads "Kavin will be 4y 2m on 31/03/2027; Grade 1 needs 5–7 years." and the admin goes on with a reason. The reason is stored as `ageCheck` on the enquiry and application. Conversion carries the date of birth, and the reason as `ageOverrideReason`, to the student. | `createAdmissionEnquiry`, `updateAdmissionEnquiry`, `updateAdmissionApplication`, `convertAdmissionToStudent` |
| ADM-01-OBS-01 | Guardian mobiles use the shared phone rule: for India, 10 digits, optionally after +91 or a leading 0. Emails use the shared email rule. The forms check both before submitting. The server returns readable text ("Guardian 1 · Mobile: enter a 10-digit mobile number") and the field keys (`guardians.0.phone`), which the forms place under the field. An internal path is never shown. | `admission.js` `invalidFields` / `fieldLabel` |
| ADM-01-OBS-02 | Each required document can be **Upload file** or **Verified original in person**. The second records who, when and an optional note, counts towards "documents complete", and appears in the history as "verified in person". | `recordAdmissionDocumentInPerson` (one per type, open applications only) |

## Parents

- **STU-02-DEF-02, email of a parent with a login:**
  - While the login is on, the email is how the parent signs in. The form shows it read-only: "Ravi signs in with this email. Use 'Change sign-in email' or disable the login first."
  - The Firestore rules refuse changing or clearing it (`signInLocked`, which reads `users/{uid}.login.enabled`). They also refuse removing or moving `linkedUserId` from the app.
- **Change sign-in email** (`changeSignInEmail`, `functions/sign_in_email.js`):
  - Checks that the new email is valid, not used by another parent of the school, and not another account's.
  - Then changes the Auth user, the profile and the parent record together, keeping the old address in `previousEmails`. It revokes every session, moves the `parentEmails` reservation and writes `SIGN_IN_EMAIL_CHANGED` to `authAudit`.
- **Disabling a login:** `setLoginAccess` with `enabled: false` now also disables the Auth user, and enabling it turns it back on.
- **Parent edit form:** it now keeps the fields it does not show (photo, address line 2, state, country, PIN). Before, saving an edit wiped them.

### Clean-up of old duplicates (Run 1 double-admit)

```
node tool/dedupe_parents.js --project <id> [--school <id>] [--report plan.json]          # dry run
node tool/dedupe_parents.js --project <id> [--school <id>] --apply [--yes for prod]     # writes
```

The logic is in `tool/parent_dedupe.js`, covered by `tool/parent_dedupe.test.js`.

**Merging duplicates.** Parent records of one branch with the same email (case-insensitive) are merged.
- The record with the login is kept. A set where more than one record has a login is reported and left for a person to decide.
- Every child link of a duplicate is copied to the kept record with the same flags (`mergedFrom`). The old link becomes INACTIVE with `mergedInto`.
- The duplicate becomes INACTIVE with `mergedInto`, and its email moves to `mergedEmail`.
- The kept record's `parentAccess` takes the union of both, and the email reservation names the kept record.

**Restoring orphaned emails.** A parent with a login but no email gets the login's email back, unless another parent now holds it (reported).

Nothing is deleted. Each change is one batch with an `authAudit` entry (`PARENT_MERGED`, `PARENT_EMAIL_RESTORED`, source SCRIPT), and a re-run finds nothing more to do. **Run the dry run first and attach its report.**

## Parent and staff login

| ID | Fix |
|---|---|
| PAR-01-DEF-02, STF-01-DEF-05 | "Choose your own password" asks for the temporary password and applies the registration rule: 8+ characters with a letter and a number. A new password equal to the temporary one is refused ("Choose a password different from the temporary one.") in the form and by `changeInitialPassword`. The callable first checks the temporary password with a sign-in through Firebase Auth (`WEB_API_KEY` in `functions/.env`; without it only the comparison is made). The flag is cleared only after the change succeeds. |
| PAR-01-DEF-01, STF-01-DEF-06 | The router checks `login.mustChangePassword` before the "signed in → dashboard" step, so `/change-password` opens straight after sign-in. Every other route leads back to it. The rules (`activeAndAllowed`) and the callables (`access.loginAllowed`) refuse a password session that still has the flag. Only the school and branch documents stay readable, for routing (`pwdPending`). A Google or phone-code sign-in never used the temporary password and is not held back. |
| PAR-01-DEF-03 | A wrong password or an unknown user both show "Incorrect email or password." (including the newer `invalid-login-credentials` code). A rate limit shows "Too many attempts, try again later." The message appears under the password; the email stays and the password is cleared. |
| PAR-01-OBS-01 | The login fields are `username` and `current-password` for autofill, and nothing is pre-filled. The password is cleared after use and the autofill context is finished, as before. Sign-out also resets the profile, school and sign-in state held in memory. |
| PAR-01-OBS-02 | The parent Fees card shows "No fees billed yet" when there are no invoices (void ones don't count), and "All paid" only when invoices exist and nothing is due. Otherwise it shows the amount due and "Next due dd/MM/yyyy" (or the overdue amount). |
| PAR-01-TC-22 | Class teachers accept parent messages by default. This is the school setting "Parents can message class teachers" (`schools.parentsMessageClassTeachers`, default on). The server keeps `messageContacts` from the assignments (`teacher_access.js`), together with teacherAccess. A teacher's switch "Accept messages from parents" (on the Messages screen and on My profile) is their own choice: off opts out, on also opens their subjects. When no teacher is available the parent sees the school office phone and email. |

## Deploy order

1. Set `WEB_API_KEY` in `functions/.env.<project>`.
2. Deploy the functions.
3. Run `refreshTeacherAccess` for each branch, so the class-teacher message contacts exist.
4. Release the app.
5. Deploy the built rules.
6. Run `tool/dedupe_parents.js`: the dry run first, then `--apply`.

Note: an older app build cannot change a temporary password after this deploy, because the callable now needs the temporary password as well.
