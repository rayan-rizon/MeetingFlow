-- Let credits be the only limit a paying user ever meets.
--
-- Two independent controls guard AI spend, and they do different jobs:
--
--   * `credit_limit` caps HOW MUCH a user can spend in a month. It is the
--     honest limit — the user can see it, and they can fix it by upgrading or
--     buying a pack.
--   * `consume_request_budget` caps HOW FAST. Credits cannot do this, and three
--     things still need it: our per-project upstream quota at Gemini /
--     OpenRouter / Deepgram is shared by every user, so one account running flat
--     out 429s everyone else's live meeting; a runaway client retry loop can
--     spend a Premium month's 9,000 credits in well under a minute; and one
--     shared or stolen token used by twenty people at once should stop working
--     immediately rather than quietly draining the month.
--
-- None of those jobs require the rate limiter to sit BELOW what a real meeting
-- produces. When it does, the user is stopped by the limit that is opaque and
-- unfixable instead of the one that is neither.
--
-- Measured against the deployed algorithm, using the observed mean cost of a
-- real AI call (1.3 credits over 12,620 logged calls) and a fan-out of ~2.5
-- budget-counted calls per spoken question (the answer, the follow-up prefetch
-- batch, and a speculation attempt that misses):
--
--   plan      monthly credits buy   old hourly cap   60-min meeting @ 6 q/min
--   free              154 calls              120     rate wall at  9 min
--   starter         1,231 calls              300     rate wall at 30 min
--   pro             3,231 calls              700     rate wall at 3.5 h
--   premium         6,923 calls            1,200     never
--
-- Starter is the real defect: a rapid-fire hour-long interview is stopped at
-- half time with 63% of the month's paid credits still unspent, and the message
-- the user gets is a rate limit, not "you are out of credits".
--
-- The new caps are sized so the hourly bucket survives a full 60 minutes at the
-- fastest pace a human sustains (6 questions/min), with headroom for a fan-out
-- of 3.5 rather than 2.5. A bucket survives an hour at `rate` calls/min when
-- capacity >= rate * 30, because it refills capacity/60 per minute.
--
-- Free is set to 300 rather than 900: its entire monthly credit balance is ~154
-- calls, so anything above that already guarantees credits bind first, and the
-- lower number keeps a real backstop under a runaway loop.
--
-- This cannot raise anyone's bill. `credit_limit` is untouched, and
-- `check_usage_limit_v2` still refuses every request once credits are spent.
-- Burst capacity and refill are untouched as well: they were verified to absorb
-- three questions in twenty seconds on every plan, and they remain the control
-- that contains a runaway loop within seconds.

begin;

update public.subscription_plans set
  hourly_capacity = case id
    when 'free'      then 300    -- was 120; exceeds the whole 154-call monthly balance
    when 'starter'   then 900    -- was 300; survives 60 min @ 6 q/min, fan-out 3.5
    when 'pro'       then 1800   -- was 700
    when 'unlimited' then 3000   -- was 1200
    else hourly_capacity end
where id in ('free', 'starter', 'pro', 'unlimited');

commit;
