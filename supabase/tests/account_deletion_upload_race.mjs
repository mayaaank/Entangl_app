// Overlaps a storage insert with account deletion.
// An in-flight upload share-locks the profile. Setting deletion_started_at
// waits for that upload to commit, so the following cleanup sees the object
// and a successful deletion leaves nothing behind.

import fs from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath } from "node:url";

const require = createRequire(process.env.PG_PACKAGE_JSON ?? import.meta.url);
const { Client } = require("pg");
const migrationPath = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "../migrations/20261229025500_account_deletion_lock.sql",
);

const databaseUrl = process.env.DATABASE_URL;
if (!databaseUrl) {
  console.error("DATABASE_URL is required");
  process.exit(1);
}

const userId = "11111111-1111-4111-8111-111111111111";
const objectName = `${userId}/race.jpg`;

function fenceSql() {
  const sql = fs.readFileSync(migrationPath, "utf8");
  const start = sql.indexOf("-- >>> account_deletion_upload_fence");
  const end = sql.indexOf("-- <<< account_deletion_upload_fence");
  if (start < 0 || end < start) {
    throw new Error("upload fence markers missing from the migration");
  }
  return sql.slice(start, end);
}

function hasBlocker(value) {
  if (Array.isArray(value)) return value.length > 0;
  if (typeof value === "string") return value.length > 2 && value !== "{}";
  return false;
}

async function waitForBlockedUpdate(admin) {
  const deadline = Date.now() + 5000;
  while (Date.now() < deadline) {
    const activity = await admin.query(`
      SELECT query, pg_blocking_pids(pid) AS blockers
      FROM pg_stat_activity
      WHERE datname = current_database()
        AND pid <> pg_backend_pid()
        AND state = 'active'
    `);
    const waiting = activity.rows.find((row) =>
      String(row.query).includes("deletion_started_at") &&
      hasBlocker(row.blockers)
    );
    if (waiting) return true;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  return false;
}

async function main() {
  const admin = new Client({ connectionString: databaseUrl });
  const upload = new Client({ connectionString: databaseUrl });
  const deletion = new Client({ connectionString: databaseUrl });
  await Promise.all([admin.connect(), upload.connect(), deletion.connect()]);

  try {
    await admin.query("DROP SCHEMA IF EXISTS private CASCADE");
    await admin.query("DROP SCHEMA IF EXISTS storage CASCADE");
    await admin.query("DROP TABLE IF EXISTS public.profiles");
    await admin.query("CREATE SCHEMA storage");
    await admin.query(`
      CREATE FUNCTION storage.foldername(name text)
      RETURNS text[]
      LANGUAGE sql
      IMMUTABLE
      AS $$
        SELECT CASE
          WHEN name IS NULL OR name = '' THEN NULL
          ELSE (
            SELECT parts[1:array_length(parts, 1) - 1]
            FROM (SELECT string_to_array(name, '/') AS parts) AS parsed
          )
        END
      $$
    `);
    await admin.query(`
      CREATE TABLE public.profiles (
        id uuid PRIMARY KEY,
        deletion_started_at timestamptz
      )
    `);
    await admin.query(`
      CREATE TABLE storage.objects (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        bucket_id text NOT NULL,
        name text NOT NULL
      )
    `);
    await admin.query(fenceSql());
    await admin.query("INSERT INTO public.profiles (id) VALUES ($1)", [userId]);

    await upload.query("BEGIN");
    await upload.query(
      "INSERT INTO storage.objects (bucket_id, name) VALUES ('post-images', $1)",
      [objectName],
    );

    const updatePromise = deletion.query(
      `UPDATE public.profiles
       SET deletion_started_at = clock_timestamp()
       WHERE id = $1
         AND deletion_started_at IS NULL`,
      [userId],
    );

    const blocked = await waitForBlockedUpdate(admin);
    if (!blocked) {
      throw new Error("deletion lock did not wait for the in-flight upload");
    }

    const hidden = await admin.query(
      "SELECT count(*)::int AS n FROM storage.objects",
    );
    if (hidden.rows[0].n !== 0) {
      throw new Error("uncommitted upload was visible before the lock");
    }

    await upload.query("COMMIT");
    await updatePromise;

    const visible = await admin.query(
      "SELECT name FROM storage.objects ORDER BY name",
    );
    if (visible.rows.length !== 1 || visible.rows[0].name !== objectName) {
      throw new Error(
        `upload committed after the lock was not visible: ${JSON.stringify(visible.rows)}`,
      );
    }

    await admin.query("DELETE FROM storage.objects WHERE name LIKE $1", [
      `${userId}/%`,
    ]);
    const afterCleanup = await admin.query(
      "SELECT count(*)::int AS n FROM storage.objects",
    );
    if (afterCleanup.rows[0].n !== 0) {
      throw new Error("successful deletion left an uploaded object behind");
    }

    let rejected = false;
    try {
      await admin.query(
        "INSERT INTO storage.objects (bucket_id, name) VALUES ('avatars', $1)",
        [`${userId}/late.jpg`],
      );
    } catch (err) {
      rejected = String(err.message).includes("Account deletion in progress");
    }
    if (!rejected) {
      throw new Error("upload after the lock was not rejected");
    }

    const leftover = await admin.query(
      "SELECT count(*)::int AS n FROM storage.objects",
    );
    if (leftover.rows[0].n !== 0) {
      throw new Error("rejected upload left a storage object behind");
    }

    await admin.query(
      "INSERT INTO storage.objects (bucket_id, name) VALUES ('other', $1)",
      [`${userId}/ignored.txt`],
    );
    await admin.query(
      "INSERT INTO storage.objects (bucket_id, name) VALUES ('avatars', $1)",
      ["not-a-user/file.jpg"],
    );

    console.log(
      "account deletion overlapped an in-flight upload and left no user object behind",
    );
  } finally {
    await Promise.all([
      admin.end().catch(() => {}),
      upload.end().catch(() => {}),
      deletion.end().catch(() => {}),
    ]);
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
