"""Run catalogue/history/promo regression checks in a disposable PostgreSQL DB."""
import json, os, subprocess, uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
PSQL=os.environ.get('PSQL','/opt/homebrew/opt/postgresql@16/bin/psql')
DB='mf_catalogue_'+uuid.uuid4().hex[:10]
def sql(text, db=DB, fails=False):
    r=subprocess.run([PSQL,'-X','-qAt','-v','ON_ERROR_STOP=1','-d',db],input=text,text=True,capture_output=True)
    if fails:
        assert r.returncode, 'Expected denial'
        return r.stderr
    if r.returncode: raise RuntimeError(r.stderr)
    return r.stdout.strip()
admin='00000000-0000-4000-8000-000000000001'
user='00000000-0000-4000-8000-000000000002'
sql('create database '+DB,'postgres')
try:
    sql('''do $$ begin create role anon; exception when duplicate_object then null; end $$;
    do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
    do $$ begin create role service_role; exception when duplicate_object then null; end $$;
    create schema auth;
    create function auth.uid() returns uuid language sql as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create function auth.role() returns text language sql as $$ select nullif(current_setting('request.jwt.claim.role',true),'') $$;
    create table user_roles(user_id uuid,role text);
    create table subscription_plans(id text primary key,name text,price_usd_cents integer,
    stripe_price_id_usd text,stripe_price_id_usd_annual text,stripe_price_id_bdt text,stripe_price_id_bdt_annual text,
    credit_limit integer,credit_limit_bdt integer,usage_limit_minutes integer,max_rpm integer,
    burst_capacity integer,burst_refill_per_min integer,hourly_capacity integer,vision_tier text,sort_order integer,is_active boolean);
    create function plan_minutes_estimate(integer) returns integer language sql as $$select $1/10$$;
    create table user_subscriptions(user_id uuid,plan_id text,status text,stripe_subscription_id text);
    create table promo_codes(id uuid,code text,is_active boolean,valid_from timestamptz,valid_until timestamptz,discount_percent integer,applicable_plans text[],max_redemptions integer,current_redemptions integer);
    create table promo_redemptions(user_id uuid,promo_code_id uuid);
    create table promo_redemption_reservations(user_id uuid,promo_code_id uuid,status text);
    insert into subscription_plans(id,name,price_usd_cents,stripe_price_id_usd,stripe_price_id_usd_annual,credit_limit) values
    ('free','Free',0,null,null,120),('pro','Pro',1499,'price_oldmonth','price_oldyear',2500),('unlimited','Premium',1999,'price_premium','price_premiumyear',5500);
    ''')
    sql(f"insert into user_roles values('{admin}','admin'); insert into user_subscriptions values('{user}','unlimited','active','sub_test');")
    before=sql('select json_agg(s) from user_subscriptions s')
    sql((ROOT/'supabase/migrations/20261016085133_synchronized_billing_catalogue.sql').read_text())
    assert sql('select price_usd_annual_cents from subscription_plans where id=\'pro\'')=='14999'
    assert sql("select credit_limit from subscription_plans where id='unlimited'")=='5500'
    patch=dict(id='pro',name='Pro',price_usd_cents=1799,price_usd_annual_cents=18001,credit_limit=2500,max_rpm=20,burst_capacity=20,burst_refill_per_min=10,hourly_capacity=100,vision_tier='advanced',sort_order=2,is_active=True,stripe_price_id_usd='price_newmonth',stripe_price_id_usd_annual='price_newyear')
    def publish(revision=0,actor=admin):
        return f"select publish_billing_plan('{actor}',{revision},'{json.dumps(patch)}'::jsonb);"
    assert sql(publish())=='t'
    assert sql("select price_usd_cents||','||price_usd_annual_cents||','||pricing_revision from subscription_plans where id='pro'")=='1799,18001,1'
    assert sql("select count(*) from subscription_plan_prices where plan_id='pro'")=='4'
    assert 'Reload' in sql(publish(),fails=True)
    sql(publish(1,user),fails=True)
    assert sql('select json_agg(s) from user_subscriptions s')==before
    print('PASS atomic publication, independent annual amount, stale save rejection, retained old prices, untouched testing account')
    sql("set role authenticated; select publish_billing_plan(null,0,'{}');",fails=True)
    sql("set role anon; select * from subscription_plan_prices;",fails=True)
    sql("set request.jwt.claim.role='authenticated'; update subscription_plans set price_usd_cents=1999 where id='pro';",fails=True)
    print('PASS publication/history permissions and legacy display-only price update blocked')
    promo='00000000-0000-4000-8000-000000000003'
    sql(f"insert into promo_codes values('{promo}','TEST',true,now()-interval '1 day',now()+interval '1 day',25,array['pro'],1,0);")
    def validate(plan='pro',uid=admin):
        return sql(f"set request.jwt.claim.sub='{uid}'; select is_valid||':'||coalesce(error_message,'') from validate_signup_promo('test','{uid}','{plan}');")
    assert validate()=='true:'
    assert 'this plan' in validate('starter')
    assert 'new subscriptions only' in validate(uid=user)
    sql(f"insert into promo_redemption_reservations values('{user}','{promo}','pending');")
    assert 'no longer available' in validate()
    print('PASS normalized promo, selected-plan restriction, existing subscriber eligibility and pending capacity')
finally:
    sql('drop database '+DB,'postgres')
