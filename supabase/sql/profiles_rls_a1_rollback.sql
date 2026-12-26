-- Security Issue 15 — Phase A1 SAFE ROLLBACK
--
-- Guarantees:
--   - NEVER restores the open "Admin can update any profile" (USING true) policy.
--   - NEVER restores anonymous INSERT/UPDATE/DELETE access on public.profiles.
--   - NEVER deletes data or drops public.profiles.
--   - Keeps self-approval blocked even after rollback (status unchanged in WITH CHECK,
--     and self-insert forced to status = 'pending').
--   - Removes client-side admin UPDATE policy and is_admin() / trigger so admin
--     approvals can still be performed safely via Dashboard / service_role.

BEGIN;

-- Ensure open policy stays removed and anon stays read-only.
DROP POLICY IF EXISTS "Admin can update any profile" ON public.profiles;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.profiles FROM anon;
GRANT SELECT ON TABLE public.profiles TO anon, authenticated, service_role;
GRANT INSERT, UPDATE ON TABLE public.profiles TO authenticated, service_role;

-- Remove A1 admin policy and status trigger/function.
DROP POLICY IF EXISTS "Admins can update any profile" ON public.profiles;
DROP TRIGGER IF EXISTS protect_profile_status ON public.profiles;
DROP FUNCTION IF EXISTS public.protect_profile_status();

-- Keep self-insert forced to pending.
DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
CREATE POLICY "Users can insert their own profile"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id AND status = 'pending');

-- Keep self-update safe without the trigger: status must match existing row.
DROP POLICY IF EXISTS "Users can update their own profile" ON public.profiles;
CREATE POLICY "Users can update their own profile"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (
    auth.uid() = id
    AND status = (SELECT p.status FROM public.profiles p WHERE p.id = auth.uid())
  );

-- Safe to drop now that no policy or trigger references is_admin().
DROP FUNCTION IF EXISTS public.is_admin();

COMMIT;
