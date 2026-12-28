-- Security Issue 15 — Phase E (PROPOSAL — DO NOT APPLY WITHOUT APPROVAL)
-- Scope:
--   1. public.is_approved() helper + server-side approval gating for
--      INSERT / UPDATE / upload policies on social tables & storage.
--      - DELETE policies remain available to owners even if pending/rejected.
--      - SELECT policies remain unchanged.
--      - avatars bucket policies remain unchanged (owners can update avatars
--        while pending).
--   2. Folder-prefix ownership enforcement on post-images and stories uploads.
--   3. Storage bucket file_size_limit & allowed_mime_types.
--   4. Revoke (do NOT drop) EXECUTE on 12 unused SECURITY DEFINER functions
--      and handle_new_user(), and set fixed search_path = public on each.
--   5. Fix default privileges for role postgres: revoke EXECUTE on functions
--      from PUBLIC, anon, authenticated both globally and in schema public.

BEGIN;

-- ============================================================================
-- 1. Approval helper
-- ============================================================================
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
  );
$$;

REVOKE ALL ON FUNCTION public.is_approved() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_approved() TO authenticated, service_role;

-- ============================================================================
-- 2. Social table RLS policies (require approval for INSERT & UPDATE only)
--    DELETE stays owner-only without approval gate. SELECT unchanged.
-- ============================================================================

-- posts
DROP POLICY IF EXISTS "Users can create their own posts" ON public.posts;
CREATE POLICY "Users can create their own posts"
  ON public.posts
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can update their own posts" ON public.posts;
CREATE POLICY "Users can update their own posts"
  ON public.posts
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id AND public.is_approved())
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can delete their own posts" ON public.posts;
CREATE POLICY "Users can delete their own posts"
  ON public.posts
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- comments
DROP POLICY IF EXISTS "Users can create comments" ON public.comments;
CREATE POLICY "Users can create comments"
  ON public.comments
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can update their own comments" ON public.comments;
CREATE POLICY "Users can update their own comments"
  ON public.comments
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id AND public.is_approved())
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can delete their own comments" ON public.comments;
CREATE POLICY "Users can delete their own comments"
  ON public.comments
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- likes
DROP POLICY IF EXISTS "Users can like posts" ON public.likes;
CREATE POLICY "Users can like posts"
  ON public.likes
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can unlike posts" ON public.likes;
CREATE POLICY "Users can unlike posts"
  ON public.likes
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- dislikes
DROP POLICY IF EXISTS "Users can dislike posts" ON public.dislikes;
CREATE POLICY "Users can dislike posts"
  ON public.dislikes
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can remove dislikes" ON public.dislikes;
CREATE POLICY "Users can remove dislikes"
  ON public.dislikes
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- follows
DROP POLICY IF EXISTS "Users can follow others" ON public.follows;
CREATE POLICY "Users can follow others"
  ON public.follows
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = follower_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can unfollow others" ON public.follows;
CREATE POLICY "Users can unfollow others"
  ON public.follows
  FOR DELETE
  TO authenticated
  USING (auth.uid() = follower_id);

-- stories
DROP POLICY IF EXISTS "Users can create own stories" ON public.stories;
CREATE POLICY "Users can create own stories"
  ON public.stories
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can delete own stories" ON public.stories;
CREATE POLICY "Users can delete own stories"
  ON public.stories
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- story_likes
DROP POLICY IF EXISTS "Users can like stories" ON public.story_likes;
CREATE POLICY "Users can like stories"
  ON public.story_likes
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_approved());

DROP POLICY IF EXISTS "Users can unlike stories" ON public.story_likes;
CREATE POLICY "Users can unlike stories"
  ON public.story_likes
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- story_views
DROP POLICY IF EXISTS "Users can insert own views" ON public.story_views;
CREATE POLICY "Users can insert own views"
  ON public.story_views
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = viewer_id AND public.is_approved());

