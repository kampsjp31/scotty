begin;
create table public.director_devices(
 ensemble_id uuid not null references public.ensembles(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 key_id text not null check(key_id ~ '^[0-9a-f]{16}$'),
 public_key text not null check(length(public_key) between 80 and 200),
 registered_at timestamptz not null default now(),
 primary key(ensemble_id,key_id)
);
alter table public.director_devices enable row level security;
revoke all on public.director_devices from public,anon,authenticated;
grant select,insert,delete on public.director_devices to authenticated;
create function scotty_private.valid_director_device(e uuid,u uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.director_roles where user_id=u) and
 (exists(select 1 from public.ensembles where id=e and owner_id=u) or exists(select 1 from public.memberships where ensemble_id=e and user_id=u and member_type='director'))
$$;
revoke all on function scotty_private.valid_director_device(uuid,uuid) from public,anon;
grant execute on function scotty_private.valid_director_device(uuid,uuid) to authenticated;
create policy device_read on public.director_devices for select to authenticated using((scotty_private.is_director(ensemble_id) or scotty_private.is_member(ensemble_id)) and scotty_private.valid_director_device(ensemble_id,user_id));
create policy device_create on public.director_devices for insert to authenticated with check(user_id=(select auth.uid()) and scotty_private.is_director(ensemble_id));
create policy device_delete on public.director_devices for delete to authenticated using(scotty_private.is_director(ensemble_id));
alter table public.performance_state add column sync_version bigint not null default 0 check(sync_version>=0);
update public.performance_state set sync_version=(extract(epoch from clock_timestamp())*1000)::bigint;
create or replace function scotty_private.performance_stamp() returns trigger language plpgsql set search_path='' as $$
declare t bigint:=(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if tg_op='UPDATE' then
  if new.ensemble_id<>old.ensemble_id then raise exception 'Cannot move a performance session';end if;
  if new.sync_version>old.sync_version then
   if new.sync_version>t+120000 then raise exception 'Director clock is too far ahead';end if;
  else
   new.sync_version=greatest(t,old.sync_version+1);
   if (new.active,new.song_id,new.title,new.category) is not distinct from (old.active,old.song_id,old.title,old.category)
    and (new.next_song_id,new.performance_name) is distinct from (old.next_song_id,old.performance_name)
   then new.command_id=old.command_id;else new.command_id=gen_random_uuid();end if;
  end if;
 else
  if new.sync_version=0 then new.sync_version=t;new.command_id=gen_random_uuid();
  elsif new.sync_version>t+120000 then raise exception 'Director clock is too far ahead';end if;
 end if;
 new.updated_at=now();return new;
end;
$$;
-- A newer local command can sync to cloud only if it has not been superseded.
create function public.publish_scotty_state(p_ensemble uuid,p_active boolean,p_song uuid,p_next uuid,p_name text,p_command uuid,p_version bigint) returns public.performance_state language plpgsql security invoker set search_path='' as $$
declare result public.performance_state; s public.songs%rowtype; t bigint:=(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if not scotty_private.is_director(p_ensemble) then raise exception 'Director only' using errcode='42501';end if;
 if p_version<=0 or p_version>t+120000 then raise exception 'Invalid command clock';end if;
 if p_song is not null then select * into strict s from public.songs where ensemble_id=p_ensemble and id=p_song;end if;
 insert into public.performance_state(ensemble_id,active,song_id,title,category,next_song_id,performance_name,command_id,sync_version)
 values(p_ensemble,p_active,p_song,s.title,s.category,p_next,p_name,p_command,p_version)
 on conflict(ensemble_id) do update set active=excluded.active,song_id=excluded.song_id,title=excluded.title,category=excluded.category,next_song_id=excluded.next_song_id,performance_name=excluded.performance_name,command_id=excluded.command_id,sync_version=excluded.sync_version
 where public.performance_state.sync_version<excluded.sync_version
 returning * into result;
 if not found then select * into result from public.performance_state where ensemble_id=p_ensemble;end if;
 return result;
end;
$$;
revoke all on function public.publish_scotty_state(uuid,boolean,uuid,uuid,text,uuid,bigint) from public,anon,authenticated;
grant execute on function public.publish_scotty_state(uuid,boolean,uuid,uuid,text,uuid,bigint) to authenticated;
commit;