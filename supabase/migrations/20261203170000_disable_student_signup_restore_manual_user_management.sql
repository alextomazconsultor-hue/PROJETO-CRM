-- Disable public CRM student signup requests while preserving existing request records.
drop trigger if exists on_auth_user_created_crm_access on auth.users;
drop function if exists private.capture_crm_access_request();
drop function if exists public.approve_crm_access(uuid);
drop function if exists public.reject_crm_access(uuid);
revoke all on table public.crm_access_requests from public, anon, authenticated;
