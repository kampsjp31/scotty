begin;
create table public.player_readiness(
 ensemble_id uuid not null,
 user_id uuid not null default auth.uid(),
 downloaded_count integer not null default 0 check(downloaded_count between 0 and 3000),
 downloaded_at timestamptz,
 expires_at timestamptz,
 following boolean not null default false,
 last_seen timestamptz not null default now(),
 primary key(ensemble_id,user_id),
 foreign key(ensemble_id,user_id) references public.memberships(ensemble_id,user_id) on delete cascade
);
alter table public.player_readiness enable row level security;
revoke all on public.player_readiness from public,anon,authenticated;
grant select,insert,update on public.player_readiness to authenticated;
create policy readiness_read on public.player_readiness for select to authenticated using(user_id=(select auth.uid()) or scotty_private.is_director(ensemble_id));
create policy readiness_insert on public.player_readiness for insert to authenticated with check(user_id=(select auth.uid()) and scotty_private.is_member(ensemble_id));
create policy readiness_update on public.player_readiness for update to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()) and scotty_private.is_member(ensemble_id));
create function scotty_private.readiness_stamp() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='UPDATE' and (new.user_id,new.ensemble_id) is distinct from (old.user_id,old.ensemble_id) then raise exception 'Cannot move readiness';end if;
 new.last_seen=now();return new;
end;
$$;
revoke all on function scotty_private.readiness_stamp() from public,anon,authenticated;
create trigger readiness_stamp before insert or update on public.player_readiness for each row execute function scotty_private.readiness_stamp();
commit;