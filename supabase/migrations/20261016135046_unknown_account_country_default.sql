-- A billing currency is not evidence of a user's location.
-- Leave country unknown until trusted server-side geo capture succeeds.
alter table public.profiles alter column country_code drop default;
comment on column public.profiles.country_code is 'First known ISO-3166 alpha-2 country from trusted server-side request metadata; NULL means not captured. All billing remains USD.';
