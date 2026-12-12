-- Live performance migration, already applied to the Scotty development project.
begin;
create table public.performance_state (
 ensemble_id uuid primary key references public.ensembles(id) on delete cascade,
 active boolean not null default false,
 title text check (length(trim(title)) between 1 and 200),
 category text check (length(trim(category)) between 1 and 100),
 command_id uuid not null default gen_random_uuid(),
 updated_at timestamptz not null default now(),
 constraint performance_piece_pair check ((title is null)=(category is null)),
 constraint performance_inactive_clear check (active or title is null)
);
alter table public.performance_state enable row level security;
revoke all on public.performance_state from public, anon, authenticated;
grant select,insert,update on public.performance_state to authenticated;
create policy performance_read on public.performance_state for select to authenticated using (scotty_private.is_director(ensemble_id) or scotty_private.is_member(ensemble_id));
create policy performance_create on public.performance_state for insert to authenticated with check (scotty_private.is_director(ensemble_id) and (title is null or exists(select 1 from public.parts p where p.ensemble_id=performance_state.ensemble_id and p.title=performance_state.title and p.category=performance_state.category)));
create policy performance_change on public.performance_state for update to authenticated using (scotty_private.is_director(ensemble_id)) with check (scotty_private.is_director(ensemble_id) and (title is null or exists(select 1 from public.parts p where p.ensemble_id=performance_state.ensemble_id and p.title=performance_state.title and p.category=performance_state.category)));
create function scotty_private.performance_stamp() returns trigger language plpgsql set search_path='' as $$
begin
 new.command_id:=gen_random_uuid();
 new.updated_at:=now();
 if tg_op='UPDATE' then
   if new.ensemble_id<>old.ensemble_id then raise exception 'Cannot move a performance session'; end if;
 end if;
 return new;
end;
$$;
revoke all on function scotty_private.performance_stamp() from public, anon, authenticated;
create trigger performance_stamp before insert or update on public.performance_state for each row execute function scotty_private.performance_stamp();
alter publication supabase_realtime add table public.performance_state;
commit;
