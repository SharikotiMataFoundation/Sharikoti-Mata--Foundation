# Shared RecordBook frontend migration plan

Status: design/checklist only. This document does not change the running app, Supabase, authentication users, or existing records.

## Current implementation verified in index.html

- The app loads and saves the complete `regs` array in browser localStorage (`smf_recordbook_v3`).
- When authenticated, it reads/writes one JSON blob per Auth user in `public.smf_recordbook_cloud`.
- Realtime listens only to that user's row in the legacy blob table.
- The sign-up button is public and creates ordinary Supabase Auth accounts; it does not assign a Foundation role.
- The default local data contains a sample Director row with a masked mobile number. It must not be treated as a verified live employee record.
- Register rows are arrays. Optional photo and document attachments are stored as data URLs after the visible columns.

## Target architecture already proposed by PRs #3 and #4

- `smf_foundations`: Foundation identity.
- `smf_foundation_members`: active role membership (director, ceo, employee, district_rep).
- `smf_foundation_registers`: shared register definitions.
- `smf_foundation_records`: one row per register entry, with register key, owner, optional district, and JSON record data.
- `smf_foundation_imports`: one-time import markers.

The legacy `smf_recordbook_cloud` table must remain untouched until the shared migration is proven and backed up.

## Required frontend migration sequence

1. **Preflight and backup**
   - Require an authenticated user and a matching active Foundation membership before loading shared data.
   - Fetch the Foundation row and role; fail closed if either is missing.
   - Never initialize a shared session by uploading local defaults.
   - Download a timestamped JSON backup of the Director's legacy cloud blob and the Director's local data before import.
   - Do not silently choose between conflicting local and cloud copies. Show counts and require an explicit Director choice if both contain distinct data.

2. **Load shared register definitions**
   - Fetch `smf_foundation_registers` for the Foundation.
   - Preserve each register's stable `register_key`, display name, column order, and custom register definitions.
   - Do not recreate missing definitions from local defaults in an employee session.
   - The Director may create/update definitions; employees see only definitions returned by the server.

3. **Load and map shared records**
   - Fetch all rows allowed by RLS from `smf_foundation_records`.
   - Map each JSON `record_data` to the existing row-array UI format without dropping unknown fields or attachment values.
   - Preserve record IDs separately from row indexes; row indexes are not stable identifiers.
   - Director-created/imported legacy rows are owned by the Director unless the Director explicitly reassigns them.
- Confirmed Foundation access decision: CEO has the same record visibility as an employee—CEO can read only records they own and add new records for themselves. CEO cannot see all Foundation records.
   - Non-director inserts must set `owner_user_id = auth.uid()` and `created_by = auth.uid()`; district representatives must use their assigned `district_code`.
   - Only Director can update/delete records under the current proposed RLS rules. Hide edit/delete controls for non-directors as a usability measure, while relying on RLS as the actual security boundary.

4. **Safe one-time legacy import**
   - Import only the authenticated Director's legacy cloud blob after confirming it belongs to the Foundation Director account.
   - Exclude known sample/demo rows unless the Director explicitly confirms they are real records; in particular, do not assume the seeded sample employee row is genuine.
   - Import register definitions first, then records, then write the import marker only after server-side counts match.
   - Make imports idempotent. A retry must not duplicate records.
   - Do not import a different user's personal legacy blob into the Foundation.
   - Keep the original legacy blob and local backup unchanged for rollback.

5. **Write and realtime behavior**
   - Insert one shared record row per new register entry; use the returned database ID in the UI.
   - Do not upsert the entire register or entire Foundation dataset from the browser.
   - Do not let a local `persist()` call trigger the legacy blob save once shared mode is active.
   - Subscribe to shared register/record changes; ignore the current user's own echoed event where appropriate and reconcile by stable database ID.
   - On network failure, show a clear unsynced state; never claim cloud sync succeeded until the server confirms it.

6. **Authentication and employee provisioning**
   - Remove public self-signup from the production UI. A new Auth user without an active membership must not enter Foundation data.
   - Supabase password login currently requires an email address. Mobile-number-only login is not implemented by the existing app and cannot be safely promised without a secure identity mapping and server-side provisioning.
   - Do not put the Supabase service-role key in browser code.
   - Before employee accounts are enabled, choose a secure provisioning method (for example, an authenticated Edge Function using server-side service-role credentials) and define how each employee receives/reset credentials without paid SMS.
   - Director alone may assign role and district; clients must not be allowed to self-select or elevate their role.

## Director permission manager UI prototype

- `index.html` now contains a Director-only permission manager, gated by an active `director` membership lookup.
- The Director can explicitly publish the current browser's register names/column definitions to `smf_foundation_registers`; this action does not upload record rows or attachments.
- The Director can select an active CEO/employee/district representative and save View/Add grants in `smf_foundation_register_permissions`.
- Member options currently show role and a shortened Auth user ID because the current membership schema does not store a display name. A future secure provisioning flow should add and maintain member display names.
- The UI does not activate shared record loading/saving, does not import legacy data, and does not disable the old per-user JSON sync. It is a gated prototype pending SQL application and end-to-end RLS tests.

## Security and schema items to resolve before enabling employees

- Confirmed access rule: CEO and employee can read only their own records and add records for themselves. Neither can edit/delete records; only the Director can update/delete. The Director can see all Foundation records.
- Confirm which register keys each employee role may read/add. The current membership schema does not contain per-register permissions.
- District representative access is restricted by owner and assigned district, but the frontend must identify the correct district field for each district register and prevent arbitrary client-supplied district values. RLS must remain authoritative.
- Review membership policies for role changes, deactivation, and preventing unauthorized Director promotion.
- Verify that register definitions cannot be created or modified by non-directors.
- Large photo/PDF data URLs can make JSON rows and realtime payloads large. Preserve them during initial compatibility work; plan a separate private Supabase Storage migration with authenticated access and size limits rather than silently dropping attachments.
- Add automated SQL/RLS tests for unauthenticated users, non-members, Director, CEO, employee, and district representative before production rollout.

## Acceptance checklist

- [ ] Director can see all Foundation registers and records across devices.
- [ ] Director can create/edit/delete records and manage membership.
- [ ] CEO can read/add own records only; cannot see other users' records or edit/delete records.
- [ ] Employee can see only permitted registers and their own records, and can add records only for themselves; employee cannot edit/delete records.
- [ ] District representative can see/add only own records within assigned district.
- [ ] CEO can read only own records and add own records; CEO cannot read other users' records or edit/delete any record.
- [ ] No public signup grants Foundation access.
- [ ] No service-role secret is shipped to the browser.
- [ ] Existing records, custom columns, and photo/PDF attachments survive round-trip tests.
- [ ] Import counts reconcile and duplicate import is prevented.
- [ ] Realtime changes reconcile across two authenticated devices.
- [ ] Legacy backup is retained and rollback is documented.
- [ ] Production SQL, merge, and deployment are separately approved by the Foundation Director.

## Current release boundary

PRs #3 and #4 are still proposals. This plan is a documentation-only step. No SQL has been run, no Auth users or memberships have been created, no legacy data has been imported, and no live website deployment has been made.
