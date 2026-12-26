-- Security Issue 15 — Phase A1 (URGENT)
-- Scope ONLY:
--   1. public.is_admin()
--   2. public.profiles grants & RLS policies (removes open UPDATE policy & anon writes)
--   3. public.protect_profile_status() BEFORE UPDATE trigger
--
-- Does NOT create email_change_requests (deferred to A2).
-- Does NOT touch notifications, push secrets, fcm_token, or posts (Phases B–E / Issue 13).
-- Do NOT apply to production without approval.

BEGIN;

-- 1. Authoritative server-side admin check (reads confirmed email from auth.users,
--    NOT spoofable raw_user_meta_data).
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM auth.users u
    WHERE u.id = auth.uid()
      AND u.email_confirmed_at IS NOT NULL
      AND lower(u.email) = ANY (ARRAY['rekt11.cam@gmail.com'])
  );
$$;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated, service_role;

-- 2. Remove the open UPDATE policy and lock down grants on public.profiles.
DROP POLICY IF EXISTS "Admin can update any profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can update their own profile" ON public.profiles;
DROP POLICY IF EXISTS "Admins can update any profile" ON public.profiles;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.profiles FROM anon;
GRANT SELECT ON TABLE public.profiles TO anon, authenticated, service_role;
GRANT INSERT, UPDATE ON TABLE public.profiles TO authenticated, service_role;

-- Self-inserted profiles must start as pending.
CREATE POLICY "Users can insert their own profile"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id AND status = 'pending');

-- Users can update only their own profile (status & id changes blocked by trigger).
CREATE POLICY "Users can update their own profile"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- Only verified admins can update other users' profiles (e.g. approve/reject).
CREATE POLICY "Admins can update any profile"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 3. Trigger enforcing that non-admins cannot change profiles.status or profiles.id.
--    Note: markOwnProfilePending() on signup writes 'pending' -> 'pending', which
--    has NEW.status IS NOT DISTINCT FROM OLD.status and passes cleanly.
CREATE OR REPLACE FUNCTION public.protect_profile_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'Cannot change profile id' USING ERRCODE = '42501';
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status
     AND current_user IN ('anon', 'authenticated')
     AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only admins can change profile status'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS protect_profile_status ON public.profiles;
CREATE TRIGGER protect_profile_status
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_profile_status();

COMMIT;
