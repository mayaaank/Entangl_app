// Supabase Edge Function: delete-own-account
// Permanently deletes the authenticated caller's storage objects and auth user.
// All public.* rows and auth.sessions/identities cascade via ON DELETE CASCADE.
//
// Security & safety:
//   - Requires a valid Bearer JWT belonging to the caller (case-insensitive scheme).
//   - Never accepts a user_id from the request body.
//   - Email/password accounts: requires and verifies current password server-side
//     via signInWithPassword() so a stolen JWT alone cannot delete the account.
//   - Google OAuth-only accounts: requires a fresh Google OAuth sign-in verified
//     by hasFreshGoogleOAuth() in ./oauth_amr.ts (strict amr + identity match,
//     300s window; ignores user_metadata).
//   - Validates userId strictly as a UUID before listing/deleting storage paths.
//   - Sets profiles.deletion_started_at before listing/deleting media so RLS and
//     private.reject_storage_write_during_account_deletion() fence uploads.
//   - The lock is monotonic (never cleared back to NULL by this function), so
//     an earlier failing request can never clear the lock under a later active
//     retry. Subsequent retries proceed idempotently to completion.
//   - Lists all three buckets before deleting any file.
//   - After removal, re-lists all three buckets to confirm they are empty before
//     calling auth.admin.deleteUser().
//   - Treats an already-deleted auth user only when getUserById explicitly
//     confirms 404 / user_not_found with no user object.

