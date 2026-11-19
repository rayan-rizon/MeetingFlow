"""Exercise the actual remediation migration against a disposable PostgreSQL DB.

Usage: PGHOST=/private/tmp PGPORT=55439 python3 Tests/security/billing-database.py
Only schema/unchanged entitlement and usage dependencies are fixtures. All billing
boundaries under test are loaded verbatim from the repository migration.
"""
import concurrent.futures
import json
import os
from pathlib import Path
import re
import subprocess
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
PSQL = os.environ.get("PSQL", "/opt/homebrew/opt/postgresql@16/bin/psql")
DB = "mf_security_" + uuid.uuid4().hex[:10]

def sql(text, database=DB, fails=False):
    result = subprocess.run([PSQL, "-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-d", database],
                            input=text, text=True, capture_output=True)
    if fails:
        assert result.returncode != 0, "Expected rejection: " + text
        return result.stderr
    if result.returncode:
        raise RuntimeError(result.stderr)
    return result.stdout.strip()

def source(pattern):
    return next((ROOT / "supabase/migrations").glob(pattern)).read_text()

def table(text, name):
    return re.search(r"create table if not exists public\." + name + r" \([\s\S]*?\n\);", text, re.I)[0]

def function(text, name):
    return re.search(r"create or replace function public\." + name + r"\([\s\S]*?\$\$;", text, re.I)[0]

def uid(n):
    return str(uuid.UUID(int=n))

def add_user(n, email=None, verified=True):
    return sql(f"insert into auth.users values ('{uid(n)}','{email or f'user{n}@example.org'}',now(),"
               + ("now()" if verified else "null") + ");")

def admit(n, request=None, amount=499):
    return json.loads(sql(f"select admit_quick_top_up('{uid(n)}','{request or uuid.uuid4()}',"
                          f"'boost',{amount},'cus_{n}','pm_{n}');"))

