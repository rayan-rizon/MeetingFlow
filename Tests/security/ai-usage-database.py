"""Real PostgreSQL regression tests; no production mutations or provider requests.
PGHOST=/tmp PGPORT=55439 python3 Tests/security/ai-usage-database.py
"""
import concurrent.futures
import json
import os
from pathlib import Path
import re
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[2]
PSQL = os.environ.get('PSQL', '/opt/homebrew/opt/postgresql@16/bin/psql')
DB = 'mf_ai_' + uuid.uuid4().hex[:10]

def sql(text, database=DB, fails=False):
    r = subprocess.run([PSQL, '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-d', database], input=text, text=True, capture_output=True)
    if fails:
        assert r.returncode, text
        return r.stderr
    if r.returncode:
        raise RuntimeError(r.stderr)
    return r.stdout.strip()

def source(pattern):
    return next((ROOT / 'supabase/migrations').glob(pattern)).read_text()

def function(text, name):
    return re.search(r'create(?: or replace)? function public\.' + name + r'\([\s\S]*?\$\$;', text, re.I)[0]

def uid(n):
    return str(uuid.UUID(int=n))

def reserve(n, credits=10, request=None):
    request = request or str(uuid.uuid4())
    row = json.loads(sql(f"select to_jsonb(r) from reserve_ai_usage('{request}','{uid(n)}','openrouter_stream','test-model',{credits}) r;"))
    return request, row

def complete(n, request, credits, outcome='settled', tokens=20):
    return json.loads(sql(f"select complete_ai_usage('{request}','{uid(n)}','{outcome}','test-model',{credits},100,{tokens},2);"))

def dispatch(n, request):
    return sql(f"select dispatch_ai_usage('{request}','{uid(n)}');")

def used(n):
    return float(sql(f"select coalesce(sum(total_credits),0) from usage_summaries where user_id='{uid(n)}';"))

