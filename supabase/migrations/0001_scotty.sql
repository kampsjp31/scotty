-- Run once on the NEW Scotty development project using the SQL Editor.
begin;
create schema if not exists scotty_private;
revoke all on schema scotty_private from public;
grant usage on schema scotty_private to authenticated;
create table public.ensembles (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 name text not null check (length(trim(name)) between 1 and 120),
 created_at timestamptz not null default now()
);
create table public.memberships (
 ensemble_id uuid not null references public.ensembles(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 instrument text not null check (length(trim(instrument)) between 1 and 100),
 primary key (ensemble_id,user_id)
);
create table public.invites (
 code uuid primary key default gen_random_uuid(),
 ensemble_id uuid not null references public.ensembles(id) on delete cascade,
 instrument text not null check (length(trim(instrument)) between 1 and 100),
 expires_at timestamptz not null default (now()+interval '7 days')
);
create table public.parts (
 id uuid primary key default gen_random_uuid(),
 ensemble_id uuid not null references public.ensembles(id) on delete cascade,
 title text not null check (length(trim(title)) between 1 and 200),
 instrument text not null check (length(trim(instrument)) between 1 and 100),
 category text not null default 'Repertoire' check (length(trim(category)) between 1 and 100),
 object_path text generated always as (ensemble_id::text || '/' || id::text || '.pdf') stored unique,
 created_at timestamptz not null default now()
);
create index memberships_user_idx on public.memberships(user_id);
create index parts_ensemble_idx on public.parts(ensemble_id);
create function scotty_private.is_director(e uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.ensembles where id=e and owner_id=(select auth.uid()));
$$;
create function scotty_private.is_member(e uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.memberships where ensemble_id=e and user_id=(select auth.uid()));
$$;
create function scotty_private.can_read_part(e uuid, i text) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.is_director(e) or exists(select 1 from public.memberships where ensemble_id=e and user_id=(select auth.uid()) and (i='All' or instrument=i));
$$;
revoke all on all functions in schema scotty_private from public, anon, authenticated;
grant execute on all functions in schema scotty_private to authenticated;
alter table public.ensembles enable row level security;
alter table public.memberships enable row level security;
alter table public.invites enable row level security;
alter table public.parts enable row level security;
revoke all on public.ensembles, public.memberships, public.invites, public.parts from public, anon, authenticated;
grant select,insert on public.ensembles to authenticated;
grant select,delete on public.memberships to authenticated;
grant select,insert,delete on public.invites to authenticated;
grant select,insert,delete on public.parts to authenticated;
create policy ensemble_read on public.ensembles for select to authenticated using (owner_id=(select auth.uid()) or scotty_private.is_member(id));
create policy ensemble_create on public.ensembles for insert to authenticated with check (owner_id=(select auth.uid()));
create policy membership_read on public.memberships for select to authenticated using (user_id=(select auth.uid()) or scotty_private.is_director(ensemble_id));
create policy membership_revoke on public.memberships for delete to authenticated using (scotty_private.is_director(ensemble_id));
create policy invite_read on public.invites for select to authenticated using (scotty_private.is_director(ensemble_id));
create policy invite_create on public.invites for insert to authenticated with check (scotty_private.is_director(ensemble_id) and expires_at>now() and expires_at<=now()+interval '7 days');
create policy invite_revoke on public.invites for delete to authenticated using (scotty_private.is_director(ensemble_id));
create policy part_read on public.parts for select to authenticated using (scotty_private.can_read_part(ensemble_id,instrument));
create policy part_create on public.parts for insert to authenticated with check (scotty_private.is_director(ensemble_id));
create policy part_delete on public.parts for delete to authenticated using (scotty_private.is_director(ensemble_id));
create function public.redeem_scotty_invite(p_code uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare invitation public.invites%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in first'; end if;
 delete from public.invites where code=p_code and expires_at>now() returning * into invitation;
 if not found then raise exception 'Invalid, used or expired invitation'; end if;
 if scotty_private.is_director(invitation.ensemble_id) then raise exception 'You already direct this ensemble'; end if;
 insert into public.memberships(ensemble_id,user_id,instrument) values(invitation.ensemble_id,auth.uid(),invitation.instrument);
 return invitation.ensemble_id;
end;
$$;
revoke all on function public.redeem_scotty_invite(uuid) from public, anon, authenticated;
grant execute on function public.redeem_scotty_invite(uuid) to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('scotty-music','scotty-music',false,26214400,array['application/pdf']);
create policy scotty_music_read on storage.objects for select to authenticated using (
 bucket_id='scotty-music' and exists(select 1 from public.parts p where p.object_path=name and scotty_private.can_read_part(p.ensemble_id,p.instrument))
);
create policy scotty_music_upload on storage.objects for insert to authenticated with check (
 bucket_id='scotty-music' and exists(select 1 from public.parts p where p.object_path=name and scotty_private.is_director(p.ensemble_id))
);
create policy scotty_music_delete on storage.objects for delete to authenticated using (
 bucket_id='scotty-music' and exists(select 1 from public.parts p where p.object_path=name and scotty_private.is_director(p.ensemble_id))
);
commit;
