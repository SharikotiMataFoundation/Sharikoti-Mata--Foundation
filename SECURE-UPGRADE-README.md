# SMF RecordBook secure-upgrade (staging)

This branch contains a **staged security foundation**, not a deployed replacement for the live app.

## Files
- `supabase-setup.sql`: creates separate profile and per-owner record tables with RLS. Existing tables and records are not modified.
- `supabase/functions/create-employee/index.ts`: authenticated Director-only employee provisioning; uses a server-side service-role secret.
- The current app still uses its older whole-register cloud JSON model. It must be migrated to the new per-record table before employee isolation is complete.

## Safe rollout order
1. Export a Supabase backup and download the current GitHub repository.
2. Inspect the Director Auth user UUID in Supabase Authentication. Do not guess it.
3. Run `supabase-setup.sql` in SQL Editor.
4. Replace the bootstrap comment at the bottom with the verified Director UUID and actual Director mobile, then run that one insert.
5. Deploy the Edge Function and set secrets `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`. Never place the service-role key in `index.html`.
6. Disable public signups in Supabase Auth. Confirm the project's email-confirmation settings and test a new employee account.
7. Update and test the app's data layer to read/write `smf_foundation_records` before enabling employee access.

## Important limitations
- No existing data is copied, deleted, or migrated by these files.
- No live Supabase settings or production website have been changed.
- Mobile login UI and data migration are not yet implemented. The synthetic email convention in the Edge Function is intended for a future client login flow.
- Do not run this against production until the Director UUID and a restorable backup are confirmed.
