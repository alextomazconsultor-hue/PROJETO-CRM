create table public.crm_access_requests (
  user_id uuid primary key references auth.users(id) on delete cascade,
  nome text not null,
  email text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id)
);

alter table public.crm_access_requests enable row level security;
revoke all on table public.crm_access_requests from public, anon, authenticated;
grant select, update on table public.crm_access_requests to authenticated;

create policy crm_access_requests_read_self_or_admin
  on public.crm_access_requests for select to authenticated
  using ((select auth.uid()) = user_id or private.current_crm_role() = 'admin');

create policy crm_access_requests_update_admin
  on public.crm_access_requests for update to authenticated
  using (private.current_crm_role() = 'admin')
  with check (private.current_crm_role() = 'admin');

create or replace function private.capture_crm_access_request()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_name text;
begin
  if new.email is null or btrim(new.email) = '' then return new; end if;
  v_name := coalesce(
    nullif(btrim(new.raw_user_meta_data ->> 'nome'), ''),
    nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''),
    split_part(new.email, '@', 1)
  );
  insert into public.crm_access_requests (user_id, nome, email)
  values (new.id, v_name, lower(btrim(new.email)))
  on conflict (user_id) do nothing;
  return new;
end;
$function$;

revoke all on function private.capture_crm_access_request() from public, anon, authenticated;
drop trigger if exists on_auth_user_created_crm_access on auth.users;
create trigger on_auth_user_created_crm_access after insert on auth.users
  for each row execute function private.capture_crm_access_request();

create or replace function public.approve_crm_access(p_user_id uuid)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare v_request public.crm_access_requests%rowtype;
begin
  if private.current_crm_role() is distinct from 'admin' then
    raise exception 'Somente o administrador pode aprovar acessos';
  end if;
  select * into v_request from public.crm_access_requests
   where user_id = p_user_id and status = 'pending' for update;
  if not found then raise exception 'Solicitação pendente não encontrada'; end if;

  insert into public.usuarios (id, nome, email, perfil, corretor_ref)
  values (v_request.user_id, v_request.nome, v_request.email, 'corretor', v_request.nome)
  on conflict (id) do nothing;
  insert into public.corretores (nome) values (v_request.nome)
  on conflict (nome) do nothing;

  update public.crm_access_requests set status = 'approved',
    reviewed_at = now(), reviewed_by = (select auth.uid())
  where user_id = p_user_id;
end;
$function$;

revoke all on function public.approve_crm_access(uuid) from public, anon;
grant execute on function public.approve_crm_access(uuid) to authenticated;

create or replace function public.reject_crm_access(p_user_id uuid)
returns void language plpgsql security invoker set search_path = ''
as $function$
begin
  if private.current_crm_role() is distinct from 'admin' then
    raise exception 'Somente o administrador pode rejeitar acessos';
  end if;
  update public.crm_access_requests set status = 'rejected',
    reviewed_at = now(), reviewed_by = (select auth.uid())
  where user_id = p_user_id and status = 'pending';
  if not found then raise exception 'Solicitação pendente não encontrada'; end if;
end;
$function$;

revoke all on function public.reject_crm_access(uuid) from public, anon;
grant execute on function public.reject_crm_access(uuid) to authenticated;

drop policy if exists etapas_select on public.etapas;
drop policy if exists etapas_insert on public.etapas;
drop policy if exists etapas_update on public.etapas;
drop policy if exists etapas_delete on public.etapas;
create policy etapas_select_approved_users on public.etapas for select to authenticated
  using (private.current_crm_role() in ('admin', 'gestor', 'corretor'));
create policy etapas_insert_admin_gestor on public.etapas for insert to authenticated
  with check (private.current_crm_role() in ('admin', 'gestor'));
create policy etapas_update_admin_gestor on public.etapas for update to authenticated
  using (private.current_crm_role() in ('admin', 'gestor'))
  with check (private.current_crm_role() in ('admin', 'gestor'));
create policy etapas_delete_admin_gestor on public.etapas for delete to authenticated
  using (private.current_crm_role() in ('admin', 'gestor'));

drop policy if exists allow_all_corretores on public.corretores;
create policy corretores_select_approved_users on public.corretores for select to authenticated
  using (private.current_crm_role() in ('admin', 'gestor', 'corretor'));
create policy corretores_insert_admin_gestor on public.corretores for insert to authenticated
  with check (private.current_crm_role() in ('admin', 'gestor'));
create policy corretores_update_admin_gestor on public.corretores for update to authenticated
  using (private.current_crm_role() in ('admin', 'gestor'))
  with check (private.current_crm_role() in ('admin', 'gestor'));
create policy corretores_delete_admin_gestor on public.corretores for delete to authenticated
  using (private.current_crm_role() in ('admin', 'gestor'));

drop policy if exists allow_all_empreendimentos on public.empreendimentos;
create policy empreendimentos_select_public on public.empreendimentos for select to anon, authenticated
  using (true);
create policy empreendimentos_insert_admin_gestor on public.empreendimentos for insert to authenticated
  with check (private.current_crm_role() in ('admin', 'gestor'));
create policy empreendimentos_update_admin_gestor on public.empreendimentos for update to authenticated
  using (private.current_crm_role() in ('admin', 'gestor'))
  with check (private.current_crm_role() in ('admin', 'gestor'));
create policy empreendimentos_delete_admin_gestor on public.empreendimentos for delete to authenticated
  using (private.current_crm_role() in ('admin', 'gestor'));

drop policy if exists tarefas_team_select on public.tarefas;
create policy tarefas_team_select on public.tarefas for select to authenticated
  using (
    private.current_crm_role() = 'admin'
    or private.gestor_can_manage_task(corretor, followup_lead_id)
    or (private.current_crm_role() = 'corretor' and corretor = private.current_crm_broker())
  );

drop policy if exists vip_ayra_etapas_select on public.vip_ayra_etapas;
create policy vip_ayra_etapas_select on public.vip_ayra_etapas for select to authenticated
  using (private.current_crm_role() in ('admin', 'gestor', 'corretor'));

drop policy if exists "bot_config leitura" on public.bot_config;
create policy bot_config_read_approved_users on public.bot_config for select to authenticated
  using (private.current_crm_role() in ('admin', 'gestor', 'corretor'));

revoke execute on function public.admin_set_gestor_managed_brokers(uuid, text[]) from anon;
revoke execute on function public.gestor_list_managed_brokers() from anon;
grant execute on function public.admin_set_gestor_managed_brokers(uuid, text[]) to authenticated;
grant execute on function public.gestor_list_managed_brokers() to authenticated;
