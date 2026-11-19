-- The Premium plan was stored under the id `unlimited`, a name from before it had
-- a credit limit (it has 5000 a month). Rename the id so the code says what is sold.
-- Stripe is unaffected: the webhook finds a plan by its price id, never its name.
begin;

do $$
declare
  fk record;
  fn record;
begin
  if not exists (select 1 from public.subscription_plans where id = 'unlimited') then
    return;
  end if;

  -- Rows that point at the plan follow its new id. The foreign keys carry no
  -- ON UPDATE action, so allow it for this one change and put them back after.
  create temporary table renamed_fks on commit drop as
    select c.conrelid::regclass::text as tbl, c.conname, pg_get_constraintdef(c.oid) as def
    from pg_constraint c where c.contype = 'f' and c.confrelid = 'public.subscription_plans'::regclass;
  for fk in select * from renamed_fks loop
    execute format('alter table %s drop constraint %I', fk.tbl, fk.conname);
    execute format('alter table %s add constraint %I %s on update cascade', fk.tbl, fk.conname, fk.def);
  end loop;

  -- Moving an id is bookkeeping, not a plan change: keep the lifecycle email and
  -- auto top-up triggers from reacting to it.
  alter table public.user_subscriptions disable trigger user;
  update public.subscription_plans set id = 'premium' where id = 'unlimited';
  alter table public.user_subscriptions enable trigger user;

  for fk in select * from renamed_fks loop
    execute format('alter table %s drop constraint %I', fk.tbl, fk.conname);
    execute format('alter table %s add constraint %I %s', fk.tbl, fk.conname, fk.def);
  end loop;

  -- References held as plain text, with no foreign key to follow.
  update public.user_subscriptions set previous_plan_id = 'premium' where previous_plan_id = 'unlimited';
  update public.promo_codes set applicable_plans = array_replace(applicable_plans, 'unlimited', 'premium')
    where 'unlimited' = any(applicable_plans);
  update public.promo_redemption_reservations set plan_id = 'premium' where plan_id = 'unlimited';

  -- Functions that compare against the id. CREATE OR REPLACE keeps grants and owner.
  for fn in
    select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f' and pg_get_functiondef(p.oid) like '%''unlimited''%'
  loop
    execute replace(pg_get_functiondef(fn.oid), '''unlimited''', '''premium''');
  end loop;
end $$;

commit;
