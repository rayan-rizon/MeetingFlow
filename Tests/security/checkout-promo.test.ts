import { strict as assert } from 'node:assert';
import {setClient} from './supabase-stub.ts';
Deno.env.set('SUPABASE_URL','https://example.supabase.co');
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY','test'); Deno.env.set('STRIPE_SECRET_KEY','test');
let handler: (r:Request)=>Promise<Response>;
Deno.serve = ((h:typeof handler)=>{handler=h;}) as typeof Deno.serve;
await import('../../supabase/functions/create-checkout/index.ts');
let promo:any, reservationAllowed=true, stripeCalls:Array<{path:string,params:URLSearchParams}>=[];
let throttleWait:number|null=null,throttleFails=false; let snapshotError=false; let canBuyPacks=true; let snapshot:any; let rpcCalls:Array<{name:string,args:any}>=[];
const uuid='11111111-1111-4111-8111-111111111111';
function reset(){
 promo={id:uuid,discount_percent:25,valid_from:null,valid_until:null,max_redemptions:3,current_redemptions:0,applicable_plans:null,stripe_coupon_id:null,is_active:true};
 throttleWait=null;throttleFails=false;reservationAllowed=true; stripeCalls=[]; snapshotError=false;canBuyPacks=true;rpcCalls=[];snapshot={pack_name:'Boost',amount_cents:499,credits:660};
 setClient({auth:{getUser:async()=>({data:{user:{id:uuid,email:'test@example.test'}},error:null})},
 from(table:string){const q:any={select(){return q},eq(){return q},update(){return q},limit(){return q},
  async maybeSingle(){return q.single()},async single(){return {error:null,data:table==='profiles'?{country_code:'US'}:table==='credit_packs'?{id:'boost',name:'Boost',credits:660,price_usd_cents:499,stripe_price_id_usd:'price_pack'}:table==='subscription_plans'?{id:'pro',name:'Pro',price_usd_cents:1499,price_usd_annual_cents:14999,stripe_price_id_usd:'price_monthly',stripe_price_id_usd_annual:'price_annual'}:table==='promo_codes'?promo:table==='user_subscriptions'?{stripe_customer_id:'cus_test',stripe_subscription_id:null,status:'active'}:null}},then(resolve:any){return Promise.resolve({data:null,error:null}).then(resolve)}};return q},
 async rpc(name:string,args:any){rpcCalls.push({name,args});if(name==='throttle_user_action')return {error:throttleFails?{message:'down'}:null,data:throttleWait};return {error:name==='prepare_credit_pack_order'&&snapshotError?{message:'unavailable'}:null,data:name==='prepare_credit_pack_order'?snapshot:name==='claim_checkout_intent'?[{allowed:true}]:name==='reserve_promo_redemption'?(reservationAllowed?uuid:null):name==='can_buy_credit_packs'?canBuyPacks:true}}});
 globalThis.fetch=async (input:any, init:any)=>{
  const path=new URL(String(input)).pathname; const params=new URLSearchParams(init?.body);stripeCalls.push({path,params});
  if(path.startsWith('/v1/prices/'))return Response.json({id:path.split('/').at(-1),active:true,currency:'usd',product:'prod_pack',unit_amount:path.endsWith('price_pack')?499:path.endsWith('price_annual')?14999:1499,recurring:{interval:path.endsWith('price_annual')?'year':'month',interval_count:1}});
  if(path==='/v1/prices')return Response.json({id:'price_frozen'});
  if(path.startsWith('/v1/customers/')) return Response.json({id:'cus_test'});
  if(path==='/v1/coupons')return Response.json({id:'coupon_created',valid:true});
  if(path==='/v1/checkout/sessions')return Response.json({id:'cs_test',url:'https://checkout.stripe.com/test'});
  throw Error('Unexpected Stripe request '+path);
 };
}
const checkout=(body:any={})=>handler(new Request('https://test/checkout',{method:'POST',headers:{Authorization:'Bearer test','Content-Type':'application/json'},body:JSON.stringify({plan_id:'pro',promo_code:' test25 ',request_id:crypto.randomUUID(),...body})}));
Deno.test('admin promo is normalized and attached to monthly and annual Checkout as a once-only Stripe coupon',async()=>{
 for(const billing_interval of ['monthly','annual']){
  reset(); const response=await checkout({billing_interval});assert.equal(response.status,200,await response.text());
  const coupon=stripeCalls.find(c=>c.path==='/v1/coupons')!;assert.equal(coupon.params.get('percent_off'),'25');assert.equal(coupon.params.get('duration'),'once');
  const session=stripeCalls.find(c=>c.path==='/v1/checkout/sessions')!;
  assert.equal(session.params.get('line_items[0][price]'),billing_interval==='annual'?'price_annual':'price_monthly');
  assert.equal(session.params.get('discounts[0][coupon]'),'coupon_created');assert.equal(session.params.get('metadata[promo_code]'),'TEST25');
  assert.equal(session.params.has('allow_promotion_codes'),false);
 }
});
Deno.test('expired, future, fully redeemed, plan-ineligible, and invalid-discount promos fail before Stripe calls',async()=>{
 for(const patch of [{valid_until:'2020-01-01'},{valid_from:'2100-01-01'},{current_redemptions:3},{applicable_plans:['starter']},{discount_percent:0}]){
 reset();Object.assign(promo,patch);const r=await checkout();assert.equal(r.status,400,JSON.stringify(patch));assert.equal(stripeCalls.length,0);
 }
});
Deno.test('promo attempts are throttled before the code is looked up, and an unavailable throttle fails closed',async()=>{
 reset();throttleWait=2;let r=await checkout();assert.equal(r.status,429);assert.equal(r.headers.get('Retry-After'),'2');
 assert.equal(stripeCalls.length,0);assert.equal(rpcCalls.some(c=>c.name==='claim_checkout_intent'),false);
 assert.equal(rpcCalls.find(c=>c.name==='throttle_user_action')?.args.p_action,'checkout_promo');
 reset();throttleFails=true;r=await checkout();assert.equal(r.status,503);assert.equal(stripeCalls.length,0);
 reset();r=await checkout({promo_code:undefined});assert.equal(r.status,200,'a checkout without a promo is never throttled by the promo budget');
 assert.equal(rpcCalls.some(c=>c.name==='throttle_user_action'&&c.args.p_action==='checkout_promo'),false);
});
Deno.test('reservation rejection prevents a payable checkout; promos cannot discount packs',async()=>{
 reset();reservationAllowed=false;assert.equal((await checkout()).status,409);assert.equal(stripeCalls.some(c=>c.path==='/v1/checkout/sessions'),false);
 reset();assert.equal((await checkout({plan_id:undefined,pack_id:'boost'})).status,400);
});
Deno.test('a stale client quote is rejected before Stripe or checkout admission',async()=>{
 reset();const response=await checkout({expected_price_usd_cents:1299});assert.equal(response.status,409);assert.equal(stripeCalls.length,0);
});
Deno.test('pack Checkout preserves the offer before Stripe and binds its purchase identity',async()=>{
 reset();
 const response=await checkout({plan_id:undefined,pack_id:'boost',promo_code:undefined,request_id:uuid});
 assert.equal(response.status,200,await response.text());
 const order=rpcCalls.find(c=>c.name==='prepare_credit_pack_order');
 assert.equal(order?.args.p_order_id,uuid);assert.equal(order?.args.p_expected_amount,499);assert.equal(order?.args.p_expected_credits,660);
 const session=stripeCalls.find(c=>c.path==='/v1/checkout/sessions')!;
 assert.equal(session.params.get('metadata[order_id]'),uuid);assert.equal(session.params.get('payment_intent_data[metadata][order_id]'),uuid);
 reset();snapshotError=true;
 assert.equal((await checkout({plan_id:undefined,pack_id:'boost',promo_code:undefined})).status,500);
 assert.equal(stripeCalls.length,0);
});
Deno.test('a free account cannot open pack Checkout',async()=>{
 reset();canBuyPacks=false;
 const response=await checkout({plan_id:undefined,pack_id:'boost',promo_code:undefined});
 assert.equal(response.status,403);assert.equal((await response.json()).code,'subscription_required');
 assert.equal(rpcCalls.some(c=>c.name==='prepare_credit_pack_order'||c.name==='claim_checkout_intent'),false);
 assert.equal(stripeCalls.length,0);
});
Deno.test('a retried pack Checkout keeps the original price instead of the changed catalogue',async()=>{
 reset();snapshot.amount_cents=399;
 const response=await checkout({plan_id:undefined,pack_id:'boost',promo_code:undefined});
 assert.equal(response.status,200,await response.text());
 assert.equal(stripeCalls.find(c=>c.path==='/v1/prices')?.params.get('unit_amount'),'399');
 assert.equal(stripeCalls.find(c=>c.path==='/v1/checkout/sessions')?.params.get('line_items[0][price]'),'price_frozen');
});
