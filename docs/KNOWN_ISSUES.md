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
- **Status:** Resolved & verified on production (2026-12-29)
- **Date recorded:** 2026-12-27
- **Previous symptom:** `AuthRepository.deleteAccount()` deleted the user's posts client-side, called the missing `public.delete_own_account` RPC inside `catch (_) {}`, and signed the user out without removing the `auth.users` row or uploaded media.
- **Fix:**
  - Migration [20261229025500_account_deletion_lock.sql](file:///Users/mayaaaank/developer/entangl_app/supabase/migrations/20261229025500_account_deletion_lock.sql) (rollback: [account_deletion_lock_rollback.sql](file:///Users/mayaaaank/developer/entangl_app/supabase/sql/account_deletion_lock_rollback.sql)) adds `profiles.deletion_started_at`, `is_not_deleting()`, updates `is_approved()` and `avatars` policies, fences in-flight storage writes via `private.reject_storage_write_during_account_deletion()` (`FOR SHARE` lock on `public.profiles`), and prevents `anon`/`authenticated` (including admins) from modifying `deletion_started_at`.
  - Edge Function [delete-own-account/index.ts](file:///Users/mayaaaank/developer/entangl_app/supabase/functions/delete-own-account/index.ts) + [oauth_amr.ts](file:///Users/mayaaaank/developer/entangl_app/supabase/functions/delete-own-account/oauth_amr.ts) verifies caller identity via Bearer JWT (never trusts body `user_id`), enforces server-side password verification or fresh Google OAuth `amr` (`<= 300s`), acquires a monotonic deletion lock, lists and deletes all 3 user storage buckets with a final empty-bucket recheck, and calls `auth.admin.deleteUser()` (treating retry as success only on explicit `404`/`user_not_found` with no user object).
  - Updated [auth_repository.dart](file:///Users/mayaaaank/developer/entangl_app/lib/data/repositories/auth_repository.dart), [auth_provider.dart](file:///Users/mayaaaank/developer/entangl_app/lib/features/auth/providers/auth_provider.dart), and [delete_account_dialog.dart](file:///Users/mayaaaank/developer/entangl_app/lib/features/settings/widgets/delete_account_dialog.dart) with tests in [delete_account_test.dart](file:///Users/mayaaaank/developer/entangl_app/test/delete_account_test.dart).
- **Production verification:** Deployed migration and Edge Function (`version 1`, `verify_jwt: true`). Verified end-to-end with a disposable account (avatar + `post-images` + `stories` uploads, post row, missing password `400`, wrong password `403`, spoofed body `user_id` ignored, real deletion `200`, post-delete sign-in `400`, and `0` leftover rows/objects while all `13` existing users and `243` storage objects remained intact).
