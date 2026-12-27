-- Security Issue 15 — Phase B SAFE ROLLBACK
--
-- Guarantees:
--   - NEVER re-grants EXECUTE on _notif_insert, create_notification, or trigger
--     functions to PUBLIC, anon, or authenticated.
--   - NEVER re-grants INSERT on public.notifications to anon or authenticated.
--   - Keeps notify_on_* as SECURITY DEFINER so real activity notifications continue working.
--   - Keeps UPDATE WITH CHECK (auth.uid() = user_id) so notifications cannot be reassigned.
--   - Removes only the pg_trigger_depth() = 0 guard from create_notification/_notif_insert
--     so trusted postgres/service_role maintenance jobs can invoke them directly if needed.

BEGIN;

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
  IF p_user_id IS NULL OR p_actor_id IS NULL OR p_user_id = p_actor_id THEN
    RETURN;
  END IF;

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

-- Re-assert strict privileges (never reopen public/anon/authenticated execution or INSERT).
REVOKE ALL ON FUNCTION public._notif_insert(uuid, uuid, text, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_notification(uuid, uuid, text, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._notif_insert(uuid, uuid, text, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_notification(uuid, uuid, text, uuid, uuid) TO service_role;

REVOKE ALL ON TABLE public.notifications FROM PUBLIC, anon;
REVOKE INSERT, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.notifications FROM authenticated;
GRANT SELECT, UPDATE, DELETE ON TABLE public.notifications TO authenticated;
GRANT ALL ON TABLE public.notifications TO service_role;

COMMIT;
