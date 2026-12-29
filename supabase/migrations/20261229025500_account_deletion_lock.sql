-- Issue 18 — Server-enforced account deletion lock
-- Prevents any uploads or social writes once account deletion begins, and
-- prevents anon/authenticated callers (including admins) from clearing the lock.
-- Only service_role / postgres (via delete-own-account Edge Function) can set
-- or clear profiles.deletion_started_at.

BEGIN;

-- 1. Lock timestamp column on public.profiles (NULL = active account).
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS deletion_started_at timestamptz;

-- 2. Helper for policies that do not require status = 'approved' (e.g. avatars).
CREATE OR REPLACE FUNCTION public.is_not_deleting()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND deletion_started_at IS NULL
  );
$$;

REVOKE ALL ON FUNCTION public.is_not_deleting() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_not_deleting() TO authenticated, service_role;

-- 3. Update public.is_approved() so setting deletion_started_at immediately
--    blocks all INSERT/UPDATE on posts, comments, likes, dislikes, follows,
--    stories, story_likes, story_views, post-images, and stories storage.
CREATE OR REPLACE FUNCTION public.is_approved()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND status = 'approved'
      AND deletion_started_at IS NULL
  );
$$;

REVOKE ALL ON FUNCTION public.is_approved() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_approved() TO authenticated, service_role;

-- 4. Lock avatars INSERT/UPDATE once deletion starts (DELETE stays owner-only).
DROP POLICY IF EXISTS "Users can upload their own avatar" ON storage.objects;
CREATE POLICY "Users can upload their own avatar"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_not_deleting()
  );

DROP POLICY IF EXISTS "Users can update their own avatar" ON storage.objects;
CREATE POLICY "Users can update their own avatar"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_not_deleting()
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_not_deleting()
  );

-- 5. Fence in-flight storage uploads.
--    Storage authorizes an upload inside a savepoint, rolls that savepoint
--    back, writes the bytes, then upserts the object as superuser. A lock
--    taken only inside is_not_deleting() or is_approved() ends with the
--    savepoint, so the upsert can still commit after delete-own-account has
--    listed the bucket. This trigger runs on the upsert that persists the
--    row, share-locks that user's profile, and rejects the write when
--    deletion has started or the profile is already gone. The function's
--    UPDATE of deletion_started_at waits on that share lock, so the upload
--    commits before the bucket is listed.
-- >>> account_deletion_upload_fence
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC;

CREATE OR REPLACE FUNCTION private.reject_storage_write_during_account_deletion()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  owner_text text;
  owner_id uuid;
  locked_at timestamptz;
BEGIN
  IF NEW.bucket_id NOT IN ('avatars', 'post-images', 'stories') THEN
    RETURN NEW;
  END IF;

  owner_text := (storage.foldername(NEW.name))[1];
  IF owner_text IS NULL OR owner_text = '' THEN
    RETURN NEW;
  END IF;

  BEGIN
    owner_id := owner_text::uuid;
  EXCEPTION
    WHEN invalid_text_representation THEN
      RETURN NEW;
  END;

  SELECT deletion_started_at
    INTO locked_at
  FROM public.profiles
  WHERE id = owner_id
  FOR SHARE;

  IF NOT FOUND OR locked_at IS NOT NULL THEN
    RAISE EXCEPTION 'Account deletion in progress'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.reject_storage_write_during_account_deletion()
  FROM PUBLIC;

DO $grant_deletion_fence$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION private.reject_storage_write_during_account_deletion() FROM anon';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION private.reject_storage_write_during_account_deletion() FROM authenticated';
    GRANT USAGE ON SCHEMA private TO authenticated;
    GRANT EXECUTE ON FUNCTION private.reject_storage_write_during_account_deletion()
      TO authenticated;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    GRANT USAGE ON SCHEMA private TO service_role;
    GRANT EXECUTE ON FUNCTION private.reject_storage_write_during_account_deletion()
      TO service_role;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'supabase_storage_admin') THEN
    GRANT USAGE ON SCHEMA private TO supabase_storage_admin;
    GRANT EXECUTE ON FUNCTION private.reject_storage_write_during_account_deletion()
      TO supabase_storage_admin;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'supabase_admin') THEN
    GRANT USAGE ON SCHEMA private TO supabase_admin;
    GRANT EXECUTE ON FUNCTION private.reject_storage_write_during_account_deletion()
      TO supabase_admin;
  END IF;
END
$grant_deletion_fence$;

DROP TRIGGER IF EXISTS reject_storage_write_during_account_deletion
  ON storage.objects;
CREATE TRIGGER reject_storage_write_during_account_deletion
  BEFORE INSERT OR UPDATE ON storage.objects
  FOR EACH ROW
  EXECUTE FUNCTION private.reject_storage_write_during_account_deletion();
-- <<< account_deletion_upload_fence

-- 6. Prevent anon/authenticated (even admins) from modifying deletion_started_at.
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

  IF NEW.deletion_started_at IS DISTINCT FROM OLD.deletion_started_at
     AND current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'Cannot modify account deletion lock'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

COMMIT;
