// Run: deno test --no-config --node-modules-dir=none --allow-read --allow-env Tests/database/conditional-worker-calls.test.ts
import { PGlite } from "npm:@electric-sql/pglite@0.3.14";
import assert from "node:assert/strict";

const root = new URL("../../", import.meta.url);
const read = (path: string) => Deno.readTextFile(new URL(path, root));
const migration = await read(
  "supabase/migrations/20261103214742_conditional_worker_calls.sql",
);

const cases = [
  { name: "empty queues", job: 2, sql: "", want: false },
  {
    name: "due purchase",
    job: 2,
    sql:
      "insert into purchase_event_outbox values('t','ga','pending',now(),null,null,0)",
    want: true,
  },
  {
    name: "future purchase",
    job: 2,
    sql:
      "insert into purchase_event_outbox values('t','ga','pending',now()+interval '1 hour',null,null,0)",
    want: false,
  },
  {
    name: "expired purchase lease",
    job: 2,
    sql:
      "insert into purchase_event_outbox values('t','ga','sending',now(),now()-interval '1 second',null,0)",
    want: true,
  },
  {
    name: "active purchase lease",
    job: 2,
    sql:
      "insert into purchase_event_outbox values('t','ga','sending',now(),now()+interval '1 hour',null,0)",
    want: false,
  },
  {
    name: "completed purchase",
    job: 2,
    sql:
      "insert into purchase_event_outbox values('t','ga','sent',now(),null,null,0)",
    want: false,
  },
  { name: "empty credit queue", job: 7, sql: "", want: false },
  {
    name: "due pending payment",
    job: 7,
    state: "pending",
    due: true,
    want: true,
  },
  {
    name: "future pending payment",
    job: 7,
    state: "pending",
    due: false,
    want: false,
  },
  {
    name: "paid but missing credits",
    job: 7,
    state: "succeeded",
    due: true,
    want: true,
  },
  {
    name: "paid with credits delivered",
    job: 7,
    state: "succeeded",
    due: true,
    delivered: true,
    want: false,
  },
  { name: "failed payment", job: 7, state: "failed", due: true, want: false },
];

async function seedDatabase(db: PGlite) {
  await db.exec(`
      create schema cron; create schema net; create schema vault;
      create table cron.job(jobid bigint primary key, jobname text, schedule text, active boolean, command text);
      create function cron.alter_job(job_id bigint, schedule text default null, command text default null)
      returns void language sql as $$ update cron.job set command=coalesce($3,cron.job.command),
        schedule=coalesce($2,cron.job.schedule) where jobid=$1 $$;
      create table vault.decrypted_secrets(name text, decrypted_secret text);
      insert into vault.decrypted_secrets values('lifecycle_email_worker_secret','test-only-secret');
      create table public.http_calls(url text, headers jsonb, body jsonb, timeout_milliseconds int);
      create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int)
      returns bigint language plpgsql as $$ begin
        insert into public.http_calls values(url,headers,body,timeout_milliseconds); return 1;
      end $$;
      create table public.purchase_event_outbox(transaction_id text, destination text, status text,
        next_attempt_at timestamptz, lease_until timestamptz, lease_token uuid, attempts int default 0);
      create table public.quick_top_up_attempts(user_id uuid, request_id uuid, state text,
        next_reconcile_at timestamptz, payment_intent_id text);
      create table public.credit_pack_purchases(stripe_payment_intent_id text);
      insert into cron.job values
        (2,'meeting-flow-purchase-events','*/5 * * * *',true,'select net.http_post(''https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/purchase-event-worker'',''{"Content-Type":"application/json","x-worker-secret":"test-only-secret"}'',''{}'',120000);'),
        (7,'meeting-flow-reconcile-credit-packs','*/5 * * * *',false,'select net.http_post(''https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/reconcile-credit-packs'',''{"Content-Type":"application/json","x-worker-secret":"test-only-secret"}'',''{}'',120000);'),
        (99,'unrelated-job','17 3 * * *',true,'select 42;');
    `);
  for (
    const [file, name] of [
      [
        "20261013140953_confirmed_purchase_tracking.sql",
        "claim_purchase_events",
      ],
      [
        "20261016234259_credit_boost_purchase_integrity.sql",
        "claim_credit_pack_reconciliation",
      ],
    ]
  ) {
    const source = await read(`supabase/migrations/${file}`);
    const definition = source.match(
      new RegExp(
        `create function public\\.${name}\\(\\)[\\s\\S]*?\\$\\$;`,
        "i",
      ),
    );
    assert.ok(definition, `original ${name} definition exists`);
    await db.exec(definition[0]);
  }
}

