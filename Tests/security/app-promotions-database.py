"""Real PostgreSQL test for admin-controlled app offers (supabase/migrations/*_app_promotions.sql).
PGHOST=/tmp PGPORT=5432 python3 Tests/security/app-promotions-database.py
"""
import os, subprocess, uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PSQL = os.environ.get('PSQL', '/opt/homebrew/opt/postgresql@16/bin/psql')
CREATEDB = str(Path(PSQL).with_name('createdb')); DROPDB = str(Path(PSQL).with_name('dropdb'))
DB = 'mf_promo_' + uuid.uuid4().hex[:10]
ADMIN = '00000000-0000-0000-0000-0000000000a1'
FREE = '00000000-0000-0000-0000-0000000000f1'
PAID = '00000000-0000-0000-0000-0000000000b1'

def run(text, role=None, uid=None):
    prefix = ''
    if role:
        prefix = f"set role {role}; do $$ begin perform set_config('request.jwt.claim.sub', '{uid or ''}', false); end $$;"
    return subprocess.run([PSQL, '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-d', DB], input=prefix + text,
                          text=True, capture_output=True)

def ok(text, **kw):
    r = run(text, **kw)
    if r.returncode: raise AssertionError(f'expected success: {text}\n{r.stderr}')
    return r.stdout.strip()

def fails(text, needle, **kw):
    r = run(text, **kw)
    assert r.returncode != 0, f'expected failure containing {needle!r}: {text}'
    assert needle in r.stderr, f'wanted {needle!r} in:\n{r.stderr}'

migrations = list((ROOT / 'supabase/migrations').glob('*_app_promotions.sql'))
assert len(migrations) == 1, 'migration *_app_promotions.sql is missing'
migration = migrations[0].read_text()

