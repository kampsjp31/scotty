begin;
create schema scotty_intake;
revoke all on schema scotty_intake from public,anon,authenticated;
grant usage on schema scotty_intake to anon,authenticated;
create table public.beta_feedback (
 id uuid primary key default gen_random_uuid(),
 created_at timestamptz not null default now(),
 kind text not null check(kind in ('Bug','Feature request','General feedback')),
 device text not null check(device in ('Android','iPhone','iPad','Web','Other')),
 version text not null check(length(version) between 1 and 40),
 model text not null check(length(model)<=100),
 area text not null check(area in ('Music reader','Performance','Library','Connectivity','Account','Other')),
 description text not null check(length(btrim(description)) between 1 and 4000),
 contact_name text not null check(length(contact_name)<=100),
 email text not null check(length(email)<=254 and (email='' or email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$')),
 image text check(length(image)<=410000 and image ~ '^/9j/[a-zA-Z0-9+/]*={0,2}$'),
 has_image boolean generated always as (image is not null) stored,
 status text not null default 'New' check(status in ('New','Under review','Planned','In progress','Resolved','Closed')),
 priority text not null default 'Normal' check(priority in ('Low','Normal','High','Urgent')),
 release text not null default '' check(length(release)<=40),
 notes text not null default '' check(length(notes)<=8000)
);
create index beta_feedback_recent on public.beta_feedback(created_at desc);
alter table public.beta_feedback enable row level security;
revoke all on public.beta_feedback from public,anon,authenticated;
grant select, update(status,priority,release,notes) on public.beta_feedback to authenticated;
create policy administrator_review on public.beta_feedback for select to authenticated
 using (exists(select 1 from public.director_roles where user_id=(select auth.uid()) and role='administrator'));
create policy administrator_edit on public.beta_feedback for update to authenticated
 using (exists(select 1 from public.director_roles where user_id=(select auth.uid()) and role='administrator'))
 with check (exists(select 1 from public.director_roles where user_id=(select auth.uid()) and role='administrator'));

-- One atomic write, no public reads, no raw network identifiers retained.
create table scotty_intake.throttle (source text, posted timestamptz default now());
alter table scotty_intake.throttle enable row level security;
revoke all on scotty_intake.throttle from public,anon,authenticated;
create function scotty_intake.submit(payload jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare
 headers jsonb:=coalesce(nullif(current_setting('request.headers',true),''),'{}')::jsonb;
 source_id text:=md5(coalesce(headers->>'cf-connecting-ip',split_part(headers->>'x-forwarded-for',',',1),'local')||current_date::text);
 pic text:=nullif(payload->>'image','');
begin
 if payload is null or pg_column_size(payload)>450000 or length(coalesce(pic,''))>410000 then raise exception 'invalid_feedback'; end if;
 perform pg_advisory_xact_lock(65320261220);
 delete from scotty_intake.throttle where posted < now()-interval '1 day';
 if (select count(*) from scotty_intake.throttle where source=source_id and posted>now()-interval '10 minutes')>=30
 or (select count(*) from scotty_intake.throttle)>=500 then raise exception 'feedback_busy'; end if;
 if pic is not null then
  if (select coalesce(sum(octet_length(image)),0) from public.beta_feedback)>75000000 then raise exception 'image_limit'; end if;
  if right(encode(decode(pic,'base64'),'hex'),4) <> 'ffd9' then raise exception 'invalid_image'; end if;
 end if;
 insert into public.beta_feedback(kind,device,version,model,area,description,contact_name,email,image)
 values(payload->>'kind',payload->>'device',coalesce(nullif(trim(payload->>'version'),''),'Unknown'),trim(coalesce(payload->>'model','')),payload->>'area',trim(payload->>'description'),trim(coalesce(payload->>'contact_name','')),trim(coalesce(payload->>'email','')),pic);
 insert into scotty_intake.throttle(source) values(source_id);
end$$;
create function public.send_beta_feedback(payload jsonb) returns void language sql security invoker set search_path=''
 as $$select scotty_intake.submit(payload)$$;
revoke all on function scotty_intake.submit(jsonb),public.send_beta_feedback(jsonb) from public,anon,authenticated;
grant execute on function scotty_intake.submit(jsonb),public.send_beta_feedback(jsonb) to anon,authenticated;
commit;
