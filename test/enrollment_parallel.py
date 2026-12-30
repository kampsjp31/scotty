"""Exercise the production migration on a disposable PostgreSQL service with Supabase-compatible identities."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from uuid import uuid4
import psycopg
def connection():
 return psycopg.connect('dbname=scotty_ci host=localhost user=postgres password=fixture',autocommit=True)
director,ensemble=uuid4(),uuid4()
users=[uuid4() for _ in range(101)]
with connection() as db:
 db.execute("""
 create role authenticated;
 create role anon;
 create schema auth;
 create schema scotty_private;
 create schema extensions;
 create extension pgcrypto schema extensions;
 create table auth.users(id uuid primary key,email text,is_anonymous boolean default false);
 create function auth.uid() returns uuid language sql stable as $$select current_setting('test.uid')::uuid$$;
 create function auth.jwt() returns jsonb language sql stable as $$select '{}'::jsonb$$;
 create table ensembles(id uuid primary key,owner_id uuid,name text);
 create table parts(ensemble_id uuid,instrument text);
 create table memberships(ensemble_id uuid,user_id uuid,instrument text,instruments text[],display_name text,email text,member_type text,device_mode text,primary key(ensemble_id,user_id));
 create table player_preferences(ensemble_id uuid,user_id uuid,default_part text,primary key(ensemble_id,user_id),foreign key(ensemble_id,user_id) references memberships on delete cascade);
 create function scotty_private.is_director(e uuid) returns boolean language sql stable as $$ select exists(select from public.ensembles where id=e and owner_id=auth.uid()) $$;
 """)
 db.execute(next(Path('supabase/migrations').glob('*_enrollment.sql')).read_text())
 db.execute("insert into ensembles values(%s,%s,'Wind')",(ensemble,director))
 db.execute("select set_config('test.uid',%s,false)",(str(director),))
 for u in users:db.execute("insert into auth.users(id) values(%s)",(u,))
 code=db.execute("select manage_enrollment(%s,'save',array['Horn'])->>'code'",(ensemble,)).fetchone()[0]
 def join(uid):
  with connection() as c:
   c.execute("select set_config('test.uid',%s,false)",(str(uid),))
   c.execute("set role authenticated")
   gate.wait(timeout=45)
   result=c.execute("select join_ensemble(%s,'Horn','Test')",(code,)).fetchone()[0]
   assert result['id']==str(ensemble)
 for batch in [users[:100],[users[-1]]*12]:
  gate=Barrier(len(batch))
  with ThreadPoolExecutor(len(batch)) as pool:list(pool.map(join,batch))
 for table in ['memberships','player_preferences']:
  assert db.execute('select count(*) from '+table).fetchone()[0]==101
 print('100 distinct concurrent players plus 12 simultaneous submissions from one account passed')
