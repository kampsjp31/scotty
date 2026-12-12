begin;
create function scotty_private.part_section(i text) returns text language sql immutable set search_path='' as $$
 select case
 when lower(trim(i)) ~ '^trumpet( [0-9]+)?$' then 'trumpet'
 when lower(trim(i)) ~ '^alto sax(ophone)?( [0-9]+)?$' then 'alto sax'
 when lower(trim(i)) ~ '^(bass )?trombone( [0-9]+)?$' then 'trombone'
 when lower(trim(i)) ~ '^(percussion|perc|aux perc(ussion)?|drum ?set|drum kit|snare( drum)?s?|tenors( [56] drums)?|tenor drums?|quads|quints|cymbals?|bass (drum )?[0-9]+|bass drums?|timpani|mallets?|marimba|vibraphone|xylophone|glockenspiel|bells)( [0-9]+)?$' then 'percussion'
 else null end;
$$;
revoke all on function scotty_private.part_section(text) from public,anon,authenticated;
create or replace function scotty_private.can_read_part(e uuid,i text) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.is_director(e) or exists(
  select 1 from public.memberships m where m.ensemble_id=e and m.user_id=(select auth.uid())
   and (i='All' or i=any(m.instruments) or exists(
    select 1 from unnest(m.instruments) a where scotty_private.part_section(a)=scotty_private.part_section(i)
   ))
 );
$$;
create table public.player_preferences(
 ensemble_id uuid not null,
 user_id uuid not null default auth.uid(),
 default_part text not null check(length(trim(default_part)) between 1 and 100 and default_part=trim(default_part)),
 primary key(ensemble_id,user_id),
 foreign key(ensemble_id,user_id) references public.memberships(ensemble_id,user_id) on delete cascade
);
alter table public.player_preferences enable row level security;
revoke all on public.player_preferences from public,anon,authenticated;
grant select,insert,delete on public.player_preferences to authenticated;
grant update(default_part) on public.player_preferences to authenticated;
create policy preference_read on public.player_preferences for select to authenticated using(user_id=(select auth.uid()) or scotty_private.is_director(ensemble_id));
create policy preference_insert on public.player_preferences for insert to authenticated with check(
 user_id=(select auth.uid()) and scotty_private.is_member(ensemble_id) and scotty_private.can_read_part(ensemble_id,default_part) and default_part not in ('Score','All')
 and (exists(select 1 from public.parts p where p.ensemble_id=player_preferences.ensemble_id and p.instrument=default_part) or exists(select 1 from public.memberships m where m.ensemble_id=player_preferences.ensemble_id and m.user_id=(select auth.uid()) and default_part=any(m.instruments)))
);
create policy preference_update on public.player_preferences for update to authenticated using(user_id=(select auth.uid())) with check(
 user_id=(select auth.uid()) and scotty_private.is_member(ensemble_id) and scotty_private.can_read_part(ensemble_id,default_part) and default_part not in ('Score','All')
 and (exists(select 1 from public.parts p where p.ensemble_id=player_preferences.ensemble_id and p.instrument=default_part) or exists(select 1 from public.memberships m where m.ensemble_id=player_preferences.ensemble_id and m.user_id=(select auth.uid()) and default_part=any(m.instruments)))
);
create policy preference_delete on public.player_preferences for delete to authenticated using(user_id=(select auth.uid()));
commit;