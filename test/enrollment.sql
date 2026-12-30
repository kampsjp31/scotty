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
