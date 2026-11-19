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
    # Older migrations say `unlimited`; production has renamed it to `premium`.
    return next((ROOT / 'supabase/migrations').glob(pattern)).read_text().replace("'unlimited'", "'premium'")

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

def prepare_security_fixture():
    # Apply the current security boundary migration to the real ledger fixture.
    sql("""
      alter table auth.users add column banned_until timestamptz;
      alter table subscription_plans add column monthly_capture_limit integer default -1;
      update subscription_plans set monthly_capture_limit=5 where id='free';
      alter table user_subscriptions add column stripe_subscription_id text, add column cancel_at_period_end boolean;
      create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
      create function is_admin(uuid) returns boolean language sql as $$select false$$;
      create function account_is_suspended(uuid) returns boolean language sql as $$select exists(select 1 from auth.users where id=$1 and banned_until>now())$$;
      grant usage on schema auth to authenticated;
      grant execute on function auth.uid(),auth.jwt() to authenticated;
    """)
    sql(source('*_security_admission_capture_and_deletion.sql'))
    for n in range(40, 55):
        sql(f"insert into auth.users(id,email_confirmed_at) values('{uid(n)}',now()); insert into profiles values('{uid(n)}','USD');")

def check_capture_security():
    # Independent concurrent holds claim five slots, not five per worker.
    def capture(i):
        request=str(uuid.uuid4())
        try:
            row=json.loads(sql(f"select to_jsonb(r) from reserve_ai_usage('{request}','{uid(40)}','openrouter_vision','test-model',5) r;"))
            return request if row['allowed'] else None
        except RuntimeError as error:
            assert 'Monthly screen capture limit' in str(error),error
            return None
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        captures=[r for r in pool.map(capture,range(30)) if r]
    assert len(captures)==5,captures
    assert used(40)==25
    key=captures[0]
    # An idempotent retry keeps its slot; an explicit refund releases it.
    row=json.loads(sql(f"select to_jsonb(r) from reserve_ai_usage('{key}','{uid(40)}','openrouter_vision','test-model',5) r;"))
    assert row['allowed'] and used(40)==25
    complete(40,key,0,'refunded',0)
    assert capture(31)
    for key in captures[1:]:dispatch(40,key);complete(40,key,3)
    assert capture(32) is None
    # Legacy completed rows with no idempotency key count separately.
    sql(f"insert into usage_logs(user_id,request_type) select '{uid(41)}','openrouter_vision' from generate_series(1,5);")
    sql(f"select reserve_ai_usage('{uuid.uuid4()}','{uid(41)}','openrouter_vision','test-model',5);",fails=True)
    print('PASS capture quota: concurrent claims / replay / refund / settlement / legacy rows')


def check_embedding_security():
    def embed(n,kind='query'):
        return json.loads(sql(f"select admit_ai_request('{uid(n)}','openrouter_embed_{kind}','interactive',null,'device',null);"))
    assert embed(42)['allowed'] and embed(42,'document')['allowed']
    assert sql(f"select count(*) from saved_profile_slots where user_id='{uid(42)}';")=='0'
    sql(f"update auth.users set banned_until=now()+interval '1 day' where id='{uid(43)}';")
    assert embed(43)['reason']=='suspended'
    sql(f"update auth.users set email_confirmed_at=null where id='{uid(44)}';")
    assert embed(44)['reason']=='verification'
    reserve(45,100)
    assert embed(45)['reason']=='credits'
    sql(f"create or replace function admit_free_usage(uuid,text) returns text language sql as $$select case when $1='{uid(46)}'::uuid then 'duplicate_email' end$$;")
    assert embed(46)['reason']=='free'
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        replies=list(pool.map(lambda _:embed(47),range(30)))
    assert sum(r['allowed'] for r in replies)==12,replies
    assert all(r['allowed'] or r['reason']=='budget' for r in replies)
    print('PASS embedding admission: suspension / verification / credits / Free eligibility / shared burst / no profile slot')


