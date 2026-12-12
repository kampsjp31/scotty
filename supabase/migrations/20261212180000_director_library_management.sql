-- Applied to the development database; requires stable song IDs migration.
begin;
grant update(title,category) on public.songs to authenticated;
grant delete on public.songs to authenticated;
create policy songs_edit on public.songs for update to authenticated using (scotty_private.is_director(ensemble_id)) with check (scotty_private.is_director(ensemble_id));
create policy songs_delete on public.songs for delete to authenticated using (scotty_private.is_director(ensemble_id));
grant update(title,category,instrument) on public.parts to authenticated;
create policy part_edit on public.parts for update to authenticated using (scotty_private.is_director(ensemble_id)) with check (scotty_private.is_director(ensemble_id));
create trigger sync_part_song_metadata before update of title,category,instrument on public.parts for each row execute function scotty_private.link_song();
create function scotty_private.sync_song_metadata() returns trigger language plpgsql set search_path='' as $$
begin
 update public.parts set title=new.title,category=new.category where ensemble_id=new.ensemble_id and song_id=new.id;
 update public.performance_state set title=new.title,category=new.category where ensemble_id=new.ensemble_id and song_id=new.id and active;
 return new;
end;
$$;
revoke all on function scotty_private.sync_song_metadata() from public,anon,authenticated;
create trigger sync_song_metadata after update of title,category on public.songs for each row when (old.title is distinct from new.title or old.category is distinct from new.category) execute function scotty_private.sync_song_metadata();
commit;