subprocess.run([CREATEDB, DB], check=True)
try:
    ok("""
      do $$ begin
        if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
        if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
        if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
      end $$;
      create schema auth;
      create function auth.uid() returns uuid language sql stable as
        $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
      create table user_roles(user_id uuid, role text);
      create table user_subscriptions(user_id uuid primary key, plan_id text not null);
      create function is_admin(p_user uuid default auth.uid()) returns boolean language sql stable security definer as
        $$ select exists (select 1 from user_roles where user_id = p_user and role = 'admin') $$;
      create function is_staff(p_user uuid default auth.uid()) returns boolean language sql stable security definer as
        $$ select exists (select 1 from user_roles where user_id = p_user and role in ('admin','support')) $$;
      grant usage on schema public, auth to anon, authenticated, service_role;
      -- Supabase grants every new table and function to anon/authenticated by default;
      -- the migration must take that away itself.
      alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
      alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
      grant execute on function auth.uid() to anon, authenticated, service_role;
      insert into user_roles values ('%s', 'admin');
      insert into user_subscriptions values ('%s', 'free'), ('%s', 'pro');
    """ % (ADMIN, FREE, PAID))
    ok(migration)

    def offer(**kw):
        d = dict(style='strip', title='30% off Pro', body='Ends soon.', cta_label='Claim offer',
                 cta_url='https://meetingflowapp.com/pricing', starts_at="now() - interval '1 hour'",
                 ends_at="now() + interval '3 days'", platform='all', audience='all', is_active='true', priority='0')
        d.update(kw)
        raw = {'starts_at', 'ends_at', 'is_active', 'priority'}
        cols = ','.join(d); vals = ','.join(str(v) if k in raw else "'" + str(v).replace("'", "''") + "'" for k, v in d.items())
        return f"insert into public.app_promotions({cols}) values ({vals}) returning id;"

    def seed(**kw): return ok(offer(**kw), role='authenticated', uid=ADMIN)
    def active(uid, platform='mac', version='1.0.0'):
        return ok(f"select coalesce(string_agg(title, '|' order by priority desc, ends_at), '') "
                  f"from public.active_app_promotions('{platform}', '{version}');", role='authenticated', uid=uid)

    # --- who can write ---
    seed(title='live')
    fails(offer(title='sneaky'), 'row-level security', role='authenticated', uid=FREE)
    fails(offer(title='anon'), 'permission denied', role='anon')
    assert ok('select count(*) from public.app_promotions;', role='authenticated', uid=FREE) == '0', 'non-staff can read the table'
    assert ok("update public.app_promotions set title='hacked' returning 1;", role='authenticated', uid=FREE) == '', 'non-staff updated a row'
    assert ok("delete from public.app_promotions returning 1;", role='authenticated', uid=FREE) == '', 'non-staff deleted a row'
    assert ok('select count(*) from public.app_promotions;', role='authenticated', uid=ADMIN) == '1'

    # --- the app reads only through the function ---
    fails("select * from public.active_app_promotions('mac','1.0.0');", 'permission denied', role='anon')
    assert active(FREE) == 'live'
    fails("select * from public.active_app_promotions('mac','1.0.0');", 'sign in', role='authenticated', uid='')

    # --- windows and flags ---
    seed(title='expired', starts_at="now() - interval '5 days'", ends_at="now() - interval '1 second'")
    seed(title='future', starts_at="now() + interval '1 minute'", ends_at="now() + interval '2 days'")
    seed(title='switched-off', is_active='false')
    assert active(FREE) == 'live', active(FREE)

    # --- platform and audience ---
    seed(title='windows-only', platform='windows')
    seed(title='paid-only', audience='paid')
    seed(title='free-only', audience='free')
    names = lambda uid, platform: set(filter(None, active(uid, platform).split('|')))
    assert names(FREE, 'mac') == {'live', 'free-only'}, names(FREE, 'mac')
    assert names(PAID, 'mac') == {'live', 'paid-only'}, names(PAID, 'mac')
    assert names(FREE, 'windows') == {'live', 'windows-only', 'free-only'}, names(FREE, 'windows')

    # --- order and what leaves the server ---
    seed(title='top', priority='9')
    assert active(FREE).split('|')[0] == 'top'
    returned = ok("select pg_get_function_result('public.active_app_promotions(text,text)'::regprocedure);")
    assert 'cta_url' in returned, returned
    for secret in ('created_by', 'audience', 'is_active', 'platform'):
        assert secret not in returned, f'{secret} must not be sent to every client: {returned}'

    # --- the table refuses what the app would refuse ---
    for bad, needle in [
        (dict(cta_url='http://meetingflowapp.com/p'), 'app_promotions_cta_url'),
        (dict(cta_url='https://evil.com/p'), 'app_promotions_cta_url'),
        (dict(cta_url='https://meetingflowapp.com.evil.com/'), 'app_promotions_cta_url'),
        (dict(cta_url='javascript:alert(1)'), 'app_promotions_cta_url'),
        (dict(cta_url='https://meetingflowapp.com@evil.com/'), 'app_promotions_cta_url'),
        (dict(style='fullscreen'), 'app_promotions_style'),
        (dict(title='   '), 'app_promotions_title'),
        (dict(title='x' * 81), 'app_promotions_title'),
        (dict(ends_at="now() - interval '1 day'", starts_at="now()"), 'app_promotions_window'),
        (dict(ends_at="now() + interval '400 days'"), 'app_promotions_window'),
        (dict(platform='linux'), 'app_promotions_platform'),
        (dict(audience='everyone'), 'app_promotions_audience'),
        (dict(priority='1000'), 'app_promotions_priority'),
    ]:
        fails(offer(**bad), needle, role='authenticated', uid=ADMIN)
    fails("insert into public.app_promotions(style,title,cta_label,starts_at,ends_at) values ('strip','half link','Go', now(), now() + interval '1 day');",
          'app_promotions_cta_pair', role='authenticated', uid=ADMIN)
    ok("insert into public.app_promotions(style,title,starts_at,ends_at) values ('toast','no link', now(), now() + interval '1 day');",
       role='authenticated', uid=ADMIN)

    print('ok: app promotions database')
finally:
    subprocess.run([DROPDB, '--if-exists', DB])
