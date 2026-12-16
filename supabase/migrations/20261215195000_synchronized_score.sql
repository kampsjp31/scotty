begin;
-- NULL means the existing individual-part mode. Otherwise this is the
-- absolute one-based page of the single ensemble-shared All PDF.
alter table public.performance_state add column shared_page integer;
alter table public.performance_state add constraint performance_shared_page_valid
 check (shared_page is null or (active and song_id is not null and shared_page between 1 and 65535));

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
    and (new.next_song_id,new.performance_name,new.shared_page) is distinct from (old.next_song_id,old.performance_name,old.shared_page)
   then new.command_id=old.command_id;
   else new.command_id=gen_random_uuid();new.shared_page=null;end if;
  end if;
 else
  if new.sync_version=0 then new.sync_version=t;new.command_id=gen_random_uuid();
  elsif new.sync_version>t+120000 then raise exception 'Director clock is too far ahead';end if;
 end if;
 if new.shared_page is not null and
   (select count(*) from public.parts p where p.ensemble_id=new.ensemble_id and p.song_id=new.song_id and p.instrument='All')<>1
 then raise exception 'A synchronized score requires exactly one All PDF';end if;
 new.updated_at=now();return new;
end;
$$;

create function public.publish_scotty_state_v2(p_ensemble uuid,p_active boolean,p_song uuid,p_next uuid,p_name text,p_command uuid,p_version bigint,p_page integer) returns public.performance_state language plpgsql security invoker set search_path='' as $$
declare result public.performance_state; s public.songs%rowtype; t bigint:=(extract(epoch from clock_timestamp())*1000)::bigint;
begin
 if not scotty_private.is_director(p_ensemble) then raise exception 'Director only' using errcode='42501';end if;
 if p_version<=0 or p_version>t+120000 then raise exception 'Invalid command clock';end if;
 if p_page is not null and (not p_active or p_song is null or p_page not between 1 and 65535) then raise exception 'Invalid shared score page';end if;
 if p_song is not null then select * into strict s from public.songs where ensemble_id=p_ensemble and id=p_song;end if;
 insert into public.performance_state(ensemble_id,active,song_id,title,category,next_song_id,performance_name,command_id,sync_version,shared_page)
 values(p_ensemble,p_active,p_song,s.title,s.category,p_next,p_name,p_command,p_version,p_page)
 on conflict(ensemble_id) do update set active=excluded.active,song_id=excluded.song_id,title=excluded.title,category=excluded.category,next_song_id=excluded.next_song_id,performance_name=excluded.performance_name,command_id=excluded.command_id,sync_version=excluded.sync_version,shared_page=excluded.shared_page
 where public.performance_state.sync_version<excluded.sync_version
 returning * into result;
 if not found then select * into result from public.performance_state where ensemble_id=p_ensemble;end if;
 return result;
end;
$$;
revoke all on function public.publish_scotty_state_v2(uuid,boolean,uuid,uuid,text,uuid,bigint,integer) from public,anon,authenticated;
grant execute on function public.publish_scotty_state_v2(uuid,boolean,uuid,uuid,text,uuid,bigint,integer) to authenticated;

-- Keep existing apps and the director website compatible. Old callers launch
-- normal part mode; queue-only updates retain the synchronized page.
create or replace function public.publish_scotty_state(p_ensemble uuid,p_active boolean,p_song uuid,p_next uuid,p_name text,p_command uuid,p_version bigint) returns public.performance_state language sql security invoker set search_path='' as $$
 select public.publish_scotty_state_v2(p_ensemble,p_active,p_song,p_next,p_name,p_command,p_version,null)
$$;
commit;
