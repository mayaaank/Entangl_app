import assert from "node:assert/strict";
import test from "node:test";
import {
  hasFreshGoogleOAuth,
  RECENT_OAUTH_MAX_AGE_SECONDS,
  type AuthUserForDeletion,
} from "./oauth_amr.ts";

const NOW = 1_700_000_000;
const USER_ID = "123e4567-e89b-12d3-a456-426614174000";
const GOOGLE_SUBJECT = "109876543210987654321";

function token(payload: Record<string, unknown>): string {
  const bytes = new TextEncoder().encode(JSON.stringify(payload));
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  const body = btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
  return `eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.${body}.signature`;
}

function user(overrides: Partial<AuthUserForDeletion> = {}): AuthUserForDeletion {
  return {
    id: USER_ID,
    email: "Ada@Gmail.com",
    app_metadata: { provider: "google", providers: ["google"] },
    identities: [
      {
        provider: "google",
        identity_data: {
          sub: GOOGLE_SUBJECT,
          provider_id: GOOGLE_SUBJECT,
          email: "ada@gmail.com",
          iss: "https://accounts.google.com",
        },
      },
    ],
    ...overrides,
  };
}

function payload(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    sub: USER_ID,
    email: "ada@gmail.com",
    app_metadata: { provider: "google", providers: ["google"] },
    user_metadata: { sub: "attacker-controlled" },
    amr: [{ method: "oauth", timestamp: NOW }],
    ...overrides,
  };
}

function check(
  jwtPayload: Record<string, unknown>,
  account: AuthUserForDeletion = user(),
  nowSec = NOW,
): boolean {
  return hasFreshGoogleOAuth(token(jwtPayload), account, nowSec);
}

test("accepts Supabase's oauth amr object when the token matches the Google identity", () => {
  assert.equal(RECENT_OAUTH_MAX_AGE_SECONDS, 300);
  assert.equal(check(payload()), true);
});

test("parses an integer unix timestamp and rejects other shapes", () => {
  assert.equal(check(payload({ amr: [{ method: "oauth", timestamp: NOW }] })), true);
  assert.equal(check(payload({ amr: ["oauth"] })), false);
  assert.equal(check(payload({ amr: [{ method: "oauth" }] })), false);
  assert.equal(check(payload({ amr: [{ method: "oauth", timestamp: String(NOW) }] })), false);
  assert.equal(check(payload({ amr: [{ method: "oauth", timestamp: NOW + 0.5 }] })), false);
  assert.equal(check(payload({ amr: [{ method: "OAuth", timestamp: NOW }] })), false);
  assert.equal(check(payload({ amr: { method: "oauth", timestamp: NOW } })), false);
  assert.equal(check(payload({ amr: null })), false);
});

test("rejects future timestamps and entries older than 300 seconds", () => {
  assert.equal(check(payload(), user(), NOW), true);
  assert.equal(
    check(payload({ amr: [{ method: "oauth", timestamp: NOW - 300 }] }), user(), NOW),
    true,
  );
  assert.equal(
    check(payload({ amr: [{ method: "oauth", timestamp: NOW + 1 }] }), user(), NOW),
    false,
  );
  assert.equal(
    check(payload({ amr: [{ method: "oauth", timestamp: NOW - 301 }] }), user(), NOW),
    false,
  );
});

test("accepts one fresh oauth entry beside a stale or future entry", () => {
  assert.equal(
    check(payload({
      amr: [
        { method: "oauth", timestamp: NOW - 301 },
        { method: "password", timestamp: NOW },
        { method: "oauth", timestamp: NOW - 5 },
      ],
    })),
    true,
  );
});

test("requires the verified token to be the same Google identity being deleted", () => {
  assert.equal(check(payload({ sub: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa" })), false);
  assert.equal(check(payload({ email: "other@gmail.com" })), false);
  assert.equal(
    check(payload(), user({
      identities: [
        {
          provider: "google",
          identity_data: { sub: GOOGLE_SUBJECT, email: "other@gmail.com" },
        },
      ],
    })),
    false,
  );
  assert.equal(
    check(payload(), user({
      identities: [
        {
          provider: "google",
          identity_data: { email: "ada@gmail.com" },
        },
      ],
    })),
    false,
  );
  assert.equal(
    check(payload(), user({
      identities: [
        {
          provider: "google",
          identity_data: { sub: GOOGLE_SUBJECT, email: "ada@gmail.com" },
        },
        { provider: "apple", identity_data: { sub: "apple-user" } },
      ],
    })),
    false,
  );
  assert.equal(
    check(payload({
      app_metadata: { provider: "google", providers: ["google", "apple"] },
    })),
    false,
  );
  assert.equal(check(payload({ app_metadata: { provider: "email", providers: ["google"] } })), false);
});
