begin;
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

commit;