sql(f'create database {DB};', 'postgres')
try:
    sql('''
    do $$ begin create role anon; exception when duplicate_object then null; end $$;
    do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
    do $$ begin create role service_role; exception when duplicate_object then null; end $$;
    create schema auth;
    create table auth.users(id uuid primary key,email_confirmed_at timestamptz);
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table profiles(id uuid primary key,currency text);
    create table subscription_plans(id text primary key,credit_limit int,credit_limit_bdt int,max_rpm int,allowed_models text[],vision_tier text,max_profiles int,burst_capacity float8,burst_refill_per_min float8,hourly_capacity float8);
    insert into subscription_plans values('free',100,100,8,array['test-model'],'none',1,12,10,120),('pro',1000,1000,30,array['test-model'],'advanced',5,30,30,1000),('unlimited',-1,-1,60,array['test-model'],'advanced',-1,60,60,2000);
    create table user_subscriptions(user_id uuid primary key,plan_id text,status text,current_period_start timestamptz,current_period_end timestamptz,updated_at timestamptz default now(),created_at timestamptz default now(),previous_plan_id text,plan_changed_at timestamptz);
    create table usage_summaries(user_id uuid,period_start timestamptz,total_minutes float8 default 0,total_requests bigint default 0,total_tokens_in bigint default 0,total_tokens_out bigint default 0,total_credits float8 default 0,overdraft_credits float8 default 0,updated_at timestamptz,primary key(user_id,period_start));
    create table credit_pack_balances(user_id uuid primary key,available_credits float8 default 0,updated_at timestamptz);
    create table deepgram_stream_usage_leases(user_id uuid,status text,expires_at timestamptz);
    create table request_budgets(user_id uuid primary key,burst_tokens float8,hourly_tokens float8,burst_updated_at timestamptz default now(),hourly_updated_at timestamptz default now(),hourly_rejections bigint default 0,burst_rejections bigint default 0,last_rejected_at timestamptz);
    create table saved_profile_slots(user_id uuid,profile_id uuid,primary key(user_id,profile_id));
    create table usage_logs(id uuid primary key default gen_random_uuid(),user_id uuid,request_type text,ai_model text,tokens_in bigint,tokens_out bigint,duration_seconds float8,credit_cost float8,idempotency_key uuid unique,created_at timestamptz default now());
    create index usage_logs_user_created_idx on usage_logs(user_id,created_at desc);
    create function admit_free_usage(uuid,text) returns text language sql as $$ select nullif(current_setting('test.free_refusal',true),'') $$;
    grant usage on schema auth to authenticated;
    ''')
    billing = source('20260926120000*')
    sql(function(source('20260821120000*'), 'account_is_verified'))
    for name in ['billing_entitlement', 'has_live_meeting', 'reserve_usage_credits_v3', 'reserve_usage_credits_v2', 'check_usage_limit_v2', 'consume_request_budget']:
        sql(function(source('20260927120000*') if name=='billing_entitlement' else billing, name))
    sql(function(source('20260927120000*'), 'enforce_saved_profile_limit'))
    sql('create trigger profile_limit before insert on saved_profile_slots for each row execute function enforce_saved_profile_limit();')
    sql(source('*_ai_usage_recovery_and_dashboard_aggregation.sql'))
    sql(source('*_preserve_inflight_upgrade_entitlements.sql'))
    for n in range(1, 35):
        sql(f"insert into auth.users values('{uid(n)}',now()); insert into profiles values('{uid(n)}','USD');")
    # Concurrent retries of a reservation, dispatch and result apply once.
    key = str(uuid.uuid4())
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        rows = list(pool.map(lambda _: reserve(1,10,key)[1], range(16)))
    assert all(r['allowed'] for r in rows) and used(1)==10
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        assert list(pool.map(lambda _: dispatch(1,key),range(16))).count('t')==1
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        list(pool.map(lambda _: complete(1,key,6),range(16)))
    assert used(1)==6 and sql(f"select count(*) from usage_logs where idempotency_key='{key}';")=='1'
    assert sql(f"select total_requests||':'||total_tokens_out from usage_summaries where user_id='{uid(1)}';")=='1:20'
    sql(f"select reserve_ai_usage('{key}','{uid(2)}','openrouter_stream','test-model',10);",fails=True)
    print('PASS concurrent reserve/dispatch/settle replay and owner isolation')

    # Exhaustion, packs and incremental measured overspend keep existing rules.
    reserve(2,95)
    assert not reserve(2,10)[1]['allowed'] and used(2)==95
    sql(f"insert into credit_pack_balances values('{uid(3)}',40,now());")
    key,_=reserve(3,120); dispatch(3,key); complete(3,key,130)
    assert used(3)==130 and sql(f"select available_credits from credit_pack_balances where user_id='{uid(3)}';")=='10'
    key,_=reserve(4,30); dispatch(4,key); complete(4,key,130)
    assert used(4)==130 and sql(f"select overdraft_credits from usage_summaries where user_id='{uid(4)}';")=='30'
    # Mid-generation upgrades must expose the new allowance immediately.
    key,_=reserve(21,100); dispatch(21,key)
    sql(f"insert into user_subscriptions(user_id,plan_id,status,current_period_start,current_period_end) values('{uid(21)}','pro','active',date_trunc('month',now()),date_trunc('month',now())+interval '1 month');")
    complete(21,key,130)
    assert sql(f"select overdraft_credits from usage_summaries where user_id='{uid(21)}';")=='0'
    print('PASS exhaustion / pack funding / measured overdraft')

    # Transaction failure retains the checkpoint; cron completes exactly once.
    key,_=reserve(5,10); dispatch(5,key)
    sql("alter table usage_logs add constraint inject_failure check(tokens_out<>999);")
    assert complete(5,key,4,tokens=999)['pending']
    assert used(5)==10 and sql(f"select count(*) from usage_logs where user_id='{uid(5)}';")=='0'
    sql("alter table usage_logs drop constraint inject_failure;")
    sql(f"update ai_usage_reservations set next_attempt_at=now()-interval '1 second' where request_id='{key}'; select reconcile_ai_usage();")
    assert used(5)==4 and sql(f"select state from ai_usage_reservations where request_id='{key}';")=='settled'
    print('PASS durable result survives settlement rollback and recovers')

    # A crashed pre-dispatch worker refunds; unknown paid dispatch keeps its hold.
    before,_=reserve(6,10); after,_=reserve(7,12); dispatch(7,after)
    sql(f"update ai_usage_reservations set next_attempt_at=now()-interval '1 second' where request_id in ('{before}','{after}'); select reconcile_ai_usage(); select reconcile_ai_usage();")
    assert used(6)==0 and used(7)==12
    assert sql(f"select state from ai_usage_reservations where request_id='{after}';")=='unknown'
    assert sql(f"select count(*) from usage_logs where user_id='{uid(7)}';")=='1'
    print('PASS orphan refund and conservative ambiguous-dispatch reconciliation')

    # Rollover settles the original period, never the new month's allowance.
    key,_=reserve(8,10); dispatch(8,key)
    old_period=sql(f"select period_start from usage_summaries where user_id='{uid(8)}';")
    sql(f"update usage_summaries set period_start=period_start-interval '1 month' where user_id='{uid(8)}'; update ai_usage_reservations set period_start=period_start-interval '1 month' where request_id='{key}';")
    complete(8,key,3)
    assert used(8)==3 and sql(f"select count(*) from usage_summaries where user_id='{uid(8)}' and period_start='{old_period}';")=='0'
    print('PASS settlement retains original billing period')

    # Free/unverified, vision, insights, background shedding and STT isolation.
    def admit(n, route='openrouter_stream', capability='null'):
        return json.loads(sql(f"select admit_ai_request('{uid(n)}','{route}','interactive',null,'device',{capability});"))
    assert admit(9)['allowed']
    assert admit(10,'openrouter_vision')['reason']=='vision'
    assert admit(10,capability="'meeting_insights'")['reason']=='insights'
    sql(f"update auth.users set email_confirmed_at=null where id='{uid(11)}';")
    assert admit(11)['reason']=='verification'
    assert json.loads(sql(f"set test.free_refusal='duplicate_email'; select admit_ai_request('{uid(12)}','openrouter_stream','interactive',null,'device',null);"))['free_reason']=='duplicate_email'
    assert admit(13,'openrouter_stt')['allowed']
    assert sql(f"select count(*) from request_budgets where user_id='{uid(13)}';")=='0'
    assert sql(f"select count(*) from saved_profile_slots where user_id='{uid(13)}';")=='0'
    sql(f"update request_budgets set burst_tokens=4,burst_updated_at=now() where user_id='{uid(9)}';")
    shed=json.loads(sql(f"select admit_ai_request('{uid(9)}','openrouter_stream','background',null,'device',null);"))
    assert shed['reason']=='budget' and shed['budget']['scope']=='background_shed'
    sql(f"select admit_ai_request('{uid(9)}','openrouter_stream','interactive','{uuid.uuid4()}','device',null);",fails=True)
    # Current subscription rules: trial, payment grace, renewal silence and
    # unlimited plans remain available through the same entitlement function.
    for n,status,end in [(16,'trialing',"now()+interval '10 days'"),(17,'past_due',"now()+interval '20 days'"),(18,'active',"now()-interval '1 day'")]:
        sql(f"insert into user_subscriptions(user_id,plan_id,status,current_period_start,current_period_end) values('{uid(n)}','pro','{status}',now()-interval '2 days',{end});")
        assert admit(n,'openrouter_vision')['allowed']
        assert admit(n,capability="'meeting_insights'")['allowed']
    sql(f"insert into user_subscriptions(user_id,plan_id,status,current_period_start,current_period_end) values('{uid(19)}','unlimited','active',now()-interval '2 days',now()+interval '28 days');")
    unlimited_key,row=reserve(19,10000)
    assert row['allowed']; dispatch(19,unlimited_key); complete(19,unlimited_key,20000)
    assert used(19)==20000
    # Distinct concurrent requests cannot overspend the allowance.
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        rows=list(pool.map(lambda _: reserve(20,10)[1],range(20)))
    assert sum(r['allowed'] for r in rows)==10 and used(20)==100
    print('PASS admission entitlement, free eligibility, profile cap, STT and background priorities')

    # ai-proxy runs a live answer's admission and credit hold side by side
    # (2026-10-27): replay a meeting's worst case on real locks. One user,
    # overlapping answers (a prefetch beside a live answer), each answer's two
    # transactions on separate connections at the same moment. Admission takes
    # the per-user advisory lock and the request_budgets row; the hold takes a
    # per-request lock and the usage_summaries / credit_pack_balances rows.
    audit = source('20261027120000*')
    for name in ['billing_entitlement', 'admit_ai_request']:
        sql(re.search(r'create or replace function public\.' + name + r'\([\s\S]*?\$function\$;', audit, re.I)[0])
    sql(f"insert into user_subscriptions(user_id,plan_id,status,current_period_start,current_period_end) values('{uid(22)}','pro','active',now()-interval '2 days',now()+interval '28 days');")
    def live_answer(i):
        request = str(uuid.uuid4())
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pair:
            admitted = pair.submit(lambda: json.loads(sql(
                f"select admit_ai_request('{uid(22)}','openrouter_stream','interactive',null,'device',null);")))
            held = pair.submit(lambda: reserve(22, 5, request)[1])
            admitted, held = admitted.result(), held.result()
        if held['allowed'] and admitted['allowed']:
            dispatch(22, request); complete(22, request, 3); return 'settled'
        if held['allowed']:
            complete(22, request, 0, 'refunded', 0); return 'refunded'
        return 'refused'
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        outcomes = list(pool.map(live_answer, range(60)))
    settled = outcomes.count('settled')
    # Pro's burst budget refuses part of a 60-answer burst; those holds refund.
    assert settled > 0 and outcomes.count('refunded') > 0, outcomes
    assert used(22) == 3 * settled, (used(22), settled)
    assert sql(f"select count(*) from ai_usage_reservations where user_id='{uid(22)}' and state<>'settled' and state<>'refunded';") == '0'
    assert float(sql(f"select burst_tokens from request_budgets where user_id='{uid(22)}';")) >= 0
    print(f'PASS admission beside the credit hold: {settled} settled, {outcomes.count("refunded")} refunded, no deadlock or leak')

    # >1000 historical rows: exact totals, deterministic latest 12 and ownership.
    sql(f"insert into usage_logs(user_id,request_type,credit_cost,duration_seconds,tokens_out,created_at) select '{uid(14)}',case when i%2=0 then 'openrouter_stream' else 'gemini_stream' end,0.25,2,10,now()-i*interval '1 second' from generate_series(1,2505) i;")
    result=json.loads(sql(f"set request.jwt.claim.sub='{uid(14)}'; select get_my_usage_dashboard(now()-interval '30 days',now());"))
    assert sum(r['requests'] for r in result['groups'])==2505
    assert sum(r['credits'] for r in result['groups'])==626.25
    assert len(result['latest'])==12
    empty=json.loads(sql(f"set request.jwt.claim.sub='{uid(15)}'; select get_my_usage_dashboard(now()-interval '30 days',now());"))
    assert empty=={'groups':[],'latest':[]}
    sql("select get_my_usage_dashboard(now()-interval '30 days',now());",fails=True)
    sql(f"set request.jwt.claim.sub='{uid(14)}'; select get_my_usage_dashboard(now()-interval '91 days',now());",fails=True)
    print('PASS dashboard complete aggregation, bounded response, history compatibility and ownership')
    for fn in ['admit_ai_request(uuid,text,text,uuid,text,text)','reserve_ai_usage(uuid,uuid,text,text,float8)','dispatch_ai_usage(uuid,uuid)','complete_ai_usage(uuid,uuid,text,text,float8,bigint,bigint,float8)','finalize_ai_usage(uuid)','reconcile_ai_usage(integer)']:
        assert sql(f"select has_function_privilege('anon','{fn}','execute') or has_function_privilege('authenticated','{fn}','execute');")=='f',fn
    assert sql("select has_table_privilege('authenticated','ai_usage_reservations','select');")=='f'
    print('PASS service-only ledger and mutation privileges')
finally:
    sql(f'drop database {DB} with (force);','postgres')
