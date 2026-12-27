-- Security Issue 15 — Phase B: Lock down notifications & notification functions
-- Scope ONLY:
--   1. Ensure active notification trigger functions run as SECURITY DEFINER
--      with fixed search_path = public (so revoking EXECUTE on create_notification
--      does not break likes, dislikes, comments, replies, follows, or new posts).
--   2. Guard create_notification() and _notif_insert() with pg_trigger_depth() > 0.
--   3. Revoke EXECUTE on notification helper & trigger functions from PUBLIC, anon, authenticated.
--   4. Revoke direct INSERT (and anon ALL) on public.notifications and add WITH CHECK on UPDATE.
--
-- Does NOT drop trg_dispatch_push_on_notification or rotate secrets (Phase C).
-- Does NOT touch fcm_token / device_tokens (Phase D) or approval checks (Phase E).
-- Do NOT apply to production without approval.

BEGIN;

-- 1. Defense-in-depth trigger-only guard inside helper functions (preserving 5s dedupe).
CREATE OR REPLACE FUNCTION public._notif_insert(
  p_user_id uuid,
  p_actor_id uuid,
  p_type text,
  p_post_id uuid DEFAULT NULL::uuid,
  p_comment_id uuid DEFAULT NULL::uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF pg_trigger_depth() = 0 THEN
    RAISE EXCEPTION 'Direct call to _notif_insert is not allowed'
      USING ERRCODE = '42501';
  END IF;

  -- Never notify yourself.
  IF p_user_id IS NULL OR p_actor_id IS NULL OR p_user_id = p_actor_id THEN
    RETURN;
  END IF;

  INSERT INTO public.notifications (user_id, actor_id, type, post_id, comment_id)
  VALUES (p_user_id, p_actor_id, p_type, p_post_id, p_comment_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.create_notification(
  p_user_id uuid,
  p_actor_id uuid,
  p_type text,
  p_post_id uuid DEFAULT NULL::uuid,
  p_comment_id uuid DEFAULT NULL::uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF pg_trigger_depth() = 0 THEN
    RAISE EXCEPTION 'Direct call to create_notification is not allowed'
      USING ERRCODE = '42501';
  END IF;

  -- No self-notify
  IF p_user_id IS NULL OR p_actor_id IS NULL OR p_user_id = p_actor_id THEN
    RETURN;
  END IF;

  -- Idempotency window: ignore identical events within 5 seconds
  IF EXISTS (
    SELECT 1
    FROM public.notifications n
    WHERE n.user_id = p_user_id
      AND n.actor_id = p_actor_id
      AND n.type = p_type
      AND n.post_id IS NOT DISTINCT FROM p_post_id
      AND n.comment_id IS NOT DISTINCT FROM p_comment_id
      AND n.created_at > (timezone('utc', now()) - interval '5 seconds')
  ) THEN
    RETURN;
  END IF;

  INSERT INTO public.notifications (user_id, actor_id, type, post_id, comment_id)
  VALUES (p_user_id, p_actor_id, p_type, p_post_id, p_comment_id);
END;
$$;

-- 2. Make all active notification trigger functions SECURITY DEFINER with fixed
--    search_path so triggers keep working when caller lacks EXECUTE on helpers.
CREATE OR REPLACE FUNCTION public.notify_on_comment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  post_owner_id uuid;
  parent_comment_owner_id uuid;
BEGIN
  SELECT user_id INTO post_owner_id FROM public.posts WHERE id = NEW.post_id;

  IF NEW.parent_id IS NOT NULL THEN
    SELECT user_id INTO parent_comment_owner_id FROM public.comments WHERE id = NEW.parent_id;
    PERFORM public.create_notification(
      parent_comment_owner_id,
      NEW.user_id,
      'reply',
      NEW.post_id,
      NEW.id
    );
  ELSE
    PERFORM public.create_notification(
      post_owner_id,
      NEW.user_id,
      'comment',
      NEW.post_id,
      NEW.id
    );
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.notify_on_dislike()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  post_owner_id uuid;
BEGIN
  SELECT user_id INTO post_owner_id FROM public.posts WHERE id = NEW.post_id;
  PERFORM public.create_notification(
    post_owner_id,
    NEW.user_id,
    'dislike',
    NEW.post_id
  );
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.notify_on_follow()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.create_notification(
    NEW.following_id,
    NEW.follower_id,
    'follow'
  );
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.notify_on_like()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  post_owner_id uuid;
BEGIN
  SELECT user_id INTO post_owner_id FROM public.posts WHERE id = NEW.post_id;
  PERFORM public.create_notification(
    post_owner_id,
    NEW.user_id,
    'like',
    NEW.post_id
  );
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.notify_on_new_post()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT follower_id FROM public.follows WHERE following_id = NEW.user_id
  LOOP
    PERFORM public.create_notification(r.follower_id, NEW.user_id, 'new_post', NEW.id);
  END LOOP;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'notify_on_new_post failed: %', SQLERRM;
  RETURN NEW;
END;
$$;

-- 3. Revoke direct EXECUTE from PUBLIC, anon, and authenticated on notification
--    helper and trigger functions (PostgreSQL triggers still fire without caller EXECUTE).
REVOKE ALL ON FUNCTION public._notif_insert(uuid, uuid, text, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_notification(uuid, uuid, text, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_on_comment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_on_dislike() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_on_follow() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_on_like() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_on_new_post() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notify_send_push() FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public._notif_insert(uuid, uuid, text, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_notification(uuid, uuid, text, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.notify_on_comment() TO service_role;
GRANT EXECUTE ON FUNCTION public.notify_on_dislike() TO service_role;
GRANT EXECUTE ON FUNCTION public.notify_on_follow() TO service_role;
GRANT EXECUTE ON FUNCTION public.notify_on_like() TO service_role;
GRANT EXECUTE ON FUNCTION public.notify_on_new_post() TO service_role;
GRANT EXECUTE ON FUNCTION public.notify_send_push() TO service_role;

DO $$
BEGIN
  IF to_regprocedure('public.trg_notify_on_comment()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_notify_on_comment() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_notify_on_comment() TO service_role;
  END IF;
  IF to_regprocedure('public.trg_notify_on_dislike()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_notify_on_dislike() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_notify_on_dislike() TO service_role;
  END IF;
  IF to_regprocedure('public.trg_notify_on_follow()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_notify_on_follow() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_notify_on_follow() TO service_role;
  END IF;
  IF to_regprocedure('public.trg_notify_on_like()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_notify_on_like() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_notify_on_like() TO service_role;
  END IF;
  IF to_regprocedure('public.trg_notify_on_new_post()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.trg_notify_on_new_post() FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.trg_notify_on_new_post() TO service_role;
  END IF;
END $$;

-- 4. Lock down direct table grants and prevent reassigning user_id on UPDATE.
REVOKE ALL ON TABLE public.notifications FROM PUBLIC, anon;
REVOKE INSERT, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.notifications FROM authenticated;
GRANT SELECT, UPDATE, DELETE ON TABLE public.notifications TO authenticated;
GRANT ALL ON TABLE public.notifications TO service_role;

DROP POLICY IF EXISTS "Users can view their own notifications" ON public.notifications;
CREATE POLICY "Users can view their own notifications"
  ON public.notifications
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update their own notifications" ON public.notifications;
CREATE POLICY "Users can update their own notifications"
  ON public.notifications
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete their own notifications" ON public.notifications;
CREATE POLICY "Users can delete their own notifications"
  ON public.notifications
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

COMMIT;
