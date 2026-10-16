import { strict as assert } from 'node:assert';
import { setClient } from './supabase-stub.ts';
for(const key of ['SUPABASE_URL','SUPABASE_ANON_KEY','SUPABASE_SERVICE_ROLE_KEY','STRIPE_SECRET_KEY'])Deno.env.set(key,'test');
let handler:(request:Request)=>Promise<Response>;
Deno.serve=((callback:typeof handler)=>{handler=callback}) as typeof Deno.serve;
await import('../../supabase/functions/admin-billing/index.ts');
let role='admin',signedIn=true,failStripe=false,revision=0,publications:unknown[]=[],stripeCalls=0;
const plan={id:'pro',name:'Pro',price_usd_cents:1799,price_usd_annual_cents:18001,credit_limit:2500,max_rpm:20,burst_capacity:20,burst_refill_per_min:10,hourly_capacity:100,vision_tier:'advanced',sort_order:2,is_active:true};
function reset(){
 role='admin';signedIn=true;failStripe=false;revision=0;publications=[];stripeCalls=0;
 setClient({auth:{getUser:async()=>({data:{user:signedIn?{id:'admin'}:null},error:null})},
 from(table:string){return {select(){return this},eq(){return this},async maybeSingle(){return {data:{role},error:null}},async single(){return {data:{id:'pro',pricing_revision:revision,stripe_price_id_usd:'price_month',stripe_price_id_usd_annual:'price_year'},error:null}}}},
 rpc(name:string,args:unknown){assert.equal(name,'publish_billing_plan');publications.push(args);return Promise.resolve({data:true,error:null})}});
 globalThis.fetch=async(input,init)=>{
  stripeCalls++;if(failStripe)return Response.json({error:'outage'},{status:500});
  const yearly=String(input).endsWith('price_year');
  if(!init?.method||init.method==='GET')return Response.json({id:yearly?'price_year':'price_month',active:true,product:'prod_test',currency:'usd',unit_amount:yearly?14999:1499,recurring:{interval:yearly?'year':'month',interval_count:1}});
  const params=new URLSearchParams(String(init.body));return Response.json({id:`price_new${params.get('recurring[interval]')}`});
 };
}
const call=()=>handler(new Request('https://test/admin-billing',{method:'POST',headers:{Authorization:'Bearer test'},body:JSON.stringify({action:'publish_plan',expected_revision:0,plan})}));
Deno.test('only authenticated admins can publish catalogue changes',async()=>{
 reset();signedIn=false;assert.equal((await call()).status,401);assert.equal(stripeCalls,0);
 reset();role='support';assert.equal((await call()).status,403);assert.equal(stripeCalls,0);
});
Deno.test('both Stripe prices must succeed before atomic catalogue publication',async()=>{
 reset();assert.equal((await call()).status,200);assert.equal(publications.length,1);
 const patch=(publications[0] as {p_patch:Record<string,unknown>}).p_patch;
 assert.equal(patch.price_usd_annual_cents,18001);assert.equal(patch.stripe_price_id_usd,'price_newmonth');assert.equal(patch.stripe_price_id_usd_annual,'price_newyear');
 reset();failStripe=true;assert.equal((await call()).status,502);assert.equal(publications.length,0);
});
Deno.test('stale form revision is rejected before contacting Stripe',async()=>{
 reset();revision=1;assert.equal((await call()).status,409);assert.equal(stripeCalls,0);assert.equal(publications.length,0);
});
