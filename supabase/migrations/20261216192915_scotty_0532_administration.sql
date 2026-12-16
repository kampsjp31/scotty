begin;
alter table public.director_roles add column is_owner boolean not null default false;
do $$begin
 if (select count(*) from public.director_roles where role='administrator')<>1 then raise exception 'Verify owner before migrating';end if;
 update public.director_roles set is_owner=true where role='administrator';
end$$;
alter table public.director_roles add check(not is_owner or role='administrator');
create unique index scotty_single_owner on public.director_roles(is_owner) where is_owner;
create function scotty_private.account_directory() returns table(user_id uuid,email text,display_name text,role text) language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.director_roles d where d.user_id=auth.uid() and d.role='administrator') then raise exception 'Administrator only' using errcode='42501';end if;
 return query select d.user_id,u.email::text,coalesce(u.raw_user_meta_data->>'full_name',u.raw_user_meta_data->>'name',u.email)::text,case when d.is_owner then 'owner' else d.role end from public.director_roles d join auth.users u on d.user_id=u.id order by d.is_owner desc,d.role,u.email;
end$$;
create function public.scotty_account_directory() returns table(user_id uuid,email text,display_name text,role text) language sql security invoker set search_path='' as $$select * from scotty_private.account_directory()$$;
create function scotty_private.set_admin(p_email text,p_promote boolean) returns text language plpgsql security definer set search_path='' as $$
declare target uuid; r public.director_roles%rowtype;
begin
 if not exists(select 1 from public.director_roles where user_id=auth.uid() and is_owner) then raise exception 'Owner only' using errcode='42501';end if;
 select id into target from auth.users where lower(email)=lower(trim(p_email)) and email_confirmed_at is not null and not is_anonymous;
 if target is null then raise exception 'Ask this person to sign in with a verified email first';end if;
 select * into r from public.director_roles where user_id=target for update;
 if r.is_owner then raise exception 'Owner privileges are protected';end if;
 if p_promote then insert into public.director_roles(user_id,role) values(target,'administrator') on conflict(user_id) do update set role='administrator' where not director_roles.is_owner;return 'Administrator appointed';end if;
 update public.director_roles set role='director' where user_id=target and role='administrator' and not is_owner;return 'Administrator changed to director';
end$$;
create function public.scotty_set_admin(p_email text,p_promote boolean) returns text language sql security invoker set search_path='' as $$select scotty_private.set_admin(p_email,p_promote)$$;
revoke all on function scotty_private.account_directory(),public.scotty_account_directory(),scotty_private.set_admin(text,boolean),public.scotty_set_admin(text,boolean) from public,anon,authenticated;
grant execute on function scotty_private.account_directory(),public.scotty_account_directory(),scotty_private.set_admin(text,boolean),public.scotty_set_admin(text,boolean) to authenticated;

commit;

