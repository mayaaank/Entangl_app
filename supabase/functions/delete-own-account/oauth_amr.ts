// Fresh Google sign-in evidence on a Supabase access token.
//
// Supabase Auth puts an Authentication Methods Reference on the access token.
// A new OAuth grant (including Google with prompt=select_account) stores:
//   "amr": [{ "method": "oauth", "timestamp": <unix seconds> }]
// Token refresh keeps the original session, so its timestamp does not move.
// https://supabase.com/docs/guides/auth/jwt-fields

export const RECENT_OAUTH_MAX_AGE_SECONDS = 300;

export type AuthUserForDeletion = {
  id: string;
  email?: string | null;
  app_metadata?: { provider?: unknown; providers?: unknown } | null;
  identities?: Array<{
    provider?: string;
    identity_data?: Record<string, unknown> | null;
  }> | null;
};

type GoogleIdentity = {
  userId: string;
  googleEmail: string;
  googleSubject: string;
  providers: string[];
};

/**
 * True when [jwt] is the caller's own access token and carries a fresh
 * Google OAuth `amr` entry. [user] must be the user returned by
 * `auth.getUser` for that same token. Signature checks stay with getUser;
 * this reads the payload only to see `amr`, `sub`, `email`, and `app_metadata`.
 * `user_metadata` is ignored because the account owner can edit it.
 */
export function hasFreshGoogleOAuth(
  jwt: string,
  user: AuthUserForDeletion,
  nowSec = Math.floor(Date.now() / 1000),
  maxAgeSeconds = RECENT_OAUTH_MAX_AGE_SECONDS,
): boolean {
  const payload = decodeJwtPayload(jwt);
  const google = googleIdentity(user);
  if (!payload || !google) return false;
  if (payload.sub !== google.userId) return false;
  if (normalizeEmail(payload.email) !== google.googleEmail) return false;
  if (!sameGoogleProviders(payload.app_metadata, google.providers)) return false;
  return hasFreshOauthEntry(payload.amr, nowSec, maxAgeSeconds);
}

function googleIdentity(user: AuthUserForDeletion): GoogleIdentity | null {
  if (!user.id) return null;
  const identities = user.identities ?? [];
  const google = identities.filter((identity) => identity.provider === "google");
  if (google.length !== 1) return null;
  const otherOauth = identities.some((identity) => {
    const provider = identity.provider ?? "";
    return provider !== "google" && provider !== "email" && provider !== "phone";
  });
  if (otherOauth) return null;

  const data = google[0]?.identity_data;
  if (!data) return null;
  const subject = googleSubject(data);
  const email = normalizeEmail(data.email);
  if (!subject || !email) return null;
  if (user.email && normalizeEmail(user.email) !== email) return null;

  const meta = user.app_metadata;
  if (!meta || meta.provider !== "google") return null;
  const providers = stringList(meta.providers);
  if (!providers || !isGoogleOnlyProviderList(providers)) return null;

  return {
    userId: user.id,
    googleEmail: email,
    googleSubject: subject,
    providers,
  };
}

function googleSubject(data: Record<string, unknown>): string | null {
  const sub = nonEmptyString(data.sub);
  const providerId = nonEmptyString(data.provider_id);
  if (sub && providerId && sub !== providerId) return null;
  return sub ?? providerId;
}

function sameGoogleProviders(jwtMeta: unknown, dbProviders: string[]): boolean {
  if (!jwtMeta || typeof jwtMeta !== "object" || Array.isArray(jwtMeta)) return false;
  const meta = jwtMeta as { provider?: unknown; providers?: unknown };
  if (meta.provider !== "google") return false;
  const providers = stringList(meta.providers);
  if (!providers || !isGoogleOnlyProviderList(providers)) return false;
  return sameStringSet(providers, dbProviders);
}

function isGoogleOnlyProviderList(providers: string[]): boolean {
  return providers.includes("google") &&
    providers.every((provider) =>
      provider === "google" || provider === "email" || provider === "phone"
    );
}

function hasFreshOauthEntry(
  amr: unknown,
  nowSec: number,
  maxAgeSeconds: number,
): boolean {
  if (!Array.isArray(amr)) return false;
  return amr.some((entry) => {
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) return false;
    const record = entry as { method?: unknown; timestamp?: unknown };
    return record.method === "oauth" &&
      isFreshUnixSeconds(record.timestamp, nowSec, maxAgeSeconds);
  });
}

function isFreshUnixSeconds(
  timestamp: unknown,
  nowSec: number,
  maxAgeSeconds: number,
): boolean {
  if (typeof timestamp !== "number" || !Number.isSafeInteger(timestamp)) return false;
  if (timestamp < 0 || !Number.isSafeInteger(nowSec)) return false;
  const age = nowSec - timestamp;
  return age >= 0 && age <= maxAgeSeconds;
}

function decodeJwtPayload(jwt: string): Record<string, unknown> | null {
  const parts = jwt.split(".");
  if (parts.length !== 3 || parts[1].length === 0) return null;
  try {
    const b64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const padded = b64 + "=".repeat((4 - (b64.length % 4)) % 4);
    const binary = atob(padded);
    const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
    const payload = JSON.parse(new TextDecoder().decode(bytes));
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) return null;
    return payload as Record<string, unknown>;
  } catch {
    return null;
  }
}

function stringList(value: unknown): string[] | null {
  if (!Array.isArray(value) || value.some((item) => typeof item !== "string")) return null;
  return value;
}

function nonEmptyString(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : null;
}

function normalizeEmail(value: unknown): string | null {
  const email = nonEmptyString(value);
  return email ? email.toLowerCase() : null;
}

function sameStringSet(left: string[], right: string[]): boolean {
  const sort = (values: string[]) => [...new Set(values)].sort().join("\0");
  return sort(left) === sort(right);
}
