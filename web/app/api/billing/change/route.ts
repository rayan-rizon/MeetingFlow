import { NextResponse } from 'next/server';
import { guardBillingMutation } from '@/lib/cloudflare/security';
import { createClient } from '@/lib/supabase/server';
import { appConfig } from '@/lib/config';
export async function POST(request:Request){
  const invalid=await guardBillingMutation(request);if(invalid)return invalid;
  const supabase=await createClient();const {data:{user}}=await supabase.auth.getUser();
  if(!user)return NextResponse.json({error:'Sign in again to manage your subscription.'},{status:401});
  const limited=await guardBillingMutation(request,user.id);if(limited)return limited;
  const {data:{session}}=await supabase.auth.getSession();
  if(!session)return NextResponse.json({error:'Sign in again.'},{status:401});
  try{
    const body=await request.json();
    if(!['schedule','undo','cancel'].includes(body.action))return NextResponse.json({error:'Invalid billing action.'},{status:400});
    const res=await fetch(`${appConfig.supabaseUrl}/functions/v1/change-subscription`,{method:'POST',headers:{Authorization:`Bearer ${session.access_token}`,'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(40000)});
    return NextResponse.json(await res.json(),{status:res.status});
  }catch{return NextResponse.json({error:'The change could not be confirmed. Refresh this page before trying again.'},{status:502});}
}
