begin;
alter table public.memberships add column device_mode text check(device_mode in ('fixed','loaner'));
alter table public.memberships add check(device_mode is null or (member_type='member' and email is null and (device_mode<>'fixed' or cardinality(instruments)=1)));
create table public.device_pairings(code uuid primary key default gen_random_uuid(),ensemble_id uuid not null references public.ensembles on delete cascade,device_name text not null check(length(trim(device_name)) between 1 and 120),device_mode text not null check(device_mode in ('fixed','loaner')),instruments text[] not null check(cardinality(instruments) between 1 and 20),expires_at timestamptz not null default now()+interval '1 hour',check(device_mode<>'fixed' or cardinality(instruments)=1));
alter table public.device_pairings enable row level security;
revoke all on public.device_pairings from public,anon,authenticated;
grant select,insert,delete on public.device_pairings to authenticated;
create policy pairing_read on public.device_pairings for select to authenticated using(scotty_private.is_director(ensemble_id));
create policy pairing_create on public.device_pairings for insert to authenticated with check(scotty_private.is_director(ensemble_id) and expires_at>now() and expires_at<=now()+interval '24 hours');
create policy pairing_delete on public.device_pairings for delete to authenticated using(scotty_private.is_director(ensemble_id));
create index pairing_ensemble on public.device_pairings(ensemble_id);
create function scotty_private.pair_device(p_code uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare p public.device_pairings;
begin
 if auth.uid() is null or not exists(select 1 from auth.users where id=auth.uid() and is_anonymous) then raise exception 'Pair from a signed-out device';end if;
 -- Serialize pairing attempts for the same account.
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(auth.uid()::text)::bigint);
 if exists(select 1 from public.memberships where user_id=auth.uid()) then raise exception 'Already paired';end if;
 delete from public.device_pairings where code=p_code and expires_at>now() returning * into p;
 if not found then raise exception 'Invalid, used or expired pairing code';end if;
 insert into public.memberships(ensemble_id,user_id,instrument,instruments,display_name,member_type,device_mode) values(p.ensemble_id,auth.uid(),p.instruments[1],p.instruments,p.device_name,'member',p.device_mode);
 return p.ensemble_id;
end$$;
create function public.scotty_pair_device(p_code uuid) returns uuid language sql security invoker set search_path='' as $$select scotty_private.pair_device(p_code)$$;
revoke all on function scotty_private.pair_device(uuid),public.scotty_pair_device(uuid) from public,anon,authenticated;
grant execute on function scotty_private.pair_device(uuid),public.scotty_pair_device(uuid) to authenticated;
create or replace function public.redeem_scotty_invite(p_code uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare invitation public.invites%rowtype;u auth.users%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in first';end if;
 select * into strict u from auth.users where id=auth.uid();
 if u.is_anonymous then raise exception 'Use a device pairing code';end if;
 delete from public.invites where code=p_code and expires_at>now() returning * into invitation;
 if not found then raise exception 'Invalid, used or expired invitation';end if;
 if scotty_private.is_director(invitation.ensemble_id) then raise exception 'You already direct this ensemble';end if;
 if invitation.email is not null and (u.email_confirmed_at is null or lower(trim(u.email)) is distinct from lower(trim(invitation.email))) then raise exception 'Sign in with the email address on your roster invitation';end if;
 insert into public.memberships(ensemble_id,user_id,instrument,instruments,display_name,email,member_type)
 values(invitation.ensemble_id,u.id,invitation.instrument,invitation.instruments,left(coalesce(nullif(invitation.display_name,''),nullif(u.raw_user_meta_data->>'full_name',''),nullif(u.raw_user_meta_data->>'name',''),split_part(u.email,'@',1)),200),u.email,invitation.member_type);
 return invitation.ensemble_id;
end$$;
create or replace function scotty_private.can_read_part(e uuid,i text) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.can_manage_ensemble(e) or exists(select 1 from public.memberships m where m.ensemble_id=e and m.user_id=(select auth.uid()) and (i='All' or i=any(m.instruments) or (m.device_mode is null and exists(select 1 from unnest(m.instruments) a where scotty_private.part_section(a)=scotty_private.part_section(i)))))
$$;
commit;

