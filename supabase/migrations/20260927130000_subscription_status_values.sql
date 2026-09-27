-- Accept every status Stripe gives a subscription.
--
-- The check allowed only five of Stripe's eight. When dunning ends in `unpaid`,
-- a first payment expires (`incomplete_expired`) or a trial ends without a
-- card (`paused`), the webhook's write failed the constraint: the event 500'd
-- and retried for three days, and the row kept its previous status — a paused
-- trial kept `trialing` access. None of the new values entitle a paid plan;
-- `billing_entitlement` grants only active, trialing and past_due in grace.

alter table public.user_subscriptions
  drop constraint if exists user_subscriptions_status_check;

alter table public.user_subscriptions
  add constraint user_subscriptions_status_check check (status = any (array[
    'active', 'past_due', 'canceled', 'trialing', 'incomplete',
    'unpaid', 'incomplete_expired', 'paused'
  ]));