import { createClient, SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import {
  type AuthUserForDeletion,
  hasFreshGoogleOAuth,
} from "./oauth_amr.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const USER_BUCKETS = ["avatars", "post-images", "stories"] as const;
const LIST_PAGE_SIZE = 100;
const REMOVE_BATCH_SIZE = 100;
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: cors });
  }
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const anonKey =
    Deno.env.get("SUPABASE_ANON_KEY") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  if (!supabaseUrl || !serviceKey || !anonKey) {
    console.error("delete-own-account: missing Supabase env vars");
    return json({ error: "server_misconfigured" }, 500);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
  const token = bearerMatch?.[1]?.trim() ?? "";
  if (!token) {
    return json({ error: "unauthorized" }, 401);
  }

  let password = "";
  const rawBody = await req.text();
  if (rawBody.trim().length > 0) {
    try {
      const body = JSON.parse(rawBody);
      if (
        body !== null &&
        typeof body === "object" &&
        !Array.isArray(body) &&
        typeof body.password === "string"
      ) {
        password = body.password;
      }
    } catch {
      return json({ error: "invalid_request" }, 400);
    }
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // 1. Resolve authoritative caller identity from the verified Bearer JWT.
  const { data: userData, error: userErr } = await admin.auth.getUser(token);
  if (userErr || !userData?.user) {
    return json({ error: "unauthorized" }, 401);
  }

  const user = userData.user;
  const userId = user.id;
  if (!UUID_RE.test(userId)) {
    console.error("delete-own-account: invalid caller userId format");
    return json({ error: "invalid_user" }, 400);
  }

  // 2. Server-side re-authentication (never trust client-side provider routing).
  const identities = user.identities ?? [];
  const hasEmailPassword = identities.some((i) => i.provider === "email");
  const hasGoogle = identities.some((i) => i.provider === "google");

  let verifier: SupabaseClient | null = null;
  const signOutTempSession = async () => {
    if (!verifier) return;
    try {
      await verifier.auth.signOut({ scope: "local" });
    } catch {
      // Best-effort cleanup if deletion fails before auth user cascade.
    }
  };

  if (hasEmailPassword) {
    if (!user.email) {
      return json({ error: "No email found for this account." }, 400);
    }
    if (!password) {
      return json({ error: "Enter your password." }, 400);
    }
    verifier = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: verified, error: verifyErr } =
      await verifier.auth.signInWithPassword({
        email: user.email,
        password,
      });
    if (verifyErr || !verified?.user || verified.user.id !== userId) {
      return json({ error: "Incorrect password." }, 403);
    }
  } else if (hasGoogle) {
    if (!hasFreshGoogleOAuth(token, user as AuthUserForDeletion)) {
      return json(
        { error: "Please sign in again with Google to delete your account." },
        403,
      );
    }
  } else {
    return json(
      { error: "Unsupported account sign-in method for deletion." },
      400,
    );
  }

  // 3. Acquire server-enforced deletion lock (blocks uploads and social writes).
  //    This UPDATE also waits on any in-flight upload's FOR SHARE lock on
  //    public.profiles before step 4 lists the buckets.
  //    The lock is strictly monotonic: once set, this function NEVER clears
  //    deletion_started_at back to NULL (even on a listing failure). That
  //    prevents an earlier failing request from unlocking the account while a
  //    later retry is still cleaning up storage.
  //    If two requests race from NULL simultaneously, the loser gets 409.
  //    If deletion_started_at was already set by an earlier attempt, proceed
  //    as an idempotent retry.
  const { data: profileRow, error: lockReadErr } = await admin
    .from("profiles")
    .select("deletion_started_at")
    .eq("id", userId)
    .maybeSingle();

  if (lockReadErr) {
    await signOutTempSession();
    console.error("delete-own-account lock read failed", {
      userId,
      error: lockReadErr.message,
    });
    return json(
      { error: "Could not lock account for deletion. Please try again." },
      500,
    );
  }

  const alreadyLocked = Boolean(profileRow?.deletion_started_at);
  if (profileRow && !alreadyLocked) {
    const { data: acquiredRow, error: lockErr } = await admin
      .from("profiles")
      .update({ deletion_started_at: new Date().toISOString() })
      .eq("id", userId)
      .is("deletion_started_at", null)
      .select("deletion_started_at")
      .maybeSingle();

    if (lockErr) {
      await signOutTempSession();
      console.error("delete-own-account lock acquire failed", {
        userId,
        error: lockErr.message,
      });
      return json(
        { error: "Could not lock account for deletion. Please try again." },
        500,
      );
    }

    if (!acquiredRow?.deletion_started_at) {
      await signOutTempSession();
      return json(
        { error: "Account deletion is already in progress. Please try again." },
        409,
      );
    }
  }

  // 4. List all objects across every bucket BEFORE deleting anything.
  //    Keep deletion_started_at set even if listing fails so no concurrent
  //    retry can ever lose its lock; the caller can retry safely.
  const pathsByBucket = new Map<string, string[]>();
  try {
    for (const bucket of USER_BUCKETS) {
      pathsByBucket.set(bucket, await listAllPaths(admin, bucket, userId));
    }
  } catch (err) {
    await signOutTempSession();
    console.error("delete-own-account storage listing failed", {
      userId,
      error: err instanceof Error ? err.message : String(err),
    });
    return json(
      {
        error:
          "Could not prepare account deletion. Please retry deleting your account.",
      },
      500,
    );
  }

  // 5. Remove all listed objects before deleting the auth user.
  //    Once removal begins, keep deletion_started_at set on failure so no new
  //    uploads can enter; a retry finishes remaining files and deleteUser().
  let deletedCount = 0;
  let currentBucket = "";
  try {
    for (const [bucket, paths] of pathsByBucket.entries()) {
      currentBucket = bucket;
      deletedCount += await removePaths(admin, bucket, paths);
    }
  } catch (err) {
    await signOutTempSession();
    console.error("delete-own-account storage removal partial failure", {
      userId,
      bucket: currentBucket,
      deletedCount,
      error: err instanceof Error ? err.message : String(err),
    });
    return json(
      {
        error:
          "Could not remove uploaded media. Please retry deleting your account.",
      },
      500,
    );
  }

  // 6. Final empty-bucket verification across all three buckets before deleting
  //    the auth user. If any object remains, keep the lock and fail safely.
  try {
    const remaining: Record<string, number> = {};
    for (const bucket of USER_BUCKETS) {
      const left = await listAllPaths(admin, bucket, userId);
      if (left.length > 0) {
        remaining[bucket] = left.length;
      }
    }
    if (Object.keys(remaining).length > 0) {
      await signOutTempSession();
      console.error("delete-own-account final empty-bucket check failed", {
        userId,
        deletedCount,
        remaining,
      });
      return json(
        {
          error:
            "Uploaded media is still present. Please retry deleting your account.",
        },
        500,
      );
    }
  } catch (err) {
    await signOutTempSession();
    console.error("delete-own-account final empty-bucket list error", {
      userId,
      deletedCount,
      error: err instanceof Error ? err.message : String(err),
    });
    return json(
      {
        error:
          "Could not verify media cleanup. Please retry deleting your account.",
      },
      500,
    );
  }

  // 7. Delete the auth user; profiles, posts, comments, reactions, follows,
  //    stories, notifications, device_tokens, and sessions cascade in Postgres.
  const { error: deleteErr } = await admin.auth.admin.deleteUser(userId);
  if (deleteErr) {
    // Idempotent retry: only treat the user as deleted when getUserById
    // explicitly confirms 404 / user_not_found. Any network failure, 5xx, or
    // malformed response keeps the lock and returns 500 so it cannot report a
    // false success.
    let checkUser: { user: unknown } | null = null;
    let checkErr: { status?: number; code?: string; message?: string } | null =
      null;
    try {
      const lookup = await admin.auth.admin.getUserById(userId);
      checkUser = lookup.data;
      checkErr = lookup.error;
    } catch (lookupThrow) {
      checkErr = {
        message: lookupThrow instanceof Error
          ? lookupThrow.message
          : String(lookupThrow),
      };
    }

    const confirmedNotFound =
      checkErr !== null &&
      (checkErr.status === 404 || checkErr.code === "user_not_found") &&
      !checkUser?.user;

    if (confirmedNotFound) {
      return json({ deleted: true }, 200);
    }

    await signOutTempSession();
    console.error("delete-own-account deleteUser failed after cleanup", {
      userId,
      deletedCount,
      deleteError: deleteErr.message,
      lookupStatus: checkErr?.status ?? null,
      lookupCode: checkErr?.code ?? null,
      lookupError: checkErr?.message ?? null,
      userStillPresent: Boolean(checkUser?.user),
    });
    return json(
      {
        error:
          "Could not delete account. Please retry deleting your account.",
      },
      500,
    );
  }

  return json({ deleted: true }, 200);
});

