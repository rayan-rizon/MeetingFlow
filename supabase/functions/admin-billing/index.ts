import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { meetingFlowPortalConfiguration } from "../_shared/stripe-portal.ts";
import { preparePlanPrices } from "../_shared/billing-catalogue.ts";

const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Content-Type":"application/json","Cache-Control":"no-store"};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers});
    async function stripe(path:string,params?:Record<string,string>,key?:string){
      const response=await fetchWithDeadline(`https://api.stripe.com/v1${path}`,{method:params?'POST':'GET',headers:{Authorization:`Bearer ${Deno.env.get('STRIPE_SECRET_KEY')!}`,'Stripe-Version':Deno.env.get('STRIPE_API_VERSION')||'2026-02-25.clover',...(params?{'Content-Type':'application/x-www-form-urlencoded'}:{}),...(key?{'Idempotency-Key':key}:{})},...(params?{body:new URLSearchParams(params)}:{})},15000);
      const result=await response.json();
      if(!response.ok)throw new Error(`Stripe catalogue request failed (${response.status})`);
      return result;
    }
Deno.serve(async req=>{
  if(req.method==='OPTIONS')return new Response(null,{headers});
  if(req.method!=='POST')return json({error:'Method not allowed'},405);
  let syncing=false;
  try {
    const authorization=req.headers.get('Authorization');
    if(!authorization)return json({error:'Unauthorized'},401);
    const caller=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_ANON_KEY')!,{global:{headers:{Authorization:authorization}}});
    const {data:{user},error:authError}=await caller.auth.getUser();
    if(authError||!user)return json({error:'Unauthorized'},401);
    const admin=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const {data:role,error:roleError}=await admin.from('user_roles').select('role').eq('user_id',user.id).maybeSingle();
    if(roleError||role?.role!=='admin')return json({error:'Admin access required'},403);
    const body=await req.json();
    if(body.action==='sync_portals'){
      syncing=true;
      const {data:plans,error}=await admin.from('subscription_plans').select('stripe_price_id_usd,stripe_price_id_usd_annual').eq('is_active',true);
      if(error)throw new Error('Could not load catalogue');
      const targets=(plans??[]).flatMap((p:any)=>[p.stripe_price_id_usd,p.stripe_price_id_usd_annual]).filter(Boolean);
      const configs=await Promise.all([
        meetingFlowPortalConfiguration(admin,path=>stripe(path),(path,params,key)=>stripe(path,params,key),'manage'),
        meetingFlowPortalConfiguration(admin,path=>stripe(path),(path,params,key)=>stripe(path,params,key),'cancel'),
        ...targets.map((id:string)=>meetingFlowPortalConfiguration(admin,path=>stripe(path),(path,params,key)=>stripe(path,params,key),'upgrade',id)),
      ]);
      if(configs.some(id=>!id))return json({error:'Stripe billing settings could not be synced. Check Customer Portal Write permission on the Stripe key.'},502);
      const old=await stripe('/billing_portal/configurations?active=true&limit=100');
      for(const config of old.data??[]){
        if(['meeting-flow-portal','meeting-flow-portal-cancel'].includes(config.metadata?.app)&&!configs.includes(config.id)&&config.features?.subscription_update?.enabled)
          await stripe(`/billing_portal/configurations/${config.id}`,{'features[subscription_update][enabled]':'false'},`mf-disable-old-updates-${config.id}`);
      }
      return json({synced:true,configurations:configs.length});
    }
    if(body.action!=='publish_plan')return json({error:'Unsupported action'},400);
    const patch=body.plan;
    if(!patch||typeof patch.id!=='string'||typeof patch.name!=='string'||!patch.name.trim()||patch.name.length>100||
       !['none','basic','advanced'].includes(patch.vision_tier)||typeof patch.is_active!=='boolean'||
       !['price_usd_cents','price_usd_annual_cents','credit_limit','max_rpm','burst_capacity','burst_refill_per_min','hourly_capacity','sort_order'].every(key=>Number.isSafeInteger(patch[key]))||
       patch.credit_limit < -1||patch.max_rpm<0||patch.burst_capacity<1||patch.burst_refill_per_min<1||patch.burst_refill_per_min>patch.burst_capacity||patch.hourly_capacity<1||
       !Number.isSafeInteger(body.expected_revision)||body.expected_revision<0) return json({error:'Check the plan values and try again.'},400);
    const {data:plan,error:planError}=await admin.from('subscription_plans').select('id,pricing_revision,stripe_price_id_usd,stripe_price_id_usd_annual').eq('id',patch.id).single();
    if(planError||!plan)return json({error:'Plan not found'},404);
    if(plan.pricing_revision!==body.expected_revision)return json({error:'This plan changed. Reload Plans before saving.'},409);

    const prices=await preparePlanPrices(plan,patch.price_usd_cents,patch.price_usd_annual_cents,path=>stripe(path),(path,params,key)=>stripe(path,params,key));
    const {data:published,error}=await admin.rpc('publish_billing_plan',{p_admin:user.id,p_expected_revision:body.expected_revision,p_patch:{...patch,...prices}});
    if(error)return json({error:error.code==='40001'?'This plan changed. Reload Plans before saving.':'The plan could not be published. Reload and try again.'},error.code==='40001'?409:400);
    if(published!==true)throw new Error('Publication was not confirmed');
    return json({published:true});
  } catch(error){console.error('Billing catalogue publication failed',error);if(syncing)return json({error:'Stripe billing settings could not be synced. Check Customer Portal Write permission on the Stripe key.'},502);return json({error:'Stripe could not confirm this price change. No new catalogue was published. Reload before retrying.'},502);}
});
