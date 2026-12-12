begin;
create function scotty_private.can_manage_ensemble(e uuid) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.is_director(e) or exists(select 1 from public.memberships where ensemble_id=e and user_id=(select auth.uid()) and member_type='staff')
$$;
revoke all on function scotty_private.can_manage_ensemble(uuid) from public,anon;
grant execute on function scotty_private.can_manage_ensemble(uuid) to authenticated;
create or replace function scotty_private.can_read_part(e uuid,i text) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.can_manage_ensemble(e) or exists(select 1 from public.memberships m where m.ensemble_id=e and m.user_id=(select auth.uid()) and (i='All' or i=any(m.instruments) or exists(select 1 from unnest(m.instruments) a where scotty_private.part_section(a)=scotty_private.part_section(i))))
$$;
alter policy part_create on public.parts with check(scotty_private.can_manage_ensemble(ensemble_id));
alter policy part_edit on public.parts using(scotty_private.can_manage_ensemble(ensemble_id)) with check(scotty_private.can_manage_ensemble(ensemble_id));
alter policy part_delete on public.parts using(scotty_private.can_manage_ensemble(ensemble_id));
alter policy songs_create on public.songs with check(scotty_private.can_manage_ensemble(ensemble_id));
alter policy songs_edit on public.songs using(scotty_private.can_manage_ensemble(ensemble_id)) with check(scotty_private.can_manage_ensemble(ensemble_id));
alter policy songs_delete on public.songs using(scotty_private.can_manage_ensemble(ensemble_id));
alter policy scotty_music_upload on storage.objects with check(bucket_id='scotty-music' and exists(select 1 from public.parts p where p.object_path=objects.name and scotty_private.can_manage_ensemble(p.ensemble_id)));
alter policy scotty_music_delete on storage.objects using(bucket_id='scotty-music' and exists(select 1 from public.parts p where p.object_path=objects.name and scotty_private.can_manage_ensemble(p.ensemble_id)));
alter policy membership_read on public.memberships using(user_id=(select auth.uid()) or scotty_private.can_manage_ensemble(ensemble_id));
alter policy membership_edit on public.memberships using(scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type in ('member','section leader'))) with check(scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type in ('member','section leader')));
alter policy membership_revoke on public.memberships using(scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type in ('member','section leader')));
alter policy invite_read on public.invites using(scotty_private.can_manage_ensemble(ensemble_id));
alter policy invite_create on public.invites with check((scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type='member')) and expires_at>now() and expires_at<=now()+interval '7 days');
alter policy invite_edit on public.invites using(scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type in ('member','section leader'))) with check((scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type in ('member','section leader'))) and expires_at<=now()+interval '7 days');
alter policy invite_revoke on public.invites using(scotty_private.is_director(ensemble_id) or (scotty_private.can_manage_ensemble(ensemble_id) and member_type in ('member','section leader')));
create function scotty_private.only_director_changes_type() returns trigger language plpgsql set search_path='' as $$
begin
 if new.member_type is distinct from old.member_type and not scotty_private.is_director(old.ensemble_id) then raise exception 'Only a director can change member types' using errcode='42501';end if;
 return new;
end;
$$;
revoke all on function scotty_private.only_director_changes_type() from public,anon,authenticated;
create trigger member_type_guard before update of member_type on public.memberships for each row execute function scotty_private.only_director_changes_type();
create trigger invite_type_guard before update of member_type on public.invites for each row execute function scotty_private.only_director_changes_type();
alter policy preference_read on public.player_preferences using(user_id=(select auth.uid()) or scotty_private.can_manage_ensemble(ensemble_id));
create function scotty_private.leads_section(e uuid,u uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.memberships leader join public.memberships member on member.ensemble_id=leader.ensemble_id
 where leader.ensemble_id=e and leader.user_id=(select auth.uid()) and leader.member_type='section leader' and member.user_id=u
 and exists(select 1 from unnest(leader.instruments) a cross join unnest(member.instruments) b where a=b or scotty_private.part_section(a)=scotty_private.part_section(b)))
$$;
revoke all on function scotty_private.leads_section(uuid,uuid) from public,anon;
grant execute on function scotty_private.leads_section(uuid,uuid) to authenticated;
alter policy readiness_read on public.player_readiness using(user_id=(select auth.uid()) or scotty_private.can_manage_ensemble(ensemble_id) or scotty_private.leads_section(ensemble_id,user_id));
-- Staff may edit the catalog, but not change currently called or queued songs.
create function scotty_private.guard_managed_song() returns trigger language plpgsql set search_path='' as $$
declare e uuid; sid uuid;
begin
 if tg_table_name='songs' then
  if tg_op='INSERT' then return new;end if;
  e=old.ensemble_id;sid=old.id;
 else
  if tg_op='INSERT' then e=new.ensemble_id;sid=new.song_id;else e=old.ensemble_id;sid=old.song_id;end if;
 end if;
 if sid is not null and exists(select 1 from public.performance_state p where p.ensemble_id=e and p.active and (p.song_id=sid or p.next_song_id=sid)) then raise exception 'Current or queued song is locked during performance';end if;
 if tg_op='DELETE' then return old;else return new;end if;
end;
$$;
revoke all on function scotty_private.guard_managed_song() from public,anon,authenticated;
-- Metadata guard at DB level. Storage deletion is still separately authorized below.
create trigger guard_live_song before update or delete on public.songs for each row execute function scotty_private.guard_managed_song();
create trigger zz_guard_live_part before insert or update or delete on public.parts for each row execute function scotty_private.guard_managed_song();
alter policy scotty_music_delete on storage.objects using(bucket_id='scotty-music' and exists(select 1 from public.parts p where p.object_path=objects.name and scotty_private.can_manage_ensemble(p.ensemble_id) and not exists(select 1 from public.performance_state s where s.ensemble_id=p.ensemble_id and s.active and (s.song_id=p.song_id or s.next_song_id=p.song_id))));
commit;