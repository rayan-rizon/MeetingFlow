-- The promo catalog is intentionally hidden from authenticated clients. The
-- validator therefore needs definer privileges, while its first guard still
-- binds the requested user to the JWT subject.
alter function public.validate_promo_code(text, uuid, text) security definer;
