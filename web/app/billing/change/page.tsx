import type { Metadata } from 'next';
import { redirect } from 'next/navigation';
import Link from 'next/link';
import { createClient } from '@/lib/supabase/server';
import { appConfig } from '@/lib/config';
import { ChangeConfirmation } from './confirmation';
export const metadata: Metadata={title:'Review subscription change',robots:{index:false,follow:false}};
export default async function ChangePage({searchParams}:{searchParams:Promise<{plan?:string;interval?:string;action?:string;account?:string}>}) {
  const query=await searchParams;
  const supabase=await createClient();
  const {data:{user}}=await supabase.auth.getUser();
  const params=new URLSearchParams();
  if(query.plan)params.set('plan',query.plan);
  if(query.interval)params.set('interval',query.interval);
  if(query.account)params.set('account',query.account);
  if(query.action==='cancel')params.set('action','cancel');
  if(!user)redirect(`/sign-in?next=${encodeURIComponent(`/billing/change?${params}`)}`);
  if(query.account && query.account !== user.id)return <main className="mx-auto max-w-xl px-6 py-20 text-ink"><h1 className="text-2xl font-semibold">Switch accounts to continue</h1><p className="my-6">Sign in to the account you use in the app before changing billing.</p><Link href="/dashboard/profile" className="underline">Manage signed-in account</Link></main>;
  const {data:{session}}=await supabase.auth.getSession();
  if(!session)redirect('/sign-in');
  // Server-side preview only; creating this page never changes a subscription.
  const response=await fetch(`${appConfig.supabaseUrl}/functions/v1/change-subscription`,{method:'POST',headers:{Authorization:`Bearer ${session.access_token}`,'Content-Type':'application/json'},body:JSON.stringify({action:'preview',plan_id:query.plan,interval:query.interval,expected_user_id:query.account}),cache:'no-store',signal:AbortSignal.timeout(20000)}).catch(()=>null);
  const preview=response?await response.json().catch(()=>({error:"Billing is temporarily unavailable. Refresh this page to try again."})):{error:'Billing is temporarily unavailable. Refresh this page to try again.'};
  return <main className="mx-auto max-w-xl px-6 py-20 text-ink"><Link href="/dashboard/billing" className="text-sm text-ink-secondary underline">Back to billing</Link><h1 className="mt-8 text-3xl font-semibold">Review subscription change</h1>{response?.ok && typeof preview.version === "string"?<ChangeConfirmation preview={preview} plan={query.plan} interval={query.interval} cancel={query.action==='cancel'} account={query.account}/>:<p role="alert" className="mt-6">{preview.error}</p>}</main>;
}
