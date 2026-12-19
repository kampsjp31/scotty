-- Authoritative, private fast path for page-only updates. The original
-- performance_state subscription and polling still recover missed events.
create policy scotty_page_broadcast_read on realtime.messages
 for select to authenticated
 using (
  extension = 'broadcast' and
  case when (select realtime.topic()) ~ '^scotty-page:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   then scotty_private.is_member(substring((select realtime.topic()) from 13)::uuid)
     or scotty_private.is_director(substring((select realtime.topic()) from 13)::uuid)
   else false end
 );
-- No INSERT policy for this topic: clients cannot forge page broadcasts.
create function scotty_private.broadcast_shared_page() returns trigger
 language plpgsql security definer set search_path='' as $$
begin
 if new.active and old.active and new.command_id=old.command_id
    and old.shared_page is not null and new.shared_page is not null
    and new.shared_page<>old.shared_page and auth.uid() is not null
    and scotty_private.is_director(new.ensemble_id) then
  begin
   perform realtime.send(
    jsonb_build_object('ensemble_id',new.ensemble_id,'command_id',new.command_id,
     'active',new.active,'song_id',new.song_id,'shared_page',new.shared_page,
     'sync_version',new.sync_version,'next_song_id',new.next_song_id,
     'next_title',new.next_title,'performance_name',new.performance_name),
    'page','scotty-page:'||new.ensemble_id::text,true);
  exception when others then
   -- Broadcast is an optional accelerator; never block the original write.
   raise warning 'Scotty page broadcast unavailable: %',sqlstate;
  end;
 end if;
 return new;
end; $$;
revoke all on function scotty_private.broadcast_shared_page() from public,anon,authenticated;
create trigger scotty_fast_page_broadcast after update on public.performance_state
 for each row execute function scotty_private.broadcast_shared_page();