sql(f'create database {DB};', "postgres")
try:
    sql("""
      do $$ begin create role anon; exception when duplicate_object then null; end $$;
      do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
      do $$ begin create role service_role; exception when duplicate_object then null; end $$;
      create schema auth; create schema extensions;
      create extension pgcrypto with schema extensions;
      create table auth.users(id uuid primary key, email text, created_at timestamptz, email_confirmed_at timestamptz);
      create table test_entitlements(user_id uuid primary key, plan_id text);
      create function billing_entitlement(uuid) returns table(plan_id text,period_start timestamptz)
        language sql as $$ select coalesce((select plan_id from test_entitlements where user_id=$1),'free'), date_trunc('month',now()); $$;
      create table usage_summaries(user_id uuid,period_start timestamptz,overdraft_credits double precision,updated_at timestamptz,primary key(user_id,period_start));
      create table test_usage(user_id uuid,type text,model text,seconds integer,credits double precision,key uuid unique);
      create table test_refunds(user_id uuid,credits double precision);
      create function refund_usage_credits_v2(uuid,double precision) returns void language sql as $$ insert into test_refunds values($1,$2); $$;
      create function record_reserved_usage_v2(uuid,text,text,integer,integer,integer,double precision,uuid) returns void language sql as $$ insert into test_usage values($1,$2,$3,$6,$7,$8) on conflict do nothing; $$;
      create function is_admin() returns boolean language sql as $$ select coalesce(current_setting('test.admin',true),'')='on'; $$;
      create table promo_codes(id uuid primary key,is_active boolean,valid_from timestamptz,valid_until timestamptz,discount_percent integer,applicable_plans text[],max_redemptions integer,current_redemptions integer default 0);
      create table promo_redemptions(user_id uuid,promo_code_id uuid,primary key(user_id,promo_code_id));
    """
    + "\n".join(table(source("20260812140858*"), n) for n in ["credit_packs", "credit_pack_balances", "credit_pack_purchases"])
    + "alter table credit_packs add credits_bdt integer not null default 120;"
    + "alter table credit_pack_purchases add credits_revoked integer not null default 0, add revoked_at timestamptz;"
    + table(source("20260825143432*"), "deepgram_stream_usage_leases")
    + "alter table deepgram_stream_usage_leases drop constraint deepgram_stream_usage_leases_model_check;"
    + function(source("20260927112936*"), "stream_lease_request_type")
    + table(source("20260820140607*"), "promo_redemption_reservations")
    + "create unique index promo_pending on promo_redemption_reservations(user_id,promo_code_id) where status='pending';"
    + table(source("20260922002000*"), "checkout_intents")
    + table(source("20260927140000*"), "free_usage_admissions")
    + table(source("20260927140000*"), "blocked_email_domains")
    + function(source("20260927140000*"), "normalized_email"))
    sql(source("20260929225959*"))
    sql("create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;")
    sql(source("20260927150000*"))
    sql(source("20261119110000*"))
    sql("insert into credit_packs(id,name,credits,price_usd_cents,price_bdt_cents) values('boost','Boost',400,499,19900);")
    sql("insert into credit_pack_reversals(payment_intent_id,refunded_share) values('pi_legacy_dispute',1);")
    sql(source("*_credit_boost_purchase_integrity.sql"))
    for n in range(1, 31):
        add_user(n)

    # Concurrent calls cannot get six payable intents, including unresolved ones.
    with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
        results = list(pool.map(lambda _: admit(1), range(20)))
    assert sum(r["allowed"] for r in results) == 5, results
    assert admit(1)["reason"] == "daily_limit"
    pending = sql(f"select request_id from quick_top_up_attempts where user_id='{uid(1)}' limit 1;")
    assert admit(1, pending)["allowed"]
    sql(f"select admit_quick_top_up('{uid(1)}','{pending}','boost',500,'cus_1','pm_1');", fails=True)
    sql(f"update quick_top_up_attempts set created_at=now()-interval '25 hours' where user_id='{uid(1)}';")
    assert admit(1)["allowed"] is False  # Unknown outcomes never age out of cap.
    assert admit(1, pending)["reason"] == "request_expired"
    request = str(uuid.uuid4())
    assert admit(2, request)["allowed"]
    sql(f"select resolve_quick_top_up('{uid(2)}','{request}','pi_canceled','canceled');")
    assert admit(2, request)["allowed"] is False
    assert admit(2)["allowed"]
    print("PASS concurrent/pending/replay/canceled top-up admission")

    # Out-of-order and duplicate webhooks, including different checkout IDs.
    sql("select revoke_credit_pack_purchase('pi_early',0.25);")
    assert sql(f"select fulfill_credit_pack_purchase('{uid(3)}','boost','cs_early','pi_early','USD',499);") == "t"
    assert sql(f"select available_credits from credit_pack_balances where user_id='{uid(3)}';") == "300"
    assert sql(f"select fulfill_credit_pack_purchase('{uid(3)}','boost','cs_alias','pi_early','USD',499);") == "f"
    assert sql("select revoke_credit_pack_purchase('pi_early',0.2);") == "0"
    assert sql("select revoke_credit_pack_purchase('pi_early',1);") == "300"
    assert sql("select revoke_credit_pack_purchase('pi_early',1);") == "0"
    assert sql(f"select available_credits from credit_pack_balances where user_id='{uid(3)}';") == "0"
    sql(f"insert into usage_summaries values('{uid(4)}',date_trunc('month',now()),30,now()); select revoke_credit_pack_purchase('pi_bdt',0.5);")
    sql(f"select fulfill_credit_pack_purchase('{uid(4)}','boost','cs_bdt','pi_bdt','BDT',19900);")
    assert sql(f"select available_credits from credit_pack_balances where user_id='{uid(4)}';") == "30"
    assert sql(f"select overdraft_credits from usage_summaries where user_id='{uid(4)}';") == "0"
    print("PASS early reversal / proportional BDT / overdraft / duplicate delivery")

    promo = uid(100)
    sql(f"insert into promo_codes(id,is_active,discount_percent,applicable_plans,max_redemptions) values('{promo}',true,20,array['pro'],1);")
    reservation = sql(f"select reserve_promo_redemption('{uid(5)}','{promo}','pro');")
    assert reservation
    sql(f"update promo_redemption_reservations set expires_at=now()-interval '2 hours' where id='{reservation}';")
    assert not sql(f"select reserve_promo_redemption('{uid(6)}','{promo}','pro');")
    assert not sql(f"select reserve_promo_redemption('{uid(5)}','{promo}','pro');")
    assert sql(f"select finalize_promo_redemption('{uid(6)}','{promo}','pro',null,'cs_legacy');") == "f"
    sql(f"select finalize_promo_redemption('{uid(5)}','{promo}','starter','{reservation}','cs_promo');", fails=True)
    assert sql(f"select finalize_promo_redemption('{uid(5)}','{promo}','pro','{reservation}','cs_promo');") == "t"
    assert sql(f"select finalize_promo_redemption('{uid(5)}','{promo}','pro','{reservation}','cs_promo');") == "t"
    assert sql(f"select finalize_promo_redemption('{uid(5)}','{promo}','pro','{reservation}','cs_other');") == "f"
    assert sql(f"select current_redemptions from promo_codes where id='{promo}';") == "1"
    print("PASS promo payable lifetime / wrong plan / same-session idempotency")

    # Definitive pre-session failure releases capacity atomically; a payable
    # session and an old ambiguous Stripe key may never be released/replayed.
    another_promo = uid(101)
    sql(f"insert into promo_codes(id,is_active,discount_percent,max_redemptions) values('{another_promo}',true,20,1);")
    uncreated = sql(f"select reserve_promo_redemption('{uid(9)}','{another_promo}','pro');")
    checkout_request = str(uuid.uuid4())
    fingerprint = "a" * 64
    sql(f"insert into checkout_intents(user_id,request_id,intent_fingerprint,promo_reservation_id) values('{uid(9)}','{checkout_request}','{fingerprint}','{uncreated}');")
    assert sql(f"select release_uncreated_checkout_promo('{uid(9)}','{checkout_request}','{'b'*64}');") == "f"
    sql(f"update checkout_intents set status='failed' where request_id='{checkout_request}';")
    assert sql(f"select release_uncreated_checkout_promo('{uid(9)}','{checkout_request}','{fingerprint}');") == "t"
    assert sql(f"select status||':'||coalesce(promo_reservation_id::text,'none') from checkout_intents where request_id='{checkout_request}';") == "failed:none"
    bound = sql(f"select reserve_promo_redemption('{uid(9)}','{another_promo}','pro');")
    sql(f"update checkout_intents set status='pending',promo_reservation_id='{bound}',created_at=now()-interval '25 hours',updated_at=now()-interval '2 minutes' where request_id='{checkout_request}';")
    assert sql(f"select reason from claim_checkout_intent('{uid(9)}','{checkout_request}','{fingerprint}');") == "request_expired"
    sql(f"update promo_redemption_reservations set checkout_session_id='cs_bound' where id='{bound}';")
    assert sql(f"select release_uncreated_checkout_promo('{uid(9)}','{checkout_request}','{fingerprint}');") == "f"
    print("PASS definitive uncreated-session release / payable-session hold / aged-key refusal")

    # Trusted forwarded audio dominates a short connection; finalization is once.
    for i, model in enumerate(["nova-3", "flux-general-en", "flux-general-multi", "soniox/stt-rt-v5"]):
        lease = uid(200+i)
        sql(f"insert into deepgram_stream_usage_leases(id,user_id,lane,model,lane_count,reserved_seconds,reserved_credits,expires_at) values('{lease}','{uid(7)}','system-audio','{model}',1,120,12,now()+interval '120 seconds');")
        sql(f"select finalize_deepgram_stream_usage_lease('{uid(7)}','{lease}',60); select finalize_deepgram_stream_usage_lease('{uid(7)}','{lease}',60);")
        assert sql(f"select billed_seconds||':'||billed_credits from deepgram_stream_usage_leases where id='{lease}';") == "60:6"
        assert sql(f"select count(*) from test_usage where key='{lease}';") == "1"
    print("PASS trusted audio duration and idempotent billing for four models")

    assert not sql(f"select admit_free_usage('{uid(8)}',null);")
    assert not sql(f"select admit_free_usage('{uid(8)}','changed-client-signal');")
    assert sql(f"select count(*) from free_mailbox_grants where user_id='{uid(8)}';") == "1"
    add_user(31, "unverified@example.org", False)
    assert sql(f"select admit_free_usage('{uid(31)}','device');") == "email_required"
    add_user(32, "new+alias@gmail.com")
    assert not sql(f"select admit_free_usage('{uid(32)}','original');")
    sql(f"delete from auth.users where id='{uid(32)}';")
    add_user(33, "n.e.w@gmail.com")
    assert sql(f"select admit_free_usage('{uid(33)}','rotated');") == "duplicate_email"
    add_user(34, "pending+alias@gmail.com", False)
    sql(f"update auth.users set created_at=now()-interval '1 day' where id='{uid(34)}';")
    add_user(35, "p.e.n.d.i.n.g@gmail.com")
    assert not sql(f"select admit_free_usage('{uid(35)}','verified-owner');")
    sql(f"select admin_clear_free_refusal('{uid(31)}');", fails=True)
    assert sql(f"set test.admin='on'; select admin_clear_free_refusal('{uid(31)}');") == "1"
    assert not sql(f"select admit_free_usage('{uid(31)}','device');")
    print("PASS verified-account policy / mailbox recreation / explicit support override")

    # Free-admission hardening: the read-only check writes nothing, a refusal is
    # replaced once the reason is gone, and a refused account burns no mailbox.
    add_user(40, "early@example.org", False)
    for i in range(20):
        assert sql(f"set test.uid='{uid(40)}'; select check_my_free_admission('squat-{i}');") == "email_required"
    assert sql("select count(*) from free_usage_admissions where device_hash is not null and user_id='%s';" % uid(40)) == "0", "the check must not record rows"
    assert sql("select count(*) from free_mailbox_grants where user_id='%s';" % uid(40)) == "0"
    assert sql(f"select admit_free_usage('{uid(40)}','shared-device');") == "email_required"
    assert sql(f"select verdict from free_usage_admissions where user_id='{uid(40)}';") == "email_required"
    sql(f"update auth.users set email_confirmed_at=now() where id='{uid(40)}';")
    assert not sql(f"select admit_free_usage('{uid(40)}','shared-device');")
    assert sql(f"select coalesce(verdict,'ADMITTED') from free_usage_admissions where user_id='{uid(40)}';") == "ADMITTED", "email_required must be replaced after verification"
    add_user(41, "second@example.org")
    assert sql(f"select admit_free_usage('{uid(41)}','shared-device');") == "free_device_limit", "a second Free account on the same device must be refused"
    assert sql(f"select count(*) from free_mailbox_grants where user_id='{uid(41)}';") == "0", "a refused account must not burn its mailbox"
    assert sql(f"set test.uid='{uid(41)}'; select check_my_free_admission('shared-device');") == "free_device_limit"
    assert sql(f"select verdict from free_usage_admissions where user_id='{uid(33)}';") == "duplicate_email", "duplicate_email is recorded"
    assert sql(f"set test.admin='on'; select admin_clear_free_refusal('{uid(33)}');") == "1"
    assert not sql(f"select admit_free_usage('{uid(33)}','rotated');"), "admin override survives re-evaluation"
    print("PASS free admission: read-only check / refusal replaced after verification / second account refused / support can clear duplicate_email")

    for fn in ["admit_quick_top_up(uuid,uuid,text,integer,text,text)", "resolve_quick_top_up(uuid,uuid,text,text)", "fulfill_credit_pack_purchase(uuid,text,text,text,text,integer)", "revoke_credit_pack_purchase(text,double precision)", "finalize_deepgram_stream_usage_lease(uuid,uuid,double precision)", "finalize_deepgram_stream_usage_lease(uuid,uuid)", "admit_free_usage(uuid,text)", "release_uncreated_checkout_promo(uuid,uuid,text)"]:
        assert sql(f"select has_function_privilege('authenticated','{fn}','EXECUTE') or has_function_privilege('anon','{fn}','EXECUTE');") == "f", fn
    print("PASS service-only security function permissions")

    for n in range(1000, 1012):
        add_user(n)
    def order(n, source_name='checkout', key=None):
        key = key or str(uuid.uuid4())
        sql(f"select prepare_credit_pack_order('{uid(n)}','{key}','boost','{source_name}',499,400,'cus_{n}','pm_{n}','visa','4242');")
        return key
    def fulfill(n, key, payment, amount=499):
        return sql(f"select fulfill_credit_pack_order('{key}','{uid(n)}','{payment}','{payment}','USD',{amount});")
    def balance(n):
        return float(sql(f"select available_credits from credit_pack_balances where user_id='{uid(n)}';"))
    def debt(n):
        return float(sql(f"select coalesce(sum(reversal_debt),0) from credit_pack_purchases where user_id='{uid(n)}';"))

    frozen = order(1000)
    sql(f"select prepare_credit_pack_order('{uid(1001)}','{frozen}','boost','checkout',499,400);",fails=True)
    sql("update credit_packs set name='Changed',credits=900,price_usd_cents=999,is_active=false where id='boost';")
    assert fulfill(1000,frozen,'pi_frozen')=='t' and balance(1000)==400
    assert sql(f"select fulfill_credit_pack_purchase('{uid(1001)}','boost','cs_legacy','pi_legacy','USD',499);")=='t'
    assert balance(1001)==400
    sql("update credit_packs set name='Boost',credits=400,price_usd_cents=499,is_active=true where id='boost';")
    changed = order(1002)
    sql(f"select fulfill_credit_pack_order('{changed}','{uid(1002)}','cs_bad','pi_bad','USD',500);",fails=True)
    sql(f"select fulfill_credit_pack_order('{changed}','{uid(1002)}','cs_bad','pi_bad','BDT',499);",fails=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        grants=list(pool.map(lambda _:fulfill(1002,changed,'pi_once'),range(16)))
    assert grants.count('t')==1 and balance(1002)==400
    print('PASS immutable offers / hidden legacy packs / owner and amount checks / concurrent fulfillment')

    quoted=order(1003,'quick_top_up')
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        dispatched=list(pool.map(lambda _:sql(f"select dispatch_credit_pack_order('{uid(1003)}','{quoted}');"),range(16)))
    assert dispatched.count('t')==1
    another=order(1003,'quick_top_up')
    assert sql(f"select dispatch_credit_pack_order('{uid(1003)}','{another}');")=='f'
    assert sql(f"select count(*) from quick_top_up_attempts where user_id='{uid(1003)}';")=='1'
    assert json.loads(sql(f"select find_unsettled_credit_pack_attempt('{uid(1003)}');"))['request_id']==quoted
    expired=order(1004,'quick_top_up')
    sql(f"update credit_pack_orders set expires_at=now()-interval '1 second' where id='{expired}';")
    assert sql(f"select dispatch_credit_pack_order('{uid(1004)}','{expired}');")=='f'
    print('PASS one dispatch per quote / pending-purchase recovery / expired confirmation refusal')

    key=order(1005); fulfill(1005,key,'pi_debt')
    sql(f"update credit_pack_balances set available_credits=100 where user_id='{uid(1005)}';")
    sql("select revoke_credit_pack_purchase('pi_debt',1);")
    assert balance(1005)==0 and debt(1005)==300
    # A monthly rollover cannot forgive a durable payment reversal deficit.
    sql(f"delete from usage_summaries where user_id='{uid(1005)}';")
    next_key=order(1005); fulfill(1005,next_key,'pi_next')
    assert balance(1005)==100 and debt(1005)==0
    assert sql("select revoke_credit_pack_purchase('pi_debt',1);")=='0' and balance(1005)==100
    key=order(1006); fulfill(1006,key,'pi_usage_refund')
    sql(f"update credit_pack_balances set available_credits=0 where user_id='{uid(1006)}'; select revoke_credit_pack_purchase('pi_usage_refund',1);")
    sql(f"update credit_pack_balances set available_credits=available_credits+50 where user_id='{uid(1006)}';")
    assert balance(1006)==0 and debt(1006)==350
    print('PASS consumed-credit deficits survive rollover / future grants and usage refunds repay them')

    key=order(1007); fulfill(1007,key,'pi_dispute')
    sql(f"update credit_pack_balances set available_credits=100 where user_id='{uid(1007)}';")
    sql("select update_credit_pack_dispute('pi_dispute','dp_one','needs_response',100);")
    assert balance(1007)==0 and debt(1007)==300
    next_key=order(1007); fulfill(1007,next_key,'pi_dispute_next')
    assert balance(1007)==100 and debt(1007)==0
    sql("select update_credit_pack_dispute('pi_dispute','dp_one','won',102);")
    assert balance(1007)==500 and debt(1007)==0
    sql("select update_credit_pack_dispute('pi_dispute','dp_one','needs_response',101); select update_credit_pack_dispute('pi_dispute','dp_one','won',102);")
    assert balance(1007)==500
    sql("select update_credit_pack_dispute('pi_early_dispute','dp_early','needs_response',100); select revoke_credit_pack_purchase('pi_early_dispute',0.25); select update_credit_pack_dispute('pi_early_dispute','dp_early','won',102);")
    key=order(1008); fulfill(1008,key,'pi_early_dispute')
    assert balance(1008)==300
    sql("select update_credit_pack_dispute('pi_early_dispute','dp_early','needs_response',101);")
    assert balance(1008)==300
    print('PASS won-dispute restoration / permanent refunds retained / duplicate and reordered events')

    legacy_key=order(1010); fulfill(1010,legacy_key,'pi_legacy_dispute')
    assert balance(1010)==0
    sql("select update_credit_pack_dispute('pi_legacy_dispute','dp_legacy','won',104);",fails=True)
    sql("select update_credit_pack_dispute('pi_legacy_dispute','dp_legacy','won',104,0.25);")
    assert balance(1010)==300
    print('PASS pre-migration dispute holds require Stripe facts and preserve actual refunds')

    # Exact UPSERT used by refund_usage_credits_v2, concurrent with a reversal
    # holding the wallet. A BEFORE INSERT trigger must lock wallet before debt.
    deadlock_key=order(1009); fulfill(1009,deadlock_key,'pi_lock_order')
    sql(f"update credit_pack_balances set available_credits=0 where user_id='{uid(1009)}'; select revoke_credit_pack_purchase('pi_lock_order',1);")
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        first=pool.submit(sql,f"begin; set local statement_timeout='5s'; select 1 from credit_pack_balances where user_id='{uid(1009)}' for update; select pg_sleep(0.3); select apply_credit_pack_reversal('pi_lock_order'); commit;")
        time.sleep(0.1)
        second=pool.submit(sql,f"begin; set local statement_timeout='5s'; insert into credit_pack_balances(user_id,available_credits) values('{uid(1009)}',50) on conflict(user_id) do update set available_credits=credit_pack_balances.available_credits+excluded.available_credits,updated_at=now(); commit;")
        first.result();second.result()
    assert debt(1009)==350 and balance(1009)==0
    print('PASS actual provider-refund UPSERT and reversal share wallet-before-debt lock order')

    assert sql('''select count(*) from credit_pack_balances b where abs(b.available_credits-coalesce((select sum(e.available_delta) from credit_pack_wallet_events e where e.user_id=b.user_id),0))>0.0001;''')=='0'
    assert sql("select has_table_privilege('authenticated','credit_pack_orders','SELECT') or has_table_privilege('authenticated','credit_pack_wallet_events','INSERT');")=='f'
    assert sql("select has_table_privilege('service_role','credit_pack_wallet_events','UPDATE') or has_table_privilege('service_role','credit_pack_wallet_events','DELETE');")=='f'
    for fn in ['prepare_credit_pack_order','dispatch_credit_pack_order','fulfill_credit_pack_order','update_credit_pack_dispute','claim_credit_pack_reconciliation','find_unsettled_credit_pack_attempt']:
        assert sql(f"select bool_or(has_function_privilege('authenticated',oid,'EXECUTE') or has_function_privilege('anon',oid,'EXECUTE')) from pg_proc where proname='{fn}';")=='f'
    print('PASS wallet journal reconciles / service-only contracts / append-only journal permissions')

    # 30-day Boost expiry. An order prepared before the policy keeps its promise.
    for n in range(1100, 1110):
        add_user(n)
    sql(f"insert into test_entitlements values('{uid(1100)}','starter'),('{uid(1102)}','pro'),('{uid(1103)}','starter');")
    before_policy = order(1100)
    sql(f"insert into credit_pack_balances(user_id,available_credits) values('{uid(1101)}',70);")
    sql(source("*_credit_boost_30_day_expiry.sql"))
    def lots(n):
        return sql(f"select string_agg(remaining_credits||':'||coalesce(extract(day from expires_at-created_at)::int::text,'never'),',' order by id) from credit_pack_lots where user_id='{uid(n)}';")
    def in_step():
        return sql('''select count(*) from credit_pack_balances b where abs(b.available_credits-coalesce((select sum(l.remaining_credits)
          from credit_pack_lots l where l.user_id=b.user_id),0))>0.0001;''')=='0'
    assert lots(1101)=='70:never' and in_step()
    assert sql("select credits from credit_packs where id='boost';")=='250'

    # Free accounts cannot open a new order; a replayed one keeps its contract.
    assert 'MF402' in sql(f"\\set VERBOSITY verbose\nselect prepare_credit_pack_order('{uid(1101)}','{uuid.uuid4()}','boost','checkout',499,250);",fails=True)
    sql(f"select prepare_credit_pack_order('{uid(1100)}','{uuid.uuid4()}','boost','checkout',499,400);",fails=True)
    assert sql(f"select can_buy_credit_packs('{uid(1100)}'), can_buy_credit_packs('{uid(1101)}');")=='t|f'
    assert fulfill(1100, before_policy, 'pi_before_policy')=='t' and lots(1100)=='400:never'
    def new_order(n, payment):
        key=str(uuid.uuid4())
        sql(f"select prepare_credit_pack_order('{uid(n)}','{key}','boost','checkout',499,250);")
        return fulfill(n, key, payment)
    assert new_order(1100, 'pi_after_policy')=='t' and lots(1100)=='400:never,250:30'
    print('PASS subscriber-only packs / new sizes / pre-policy orders keep never-expiring credits')

    # Soonest-expiring first; refunds go back where they came from.
    sql(f"update credit_pack_balances set available_credits=available_credits-100 where user_id='{uid(1100)}';")
    assert lots(1100)=='400:never,150:30'
    sql(f"update credit_pack_balances set available_credits=available_credits+40 where user_id='{uid(1100)}';")
    assert lots(1100)=='400:never,190:30'
    sql(f"update credit_pack_balances set available_credits=available_credits-250 where user_id='{uid(1100)}';")
    assert lots(1100)=='340:never,0:30' and balance(1100)==340
    sql(f"update credit_pack_balances set available_credits=available_credits+10 where user_id='{uid(1100)}';")
    assert lots(1100)=='340:never,10:30', lots(1100)
    print('PASS soonest-expiring spend order / refunds never become never-expiring credit')

    # Expiry removes exactly the lot's remainder and journals it.
    assert new_order(1102, 'pi_expiring')=='t' and new_order(1102, 'pi_later')=='t'
    sql(f"update credit_pack_balances set available_credits=available_credits-50 where user_id='{uid(1102)}';")
    sql("update credit_pack_lots set expires_at=now()-interval '1 second' where payment_intent_id='pi_expiring';")
    assert sql(f"select expire_credit_pack_lots('{uid(1102)}');")=='1' and balance(1102)==250
    assert sql("select remaining_credits, expired_credits, expired_at is not null from credit_pack_lots where payment_intent_id='pi_expiring';")=='0|200|t'
    assert sql(f"select sum(available_delta) from credit_pack_wallet_events where user_id='{uid(1102)}' and reason='expiry';")=='-200'
    assert sql("select expire_credit_pack_lots();")=='0'
    # A late refund to an expired purchase is swept again, never kept.
    sql("update credit_pack_lots set expires_at=now()-interval '1 second' where payment_intent_id='pi_later';")
    sql(f"select expire_credit_pack_lots('{uid(1102)}');")
    sql(f"update credit_pack_balances set available_credits=available_credits+5 where user_id='{uid(1102)}';")
    sql(f"select expire_credit_pack_lots('{uid(1102)}');")
    assert balance(1102)==0 and in_step()
    print('PASS 30-day expiry sweep / journal / late refunds to expired credit')

    # A refunded purchase loses its own credits, not an older never-expiring lot.
    sql(f"insert into credit_pack_balances(user_id,available_credits) values('{uid(1103)}',60);")
    assert new_order(1103, 'pi_refunded')=='t'
    assert sql("select revoke_credit_pack_purchase('pi_refunded',1);")=='250' and lots(1103)=='60:never,0:30'
    assert sql("select has_function_privilege('authenticated','expire_credit_pack_lots(uuid)','EXECUTE') or has_table_privilege('authenticated','credit_pack_lots','SELECT');")=='f'
    assert in_step()
    assert sql('''select count(*) from credit_pack_balances b where abs(b.available_credits-coalesce((select sum(e.available_delta) from credit_pack_wallet_events e where e.user_id=b.user_id),0))>0.0001;''')=='0'
    print('PASS reversals hit their own purchase / lots and journal stay in step with every balance')

    # Support sees which pack each credit came from and why it is gone.
    sql("create function is_staff(p_user uuid default null) returns boolean language sql as $$ select coalesce(current_setting('test.admin',true),'')='on'; $$;")
    sql(f"set test.admin='off'; select * from admin_user_credit_packs('{uid(1100)}');",fails=True)
    packs=lambda n: sql(f"set test.admin='on'; select string_agg(pack_name||':'||status||':'||remaining_credits||':'||(expires_at is null),',' order by lot_id) from admin_user_credit_packs('{uid(n)}');").splitlines()[-1]
    assert packs(1100)=='Boost:active:340:true,Boost:active:10:false', packs(1100)
    assert packs(1101)=='Earlier balance:active:70:true'
    assert packs(1102)=='Boost:expired:0:false,Boost:expired:0:false', packs(1102)
    assert packs(1103)=='Earlier balance:active:60:true,Boost:refunded:0:false', packs(1103)
    print('PASS admin pack view: names, status and expiry per purchase')
finally:
    sql(f'drop database {DB} with (force);', "postgres")
