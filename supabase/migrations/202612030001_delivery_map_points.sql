-- A pin chosen by a human is not a GPS measurement. Do not invent a precision
-- to satisfy the old all-or-nothing check. Existing GPS rows remain valid;
-- coordinate ranges, nonnegative GPS accuracy, RLS and RPC permissions remain.
alter table public.request_delivery drop constraint request_delivery_check;
alter table public.request_delivery add constraint request_delivery_point_complete check(
 (latitude is null and longitude is null and accuracy is null and captured_at is null)
 or (latitude is not null and longitude is not null and captured_at is not null)
);