async function verifyDispatch(db: PGlite, c: typeof cases[number]) {
  await db.exec(
    "truncate http_calls,purchase_event_outbox,quick_top_up_attempts,credit_pack_purchases",
  );
  if (c.sql) await db.exec(c.sql);
  if (c.state) {
    await db.query(
      `insert into quick_top_up_attempts values(
          '00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',
          $1,now()+$2::interval,'pi_test')`,
      [c.state, c.due ? "-1 second" : "1 hour"],
    );
  }
  if (c.delivered) {
    await db.exec("insert into credit_pack_purchases values('pi_test')");
  }
  const command = (await db.query<{ command: string }>(
    "select command from cron.job where jobid=$1",
    [c.job],
  )).rows[0].command;
  const tables =
    "select (select json_agg(p) from purchase_event_outbox p) purchases,(select json_agg(a) from quick_top_up_attempts a) attempts";
  const before = (await db.query(tables)).rows;
  await db.exec(command);
  assert.deepEqual(
    (await db.query(tables)).rows,
    before,
    "dispatch does not mutate billing or claim work",
  );
  const calls = (await db.query("select * from http_calls")).rows;
  assert.equal(calls.length, c.want ? 1 : 0, c.name);
  if (c.want) {
    assert.deepEqual(calls[0], {
      url: `https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/${
        c.job === 2 ? "purchase-event-worker" : "reconcile-credit-packs"
      }`,
      headers: {
        "Content-Type": "application/json",
        "x-worker-secret": "test-only-secret",
      },
      body: {},
      timeout_milliseconds: 120000,
    });
  }
  // Dispatch must not claim/modify work; the existing worker still owns that.
  const fn = c.job === 2
    ? "claim_purchase_events"
    : "claim_credit_pack_reconciliation";
  const claimed = await db.query(`select * from public.${fn}()`);
  assert.equal(
    claimed.rows.length > 0,
    c.want,
    `scheduler matches actual ${fn}`,
  );
}

Deno.test("scheduled workers dispatch only claimable work without changing recovery or payloads", async (t) => {
  const db = new PGlite();
  try {
    await seedDatabase(db);
    const metadata = (await db.query(
      "select jobid,jobname,schedule,active from cron.job order by jobid",
    )).rows;
    const claims = (await db.query(
      "select proname,prosrc from pg_proc where proname like 'claim_%' order by proname",
    )).rows;
    await db.exec(migration);
    await db.exec(migration); // Reapplication must not duplicate jobs or calls.
    assert.equal((await db.query("select * from http_calls")).rows.length, 0);
    assert.deepEqual(
      (await db.query(
        "select jobid,jobname,schedule,active from cron.job order by jobid",
      )).rows,
      metadata,
    );
    assert.deepEqual(
      (await db.query(
        "select proname,prosrc from pg_proc where proname like 'claim_%' order by proname",
      )).rows,
      claims,
    );
    assert.deepEqual(
      (await db.query("select command from cron.job where jobid=99")).rows,
      [{ command: "select 42;" }],
    );

    for (const c of cases) {
      await t.step(c.name, () => verifyDispatch(db, c));
    }
  } finally {
    await db.close();
  }
});
