begin;
alter table public.memberships add column member_type text not null default 'member' check(member_type in ('director','staff','section leader','member'));
alter table public.invites add column member_type text not null default 'member' check(member_type in ('director','staff','section leader','member'));
grant update(member_type) on public.memberships,public.invites to authenticated;
create or replace function scotty_private.is_director(e uuid) returns boolean language sql stable security definer set search_path='' as $$
 select scotty_private.has_director_role() and (exists(select 1 from public.ensembles where id=e and owner_id=(select auth.uid())) or exists(select 1 from public.memberships where ensemble_id=e and user_id=(select auth.uid()) and member_type='director'))
$$;
-- A co-director must also have independently approved account-level director access.
alter table public.performance_state add column performance_name text not null default 'Performance' check(length(trim(performance_name)) between 1 and 120), add column next_song_id uuid, add column next_title text;
alter table public.performance_state add constraint next_song_scope foreign key(ensemble_id,next_song_id) references public.songs(ensemble_id,id) on delete restrict;
create function scotty_private.queue_metadata() returns trigger language plpgsql set search_path='' as $$
begin
 if not new.active then new.next_song_id=null; end if;
 if new.next_song_id is null then new.next_title=null;
 else select title into strict new.next_title from public.songs where ensemble_id=new.ensemble_id and id=new.next_song_id; end if;
 return new;
end;
$$;
revoke all on function scotty_private.queue_metadata() from public,anon,authenticated;
create trigger zz_queue_metadata before insert or update on public.performance_state for each row execute function scotty_private.queue_metadata();
create or replace function scotty_private.performance_stamp() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='UPDATE' then
  if new.ensemble_id<>old.ensemble_id then raise exception 'Cannot move a performance session'; end if;
  if (new.active,new.song_id,new.title,new.category) is not distinct from (old.active,old.song_id,old.title,old.category)
   and (new.next_song_id,new.performance_name) is distinct from (old.next_song_id,old.performance_name)
   then new.command_id=old.command_id; else new.command_id=gen_random_uuid(); end if;
 else new.command_id=gen_random_uuid();end if;
 new.updated_at=now();return new;
end;
$$;
grant update(performance_name,next_song_id) on public.performance_state to authenticated;
create or replace function public.redeem_scotty_invite(p_code uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare invitation public.invites%rowtype;u auth.users%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in first';end if;
 select * into strict u from auth.users where id=auth.uid();
 delete from public.invites where code=p_code and expires_at>now() returning * into invitation;
 if not found then raise exception 'Invalid, used or expired invitation';end if;
 if scotty_private.is_director(invitation.ensemble_id) then raise exception 'You already direct this ensemble';end if;
 if invitation.email is not null and (u.email_confirmed_at is null or lower(trim(u.email)) is distinct from lower(trim(invitation.email))) then raise exception 'Sign in with the email address on your roster invitation';end if;
 insert into public.memberships(ensemble_id,user_id,instrument,instruments,display_name,email,member_type)
 values(invitation.ensemble_id,u.id,invitation.instrument,invitation.instruments,left(coalesce(nullif(invitation.display_name,''),nullif(u.raw_user_meta_data->>'full_name',''),nullif(u.raw_user_meta_data->>'name',''),split_part(u.email,'@',1)),200),u.email,invitation.member_type);
 return invitation.ensemble_id;
end;
$$;
commit;