-- ============================================================================
-- 3. Storage policies (own folder + approval for INSERT/UPDATE on post-images
--    and stories; DELETE stays owner-only without approval gate; avatars kept)
-- ============================================================================

-- post-images
DROP POLICY IF EXISTS "Users can upload post images" ON storage.objects;
CREATE POLICY "Users can upload post images"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'post-images'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_approved()
  );

DROP POLICY IF EXISTS "Users can update their own post images" ON storage.objects;
CREATE POLICY "Users can update their own post images"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'post-images'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_approved()
  )
  WITH CHECK (
    bucket_id = 'post-images'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_approved()
  );

-- stories
DROP POLICY IF EXISTS "Users can upload stories" ON storage.objects;
CREATE POLICY "Users can upload stories"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'stories'
    AND (storage.foldername(name))[1] = (auth.uid())::text
    AND public.is_approved()
  );

-- Note: "Users can delete their own post images", "Users can delete own story files",
-- and all "avatars" policies are intentionally left unchanged.

-- ============================================================================
-- 4. Storage bucket file size limits and allowed MIME types
-- ============================================================================
UPDATE storage.buckets
SET
  file_size_limit = 5242880, -- 5 MiB (unchanged)
  allowed_mime_types = ARRAY[
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/heic',
    'image/heif'
  ]
WHERE id = 'avatars';

UPDATE storage.buckets
SET
  file_size_limit = 8388608, -- 8 MiB (unchanged)
  allowed_mime_types = ARRAY[
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/heic',
    'image/heif'
  ]
WHERE id = 'post-images';

UPDATE storage.buckets
SET
  file_size_limit = 52428800, -- 50 MiB (matches app CreateStorySheet limit)
  allowed_mime_types = ARRAY[
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/heic',
    'image/heif',
    'video/mp4',
    'video/quicktime'
  ]
WHERE id = 'stories';

-- ============================================================================
-- 5. Lock down unused SECURITY DEFINER functions & handle_new_user()
--    (REVOKE only — do NOT drop; pin search_path = public)
-- ============================================================================
ALTER FUNCTION public.handle_new_user() SET search_path = public;
ALTER FUNCTION public.get_dislike_count(uuid) SET search_path = public;
ALTER FUNCTION public.get_feed_posts(uuid, integer, integer) SET search_path = public;
ALTER FUNCTION public.get_follower_count(uuid) SET search_path = public;
ALTER FUNCTION public.get_followers(uuid) SET search_path = public;
ALTER FUNCTION public.get_following(uuid) SET search_path = public;
ALTER FUNCTION public.get_following_count(uuid) SET search_path = public;
ALTER FUNCTION public.get_like_count(uuid) SET search_path = public;
ALTER FUNCTION public.get_post_count(uuid) SET search_path = public;
ALTER FUNCTION public.get_unread_notification_count(uuid) SET search_path = public;
ALTER FUNCTION public.user_dislikes_post(uuid, uuid) SET search_path = public;
ALTER FUNCTION public.user_follows(uuid, uuid) SET search_path = public;
ALTER FUNCTION public.user_likes_post(uuid, uuid) SET search_path = public;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_dislike_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_feed_posts(uuid, integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_follower_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_followers(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_following(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_following_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_like_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_post_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_unread_notification_count(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.user_dislikes_post(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.user_follows(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.user_likes_post(uuid, uuid) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.handle_new_user() TO service_role;
GRANT EXECUTE ON FUNCTION public.get_dislike_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_feed_posts(uuid, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_follower_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_followers(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_following(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_following_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_like_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_post_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_unread_notification_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.user_dislikes_post(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.user_follows(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.user_likes_post(uuid, uuid) TO service_role;

-- ============================================================================
-- 6. Tighten default function privileges for role postgres
--    Global (no IN SCHEMA) removes Postgres's implicit PUBLIC execute grant.
--    Schema-scoped overrides Supabase's explicit anon/authenticated grants.
-- ============================================================================
ALTER DEFAULT PRIVILEGES FOR ROLE postgres
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;

COMMIT;
