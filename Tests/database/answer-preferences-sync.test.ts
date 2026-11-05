// deno test --no-config --node-modules-dir=none --allow-read --allow-env Tests/database/answer-preferences-sync.test.ts
import { PGlite } from "npm:@electric-sql/pglite@0.3.14";
import assert from "node:assert/strict";
const read = (path: string) => Deno.readTextFile(new URL(`../../${path}`, import.meta.url));
Deno.test("desktop preferences sync preserves legacy validation, revisions and access checks", async () => {
  const db = new PGlite();
  try {
    await db.exec(`
      create table public.basic_sync_records(user_id uuid, record_key text, revision bigint, payload jsonb, deleted boolean, updated_at timestamptz default now(), primary key(user_id,record_key));
      create table public.saved_profile_slots(user_id uuid,profile_id uuid,primary key(user_id,profile_id));
      create table public.subscription_plans(id uuid,allowed_models text[]);
      create function public.billing_entitlement(uuid) returns table(plan_id uuid) language sql as 'select id from public.subscription_plans';
      create function public.require_basic_sync_access() returns uuid language plpgsql as $$ begin
        if current_setting('test.sync_access',true)='denied' then raise insufficient_privilege; end if;
        return '11111111-1111-4111-8111-111111111111'::uuid;
      end $$;
    `);
    await db.exec(await read("supabase/migrations/20261020100100_allow_delete_last_synced_profile.sql"));
    if (Deno.env.get("BASELINE_ONLY") !== "1") await db.exec(await read("supabase/migrations/20261104233643_answer_preferences_sync.sql"));
    const id = "22222222-2222-4222-8222-222222222222", key = `profile:${id}`;
    const legacy = { id, profileName:"Fixture", industry:"General",role:"Professional",experienceLevel:"Mid-Level",meetingType:"Interview",tone:"Balanced",length:"Detailed & Thorough",useBulletPoints:true,simpleLanguage:false,extraContext:"",resumeText:"",companyName:"",jobDescription:"",jobPostURL:"",interviewLanguage:"en" };
    const preferences = { format:"Talking points",delivery:"Polished",contextScope:"Current question",missingDetails:"Ask me first" };
    const write = async (payload: unknown, revision: number, deleted = false, recordKey = key) => (await db.query<{record: {revision:number,payload:unknown,deleted:boolean}}>("select public.write_basic_sync($1,$2,$3::jsonb,$4) as record",[recordKey,revision,JSON.stringify(payload),deleted])).rows[0].record;
    const saved = await write({...legacy,answerPreferences:preferences},0);
    assert.deepEqual(saved.payload, {...legacy,answerPreferences:preferences});
    assert.equal(saved.revision,1);
    for (const invalid of [null,{}, {...preferences,format:"Invent experience"}, {...preferences,delivery:3}, {...preferences,contextScope:null}, {...preferences,missingDetails:"Make it up"}, {...preferences,extra:"secret"}]) {
      await assert.rejects(()=>write({...legacy,answerPreferences:invalid},1), (e: {code?:string})=>e.code==="22023");
    }
    await assert.rejects(()=>write({...legacy,answerPreferences:preferences},0),(e:{code?:string})=>e.code==="PT409");
    const old = await write(legacy,1); assert.equal(old.revision,2); assert.deepEqual(old.payload,legacy);
    await db.exec("select set_config('test.sync_access','denied',false)");
    await assert.rejects(()=>write(legacy,2),(e:{code?:string})=>e.code==="42501");
    await db.exec("select set_config('test.sync_access','allowed',false)");
    await assert.rejects(()=>write({...legacy,extraField:"no"},2),(e:{code?:string})=>e.code==="22023");
    const deleted = await write({},2,true); assert.equal(deleted.deleted,true); assert.equal(deleted.revision,3);
    const slotCount=(await db.query<{count:number}>("select count(*)::int as count from public.saved_profile_slots")).rows[0].count;
    assert.equal(slotCount,0);
    assert.equal((await write({value:true},0,false,"setting:highlightKeyLines")).revision,1);
  } finally { await db.close(); }
});
