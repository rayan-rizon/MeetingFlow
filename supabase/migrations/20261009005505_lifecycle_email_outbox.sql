-- Transactional notifications are queued in the same transaction as billing writes.
create table public.lifecycle_email_outbox (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 dedupe_key text not null unique, kind text not null, payload jsonb not null default '{}',
 status text not null default 'pending' check (status in ('pending','sending','sent','failed','suppressed')),
 attempts integer not null default 0, next_attempt_at timestamptz not null default now(),
 lease_token uuid, leased_at timestamptz, first_attempt_at timestamptz,
 resend_email_id text unique, recipient text, send_payload jsonb,
 delivery_status text, delivery_at timestamptz, last_error text,
 created_at timestamptz not null default now(), sent_at timestamptz
);
create index lifecycle_email_pending on public.lifecycle_email_outbox(next_attempt_at) where status in ('pending','sending');
create table public.lifecycle_email_suppressions (email text primary key, reason text not null, created_at timestamptz not null default now());
create table public.lifecycle_email_delivery_events (
 event_id text primary key, email_id text not null, event_type text not null, occurred_at timestamptz not null,
 recipients jsonb not null default '[]', created_at timestamptz not null default now()
);
alter table public.lifecycle_email_outbox enable row level security;
alter table public.lifecycle_email_suppressions enable row level security;
alter table public.lifecycle_email_delivery_events enable row level security;
revoke all on public.lifecycle_email_outbox, public.lifecycle_email_suppressions, public.lifecycle_email_delivery_events from public, anon, authenticated;
grant all on public.lifecycle_email_outbox, public.lifecycle_email_suppressions, public.lifecycle_email_delivery_events to service_role;

create function public.enqueue_lifecycle_email(p_user_id uuid,p_key text,p_kind text,p_payload jsonb default '{}') returns void
language sql security definer set search_path = public, pg_temp as $$
 insert into public.lifecycle_email_outbox(user_id,dedupe_key,kind,payload)
 values(p_user_id,p_key,p_kind,p_payload) on conflict(dedupe_key) do nothing;
$$;

create function public.queue_subscription_lifecycle_email() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text; p jsonb;
begin
 if new.stripe_subscription_id is null then return new; end if;
 p := jsonb_build_object('plan',new.plan_id,'period_end',new.current_period_end);
 if tg_op = 'UPDATE' then
  if new.status in ('canceled','unpaid','incomplete_expired') and old.status not in ('canceled','unpaid','incomplete_expired') then k := 'subscription_ended';
  elsif new.status in ('active','trialing') then
   if new.plan_id <> old.plan_id and old.plan_id <> 'free' then k := 'plan_changed';
   elsif new.cancel_at_period_end and not old.cancel_at_period_end then k := 'cancellation_scheduled';
   elsif not new.cancel_at_period_end and old.cancel_at_period_end then k := 'cancellation_reversed';
   elsif new.status='active' and old.status in ('past_due','unpaid') then k := 'payment_recovered';
   end if;
  end if;
 end if;
 if new.status='trialing' and (tg_op='INSERT' or old.status is distinct from 'trialing') then k := 'trial_started'; end if;
 if k is not null then perform public.enqueue_lifecycle_email(new.user_id,
  'subscription:'||new.stripe_subscription_id||':'||coalesce(new.stripe_event_id,new.updated_at::text)||':'||k,k,p); end if;
 return new;
end; $$;
create trigger subscription_lifecycle_email after insert or update on public.user_subscriptions
 for each row execute function public.queue_subscription_lifecycle_email();

create function public.queue_pack_lifecycle_email() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
 if tg_op='INSERT' then
  perform public.enqueue_lifecycle_email(new.user_id,'pack:'||new.id,'credits_purchased',
   jsonb_build_object('credits',new.credits_granted,'amount_cents',new.amount_cents,'currency',new.currency));
 elsif new.credits_revoked > old.credits_revoked then
  perform public.enqueue_lifecycle_email(new.user_id,'pack-reversal:'||new.id||':'||new.credits_revoked,'credits_reversed',
   jsonb_build_object('credits',new.credits_revoked-old.credits_revoked));
 end if;
 return new;
end; $$;
create trigger pack_lifecycle_email after insert or update on public.credit_pack_purchases
 for each row execute function public.queue_pack_lifecycle_email();

create function public.lifecycle_credit_snapshot(p_user_id uuid)
returns table(remaining double precision,credit_limit integer,period_end timestamptz,period_start timestamptz)
language sql stable security definer set search_path = public, pg_temp as $$
 select greatest(0,e.credit_limit-coalesce((select sum(s.total_credits) from public.usage_summaries s
 where s.user_id=p_user_id and s.period_start>=e.period_start and s.period_start<e.period_end),0))
 +coalesce((select b.available_credits from public.credit_pack_balances b where b.user_id=p_user_id),0),
 e.credit_limit,e.period_end,e.period_start from public.billing_entitlement(p_user_id) e;
