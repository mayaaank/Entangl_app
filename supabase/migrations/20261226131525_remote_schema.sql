


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE EXTENSION IF NOT EXISTS "pg_net" WITH SCHEMA "extensions";






COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE OR REPLACE FUNCTION "public"."_notif_insert"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid" DEFAULT NULL::"uuid", "p_comment_id" "uuid" DEFAULT NULL::"uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  -- Never notify yourself.
  if p_user_id is null or p_actor_id is null or p_user_id = p_actor_id then
    return;
  end if;

  insert into public.notifications (user_id, actor_id, type, post_id, comment_id)
  values (p_user_id, p_actor_id, p_type, p_post_id, p_comment_id);
end;
$$;


ALTER FUNCTION "public"."_notif_insert"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_notification"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid" DEFAULT NULL::"uuid", "p_comment_id" "uuid" DEFAULT NULL::"uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
BEGIN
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


ALTER FUNCTION "public"."create_notification"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_dislike_count"("post_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN (SELECT COUNT(*) FROM public.dislikes WHERE post_id = post_id);
END;
$$;


ALTER FUNCTION "public"."get_dislike_count"("post_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_feed_candidates"("p_viewer_id" "uuid", "p_cursor_created_at" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_cursor_id" "uuid" DEFAULT NULL::"uuid", "p_limit" integer DEFAULT 50, "p_max_age_days" integer DEFAULT 30, "p_affinity_days" integer DEFAULT 30) RETURNS TABLE("post_id" "uuid", "post_user_id" "uuid", "content" "text", "image_url" "text", "created_at" timestamp with time zone, "profile_id" "uuid", "username" "text", "full_name" "text", "avatar_url" "text", "like_count" bigint, "dislike_count" bigint, "comment_count" bigint, "is_liked" boolean, "is_disliked" boolean, "is_followed" boolean, "author_interaction_count" bigint)
    LANGUAGE "sql" STABLE
    SET "search_path" TO 'public'
    AS $$
  SELECT
    p.id                        AS post_id,
    p.user_id                   AS post_user_id,
    p.content,
    p.image_url,
    p.created_at,
    pr.id                       AS profile_id,
    pr.username,
    pr.full_name,
    pr.avatar_url,
    -- Engagement counts
    (SELECT COUNT(*) FROM public.likes    l WHERE l.post_id = p.id) AS like_count,
    (SELECT COUNT(*) FROM public.dislikes d WHERE d.post_id = p.id) AS dislike_count,
    (SELECT COUNT(*) FROM public.comments c WHERE c.post_id = p.id) AS comment_count,
    -- Viewer's own like/dislike state
    EXISTS (
      SELECT 1 FROM public.likes l2
      WHERE l2.post_id = p.id AND l2.user_id = p_viewer_id
    ) AS is_liked,
    EXISTS (
      SELECT 1 FROM public.dislikes d2
      WHERE d2.post_id = p.id AND d2.user_id = p_viewer_id
    ) AS is_disliked,
    -- Does viewer follow this author?
    EXISTS (
      SELECT 1 FROM public.follows f
      WHERE f.follower_id = p_viewer_id AND f.following_id = p.user_id
    ) AS is_followed,
    -- Viewer's interactions with this author's posts in the last p_affinity_days days.
    -- Likes + comments, capped per-query by the candidate window (not unlimited history).
    (
      SELECT
        COALESCE(lc.cnt, 0) + COALESCE(cc.cnt, 0)
      FROM (
        SELECT COUNT(*) AS cnt
        FROM public.likes la
        JOIN public.posts pa ON pa.id = la.post_id
        WHERE la.user_id = p_viewer_id
          AND pa.user_id = p.user_id
          AND la.created_at > now() - make_interval(days => p_affinity_days)
      ) lc,
      (
        SELECT COUNT(*) AS cnt
        FROM public.comments ca
        WHERE ca.user_id = p_viewer_id
          AND ca.post_id IN (
            SELECT id FROM public.posts pp
            WHERE pp.user_id = p.user_id
          )
          AND ca.created_at > now() - make_interval(days => p_affinity_days)
      ) cc
    ) AS author_interaction_count

  FROM public.posts p
  JOIN public.profiles pr ON pr.id = p.user_id

  WHERE
    -- Only exclude explicitly rejected authors (allow approved, legacy, etc.)
    (pr.status IS NULL OR pr.status != 'rejected')
    -- Hard cap on history
    AND (p_max_age_days <= 0 OR p.created_at > now() - make_interval(days => p_max_age_days))
    -- Cursor-based pagination: only posts older than the cursor
    AND (
      p_cursor_created_at IS NULL
      OR p.created_at < p_cursor_created_at
      OR (p.created_at = p_cursor_created_at AND p.id < p_cursor_id)
    )

  ORDER BY p.created_at DESC, p.id DESC
  LIMIT p_limit;
$$;


ALTER FUNCTION "public"."get_feed_candidates"("p_viewer_id" "uuid", "p_cursor_created_at" timestamp with time zone, "p_cursor_id" "uuid", "p_limit" integer, "p_max_age_days" integer, "p_affinity_days" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_feed_posts"("user_id" "uuid", "page_limit" integer DEFAULT 10, "page_offset" integer DEFAULT 0) RETURNS TABLE("post_id" "uuid", "post_content" "text", "post_image_url" "text", "post_created_at" timestamp with time zone, "author_id" "uuid", "author_username" "text", "author_full_name" "text", "author_avatar_url" "text", "like_count" bigint, "comment_count" bigint, "is_liked" boolean)
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        p.id as post_id,
        p.content as post_content,
        p.image_url as post_image_url,
        p.created_at as post_created_at,
        prof.id as author_id,
        prof.username as author_username,
        prof.full_name as author_full_name,
        prof.avatar_url as author_avatar_url,
        COUNT(DISTINCT l.id) as like_count,
        COUNT(DISTINCT c.id) as comment_count,
        EXISTS(SELECT 1 FROM public.likes WHERE post_id = p.id AND likes.user_id = user_id) as is_liked
    FROM public.posts p
    INNER JOIN public.profiles prof ON p.user_id = prof.id
    LEFT JOIN public.likes l ON p.id = l.post_id
    LEFT JOIN public.comments c ON p.id = c.post_id
    WHERE p.user_id IN (
        SELECT following_id FROM public.follows WHERE follower_id = user_id
        UNION
        SELECT user_id
    )
    GROUP BY p.id, prof.id
    ORDER BY p.created_at DESC
    LIMIT page_limit
    OFFSET page_offset;
END;
$$;


ALTER FUNCTION "public"."get_feed_posts"("user_id" "uuid", "page_limit" integer, "page_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_follower_count"("profile_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN (SELECT COUNT(*) FROM public.follows WHERE following_id = profile_id);
END;
$$;


ALTER FUNCTION "public"."get_follower_count"("profile_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_followers"("profile_id" "uuid") RETURNS TABLE("user_id" "uuid", "username" "text", "full_name" "text", "avatar_url" "text", "is_following" boolean)
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        prof.id as user_id,
        prof.username,
        prof.full_name,
        prof.avatar_url,
        EXISTS(SELECT 1 FROM public.follows WHERE follower_id = auth.uid() AND following_id = prof.id) as is_following
    FROM public.profiles prof
    INNER JOIN public.follows f ON prof.id = f.follower_id
    WHERE f.following_id = profile_id
    ORDER BY prof.full_name;
END;
$$;


ALTER FUNCTION "public"."get_followers"("profile_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_following"("profile_id" "uuid") RETURNS TABLE("user_id" "uuid", "username" "text", "full_name" "text", "avatar_url" "text", "is_following" boolean)
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        prof.id as user_id,
        prof.username,
        prof.full_name,
        prof.avatar_url,
        true as is_following
    FROM public.profiles prof
    INNER JOIN public.follows f ON prof.id = f.following_id
    WHERE f.follower_id = profile_id
    ORDER BY prof.full_name;
END;
$$;


ALTER FUNCTION "public"."get_following"("profile_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_following_count"("profile_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN (SELECT COUNT(*) FROM public.follows WHERE follower_id = profile_id);
END;
$$;


ALTER FUNCTION "public"."get_following_count"("profile_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_like_count"("post_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN (SELECT COUNT(*) FROM public.likes WHERE post_id = post_id);
END;
$$;


ALTER FUNCTION "public"."get_like_count"("post_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_post_count"("profile_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN (SELECT COUNT(*) FROM public.posts WHERE user_id = profile_id);
END;
$$;


ALTER FUNCTION "public"."get_post_count"("profile_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_unread_notification_count"("p_user_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN (SELECT COUNT(*) FROM public.notifications WHERE user_id = p_user_id AND is_read = false);
END;
$$;


ALTER FUNCTION "public"."get_unread_notification_count"("p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    INSERT INTO public.profiles (id, username, full_name, avatar_url)
    VALUES (
        NEW.id,
        COALESCE(NEW.raw_user_meta_data->>'username', SPLIT_PART(NEW.email, '@', 1)),
        COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
        COALESCE(NEW.raw_user_meta_data->>'avatar_url', '')
    );
    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."handle_new_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_comment"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
DECLARE
    post_owner_id UUID;
    parent_comment_owner_id UUID;
BEGIN
    SELECT user_id INTO post_owner_id FROM public.posts WHERE id = NEW.post_id;
    
    -- If it's a reply, notify the parent comment owner
    IF NEW.parent_id IS NOT NULL THEN
        SELECT user_id INTO parent_comment_owner_id FROM public.comments WHERE id = NEW.parent_id;
        PERFORM create_notification(
            parent_comment_owner_id,
            NEW.user_id,
            'reply',
            NEW.post_id,
            NEW.id
        );
    ELSE
        -- If it's a top-level comment, notify the post owner
        PERFORM create_notification(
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


ALTER FUNCTION "public"."notify_on_comment"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_dislike"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
DECLARE
    post_owner_id UUID;
BEGIN
    SELECT user_id INTO post_owner_id FROM public.posts WHERE id = NEW.post_id;
    
    PERFORM create_notification(
        post_owner_id,
        NEW.user_id,
        'dislike',
        NEW.post_id
    );
    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."notify_on_dislike"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_follow"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
BEGIN
    PERFORM create_notification(
        NEW.following_id,
        NEW.follower_id,
        'follow'
    );
    
    -- You'll need to call your API endpoint here using pg_net or similar
    -- For now, the push will be triggered from the client side
    
    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."notify_on_follow"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_like"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
DECLARE
    post_owner_id UUID;
BEGIN
    SELECT user_id INTO post_owner_id FROM public.posts WHERE id = NEW.post_id;
    
    PERFORM create_notification(
        post_owner_id,
        NEW.user_id,
        'like',
        NEW.post_id
    );
    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."notify_on_like"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_on_new_post"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  r record;
begin
  for r in
    select follower_id from public.follows where following_id = new.user_id
  loop
    perform create_notification(r.follower_id, new.user_id, 'new_post', new.id);
  end loop;
  return new;
exception when others then
  raise warning 'notify_on_new_post failed: %', sqlerrm;
  return new;
end;
$$;


ALTER FUNCTION "public"."notify_on_new_post"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."notify_send_push"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'extensions', 'net'
    AS $$
declare
  webhook_secret text;
  project_url text;
  anon_key text;
  req_id bigint;
  payload jsonb;
begin
  select decrypted_secret into webhook_secret
  from vault.decrypted_secrets
  where name = 'push_webhook_secret'
  limit 1;

  select decrypted_secret into project_url
  from vault.decrypted_secrets
  where name = 'supabase_url'
  limit 1;

  select decrypted_secret into anon_key
  from vault.decrypted_secrets
  where name = 'supabase_anon_key'
  limit 1;

  if webhook_secret is null or webhook_secret = ''
     or project_url is null or project_url = ''
     or anon_key is null or anon_key = '' then
    raise warning 'push Vault secrets missing (push_webhook_secret/supabase_url/supabase_anon_key); skip FCM';
    return new;
  end if;

  payload := jsonb_build_object(
    'type', 'INSERT',
    'table', tg_table_name,
    'schema', tg_table_schema,
    'record', to_jsonb(new),
    'old_record', null
  );

  select net.http_post(
    url := rtrim(project_url, '/') || '/functions/v1/send-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || anon_key,
      'apikey', anon_key,
      'x-webhook-secret', webhook_secret,
      'x-push-secret', webhook_secret
    ),
    body := payload,
    timeout_milliseconds := 8000
  ) into req_id;

  return new;
exception when others then
  raise warning 'notify_send_push failed: %', sqlerrm;
  return new;
end;
$$;


ALTER FUNCTION "public"."notify_send_push"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."trg_notify_on_comment"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_post_owner uuid;
  v_parent_author uuid;
begin
  select user_id into v_post_owner from public.posts where id = new.post_id;

  if new.parent_id is not null then
    -- Reply: notify parent comment author (and post owner if different).
    select user_id into v_parent_author from public.comments where id = new.parent_id;
    perform public._notif_insert(v_parent_author, new.user_id, 'reply', new.post_id, new.id);
    if v_post_owner is distinct from v_parent_author then
      perform public._notif_insert(v_post_owner, new.user_id, 'comment', new.post_id, new.id);
    end if;
  else
    perform public._notif_insert(v_post_owner, new.user_id, 'comment', new.post_id, new.id);
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."trg_notify_on_comment"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."trg_notify_on_dislike"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_owner uuid;
begin
  select user_id into v_owner from public.posts where id = new.post_id;
  perform public._notif_insert(v_owner, new.user_id, 'dislike', new.post_id);
  return new;
end;
$$;


ALTER FUNCTION "public"."trg_notify_on_dislike"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."trg_notify_on_follow"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  perform public._notif_insert(new.following_id, new.follower_id, 'follow');
  return new;
end;
$$;


ALTER FUNCTION "public"."trg_notify_on_follow"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."trg_notify_on_like"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_owner uuid;
begin
  select user_id into v_owner from public.posts where id = new.post_id;
  perform public._notif_insert(v_owner, new.user_id, 'like', new.post_id);
  return new;
end;
$$;


ALTER FUNCTION "public"."trg_notify_on_like"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."trg_notify_on_new_post"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  r record;
begin
  for r in
    select follower_id
    from public.follows
    where following_id = new.user_id
  loop
    perform public._notif_insert(r.follower_id, new.user_id, 'new_post', new.id);
  end loop;
  return new;
end;
$$;


ALTER FUNCTION "public"."trg_notify_on_new_post"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_updated_at_column"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
BEGIN
    NEW.updated_at = TIMEZONE('utc', NOW());
    RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."update_updated_at_column"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."user_dislikes_post"("post_id" "uuid", "user_id" "uuid") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN EXISTS(SELECT 1 FROM public.dislikes WHERE post_id = post_id AND user_id = user_id);
END;
$$;


ALTER FUNCTION "public"."user_dislikes_post"("post_id" "uuid", "user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."user_follows"("follower_id" "uuid", "following_id" "uuid") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN EXISTS(SELECT 1 FROM public.follows WHERE follower_id = follower_id AND following_id = following_id);
END;
$$;


ALTER FUNCTION "public"."user_follows"("follower_id" "uuid", "following_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."user_likes_post"("post_id" "uuid", "user_id" "uuid") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
    RETURN EXISTS(SELECT 1 FROM public.likes WHERE post_id = post_id AND user_id = user_id);
END;
$$;


ALTER FUNCTION "public"."user_likes_post"("post_id" "uuid", "user_id" "uuid") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."comments" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "post_id" "uuid" NOT NULL,
    "content" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "parent_id" "uuid"
);


ALTER TABLE "public"."comments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."device_tokens" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "token" "text" NOT NULL,
    "platform" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    CONSTRAINT "device_tokens_platform_check" CHECK (("platform" = ANY (ARRAY['android'::"text", 'ios'::"text", 'web'::"text"])))
);


ALTER TABLE "public"."device_tokens" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."dislikes" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "post_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL
);


ALTER TABLE "public"."dislikes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."follows" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "follower_id" "uuid" NOT NULL,
    "following_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    CONSTRAINT "no_self_follow" CHECK (("follower_id" <> "following_id"))
);


ALTER TABLE "public"."follows" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."likes" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "post_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL
);


ALTER TABLE "public"."likes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."notifications" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "actor_id" "uuid" NOT NULL,
    "type" "text" NOT NULL,
    "post_id" "uuid",
    "comment_id" "uuid",
    "is_read" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    CONSTRAINT "notifications_type_check" CHECK (("type" = ANY (ARRAY['follow'::"text", 'like'::"text", 'dislike'::"text", 'comment'::"text", 'reply'::"text", 'new_post'::"text"])))
);


ALTER TABLE "public"."notifications" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."posts" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "content" "text" NOT NULL,
    "image_url" "text",
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    CONSTRAINT "content_length" CHECK (("char_length"("content") > 0))
);


ALTER TABLE "public"."posts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "username" "text" NOT NULL,
    "full_name" "text" NOT NULL,
    "bio" "text",
    "avatar_url" "text",
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "fcm_token" "text",
    CONSTRAINT "profiles_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"]))),
    CONSTRAINT "username_length" CHECK (("char_length"("username") >= 3))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."push_subscriptions" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "endpoint" "text" NOT NULL,
    "p256dh" "text" NOT NULL,
    "auth" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL
);


ALTER TABLE "public"."push_subscriptions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."stories" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "media_url" "text" NOT NULL,
    "media_type" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    CONSTRAINT "stories_media_type_check" CHECK (("media_type" = ANY (ARRAY['image'::"text", 'video'::"text"])))
);


ALTER TABLE "public"."stories" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."story_likes" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "story_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL
);


ALTER TABLE "public"."story_likes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."story_views" (
    "id" "uuid" DEFAULT "extensions"."uuid_generate_v4"() NOT NULL,
    "story_id" "uuid" NOT NULL,
    "viewer_id" "uuid" NOT NULL,
    "viewed_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL
);


ALTER TABLE "public"."story_views" OWNER TO "postgres";


ALTER TABLE ONLY "public"."comments"
    ADD CONSTRAINT "comments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_token_key" UNIQUE ("token");



ALTER TABLE ONLY "public"."dislikes"
    ADD CONSTRAINT "dislikes_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."dislikes"
    ADD CONSTRAINT "dislikes_user_id_post_id_key" UNIQUE ("user_id", "post_id");



ALTER TABLE ONLY "public"."follows"
    ADD CONSTRAINT "follows_follower_id_following_id_key" UNIQUE ("follower_id", "following_id");



ALTER TABLE ONLY "public"."follows"
    ADD CONSTRAINT "follows_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."likes"
    ADD CONSTRAINT "likes_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."likes"
    ADD CONSTRAINT "likes_user_id_post_id_key" UNIQUE ("user_id", "post_id");



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."posts"
    ADD CONSTRAINT "posts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_username_key" UNIQUE ("username");



ALTER TABLE ONLY "public"."push_subscriptions"
    ADD CONSTRAINT "push_subscriptions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."push_subscriptions"
    ADD CONSTRAINT "push_subscriptions_user_id_endpoint_key" UNIQUE ("user_id", "endpoint");



ALTER TABLE ONLY "public"."stories"
    ADD CONSTRAINT "stories_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."story_likes"
    ADD CONSTRAINT "story_likes_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."story_likes"
    ADD CONSTRAINT "story_likes_story_id_user_id_key" UNIQUE ("story_id", "user_id");



ALTER TABLE ONLY "public"."story_views"
    ADD CONSTRAINT "story_views_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."story_views"
    ADD CONSTRAINT "story_views_story_id_viewer_id_key" UNIQUE ("story_id", "viewer_id");



CREATE INDEX "device_tokens_user_id_idx" ON "public"."device_tokens" USING "btree" ("user_id");



CREATE INDEX "idx_comments_parent_id" ON "public"."comments" USING "btree" ("parent_id");



CREATE INDEX "idx_comments_post_id" ON "public"."comments" USING "btree" ("post_id");



CREATE INDEX "idx_device_tokens_user_id" ON "public"."device_tokens" USING "btree" ("user_id");



CREATE INDEX "idx_dislikes_post_id" ON "public"."dislikes" USING "btree" ("post_id");



CREATE INDEX "idx_dislikes_user_id" ON "public"."dislikes" USING "btree" ("user_id");



CREATE INDEX "idx_follows_follower_id" ON "public"."follows" USING "btree" ("follower_id");



CREATE INDEX "idx_follows_following_id" ON "public"."follows" USING "btree" ("following_id");



CREATE INDEX "idx_likes_post_id" ON "public"."likes" USING "btree" ("post_id");



CREATE INDEX "idx_likes_user_id" ON "public"."likes" USING "btree" ("user_id");



CREATE INDEX "idx_notifications_created_at" ON "public"."notifications" USING "btree" ("created_at" DESC);



CREATE INDEX "idx_notifications_is_read" ON "public"."notifications" USING "btree" ("is_read");



CREATE INDEX "idx_notifications_user_id" ON "public"."notifications" USING "btree" ("user_id");



CREATE INDEX "idx_posts_created_at" ON "public"."posts" USING "btree" ("created_at" DESC);



CREATE INDEX "idx_posts_user_id" ON "public"."posts" USING "btree" ("user_id");



CREATE INDEX "idx_push_subscriptions_user_id" ON "public"."push_subscriptions" USING "btree" ("user_id");



CREATE INDEX "idx_stories_created_at" ON "public"."stories" USING "btree" ("created_at" DESC);



CREATE INDEX "idx_stories_user_id" ON "public"."stories" USING "btree" ("user_id");



CREATE INDEX "idx_story_likes_story_id" ON "public"."story_likes" USING "btree" ("story_id");



CREATE INDEX "idx_story_views_story_id" ON "public"."story_views" USING "btree" ("story_id");



CREATE INDEX "idx_story_views_viewer_id" ON "public"."story_views" USING "btree" ("viewer_id");



CREATE INDEX "notifications_user_id_created_at_idx" ON "public"."notifications" USING "btree" ("user_id", "created_at" DESC);



CREATE OR REPLACE TRIGGER "on_notification_send_push" AFTER INSERT ON "public"."notifications" FOR EACH ROW EXECUTE FUNCTION "public"."notify_send_push"();



CREATE OR REPLACE TRIGGER "trigger_notify_on_comment" AFTER INSERT ON "public"."comments" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_comment"();



CREATE OR REPLACE TRIGGER "trigger_notify_on_dislike" AFTER INSERT ON "public"."dislikes" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_dislike"();



CREATE OR REPLACE TRIGGER "trigger_notify_on_follow" AFTER INSERT ON "public"."follows" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_follow"();



CREATE OR REPLACE TRIGGER "trigger_notify_on_like" AFTER INSERT ON "public"."likes" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_like"();



CREATE OR REPLACE TRIGGER "trigger_notify_on_new_post" AFTER INSERT ON "public"."posts" FOR EACH ROW EXECUTE FUNCTION "public"."notify_on_new_post"();



CREATE OR REPLACE TRIGGER "update_comments_updated_at" BEFORE UPDATE ON "public"."comments" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



CREATE OR REPLACE TRIGGER "update_posts_updated_at" BEFORE UPDATE ON "public"."posts" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



CREATE OR REPLACE TRIGGER "update_profiles_updated_at" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."update_updated_at_column"();



ALTER TABLE ONLY "public"."comments"
    ADD CONSTRAINT "comments_parent_id_fkey" FOREIGN KEY ("parent_id") REFERENCES "public"."comments"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."comments"
    ADD CONSTRAINT "comments_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."comments"
    ADD CONSTRAINT "comments_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."dislikes"
    ADD CONSTRAINT "dislikes_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."dislikes"
    ADD CONSTRAINT "dislikes_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."follows"
    ADD CONSTRAINT "follows_follower_id_fkey" FOREIGN KEY ("follower_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."follows"
    ADD CONSTRAINT "follows_following_id_fkey" FOREIGN KEY ("following_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."likes"
    ADD CONSTRAINT "likes_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."likes"
    ADD CONSTRAINT "likes_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_actor_id_fkey" FOREIGN KEY ("actor_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_comment_id_fkey" FOREIGN KEY ("comment_id") REFERENCES "public"."comments"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."posts"
    ADD CONSTRAINT "posts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."push_subscriptions"
    ADD CONSTRAINT "push_subscriptions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."stories"
    ADD CONSTRAINT "stories_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."story_likes"
    ADD CONSTRAINT "story_likes_story_id_fkey" FOREIGN KEY ("story_id") REFERENCES "public"."stories"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."story_likes"
    ADD CONSTRAINT "story_likes_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."story_views"
    ADD CONSTRAINT "story_views_story_id_fkey" FOREIGN KEY ("story_id") REFERENCES "public"."stories"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."story_views"
    ADD CONSTRAINT "story_views_viewer_id_fkey" FOREIGN KEY ("viewer_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



CREATE POLICY "Admin can update any profile" ON "public"."profiles" FOR UPDATE USING (true) WITH CHECK (true);



CREATE POLICY "Comments are viewable by everyone" ON "public"."comments" FOR SELECT USING (true);



CREATE POLICY "Dislikes are viewable by everyone" ON "public"."dislikes" FOR SELECT USING (true);



CREATE POLICY "Follows are viewable by everyone" ON "public"."follows" FOR SELECT USING (true);



CREATE POLICY "Likes are viewable by everyone" ON "public"."likes" FOR SELECT USING (true);



CREATE POLICY "Posts are viewable by everyone" ON "public"."posts" FOR SELECT USING (true);



CREATE POLICY "Public profiles are viewable by everyone" ON "public"."profiles" FOR SELECT USING (true);



CREATE POLICY "Stories visible to followers and owner" ON "public"."stories" FOR SELECT USING ((("user_id" = "auth"."uid"()) OR (EXISTS ( SELECT 1
   FROM "public"."follows"
  WHERE (("follows"."follower_id" = "auth"."uid"()) AND ("follows"."following_id" = "stories"."user_id"))))));



CREATE POLICY "Story likes visible to all authenticated" ON "public"."story_likes" FOR SELECT USING (("auth"."uid"() IS NOT NULL));



CREATE POLICY "Story views visible to story owner and viewer" ON "public"."story_views" FOR SELECT USING ((("viewer_id" = "auth"."uid"()) OR (EXISTS ( SELECT 1
   FROM "public"."stories"
  WHERE (("stories"."id" = "story_views"."story_id") AND ("stories"."user_id" = "auth"."uid"()))))));



CREATE POLICY "Users can create comments" ON "public"."comments" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can create own stories" ON "public"."stories" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can create their own posts" ON "public"."posts" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can delete own stories" ON "public"."stories" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can delete their own comments" ON "public"."comments" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can delete their own device tokens" ON "public"."device_tokens" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can delete their own notifications" ON "public"."notifications" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can delete their own posts" ON "public"."posts" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can dislike posts" ON "public"."dislikes" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can follow others" ON "public"."follows" FOR INSERT WITH CHECK (("auth"."uid"() = "follower_id"));



CREATE POLICY "Users can insert own views" ON "public"."story_views" FOR INSERT WITH CHECK (("auth"."uid"() = "viewer_id"));



CREATE POLICY "Users can insert their own device tokens" ON "public"."device_tokens" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can insert their own profile" ON "public"."profiles" FOR INSERT WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "Users can like posts" ON "public"."likes" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can like stories" ON "public"."story_likes" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can manage their own subscriptions" ON "public"."push_subscriptions" USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can remove dislikes" ON "public"."dislikes" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can unfollow others" ON "public"."follows" FOR DELETE USING (("auth"."uid"() = "follower_id"));



CREATE POLICY "Users can unlike posts" ON "public"."likes" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can unlike stories" ON "public"."story_likes" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update their own comments" ON "public"."comments" FOR UPDATE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update their own device tokens" ON "public"."device_tokens" FOR UPDATE USING (("auth"."uid"() = "user_id")) WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update their own notifications" ON "public"."notifications" FOR UPDATE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update their own posts" ON "public"."posts" FOR UPDATE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update their own profile" ON "public"."profiles" FOR UPDATE USING (("auth"."uid"() = "id"));



CREATE POLICY "Users can view their own device tokens" ON "public"."device_tokens" FOR SELECT USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can view their own notifications" ON "public"."notifications" FOR SELECT USING (("auth"."uid"() = "user_id"));



ALTER TABLE "public"."comments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."device_tokens" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "device_tokens_delete_own" ON "public"."device_tokens" FOR DELETE USING (("auth"."uid"() = "user_id"));



CREATE POLICY "device_tokens_insert_own" ON "public"."device_tokens" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "device_tokens_select_own" ON "public"."device_tokens" FOR SELECT USING (("auth"."uid"() = "user_id"));



CREATE POLICY "device_tokens_update_own" ON "public"."device_tokens" FOR UPDATE USING (("auth"."uid"() = "user_id")) WITH CHECK (("auth"."uid"() = "user_id"));



ALTER TABLE "public"."dislikes" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."follows" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."likes" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."notifications" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."posts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."push_subscriptions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."stories" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."story_likes" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."story_views" ENABLE ROW LEVEL SECURITY;




ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";









GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";






















































































































































GRANT ALL ON FUNCTION "public"."_notif_insert"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."_notif_insert"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."_notif_insert"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."create_notification"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."create_notification"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_notification"("p_user_id" "uuid", "p_actor_id" "uuid", "p_type" "text", "p_post_id" "uuid", "p_comment_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_dislike_count"("post_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_dislike_count"("post_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_dislike_count"("post_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_feed_candidates"("p_viewer_id" "uuid", "p_cursor_created_at" timestamp with time zone, "p_cursor_id" "uuid", "p_limit" integer, "p_max_age_days" integer, "p_affinity_days" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."get_feed_candidates"("p_viewer_id" "uuid", "p_cursor_created_at" timestamp with time zone, "p_cursor_id" "uuid", "p_limit" integer, "p_max_age_days" integer, "p_affinity_days" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_feed_candidates"("p_viewer_id" "uuid", "p_cursor_created_at" timestamp with time zone, "p_cursor_id" "uuid", "p_limit" integer, "p_max_age_days" integer, "p_affinity_days" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."get_feed_posts"("user_id" "uuid", "page_limit" integer, "page_offset" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."get_feed_posts"("user_id" "uuid", "page_limit" integer, "page_offset" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_feed_posts"("user_id" "uuid", "page_limit" integer, "page_offset" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."get_follower_count"("profile_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_follower_count"("profile_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_follower_count"("profile_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_followers"("profile_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_followers"("profile_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_followers"("profile_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_following"("profile_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_following"("profile_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_following"("profile_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_following_count"("profile_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_following_count"("profile_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_following_count"("profile_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_like_count"("post_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_like_count"("post_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_like_count"("post_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_post_count"("profile_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_post_count"("profile_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_post_count"("profile_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."get_unread_notification_count"("p_user_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."get_unread_notification_count"("p_user_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_unread_notification_count"("p_user_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "service_role";



GRANT ALL ON FUNCTION "public"."notify_on_comment"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_on_comment"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_on_comment"() TO "service_role";



GRANT ALL ON FUNCTION "public"."notify_on_dislike"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_on_dislike"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_on_dislike"() TO "service_role";



GRANT ALL ON FUNCTION "public"."notify_on_follow"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_on_follow"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_on_follow"() TO "service_role";



GRANT ALL ON FUNCTION "public"."notify_on_like"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_on_like"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_on_like"() TO "service_role";



GRANT ALL ON FUNCTION "public"."notify_on_new_post"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_on_new_post"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_on_new_post"() TO "service_role";



GRANT ALL ON FUNCTION "public"."notify_send_push"() TO "anon";
GRANT ALL ON FUNCTION "public"."notify_send_push"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."notify_send_push"() TO "service_role";



GRANT ALL ON FUNCTION "public"."trg_notify_on_comment"() TO "anon";
GRANT ALL ON FUNCTION "public"."trg_notify_on_comment"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."trg_notify_on_comment"() TO "service_role";



GRANT ALL ON FUNCTION "public"."trg_notify_on_dislike"() TO "anon";
GRANT ALL ON FUNCTION "public"."trg_notify_on_dislike"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."trg_notify_on_dislike"() TO "service_role";



GRANT ALL ON FUNCTION "public"."trg_notify_on_follow"() TO "anon";
GRANT ALL ON FUNCTION "public"."trg_notify_on_follow"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."trg_notify_on_follow"() TO "service_role";



GRANT ALL ON FUNCTION "public"."trg_notify_on_like"() TO "anon";
GRANT ALL ON FUNCTION "public"."trg_notify_on_like"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."trg_notify_on_like"() TO "service_role";



GRANT ALL ON FUNCTION "public"."trg_notify_on_new_post"() TO "anon";
GRANT ALL ON FUNCTION "public"."trg_notify_on_new_post"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."trg_notify_on_new_post"() TO "service_role";



GRANT ALL ON FUNCTION "public"."update_updated_at_column"() TO "anon";
GRANT ALL ON FUNCTION "public"."update_updated_at_column"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_updated_at_column"() TO "service_role";



GRANT ALL ON FUNCTION "public"."user_dislikes_post"("post_id" "uuid", "user_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."user_dislikes_post"("post_id" "uuid", "user_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."user_dislikes_post"("post_id" "uuid", "user_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."user_follows"("follower_id" "uuid", "following_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."user_follows"("follower_id" "uuid", "following_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."user_follows"("follower_id" "uuid", "following_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."user_likes_post"("post_id" "uuid", "user_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."user_likes_post"("post_id" "uuid", "user_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."user_likes_post"("post_id" "uuid", "user_id" "uuid") TO "service_role";


















GRANT ALL ON TABLE "public"."comments" TO "anon";
GRANT ALL ON TABLE "public"."comments" TO "authenticated";
GRANT ALL ON TABLE "public"."comments" TO "service_role";



GRANT ALL ON TABLE "public"."device_tokens" TO "anon";
GRANT ALL ON TABLE "public"."device_tokens" TO "authenticated";
GRANT ALL ON TABLE "public"."device_tokens" TO "service_role";



GRANT ALL ON TABLE "public"."dislikes" TO "anon";
GRANT ALL ON TABLE "public"."dislikes" TO "authenticated";
GRANT ALL ON TABLE "public"."dislikes" TO "service_role";



GRANT ALL ON TABLE "public"."follows" TO "anon";
GRANT ALL ON TABLE "public"."follows" TO "authenticated";
GRANT ALL ON TABLE "public"."follows" TO "service_role";



GRANT ALL ON TABLE "public"."likes" TO "anon";
GRANT ALL ON TABLE "public"."likes" TO "authenticated";
GRANT ALL ON TABLE "public"."likes" TO "service_role";



GRANT ALL ON TABLE "public"."notifications" TO "anon";
GRANT ALL ON TABLE "public"."notifications" TO "authenticated";
GRANT ALL ON TABLE "public"."notifications" TO "service_role";



GRANT ALL ON TABLE "public"."posts" TO "anon";
GRANT ALL ON TABLE "public"."posts" TO "authenticated";
GRANT ALL ON TABLE "public"."posts" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "anon";
GRANT ALL ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."push_subscriptions" TO "anon";
GRANT ALL ON TABLE "public"."push_subscriptions" TO "authenticated";
GRANT ALL ON TABLE "public"."push_subscriptions" TO "service_role";



GRANT ALL ON TABLE "public"."stories" TO "anon";
GRANT ALL ON TABLE "public"."stories" TO "authenticated";
GRANT ALL ON TABLE "public"."stories" TO "service_role";



GRANT ALL ON TABLE "public"."story_likes" TO "anon";
GRANT ALL ON TABLE "public"."story_likes" TO "authenticated";
GRANT ALL ON TABLE "public"."story_likes" TO "service_role";



GRANT ALL ON TABLE "public"."story_views" TO "anon";
GRANT ALL ON TABLE "public"."story_views" TO "authenticated";
GRANT ALL ON TABLE "public"."story_views" TO "service_role";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";































CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();


  create policy "Avatars are publicly accessible"
  on "storage"."objects"
  as permissive
  for select
  to public
using ((bucket_id = 'avatars'::text));



  create policy "Post images are publicly accessible"
  on "storage"."objects"
  as permissive
  for select
  to public
using ((bucket_id = 'post-images'::text));



  create policy "Stories publicly accessible"
  on "storage"."objects"
  as permissive
  for select
  to public
using ((bucket_id = 'stories'::text));



  create policy "Users can delete own story files"
  on "storage"."objects"
  as permissive
  for delete
  to authenticated
using (((bucket_id = 'stories'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));



  create policy "Users can delete their own avatar"
  on "storage"."objects"
  as permissive
  for delete
  to authenticated
using (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));



  create policy "Users can delete their own post images"
  on "storage"."objects"
  as permissive
  for delete
  to authenticated
using (((bucket_id = 'post-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));



  create policy "Users can update their own avatar"
  on "storage"."objects"
  as permissive
  for update
  to authenticated
using (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));



  create policy "Users can update their own post images"
  on "storage"."objects"
  as permissive
  for update
  to authenticated
using (((bucket_id = 'post-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));



  create policy "Users can upload post images"
  on "storage"."objects"
  as permissive
  for insert
  to authenticated
with check ((bucket_id = 'post-images'::text));



  create policy "Users can upload stories"
  on "storage"."objects"
  as permissive
  for insert
  to authenticated
with check ((bucket_id = 'stories'::text));



  create policy "Users can upload their own avatar"
  on "storage"."objects"
  as permissive
  for insert
  to authenticated
with check (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));

-- =========================================================================
-- Auth trigger (omitted by public-only schema dump)
-- =========================================================================
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- =========================================================================
-- Storage buckets, policies, and grants (omitted by public-only schema dump)
-- =========================================================================
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('avatars', 'avatars', true, 5242880, NULL),
  ('post-images', 'post-images', true, 8388608, NULL),
  ('stories', 'stories', true, NULL, NULL)
ON CONFLICT (id) DO NOTHING;

GRANT USAGE ON SCHEMA storage TO anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE storage.buckets TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE storage.objects TO anon, authenticated;
GRANT ALL ON TABLE storage.buckets TO service_role;
GRANT ALL ON TABLE storage.objects TO service_role;

DROP POLICY IF EXISTS "Avatars are publicly accessible" ON storage.objects;
CREATE POLICY "Avatars are publicly accessible"
  ON storage.objects FOR SELECT TO public
  USING (bucket_id = 'avatars'::text);

DROP POLICY IF EXISTS "Post images are publicly accessible" ON storage.objects;
CREATE POLICY "Post images are publicly accessible"
  ON storage.objects FOR SELECT TO public
  USING (bucket_id = 'post-images'::text);

DROP POLICY IF EXISTS "Stories publicly accessible" ON storage.objects;
CREATE POLICY "Stories publicly accessible"
  ON storage.objects FOR SELECT TO public
  USING (bucket_id = 'stories'::text);

DROP POLICY IF EXISTS "Users can delete own story files" ON storage.objects;
CREATE POLICY "Users can delete own story files"
  ON storage.objects FOR DELETE TO authenticated
  USING ((bucket_id = 'stories'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text));

DROP POLICY IF EXISTS "Users can delete their own avatar" ON storage.objects;
CREATE POLICY "Users can delete their own avatar"
  ON storage.objects FOR DELETE TO authenticated
  USING ((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text));

DROP POLICY IF EXISTS "Users can delete their own post images" ON storage.objects;
CREATE POLICY "Users can delete their own post images"
  ON storage.objects FOR DELETE TO authenticated
  USING ((bucket_id = 'post-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text));

DROP POLICY IF EXISTS "Users can update their own avatar" ON storage.objects;
CREATE POLICY "Users can update their own avatar"
  ON storage.objects FOR UPDATE TO authenticated
  USING ((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text));

DROP POLICY IF EXISTS "Users can update their own post images" ON storage.objects;
CREATE POLICY "Users can update their own post images"
  ON storage.objects FOR UPDATE TO authenticated
  USING ((bucket_id = 'post-images'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text));

DROP POLICY IF EXISTS "Users can upload post images" ON storage.objects;
CREATE POLICY "Users can upload post images"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'post-images'::text);

DROP POLICY IF EXISTS "Users can upload stories" ON storage.objects;
CREATE POLICY "Users can upload stories"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'stories'::text);

DROP POLICY IF EXISTS "Users can upload their own avatar" ON storage.objects;
CREATE POLICY "Users can upload their own avatar"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK ((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text));
