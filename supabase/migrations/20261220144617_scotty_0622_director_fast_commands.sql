-- Transient previews only. The committed scotty-page channel remains read-only.
create policy scotty_preview_read on realtime.messages for select to authenticated
 using (extension = 'broadcast' and
  case when (select realtime.topic()) ~ '^scotty-fast:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   then scotty_private.is_director(substring((select realtime.topic()) from 13)::uuid)
     or scotty_private.is_member(substring((select realtime.topic()) from 13)::uuid)
   else false end);
create policy scotty_preview_send on realtime.messages for insert to authenticated
 with check (extension = 'broadcast' and
  case when (select realtime.topic()) ~ '^scotty-fast:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
   then scotty_private.is_director(substring((select realtime.topic()) from 13)::uuid)
   else false end);
