# Known Issues

## Issue 17 — iOS push fails with `"Invalid APNs credential"` and `send-push` may delete valid iOS tokens
- **Status:** Open (recorded only — do not fix yet)
- **Date recorded:** 2026-12-27
- **Symptom:** Sending push notifications to iOS tokens via FCM fails with `"Invalid APNs credential"`.
- **Secondary risk:** In [supabase/functions/send-push/index.ts](file:///Users/mayaaaank/developer/entangl_app/supabase/functions/send-push/index.ts#L149-L181), `shouldDropToken()` deletes rows from `device_tokens` (and clears `profiles.fcm_token`) whenever the uppercased FCM error body includes any of:
  - `UNREGISTERED`
  - `NOT_FOUND`
  - `INVALID_ARGUMENT`
  - `REGISTRATION-TOKEN-NOT-REGISTERED`
  - `INVALID_REGISTRATION`
  Because credential/config errors such as `"Invalid APNs credential"` (`THIRD_PARTY_AUTH_ERROR` or errors containing `INVALID_ARGUMENT` / `NOT_FOUND`) are not excluded, `send-push` may delete valid iOS device tokens due to an APNs credential misconfiguration.
- **Planned follow-up:**
  1. Fix APNs key/certificate configuration in Firebase Cloud Messaging.
  2. Tighten `shouldDropToken()` to only drop tokens on explicit invalid/unregistered token error codes (never on APNs/auth/credential failures).

## Issue 18 — Account deletion calls a missing RPC (`delete_own_account`) and swallows the error
- **Status:** Open (recorded only — do not fix yet)
- **Date recorded:** 2026-12-27
- **Symptom:** Calling `AuthRepository.deleteAccount()` in [lib/data/repositories/auth_repository.dart](file:///Users/mayaaaank/developer/entangl_app/lib/data/repositories/auth_repository.dart#L110-L122) deletes the user's posts, calls `_client.rpc('delete_own_account')`, catches and ignores every exception (`catch (_) {}`), and signs the user out.
- **Root cause:** `public.delete_own_account` does not exist in any schema on the live Supabase database (`lmohyfcmiftvuluhyaqh`), so the RPC always fails silently and the `auth.users` row (plus profile and related data) is never actually deleted.
- **Planned follow-up:** Implement a real server-side account deletion flow (e.g., an authenticated Edge Function using `auth.admin.deleteUser`, plus storage object cleanup) and surface errors instead of swallowing them.
