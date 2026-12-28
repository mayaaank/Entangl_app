-- Security Issue 15 — Phase C
-- Drops the unused legacy function that contained a hardcoded push webhook secret.
-- Does NOT modify notify_send_push() or move other values to Vault.

DROP FUNCTION IF EXISTS public.trg_dispatch_push_on_notification();