def check_deletion_security():
    # The directly callable authority must enforce recent authentication itself.
    def delete(n,claims,fails=False):
        return sql(f"begin;set local role authenticated;set local request.jwt.claim.sub='{uid(n)}';set local request.jwt.claims='{json.dumps(claims)}';select delete_own_account();commit;",fails=fails)
    now=float(sql('select extract(epoch from now());'))
    for claims in [{},{'amr':[]},{'amr':'bad'},{'amr':[{'method':'password','timestamp':now-901}]},
                   {'amr':[{'method':'password','timestamp':now+60}]},{'amr':[{'method':'refresh_token','timestamp':now}]},
                   {'amr':[{'method':'password','timestamp':'invalid'}]}]:
        assert 'recent authentication' in delete(48,claims,True)
        assert sql(f"select count(*) from auth.users where id='{uid(48)}';")=='1'
    delete(48,{'amr':[{'method':'password','timestamp':now-30}]})
    assert sql(f"select count(*) from auth.users where id='{uid(48)}';")=='0'
    delete(49,{'amr':[{'method':'password','timestamp':now-3600},{'method':'oauth','timestamp':now-30}]})
    sql(f"insert into user_subscriptions(user_id,plan_id,status,stripe_subscription_id,cancel_at_period_end) values('{uid(50)}','pro','active','sub_fixture',false);")
    assert 'cancel your subscription' in delete(50,{'amr':[{'method':'password','timestamp':now-30}]},True)
    assert sql("select has_function_privilege('anon','has_recent_authentication()','execute');")=='f'
    print('PASS deletion direct RPC: stale / missing / malformed / future / refresh claims refused; recent password/OAuth accepted; subscription guard retained')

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
    insert into subscription_plans values('free',100,100,8,array['test-model'],'none',1,12,10,120),('pro',1000,1000,30,array['test-model'],'advanced',5,30,30,1000),('premium',-1,-1,60,array['test-model'],'advanced',-1,60,60,2000);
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
    sql(source('20261119130000*'))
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

    # A limit that drops while a request is in flight must not turn allowance usage
    # into pack credit when that request settles below its hold.
    sql(f"insert into auth.users values('{uid(60)}',now()) on conflict do nothing; insert into profiles values('{uid(60)}','USD') on conflict do nothing;")
    sql(f"insert into user_subscriptions(user_id,plan_id,status,current_period_start,current_period_end) values('{uid(60)}','pro','active',date_trunc('month',now()),date_trunc('month',now())+interval '1 month');")
    reserve(60,500)
    key,_=reserve(60,60); dispatch(60,key)
    assert used(60)==560
    sql(f"delete from user_subscriptions where user_id='{uid(60)}';")  # now Free: 100 credit limit
    complete(60,key,10)
    assert used(60)==510, used(60)
    assert float(sql(f"select coalesce((select available_credits from credit_pack_balances where user_id='{uid(60)}'),0);"))==0, "allowance usage must not become pack credit"
    # A refund of credit that really came from the pack still returns to the pack.
    sql(f"insert into auth.users values('{uid(61)}',now()); insert into profiles values('{uid(61)}','USD'); insert into credit_pack_balances values('{uid(61)}',40,now());")
    key,_=reserve(61,120); dispatch(61,key); complete(61,key,100)
    assert sql(f"select available_credits from credit_pack_balances where user_id='{uid(61)}';")=='40'
    print('PASS limit drop mid-flight: no pack credit minted from allowance usage / real pack refunds kept')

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
    sql(f"insert into user_subscriptions(user_id,plan_id,status,current_period_start,current_period_end) values('{uid(19)}','premium','active',now()-interval '2 days',now()+interval '28 days');")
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
    prepare_security_fixture()
    check_capture_security()
    check_embedding_security()
    check_deletion_security()

finally:
    sql(f'drop database {DB} with (force);','postgres')
