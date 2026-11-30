# Students: status, transfer, age and refresh rules

QA batch STU-01 (Students), with ADM-01-DEF-01, STF-01-DEF-04, FEE-05-DEF-02
and FEE-04-DEF-01. Each rule is checked in the form (the message sits under
the field) and again on the server.

## Status and transfer (callables)

`functions/student_lifecycle.js`. The rules deny the matching client writes:
a student's `status` / `statusChange*` fields, its `current*` placement, a
new main academic record for an existing student, and closing one.

| Callable | Rule |
|---|---|
| `changeStudentStatus` | **Left / Withdrawn / Passed out** (wire `LEFT`, `WITHDRAWN`, `GRADUATED`) need a date and a reason from the list, plus notes for "Other". The date cannot be in the future (school time zone), before the admission or before the current class started. In one transaction every open placement is closed with that end date (`WITHDRAWN`, or `COMPLETED` for Passed out) and the roll number and extra classes are cleared. History is kept. From that date the student is off the class registers (`EnrollmentEligibility` reads the placement end and `statusChangeDate`). `dryRun` returns the unpaid invoices: the app shows them as a warning and the change is never blocked. **Re-admit** (Active from a leaving status) needs a reason, a date on or after the leaving date, and a class and section; the roll number is unique there, or the next free one. **Inactive** keeps the placement. A student moved to another branch is changed there. Stored: `statusChangeReason` (label), `statusReasonCode`, `statusChangeNotes`, `statusChangeDate`, `statusChangedBy`, `statusChangedAt`. |
| `transferStudentPlacement` | Active students only. The current section is refused ("Arjun is already in Grade 1-A."). A reason is required. The date falls inside the target year and not before the current class started. The roll number is unique among the active students of the new section; left empty, the server gives the next free one. The old record is closed on that date as `TRANSFERRED` (section change) or `COMPLETED` (promotion), and the new record keeps `moveReason`. |

In the app, Transfer is shown only for active students. For a student who has
left, the status button becomes **Re-admit**. Every call goes to the central
audit trail (`call_audit.js`).

## Age band (STU-01-DEF-03, ADM-01-DEF-01)

- **Class settings:** a minimum and maximum age per class (`minAge` / `maxAge`, whole years 0-30).
  - A new class is pre-filled from its name: Grade N gets N+4 to N+6, so Grade 1 is 5–7; UKG 4–6, LKG 3–5, Nursery 2–4.
  - Leave both empty for no range.
- **School profile:** the age cut-off day and month (`ageCutoffMonth` / `ageCutoffDay`), written by `saveSchoolProfile`. The default is 31 March of the academic year's start year.
- **Refused:** a birth date in the future, or a child under 2.
- **Outside the range:** a warning that the admin can override with a reason of 3-500 characters.

The same rule (`AgeBandRules` in Dart, `functions/age_rules.js` on the server) is applied in:

| Where | Enforced by |
|---|---|
| Admission wizard | `firestore.rules` `ageBandOk` on the student create; the student stores `ageOverrideReason`. |
| Admissions enquiries, applications, conversion | `createAdmissionEnquiry`, `updateAdmissionEnquiry`, `updateAdmissionApplication`, `convertAdmissionToStudent`. Outside the range they are refused with key `AGE_OUT_OF_RANGE` until `ageOverrideReason` is sent. The check is stored as `ageCheck`, and a reason is kept while the child and class stay the same. |
| Public enquiry form | Flags the enquiry (`ageCheck.outOfRange`) for staff instead of refusing it. |
| Bulk import | Refused ages fail the row. Rows outside the range are imported with the reason "Bulk import: age N is outside A–B." |

Known gap: the rules check only classes that store a range. Older classes
without one are checked by the app (from the name) and by the admission
callables, and are enforced in the rules once their class is saved in
Settings.

## Postal code and phones (STU-01-DEF-04)

The student PIN field uses the shared `Validators.postalCode`: 6 digits, not
starting with 0, for Indian schools. The rules check the same on the student
create and on a changed `postalCode`. The phone fields on the student, parent
and staff forms use the country-aware `Validators.phone`; their stored format
is unchanged.

## Lists refresh after a save (STU-01-DEF-02 and others)

**Shared cause:** `ReloadOnReturn` listened to go_router's route information
provider, which does not notify on a pop. So "Admit student", then the profile,
then the back arrow left the list on its first load. That showed as 0 students
when the branch was empty at first.

**Fix:** the mixin now listens to the router delegate and compares the top
route's matched location. That repairs every list using the mixin: Students,
Staff, Parents, Homework, Announcements and Exams.

The roster counts are now watched in the page's own build. The other two
screens:
- **Pay components:** shows a success message after each save.
- **Expense detail:** watches the expense inside its own `Consumer`, so the
  refresh after Approve or Pay reaches the page.

## Login access dialog (STU-01-OBS-03)

Only one "Give login access" dialog can be open: `showProvisionLoginsDialog`
returns null while one is showing, and Parents and Staff now open it through
that function. Done closes the whole flow.

## Deploy order

1. Deploy the functions first, so the callables exist.
2. Then release the app.
3. Then deploy the built rules (`tool/deploy_rules.sh`).

After the rules deploy, an older app build can no longer change a student's
status or class.