$$;
create function public.queue_credit_lifecycle_email() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare s record; k text;
begin
 select * into s from public.lifecycle_credit_snapshot(new.user_id);
 if s.credit_limit < 0 then return new; end if;
 if s.remaining <= 0 then k := 'credits_exhausted';
 elsif s.remaining <= greatest(1,s.credit_limit*0.1) then k := 'credits_low'; end if;
 if k is not null then
  perform public.enqueue_lifecycle_email(new.user_id,k||':'||new.user_id||':'||s.period_start,k,
   jsonb_build_object('remaining',s.remaining,'period_end',s.period_end));
 end if;
 return new;
end; $$;
create trigger usage_credit_lifecycle_email after insert or update of total_credits on public.usage_summaries
 for each row execute function public.queue_credit_lifecycle_email();
create trigger pack_balance_lifecycle_email after update of available_credits on public.credit_pack_balances
 for each row when(new.available_credits < old.available_credits) execute function public.queue_credit_lifecycle_email();

create function public.queue_due_lifecycle_emails() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare s record; k text;
begin
 for s in select * from public.user_subscriptions where stripe_subscription_id is not null
 and ((status in ('active','trialing') and current_period_end > now() and current_period_end <= now()+interval '3 days')
 or (status='past_due' and coalesce(current_period_start,updated_at)+interval '7 days' <= now())) loop
  k := case when s.status='past_due' then 'payment_grace_ended' when s.status='trialing' then 'trial_ending'
   when s.cancel_at_period_end then 'subscription_ending' else 'renewal_upcoming' end;
  perform public.enqueue_lifecycle_email(s.user_id,k||':'||s.stripe_subscription_id||':'||coalesce(s.current_period_end,s.updated_at),k,
   jsonb_build_object('plan',s.plan_id,'period_end',s.current_period_end));
 end loop;
end; $$;

create function public.claim_lifecycle_emails(p_limit integer default 10)
returns setof public.lifecycle_email_outbox language plpgsql security definer set search_path = public, pg_temp as $$
begin
 -- Stop uncertain sends before the provider's 24h idempotency window expires.
 update public.lifecycle_email_outbox set status='failed',last_error='Retry window expired; inspect provider before replay'
 where status in ('pending','sending') and first_attempt_at < now()-interval '23 hours';
 return query with picked as (
  select id from public.lifecycle_email_outbox where (status='pending' and next_attempt_at<=now())
   or (status='sending' and leased_at<now()-interval '5 minutes')
  order by created_at for update skip locked limit least(greatest(p_limit,1),10)
 ) update public.lifecycle_email_outbox o set status='sending',leased_at=now(),lease_token=gen_random_uuid(),
 attempts=o.attempts+1,first_attempt_at=coalesce(o.first_attempt_at,now())
 from picked where o.id=picked.id returning o.*;
end; $$;

create function public.record_lifecycle_delivery(p_event_id text,p_email_id text,p_type text,p_at timestamptz,p_recipients jsonb)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
 insert into public.lifecycle_email_delivery_events(event_id,email_id,event_type,occurred_at,recipients)
 values(p_event_id,p_email_id,p_type,p_at,p_recipients) on conflict do nothing;
 -- Suppress only recipients of our own messages; the Resend account is shared.
 if p_type in ('email.bounced','email.complained','email.suppressed') then
  insert into public.lifecycle_email_suppressions(email,reason)
  select lower(recipient),p_type from public.lifecycle_email_outbox where resend_email_id=p_email_id and recipient is not null
  on conflict(email) do update set reason=excluded.reason;
 end if;
 update public.lifecycle_email_outbox set delivery_status=p_type,delivery_at=p_at
 where resend_email_id=p_email_id and (delivery_at is null or delivery_at<=p_at)
 and (delivery_status is null or delivery_status not in ('email.bounced','email.complained','email.suppressed'));
end; $$;

-- Trigger functions and internal RPCs are never accessible to clients.
revoke all on function public.enqueue_lifecycle_email(uuid,text,text,jsonb),public.queue_subscription_lifecycle_email(),
 public.queue_pack_lifecycle_email(),public.lifecycle_credit_snapshot(uuid),public.queue_credit_lifecycle_email(),
 public.queue_due_lifecycle_emails(),public.claim_lifecycle_emails(integer),public.record_lifecycle_delivery(text,text,text,timestamptz,jsonb)
 from public,anon,authenticated;
grant execute on function public.enqueue_lifecycle_email(uuid,text,text,jsonb),public.lifecycle_credit_snapshot(uuid),
 public.queue_due_lifecycle_emails(),public.claim_lifecycle_emails(integer),public.record_lifecycle_delivery(text,text,text,timestamptz,jsonb)
 to service_role;
