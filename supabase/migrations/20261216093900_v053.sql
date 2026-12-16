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

create table public.setlists(id uuid primary key default gen_random_uuid(),ensemble_id uuid not null references public.ensembles on delete cascade,name text not null check(length(trim(name)) between 1 and 120),entries jsonb not null default '[]');
alter table public.setlists enable row level security;
revoke all on public.setlists from public,anon,authenticated;
grant select,insert,update,delete on public.setlists to authenticated;
create policy setlist_director on public.setlists for all to authenticated using(scotty_private.is_director(ensemble_id)) with check(scotty_private.is_director(ensemble_id));
create index setlists_ensemble on public.setlists(ensemble_id);
create function scotty_private.validate_order(e uuid,items jsonb) returns void language plpgsql set search_path='' as $$
declare item jsonb; sid uuid;
begin
 if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items)>300 then raise exception 'Maximum 300 pieces';end if;
 for item in select value from jsonb_array_elements(items) loop
  if jsonb_typeof(item->'song_id') is distinct from 'string' or jsonb_typeof(item->'shared') is distinct from 'boolean' then raise exception 'Invalid order entry';end if;
  sid=(item->>'song_id')::uuid;
  if not exists(select 1 from public.songs where id=sid and ensemble_id=e) then raise exception 'Piece missing from ensemble';end if;
  if (item->>'shared')::boolean and (select count(*) from public.parts where song_id=sid and ensemble_id=e and instrument='All')<>1 then raise exception 'Synchronized score requires an All PDF';end if;
 end loop;
end$$;
revoke all on function scotty_private.validate_order(uuid,jsonb) from public,anon;
grant execute on function scotty_private.validate_order(uuid,jsonb) to authenticated;
create function scotty_private.setlist_validate() returns trigger language plpgsql set search_path='' as $$begin perform scotty_private.validate_order(new.ensemble_id,new.entries);return new;end$$;
create trigger setlist_validate before insert or update on public.setlists for each row execute function scotty_private.setlist_validate();
alter table public.performance_state add column upcoming jsonb not null default '[]';
create or replace function scotty_private.performance_stamp() returns trigger language plpgsql set search_path='' as $$
declare t bigint:=(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if tg_op='UPDATE' then
  if new.ensemble_id<>old.ensemble_id then raise exception 'Cannot move performance';end if;
  if not new.active then new.upcoming='[]';new.next_song_id=null;
  elsif new.upcoming is distinct from old.upcoming then perform scotty_private.validate_order(new.ensemble_id,new.upcoming);new.next_song_id=(new.upcoming->0->>'song_id')::uuid;
  elsif new.next_song_id is distinct from old.next_song_id then new.upcoming=case when new.next_song_id is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('song_id',new.next_song_id,'shared',false)) end;
  end if;
  if new.sync_version>old.sync_version then if new.sync_version>t+120000 then raise exception 'Director clock too far ahead';end if;
  else new.sync_version=greatest(t,old.sync_version+1);
   if (new.active,new.song_id,new.title,new.category) is not distinct from (old.active,old.song_id,old.title,old.category) then new.command_id=old.command_id;
   else new.command_id=gen_random_uuid();new.shared_page=null;end if;
  end if;
 else
  if new.sync_version=0 then new.sync_version=t;new.command_id=gen_random_uuid();elsif new.sync_version>t+120000 then raise exception 'Director clock too far ahead';end if;
  if new.next_song_id is not null then new.upcoming=jsonb_build_array(jsonb_build_object('song_id',new.next_song_id,'shared',false));else new.upcoming='[]';end if;
 end if;
 if new.shared_page is not null and (select count(*) from public.parts p where p.ensemble_id=new.ensemble_id and p.song_id=new.song_id and p.instrument='All')<>1 then raise exception 'A synchronized score requires exactly one All PDF';end if;
 new.updated_at=now();return new;
end$$;
update public.performance_state set upcoming=jsonb_build_array(jsonb_build_object('song_id',next_song_id,'shared',false)) where active and next_song_id is not null;
create function public.scotty_launch_next(p_ensemble uuid,p_expected bigint,p_command uuid) returns public.performance_state language plpgsql security invoker set search_path='' as $$
declare r public.performance_state; s public.songs; item jsonb;
begin
 if not scotty_private.is_director(p_ensemble) then raise exception 'Director only' using errcode='42501';end if;
 select * into strict r from public.performance_state where ensemble_id=p_ensemble for update;
 if not r.active or r.sync_version<>p_expected or jsonb_array_length(r.upcoming)=0 then raise exception 'Performance changed or queue empty; refresh';end if;
 item=r.upcoming->0;
 select * into strict s from public.songs where id=(item->>'song_id')::uuid and ensemble_id=p_ensemble;
 update public.performance_state set song_id=s.id,title=s.title,category=s.category,shared_page=case when (item->>'shared')::boolean then 1 else null end,command_id=p_command,sync_version=greatest((extract(epoch from clock_timestamp())*1000)::bigint,r.sync_version+1),upcoming=r.upcoming-0,next_song_id=(r.upcoming->1->>'song_id')::uuid where ensemble_id=p_ensemble returning * into r;
 return r;
end$$;
revoke all on function public.scotty_launch_next(uuid,bigint,uuid) from public,anon,authenticated;
grant execute on function public.scotty_launch_next(uuid,bigint,uuid) to authenticated;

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
