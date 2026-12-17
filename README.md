# Konneqta Teams

The standalone web app for creating and managing Konneqta team workspaces. It
uses the same Supabase project as Konneqta so a person can use one account for
their personal profile and organization memberships.

## Local setup

1. Install dependencies with `pnpm install`.
2. Copy `.env.example` to `.env.local`.
3. Set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`
   to the values from the **same Supabase project used by Konneqta**. The key
   is a public/publishable key; never put a service-role key in this app.
4. In Supabase **Authentication → URL Configuration → Redirect URLs**, add
   both callback URLs:
   - `http://localhost:3001/auth/callback`
   - `https://teams.konneqta.com/auth/callback`
5. In **Authentication → Sign In / Providers → Google**, enable Google. In the
   Google Cloud OAuth client, add the Supabase callback URL shown by Supabase
   as an authorized redirect URI. Google should return to Supabase; Supabase
   then returns to the Teams callback above.
6. Start the app with `pnpm dev` (this project runs on port `3001`).

Keep the Supabase **Site URL** set to the existing Konneqta production URL.
Teams passes its own callback URL during sign-in. If that callback is missing
from Supabase's **Redirect URLs** allowlist, Supabase may fall back to its Site
URL, which sends the Google response to the Konneqta homepage instead of this
app. After adding the callback URLs, try Google sign-in again from
`http://localhost:3001`.

The local Supabase values can be found in Konneqta's existing `.env.local`.
Never commit `.env.local` or put a service-role key in this app.

## Shared Supabase database

The Teams workspace tables live in the same Supabase project as Konneqta. Run
`supabase/functions/teams-setup.sql` in the SQL Editor, then
`supabase/functions/teams-organization-settings.sql` for workspace settings
updates.

Both scripts are safe to re-run: the setup script also upgrades an existing
Teams schema in place (it never deletes workspace data). It may trigger
Supabase's destructive-operation warning because it recreates policies and
re-adds constraints; that is expected. The schema now includes:

- `organizations.created_by` with `on delete set null`, so deleting an auth
  account never destroys a workspace (it only anonymizes the creator).
- A unique partial index plus a `BEFORE DELETE/UPDATE` guard that block
  removing or demoting the last `owner` of a workspace. A sole owner must
  transfer ownership before their account can be deleted (Supabase Dashboard
  user deletion will fail until then). Deleting a whole workspace is still
  allowed.
- Explicit revokes of direct `INSERT`/`UPDATE`/`DELETE` on both tables:
  clients can only read; all writes go through the `security definer` RPCs.
- Input validation with clear error messages in the create/update RPCs, a
  database-enforced creation rate limit (one workspace per account per minute,
  five per account; surfaces as SQLSTATE `54000` → HTTP 429), and a
  `organization_slug_available` RPC used by the signup wizard's inline
  availability check (`GET /api/teams/organizations/slug-available?slug=…`).

Employee management (invites, role changes, removal) is not implemented yet;
when it is, it must use new permission-checked RPCs — direct table writes are
already revoked for every client role.

## Checks

- `pnpm lint`
- `pnpm type-check`
- `pnpm build`
