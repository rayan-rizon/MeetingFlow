"""Real PostgreSQL test for renaming the legacy plan id `unlimited` to `premium`.
PGHOST=/tmp PGPORT=55439 python3 Tests/security/plan-rename-database.py
"""
import os, subprocess, uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PSQL = os.environ.get('PSQL', '/opt/homebrew/opt/postgresql@16/bin/psql')
CREATEDB = str(Path(PSQL).with_name('createdb')); DROPDB = str(Path(PSQL).with_name('dropdb'))
DB = 'mf_plan_' + uuid.uuid4().hex[:10]

def sql(text):
    r = subprocess.run([PSQL, '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-d', DB], input=text, text=True, capture_output=True)
    if r.returncode: raise RuntimeError(r.stderr)
    return r.stdout.strip()

migration = next((ROOT / 'supabase/migrations').glob('*_rename_unlimited_plan_to_premium.sql')).read_text()
subprocess.run([CREATEDB, DB], check=True)
try:
    sql("""
      create schema auth; create table auth.users(id uuid primary key);
      create table subscription_plans(id text primary key, name text);
      create table user_subscriptions(user_id uuid primary key references auth.users(id),
        plan_id text references subscription_plans(id), previous_plan_id text);
      create table subscription_plan_prices(plan_id text references subscription_plans(id), stripe_price_id text);
      create table promo_codes(id int primary key, applicable_plans text[]);
      create table promo_redemption_reservations(id int primary key, plan_id text);
      insert into subscription_plans values ('free','Free'),('starter','Starter'),('pro','Pro'),('unlimited','Premium');
      insert into auth.users values ('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
      insert into user_subscriptions values ('00000000-0000-0000-0000-000000000001','unlimited','pro'),
        ('00000000-0000-0000-0000-000000000002','free','unlimited');
      insert into subscription_plan_prices values ('unlimited','price_a'),('pro','price_b');
      insert into promo_codes values (1, array['pro','unlimited']), (2, array['starter']);
      insert into promo_redemption_reservations values (1,'unlimited'),(2,'pro');
      create function require_basic_sync_access() returns text language sql as $$ select case when 'pro' in ('starter','pro','unlimited') then 'unlimited' end $$;
      create table email_log(note text);
      create function note_plan_change() returns trigger language plpgsql as $$ begin
        if new.plan_id is distinct from old.plan_id then insert into email_log values ('plan_changed'); end if; return new; end $$;
      create trigger lifecycle_email after update on user_subscriptions for each row execute function note_plan_change();
      create function untouched() returns text language sql as $$ select 'free' $$;
    """)
    sql(migration)
    assert sql("select string_agg(id, ',' order by id) from subscription_plans") == 'free,premium,pro,starter'
    assert sql("select plan_id from user_subscriptions where user_id='00000000-0000-0000-0000-000000000001'") == 'premium'
    assert sql("select previous_plan_id from user_subscriptions where user_id='00000000-0000-0000-0000-000000000002'") == 'premium'
    assert sql("select plan_id from user_subscriptions where user_id='00000000-0000-0000-0000-000000000002'") == 'free'
    assert sql("select stripe_price_id from subscription_plan_prices where plan_id='premium'") == 'price_a'
    assert sql("select applicable_plans::text from promo_codes where id=1") == '{pro,premium}'
    assert sql("select applicable_plans::text from promo_codes where id=2") == '{starter}'
    assert sql("select string_agg(plan_id, ',' order by id) from promo_redemption_reservations") == 'premium,pro'
    body = sql("select pg_get_functiondef('require_basic_sync_access'::regproc)")
    assert "'premium'" in body and 'unlimited' not in body, body
    assert 'free' in sql("select pg_get_functiondef('untouched'::regproc)")
    # Moving the id is bookkeeping: nobody is told their plan changed, and the trigger stays installed.
    assert sql("select count(*) from email_log") == '0'
    assert sql("select tgenabled from pg_trigger where tgname='lifecycle_email'") == 'O'
    # The foreign keys come back exactly as they were: no lingering cascade.
    assert sql("select count(*) from pg_constraint where contype='f' and confrelid='subscription_plans'::regclass and confupdtype <> 'a'") == '0'
    # Running it again changes nothing.
    sql(migration)
    assert sql("select count(*) from subscription_plans where id='premium'") == '1'
    # A database that never had the old id is left alone.
    sql("delete from user_subscriptions; delete from subscription_plan_prices; delete from subscription_plans where id='premium';")
    sql(migration)
    assert sql("select count(*) from subscription_plans where id in ('premium','unlimited')") == '0'
    print('plan rename database tests passed')
finally:
    subprocess.run([DROPDB, '--if-exists', DB])
