"""Synced-profile capacity against a disposable PostgreSQL DB.

PGHOST=/private/tmp PGPORT=55439 python3 Tests/security/sync-capacity-database.py
The write_basic_sync definition and the capacity migration are loaded verbatim
from the repository; only plans, entitlement and auth are fixtures.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[2]
PSQL = os.environ.get("PSQL", "/opt/homebrew/opt/postgresql@16/bin/psql")
DB = "mf_sync_" + uuid.uuid4().hex[:10]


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
    # Older migrations say `unlimited`; production has renamed it to `premium`.
    return next((ROOT / "supabase/migrations").glob(pattern)).read_text().replace("'unlimited'", "'premium'")


def uid(n):
    return str(uuid.UUID(int=n))


def profile_key(n):
    return "profile:" + str(uuid.UUID(int=n))


def payload(n):
    return json.dumps({"id": str(uuid.UUID(int=n)), "profileName": f"Profile {n}", "industry": "", "role": "", "experienceLevel": "",
                       "meetingType": "General", "tone": "Balanced", "length": "Concise & Direct", "useBulletPoints": False,
                       "simpleLanguage": False, "extraContext": "", "resumeText": "", "companyName": "", "jobDescription": "",
                       "jobPostURL": "", "interviewLanguage": "English"})


def write(user, n, revision=0, deleted=False):
    body = "{}" if deleted else payload(n)
    return sql(f"set test.uid='{uid(user)}'; select write_basic_sync('{profile_key(n)}',{revision},$j${body}$j$::jsonb,{'true' if deleted else 'false'});")


sql(f"create database {DB};", "postgres")
try:
    sql("""
      do $$ begin create role anon; exception when duplicate_object then null; end $$;
      do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
      do $$ begin create role service_role; exception when duplicate_object then null; end $$;
      create schema auth;
      create table auth.users(id uuid primary key);
      create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
      create table public.subscription_plans(id text primary key, max_profiles integer, allowed_models text[] default '{}');
      insert into public.subscription_plans(id, max_profiles) values ('free', 1), ('starter', 3), ('pro', 10), ('premium', -1);
      create table public.user_subscriptions(user_id uuid, plan_id text, status text, created_at timestamptz default now());
      create function public.billing_entitlement(uuid) returns table(plan_id text) language sql stable as
        $$ select coalesce((select us.plan_id from public.user_subscriptions us where us.user_id = $1 and us.status in ('active','trialing') order by created_at desc limit 1), 'free') $$;
      create function public.require_basic_sync_access() returns uuid language sql stable as $$ select auth.uid() $$;
    """)
    sql(re.search(r"create table public\.basic_sync_records \([\s\S]*?\n\);", source("20261019222459*"))[0])
    sql(re.search(r"create table if not exists public\.saved_profile_slots \([\s\S]*?\n\);", source("20260825210225*"))[0])
    sql(re.search(r"create or replace function public\.write_basic_sync\([\s\S]*?\$\$;", source("20261104233643*"))[0])
    # The migration refuses to replace a definition it has not reviewed.
    sql(source("20261119120000*"))
    for n in (1, 2, 3):
        sql(f"insert into auth.users values ('{uid(n)}');")
    sql(f"insert into user_subscriptions(user_id, plan_id, status) values ('{uid(1)}','starter','active'), ('{uid(2)}','pro','active'), ('{uid(3)}','premium','active');")

    # Starter: three profiles sync; the fourth is refused.
    for n in (101, 102, 103):
        write(1, n)
    err = sql(f"set test.uid='{uid(1)}'; select write_basic_sync('{profile_key(104)}',0,$j${payload(104)}$j$::jsonb,false);", fails=True)
    assert "saved profile limit reached" in err, err
    print("PASS plan limit still refuses the fourth synced profile")

    # The bypass: delete the slot rows directly, then sync more. Must still be refused.
    sql(f"delete from saved_profile_slots where user_id='{uid(1)}';")
    err = sql(f"set test.uid='{uid(1)}'; select write_basic_sync('{profile_key(104)}',0,$j${payload(104)}$j$::jsonb,false);", fails=True)
    assert "saved profile limit reached" in err, err
    assert sql(f"select count(*) from basic_sync_records where user_id='{uid(1)}' and not deleted;") == "3"
    print("PASS deleting saved_profile_slots no longer unlocks extra synced profiles")

    # Normal use keeps working: update in place, delete one, add another, re-add a deleted one.
    assert json.loads(write(1, 101, revision=1))["revision"] == 2, "updating a synced profile does not count it twice"
    write(1, 102, revision=1, deleted=True)
    write(1, 104)
    err = sql(f"set test.uid='{uid(1)}'; select write_basic_sync('{profile_key(105)}',0,$j${payload(105)}$j$::jsonb,false);", fails=True)
    assert "saved profile limit reached" in err
    err = sql(f"set test.uid='{uid(1)}'; select write_basic_sync('{profile_key(102)}',2,$j${payload(102)}$j$::jsonb,false);", fails=True)
    assert "saved profile limit reached" in err, "re-adding a deleted profile counts as a new one"
    print("PASS update in place / delete frees a slot / re-adding a deleted profile is counted")

    # Other plans keep their own limits; unlimited is unlimited.
    for n in range(201, 211):
        write(2, n)
    sql(f"set test.uid='{uid(2)}'; select write_basic_sync('{profile_key(211)}',0,$j${payload(211)}$j$::jsonb,false);", fails=True)
    for n in range(301, 316):
        write(3, n)
    assert sql(f"select count(*) from basic_sync_records where user_id='{uid(3)}';") == "15"
    print("PASS pro cap of 10 / unlimited has no cap")

    assert sql("select has_function_privilege('authenticated','public.assert_synced_profile_capacity(uuid,text)','EXECUTE') or has_function_privilege('anon','public.assert_synced_profile_capacity(uuid,text)','EXECUTE');") == "f"
    print("PASS capacity helper is service-only")
finally:
    sql(f"drop database if exists {DB} with (force);", "postgres")
