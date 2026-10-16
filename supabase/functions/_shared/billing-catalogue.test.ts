import { strict as assert } from 'node:assert';
import { preparePlanPrices, type StripePrice } from './billing-catalogue.ts';
import { meetingFlowPortalConfiguration } from './stripe-portal.ts';
const price=(id:string,amount:number,interval:string):StripePrice=>({id,active:true,currency:'usd',unit_amount:amount,product:'prod_test',recurring:{interval,interval_count:1}});
Deno.test('exact annual amount is independent of monthly price; unchanged prices are reused',async()=>{
  const writes:unknown[]=[];
  const result=await preparePlanPrices({id:'pro',stripe_price_id_usd:'price_month',stripe_price_id_usd_annual:'price_year'},1499,14999,
    path=>Promise.resolve(path.endsWith('price_month')?price('price_month',1499,'month'):price('price_year',14999,'year')),
    (...args)=>{writes.push(args);return Promise.resolve(price('price_new',1,'month'))});
  assert.deepEqual(result,{stripe_price_id_usd:'price_month',stripe_price_id_usd_annual:'price_year'});assert.equal(writes.length,0);
});
Deno.test('edited amounts prepare two immutable prices; Stripe failures prevent publication',async()=>{
  const writes:Array<Record<string,string>>=[];
  const plan={id:'pro',stripe_price_id_usd:'price_month',stripe_price_id_usd_annual:'price_year'};
  const read=(path:string)=>Promise.resolve(path.endsWith('price_month')?price('price_month',1499,'month'):price('price_year',14999,'year'));
  const result=await preparePlanPrices(plan,1799,18001,read,(_path,p)=>{writes.push(p);return Promise.resolve(price(`price_${p['recurring[interval]']}`,Number(p.unit_amount),p['recurring[interval]']))});
  assert.deepEqual(writes.map(p=>p.unit_amount),['1799','18001']);assert.equal(result.stripe_price_id_usd_annual,'price_year');
  await assert.rejects(()=>preparePlanPrices(plan,1799,18001,read,()=>Promise.reject(new Error('Stripe down'))),/Stripe down/);
  await assert.rejects(()=>preparePlanPrices(plan,0,14999,read,()=>Promise.reject(new Error('must not call'))),/positive/);
});
Deno.test('portal configuration and idempotency follow catalogue changes in the same process',async()=>{
  let suffix='a';const keys:string[]=[];let writes=0;
  const db={from(){return {select(){return {eq(){return Promise.resolve({data:[{stripe_price_id_usd:`price_${suffix}`}],error:null})}}}}}};
  const read=async(path:string)=>path.startsWith('/prices/')?{active:true,product:'prod_test',id:`price_${suffix}`}:{data:[]};
  const write=async(_path:string,_params:Record<string,string>,key?:string)=>{keys.push(key!);return {id:`bpc_${++writes}`}};
  assert.equal(await meetingFlowPortalConfiguration(db,read,write),'bpc_1');
  assert.equal(await meetingFlowPortalConfiguration(db,read,write),'bpc_1');
  suffix='b';assert.equal(await meetingFlowPortalConfiguration(db,read,write),'bpc_2');
  assert.notEqual(keys[0],keys[1]);
});
