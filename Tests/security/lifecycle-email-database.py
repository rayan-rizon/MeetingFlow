"""Execute lifecycle migration in a disposable database; no customer email sends."""
import concurrent.futures
import os
from pathlib import Path
import subprocess
import uuid
PSQL=os.environ.get('PSQL','/opt/homebrew/opt/postgresql@16/bin/psql')
DB='mf_email_'+uuid.uuid4().hex[:10]
ROOT=Path(__file__).resolve().parents[2]
def sql(q,db=DB,fail=False):
 r=subprocess.run([PSQL,'-X','-qAt','-v','ON_ERROR_STOP=1','-d',db],input=q,text=True,capture_output=True)
 if fail:
  assert r.returncode!=0,q
  return
 if r.returncode: raise RuntimeError(r.stderr)
 return r.stdout.strip()
u=str(uuid.uuid4())
sql('create database '+DB,'postgres')
try:
 sql('''
 do $$ begin create role anon; exception when duplicate_object then null; end $$;
 do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
 do $$ begin create role service_role; exception when duplicate_object then null; end $$;
 create schema auth;
 create table auth.users(id uuid primary key);
 create table user_subscriptions(user_id uuid primary key,stripe_subscription_id text,plan_id text,status text,
 current_period_start timestamptz,current_period_end timestamptz,cancel_at_period_end boolean default false,
 stripe_event_id text,updated_at timestamptz default now());
 create table credit_pack_purchases(id uuid primary key,user_id uuid,credits_granted integer,amount_cents integer,currency text,credits_revoked integer default 0);
 create table credit_pack_balances(user_id uuid primary key,available_credits double precision);
 create table usage_summaries(user_id uuid,period_start date,total_credits double precision);
 create function billing_entitlement(uuid) returns table(credit_limit integer,period_start timestamptz,period_end timestamptz)
 language sql as $$ select 200,date_trunc('month',now()),date_trunc('month',now())+interval '1 month' $$;
 ''')
 sql((ROOT/'supabase/migrations/20261009005959_lifecycle_email_outbox.sql').read_text())
 sql(f"insert into auth.users values('{u}');")
 # Deduplication is atomic under concurrent deliveries.
 with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
  list(pool.map(lambda _:sql(f"select enqueue_lifecycle_email('{u}','invoice:one','subscription_started','{{}}');"),range(12)))
 assert sql("select count(*) from lifecycle_email_outbox where dedupe_key='invoice:one'")=='1'
 sql(f"set role authenticated; select enqueue_lifecycle_email('{u}','unauthorized','credits_low','{{}}');",fail=True)
 sql(f"set role anon; select * from lifecycle_email_outbox;",fail=True)
 print('PASS concurrent deduplication and client privilege rejection')
 sql(f"insert into user_subscriptions values('{u}','sub_1','pro','active',now(),now()+interval '2 days',false,'evt_1',now());")
 assert sql('select count(*) from lifecycle_email_outbox')=='1' # Initial receipt is invoice-owned.
 sql(f"update user_subscriptions set cancel_at_period_end=true,stripe_event_id='evt_2' where user_id='{u}';")
 sql(f"update user_subscriptions set cancel_at_period_end=true,stripe_event_id='evt_3' where user_id='{u}';")
 assert sql("select count(*) from lifecycle_email_outbox where kind='cancellation_scheduled'")=='1'
 sql('select queue_due_lifecycle_emails(); select queue_due_lifecycle_emails();')
 assert sql("select count(*) from lifecycle_email_outbox where kind='subscription_ending'")=='1'
 print('PASS cancellation transition and reminder deduplication')
 sql(f"insert into credit_pack_balances values('{u}',50); insert into usage_summaries values('{u}',date_trunc('month',now()),200);")
 assert sql("select count(*) from lifecycle_email_outbox where kind='credits_exhausted'")=='0'
 sql(f"update credit_pack_balances set available_credits=10 where user_id='{u}';")
 sql(f"update credit_pack_balances set available_credits=0 where user_id='{u}'; update usage_summaries set total_credits=201 where user_id='{u}';")
 assert sql("select count(*) from lifecycle_email_outbox where kind='credits_low'")=='1'
 assert sql("select count(*) from lifecycle_email_outbox where kind='credits_exhausted'")=='1'
 print('PASS total available credits include packs and exhaustion fires once')
 with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
  claims=list(pool.map(lambda _:sql('select id from claim_lifecycle_emails(10)'),range(2)))
 ids=[x for s in claims for x in s.splitlines() if x]
 assert len(ids)==len(set(ids))
 sql("update lifecycle_email_outbox set leased_at=now()-interval '6 minutes' where status='sending';")
 assert int(sql('select count(*) from claim_lifecycle_emails(10)'))==len(ids)
 sql("update lifecycle_email_outbox set first_attempt_at=now()-interval '24 hours',leased_at=now()-interval '6 minutes';")
 assert sql('select count(*) from claim_lifecycle_emails(10)')=='0'
 print('PASS exclusive claims, crashed-worker recovery and idempotency expiry guard')
 # Events may arrive before the send response is stored; replay reconciles it.
 sql("select record_lifecycle_delivery('delivery1','email1','email.bounced',now(),'[]');")
 sql("update lifecycle_email_outbox set resend_email_id='email1',recipient='person@example.org' where dedupe_key='invoice:one';")
 sql("select record_lifecycle_delivery('delivery1','email1','email.bounced',now(),'[]');")
 assert sql("select count(*) from lifecycle_email_suppressions where email='person@example.org'")=='1'
 sql("select record_lifecycle_delivery('delivery2','email1','email.delivered',now()+interval '1 minute','[]');")
 assert sql("select delivery_status from lifecycle_email_outbox where resend_email_id='email1'")=='email.bounced'
 print('PASS early delivery reconciliation, suppression and terminal status ordering')
finally:
 sql('drop database '+DB+' with (force)','postgres')
