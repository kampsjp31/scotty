create table scotty_private.enrollment(
 eid uuid primary key references public.ensembles on delete cascade,
 code text unique not null, enabled boolean not null default false, choices text[] not null default '{}');
create table scotty_private.removed(
 eid uuid references public.ensembles on delete cascade, uid uuid references auth.users on delete cascade,
 label text, primary key(eid,uid));
create table scotty_private.join_limits(
 subject text primary key, since timestamptz not null, attempts int not null);
alter table scotty_private.enrollment enable row level security;
alter table scotty_private.removed enable row level security;
alter table scotty_private.join_limits enable row level security;
revoke all on scotty_private.enrollment,scotty_private.removed,scotty_private.join_limits from public,anon,authenticated;

create function scotty_private.membership_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then
  if old.device_mode is null and exists(select from auth.users where id=old.user_id) and exists(select from public.ensembles where id=old.ensemble_id) then
   insert into scotty_private.removed values(old.ensemble_id,old.user_id,coalesce(old.display_name,old.email,'Member')) on conflict do nothing;
  end if;
  return old;
 end if;
 if new.device_mode is null and exists(select from scotty_private.removed where eid=new.ensemble_id and uid=new.user_id) then raise exception 'Ask your director to restore access'; end if;
 if tg_op='UPDATE' and new.instruments is distinct from old.instruments then
  delete from public.player_preferences where ensemble_id=new.ensemble_id and user_id=new.user_id and not(default_part=any(new.instruments));
 end if;
 return new;
end $$;
revoke all on function scotty_private.membership_guard() from public,anon,authenticated;
create trigger enrollment_guard before insert or update of instruments or delete on public.memberships for each row execute function scotty_private.membership_guard();

create function public.manage_enrollment(e uuid, action text default 'read', options text[] default null, restore_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r scotty_private.enrollment; proposed text[]; fresh text;
begin
 if not coalesce(scotty_private.is_director(e),false) or coalesce((auth.jwt()->>'is_anonymous')::boolean,false) then raise exception 'Director required'; end if;
 if action in ('save','rotate') then
  if options is null or cardinality(options) not between 1 and 200 or exists(select from unnest(options) x where x is null or x<>trim(x) or length(x) not between 1 and 100 or lower(x) in ('score','all') or x ~ '[[:cntrl:]]') then raise exception 'Check instrument choices'; end if;
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',1+(get_byte(b,i)%32),1),'') into fresh from (select extensions.gen_random_bytes(8) b) s cross join generate_series(0,7)i;
  insert into scotty_private.enrollment as a values(e,fresh,true,options) on conflict(eid) do update set enabled=true,choices=options,code=case when action='rotate' then fresh else a.code end;
 elsif action='close' then update scotty_private.enrollment set enabled=false where eid=e;
 elsif action='restore' then delete from scotty_private.removed where eid=e and uid=restore_id;
 elsif action<>'read' then raise exception 'Invalid action'; end if;
 select * into r from scotty_private.enrollment where eid=e;
 select array_agg(distinct x order by x) into proposed from (select instrument x from public.parts where ensemble_id=e union select unnest(instruments) from public.memberships where ensemble_id=e) s where lower(trim(x)) not in ('','all','score');
 return jsonb_build_object('code',r.code,'enabled',coalesce(r.enabled,false),'choices',coalesce(r.choices,proposed,'{}'),'removed',coalesce((select jsonb_agg(jsonb_build_object('id',uid,'name',label)) from scotty_private.removed where eid=e),'[]'));
end $$;

create function public.join_ensemble(token text, choice text default null, player text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r scotty_private.enrollment; u auth.users; n int; k text; bad constant jsonb:='{"error":"Code unavailable. Check with your director."}';
begin
 select * into u from auth.users where id=auth.uid() and not is_anonymous;
 if u.id is null then return bad; end if;
 foreach k in array array[u.id::text, 'source-'||md5(coalesce(nullif(current_setting('request.headers',true),'')::jsonb->>'cf-connecting-ip',u.id::text))] loop
  insert into scotty_private.join_limits as l values(k,now(),1) on conflict(subject) do update set
   attempts=case when l.since<now()-interval '1 minute' then 1 else l.attempts+1 end,
   since=case when l.since<now()-interval '1 minute' then now() else l.since end returning attempts into n;
  if n>(case when k like 'source-%' then 600 else 20 end) then return '{"error":"Please retry in a minute."}'; end if;
 end loop;
 select * into r from scotty_private.enrollment where enabled and code=upper(regexp_replace(token,'[[:space:]-]','','g')) for share;
 if not found or exists(select from scotty_private.removed where eid=r.eid and uid=u.id) then return bad; end if;
 if choice is not null then
  if not(choice=any(r.choices)) or length(trim(coalesce(player,''))) not between 1 and 200 or scotty_private.is_director(r.eid) then return bad; end if;
  insert into public.memberships(ensemble_id,user_id,instrument,instruments,display_name,email,member_type)
  values(r.eid,u.id,choice,array[choice],trim(player),u.email,'member') on conflict do nothing;
  if found then insert into public.player_preferences values(r.eid,u.id,choice); end if;
 end if;
 return jsonb_build_object('id',r.eid,'name',(select name from public.ensembles where id=r.eid),'choices',r.choices);
end $$;
revoke all on function public.manage_enrollment(uuid,text,text[],uuid),public.join_ensemble(text,text,text) from public,anon,authenticated;
grant execute on function public.manage_enrollment(uuid,text,text[],uuid),public.join_ensemble(text,text,text) to authenticated;