async function listAllPaths(
  admin: SupabaseClient,
  bucket: string,
  prefix: string,
): Promise<string[]> {
  const paths: string[] = [];
  let offset = 0;

  while (true) {
    const { data, error } = await admin.storage.from(bucket).list(prefix, {
      limit: LIST_PAGE_SIZE,
      offset,
      sortBy: { column: "name", order: "asc" },
    });
    if (error) {
      throw new Error(`${bucket}/${prefix}: ${error.message}`);
    }
    const items = data ?? [];
    for (const item of items) {
      const fullPath = `${prefix}/${item.name}`;
      if (item.id === null) {
        paths.push(...(await listAllPaths(admin, bucket, fullPath)));
      } else {
        paths.push(fullPath);
      }
    }
    if (items.length < LIST_PAGE_SIZE) {
      break;
    }
    offset += LIST_PAGE_SIZE;
  }

  return paths;
}

async function removePaths(
  admin: SupabaseClient,
  bucket: string,
  paths: string[],
): Promise<number> {
  let removed = 0;
  for (let i = 0; i < paths.length; i += REMOVE_BATCH_SIZE) {
    const batch = paths.slice(i, i + REMOVE_BATCH_SIZE);
    const { error } = await admin.storage.from(bucket).remove(batch);
    if (error) {
      throw new Error(`${bucket} remove failed: ${error.message}`);
    }
    removed += batch.length;
  }
  return removed;
}

function json(payload: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}
