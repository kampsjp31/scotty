-- Run after migration inside a transaction and roll back.
do $$
declare d uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid; c text; a jsonb;
begin
 insert into auth.users(id,email,is_anonymous) values(d,d||'@example.invalid',false);
 insert into public.director_roles(user_id,role) values(d,'director');
 insert into public.ensembles(id,owner_id,name) values(e,d,'QA');
 perform set_config('request.jwt.claim.sub',d::text,true);
 c:=public.manage_enrollment(e,'save',array['Horn','Flute'])->>'code';
 assert length(c)=8;
 for i in 1..100 loop
  u:=gen_random_uuid();
  insert into auth.users(id,email,is_anonymous) values(u,u||'@example.invalid',false);
  perform set_config('request.jwt.claim.sub',u::text,true);
  assert public.join_ensemble(lower(c),'Score','Test')?'error';
  assert public.join_ensemble(c,'Horn','Test')->>'id'=e::text;
  perform public.join_ensemble(c,'Flute','Test');
 end loop;
 assert (select count(*) from public.player_preferences where ensemble_id=e and default_part='Horn')=100;
 begin perform public.manage_enrollment(e);raise exception 'unexpected grant';exception when raise_exception then assert sqlerrm='Director required';end;
 update public.memberships set instruments=array['Flute'],instrument='Flute' where ensemble_id=e and user_id=u;
 assert not exists(select from public.player_preferences where ensemble_id=e and user_id=u);
 delete from public.memberships where ensemble_id=e and user_id=u;
 assert public.join_ensemble(c,'Horn','Test')?'error';
 perform set_config('request.jwt.claim.sub',d::text,true);
 perform public.manage_enrollment(e,'restore',null,u);
 a:=public.manage_enrollment(e,'rotate',array['Flute']);
 assert public.join_ensemble(c)?'error';
 perform public.manage_enrollment(e,'close');
 assert public.join_ensemble(a->>'code')?'error';
 for i in 1..22 loop a:=public.join_ensemble('wrong');end loop;
 assert a->>'error' like '%minute%';
end $$;
do $$
declare d uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); v uuid; c text; kind text;
begin
 insert into auth.users(id,email,is_anonymous) values(d,d||'@example.invalid',false),(u,u||'@example.invalid',false),(p,null,true);
 insert into public.director_roles(user_id,role) values(d,'director');
 insert into public.ensembles(id,owner_id,name) values(e,d,'Compatibility');
 perform set_config('request.jwt.claim.sub',d::text,true);
 c:=public.manage_enrollment(e,'save',array['Flute'])->>'code';
 perform set_config('request.jwt.claim.sub',p::text,true);
 assert public.join_ensemble(c)?'error';
 foreach kind in array array['fixed','loaner'] loop
  insert into public.device_pairings(ensemble_id,device_name,device_mode,instruments) values(e,'Test',kind,array['Flute']) returning code into v;
  perform public.scotty_pair_device(v);
  assert exists(select from public.memberships where ensemble_id=e and user_id=p and device_mode=kind);
  delete from public.memberships where ensemble_id=e and user_id=p;
 end loop;
 perform set_config('request.jwt.claim.sub',u::text,true);
 insert into public.invites(ensemble_id,instrument,instruments) values(e,'Flute',array['Flute']) returning code into v;
 perform public.redeem_scotty_invite(v);
 delete from public.memberships where ensemble_id=e and user_id=u;
 insert into public.invites(ensemble_id,instrument,instruments) values(e,'Flute',array['Flute']) returning code into v;
 begin perform public.redeem_scotty_invite(v);raise exception 'Block bypass';exception when raise_exception then assert sqlerrm like 'Ask your director%';end;
 assert not has_table_privilege('authenticated','scotty_private.enrollment','select');
 assert not has_function_privilege('anon','public.join_ensemble(text,text,text)','execute');
end $$;
do $$
declare d uuid:=gen_random_uuid(); other_d uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); other_e uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); c text;
begin
 insert into auth.users(id,email,is_anonymous) select x,x||'@example.invalid',false from unnest(array[d,other_d,u,staff])x;
 insert into public.director_roles(user_id,role) values(d,'director'),(other_d,'director');
 insert into public.ensembles(id,owner_id,name) values(e,d,'QA'),(other_e,other_d,'QA');
 insert into public.memberships(ensemble_id,user_id,instrument,instruments,member_type) values(e,staff,'Horn',array['Horn'],'staff'),(other_e,u,'Horn',array['Horn'],'member');
 perform set_config('request.jwt.claim.sub',d::text,true);
 set local role authenticated;
 c:=public.manage_enrollment(e,'save',array['Flute'])->>'code';
 begin perform public.manage_enrollment(other_e,'close');raise exception 'Other ensemble managed';exception when raise_exception then assert sqlerrm='Director required';end;
 perform set_config('request.jwt.claim.sub',u::text,true);
 assert public.join_ensemble(c,'Flute','Same name')->>'id'=e::text;
 assert not exists(select from public.memberships where ensemble_id=e and user_id=staff);
 assert not scotty_private.can_read_part(e,'Horn');
 assert scotty_private.can_read_part(e,'Flute');
 assert scotty_private.can_read_part(e,'All');
 assert not exists(select from public.beta_feedback);
 perform set_config('request.jwt.claim.sub',staff::text,true);
 begin perform public.manage_enrollment(e);raise exception 'Unauthorized code visibility';exception when raise_exception then assert sqlerrm='Director required';end;
 begin update public.memberships set member_type='director' where ensemble_id=e and user_id=u;exception when insufficient_privilege or raise_exception then null;end;
 assert (select member_type from public.memberships where ensemble_id=e and user_id=u)='member';
 perform set_config('request.jwt.claim.sub',d::text,true);
 update public.memberships set instruments=array['Horn'] where ensemble_id=e and user_id=u;
 perform set_config('request.jwt.claim.sub',u::text,true);
 assert not scotty_private.can_read_part(e,'Flute');
 perform set_config('request.jwt.claim.sub',d::text,true);
 delete from public.memberships where ensemble_id=e and user_id=u;
 reset role;
 assert exists(select from public.memberships where ensemble_id=other_e and user_id=u);
 assert exists(select from auth.users where id=u);
end $$;
