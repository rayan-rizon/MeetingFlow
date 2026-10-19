'use client';
import { useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { buttonClass } from '@/components/ui/button';
export type ChangePreview={version:string;current_plan:string;ends_at:string;cancelling:boolean;has_schedule:boolean;can_undo:boolean;pending_plan:string|null;target_plan?:string;target_amount?:number;target_interval?:string;can_schedule:boolean};
export function ChangeConfirmation({preview,plan,interval,cancel,account}:{preview:ChangePreview;plan?:string;interval?:string;cancel:boolean;account?:string}){
  const router=useRouter();
  const requestId=useRef<string|null>(null);
  const [pending,setPending]=useState(false),[error,setError]=useState<string|null>(null),[success,setSuccess]=useState<string|null>(null);
  const date=new Date(preview.ends_at).toLocaleDateString(undefined,{year:'numeric',month:'long',day:'numeric'});
  async function confirm(action:'schedule'|'undo'|'cancel'){
    setPending(true);setError(null);
    requestId.current ??= crypto.randomUUID();
    try{
      const res=await fetch('/api/billing/change',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action,plan_id:plan,interval,version:preview.version,request_id:requestId.current,expected_user_id:account}),signal:AbortSignal.timeout(45000)});
      const data=await res.json();if(!res.ok)throw new Error(data.error||'The change could not be confirmed. Refresh and try again.');
      setSuccess(action==='schedule'?`Your plan change is scheduled for ${date}. Your current access continues until then.`:action==='undo'?'Your pending plan change was removed. Your current plan will continue.':`Renewal is canceled. Your access continues until ${date}.`);
    }catch(e){setError(e instanceof Error?e.message:'Refresh and try again.');}finally{setPending(false);}
  }
  const button=buttonClass();
  if(success)return <div className="mf-reveal mt-6 space-y-6"><p role="status">{success}</p><a className={button} href="/dashboard/billing?sync=portal">Return to billing</a></div>;
  return <div className="mt-6 space-y-6 text-sm leading-relaxed">
    <p>Current plan: <strong>{preview.current_plan}</strong>. Your paid period ends on {date}.</p>
    {preview.pending_plan?<p>A change to <strong>{preview.pending_plan}</strong> is already scheduled.{cancel ? "" : " Remove it before choosing another plan."}</p>:null}
    {cancel?<><p>Cancel renewal and keep your current access until {date}.{preview.has_schedule?' This also removes your pending plan change.':''} No further subscription renewals will be charged.</p><button className={button} disabled={pending||preview.cancelling} onClick={()=>confirm('cancel')}>{pending?'Confirming…':preview.cancelling?'Renewal already canceled':'Confirm cancellation'}</button></>:preview.can_schedule?<><p>Switch to <strong>{preview.target_plan}</strong> on {date} for <strong>{new Intl.NumberFormat('en-US',{style:'currency',currency:'USD'}).format((preview.target_amount??0)/100)} / {preview.target_interval}</strong>. Your current plan and credits stay available until then. There is no charge or refund today.</p><button className={button} disabled={pending} onClick={()=>confirm('schedule')}>{pending?'Confirming…':'Confirm scheduled change'}</button></>:!preview.has_schedule?<p>{preview.cancelling?'Renew your subscription from Billing before changing plans.':'Choose an available lower plan from Billing to schedule a change.'}</p>:null}
    {preview.can_undo&&!cancel?<button className={button} disabled={pending} onClick={()=>confirm('undo')}>{pending?'Confirming…':'Keep current plan'}</button>:null}
    {error?<div role="alert" className="mf-reveal"><p>{error}</p><button className="mt-2 underline" onClick={()=>router.refresh()}>Refresh subscription</button></div>:null}
  </div>;
}
