-- Optional, bounded thumbnail per ensemble. Existing music and client queries are unaffected.
create table public.ensemble_logos (
  ensemble_id uuid primary key references public.ensembles(id) on delete cascade,
  png_base64 text not null,
  constraint ensemble_logo_png_limit check (
    length(png_base64) between 44 and 400000
    and png_base64 like 'iVBORw0KGgo%'
    and png_base64 ~ '^[A-Za-z0-9+/]+={0,2}$'
    and mod(length(png_base64), 4) = 0
    and substring(decode(png_base64,'base64') from 1 for 24) =
      decode('89504e470d0a1a0a0000000d494844520000010000000100','hex')
  )
);
alter table public.ensemble_logos enable row level security;
revoke all on public.ensemble_logos from public, anon, authenticated;
grant select, insert, update, delete on public.ensemble_logos to authenticated;
create policy ensemble_logo_read on public.ensemble_logos for select to authenticated
using (scotty_private.is_director(ensemble_id) or scotty_private.is_member(ensemble_id));
create policy ensemble_logo_insert on public.ensemble_logos for insert to authenticated
with check (scotty_private.is_director(ensemble_id));
create policy ensemble_logo_update on public.ensemble_logos for update to authenticated
using (scotty_private.is_director(ensemble_id)) with check (scotty_private.is_director(ensemble_id));
create policy ensemble_logo_delete on public.ensemble_logos for delete to authenticated
using (scotty_private.is_director(ensemble_id));
