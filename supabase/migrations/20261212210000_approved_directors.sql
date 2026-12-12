begin;
create table public.director_roles(
 user_id uuid primary key references auth.users(id) on delete cascade,
 role text not null check(role in ('director','administrator')),
 approved_at timestamptz not null default now()
);
alter table public.director_roles enable row level security;
revoke all on public.director_roles from public,anon,authenticated;
grant select on public.director_roles to authenticated;
-- Preserve existing ensemble owners. The project owner's known account is administrator.
insert into public.director_roles(user_id,role)
select distinct owner_id,case when owner_id='8dfb52a5-0d40-4462-97ab-d25f5ea56521'::uuid then 'administrator' else 'director' end from public.ensembles;
create policy own_director_role on public.director_roles for select to authenticated using(user_id=(select auth.uid()));
create function scotty_private.has_director_role() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.director_roles where user_id=(select auth.uid()))
$$;
revoke all on function scotty_private.has_director_role() from public,anon;
grant execute on function scotty_private.has_director_role() to authenticated;
create or replace function scotty_private.is_director(e uuid) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.has_director_role() and exists(select 1 from public.ensembles where id=e and owner_id=(select auth.uid()))
$$;
alter policy ensemble_create on public.ensembles with check(owner_id=(select auth.uid()) and scotty_private.has_director_role());
alter policy ensemble_read on public.ensembles using(scotty_private.is_director(id) or scotty_private.is_member(id));
create function public.set_scotty_director(p_email text,p_approve boolean) returns text language plpgsql security definer set search_path='' as $$
declare target uuid; existing_role text;
begin
 if auth.uid() is null or not exists(select 1 from public.director_roles where user_id=auth.uid() and role='administrator') then raise exception 'Administrator approval required' using errcode='42501';end if;
 select id into target from auth.users where lower(trim(email))=lower(trim(p_email)) and email_confirmed_at is not null;
 if target is null then raise exception 'No verified Scotty account found for that email. Ask the director to sign in first.';end if;
 select role into existing_role from public.director_roles where user_id=target;
 if existing_role='administrator' then raise exception 'Administrator access cannot be changed here';end if;
 if p_approve then
 insert into public.director_roles(user_id,role) values(target,'director') on conflict(user_id) do nothing;
 return 'Director approved.';
 else
 delete from public.director_roles where user_id=target and role='director';
 return 'Director access revoked. Existing ensembles are preserved.';
 end if;
end;
$$;
revoke all on function public.set_scotty_director(text,boolean) from public,anon,authenticated;
grant execute on function public.set_scotty_director(text,boolean) to authenticated;
commit;