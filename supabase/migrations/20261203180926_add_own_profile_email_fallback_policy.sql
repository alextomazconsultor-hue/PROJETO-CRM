drop policy if exists usuarios_self_or_management_read on public.usuarios;

create policy usuarios_self_or_management_read
on public.usuarios
for select
to authenticated
using (
  id = (select auth.uid())
  or (
    (select auth.uid()) is not null
    and lower(email) = lower((select auth.jwt() ->> 'email'))
  )
  or private.current_crm_role() = 'admin'
);
