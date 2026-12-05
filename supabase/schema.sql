-- ============================================================
-- ROBAT FIT LTD — store database (Supabase / Postgres)
-- Run this ONCE in: Supabase Dashboard -> SQL Editor -> New query.
-- BEFORE RUNNING: replace info@robatfit.com (near the
-- bottom) with the email you will use to log in to the admin page.
-- Safe to re-run: uses "if not exists" / "on conflict" throughout.
-- ============================================================

-- (no extensions needed: gen_random_uuid() is built into Postgres 13+)

-- ---------- catalogue (editable from the admin page) ----------
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  name text not null,
  kind text not null default 'single' check (kind in ('single','bundle')),
  active boolean not null default true,
  price_usd numeric(10,2) not null check (price_usd >= 0),
  preorder_price_usd numeric(10,2) check (preorder_price_usd >= 0),
  preorder_enabled boolean not null default true,
  discount_percent numeric(5,2) not null default 0 check (discount_percent >= 0 and discount_percent < 100),
  sort_order int not null default 0,
  updated_at timestamptz not null default now()
);

-- colour status: available = can be bought, coming_soon = shown but disabled, hidden = not shown
create table if not exists public.product_colors (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  name text not null,
  status text not null default 'coming_soon' check (status in ('available','coming_soon','hidden')),
  sort_order int not null default 0,
  unique (product_id, name)
);

-- stock per colour + size. "reserved" = held for unpaid orders (30 min).
create table if not exists public.variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  color text not null,
  size text not null,
  stock int not null default 0,
  reserved int not null default 0 check (reserved >= 0),
  unique (product_id, color, size)
);

create table if not exists public.shipping_zones (
  id uuid primary key default gen_random_uuid(),
  state text unique not null,
  fee_ngn int not null check (fee_ngn >= 0),
  est_delivery text,
  active boolean not null default true
);

create table if not exists public.settings (
  key text primary key,
  value jsonb not null,
  is_public boolean not null default true
);

-- ---------- orders ----------
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text unique not null,
  public_token text not null,
  idempotency_key text unique,
  payment_status text not null default 'pending'
    check (payment_status in ('pending','paid','failed','expired')),
  fulfilment_status text not null default 'new'
    check (fulfilment_status in ('new','processing','shipped','delivered','cancelled')),
  review_flag text,
  is_test boolean not null default false,
  customer_name text not null,
  customer_email text not null,
  customer_phone text not null,
  ship_line1 text not null,
  ship_city text not null,
  ship_state text not null,
  ship_notes text,
  subtotal_ngn int not null,
  shipping_ngn int not null,
  total_ngn int not null,
  exchange_rate numeric(12,4) not null,
  currency text not null default 'NGN',
  paystack_reference text unique,
  paystack_authorization_url text,
  payment_channel text,
  paid_at timestamptz,
  reservation_active boolean not null default true,
  expires_at timestamptz not null,
  terms_accepted_at timestamptz not null,
  ip_hash text,
  admin_notes text,
  created_at timestamptz not null default now()
);
alter table public.orders add column if not exists is_test boolean not null default false;
create index if not exists orders_created_idx on public.orders (created_at desc);
create index if not exists orders_ip_idx on public.orders (ip_hash, created_at);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id),
  product_slug text not null,
  product_name text not null,
  color text not null,
  size text not null,
  qty int not null check (qty > 0),
  unit_usd numeric(10,2) not null,
  unit_ngn int not null,
  is_preorder boolean not null default false,
  line_ngn int not null
);
create index if not exists order_items_order_idx on public.order_items (order_id);

create table if not exists public.payment_events (
  id uuid primary key default gen_random_uuid(),
  event_key text unique not null,
  event text not null,
  reference text,
  received_at timestamptz not null default now()
);

create table if not exists public.admins (
  email text primary key
);

-- ---------- who is an admin ----------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.admins a
    where lower(a.email) = lower(coalesce(auth.jwt() ->> 'email',''))
  );
$$;

-- ---------- row level security ----------
alter table public.products        enable row level security;
alter table public.product_colors  enable row level security;
alter table public.variants        enable row level security;
alter table public.shipping_zones  enable row level security;
alter table public.settings        enable row level security;
alter table public.orders          enable row level security;
alter table public.order_items     enable row level security;
alter table public.payment_events  enable row level security;
alter table public.admins          enable row level security;

drop policy if exists p_products_read on public.products;
create policy p_products_read on public.products for select using (active or public.is_admin());
drop policy if exists p_products_admin on public.products;
create policy p_products_admin on public.products for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists p_colors_read on public.product_colors;
create policy p_colors_read on public.product_colors for select using (status <> 'hidden' or public.is_admin());
drop policy if exists p_colors_admin on public.product_colors;
create policy p_colors_admin on public.product_colors for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists p_variants_read on public.variants;
create policy p_variants_read on public.variants for select using (true);
drop policy if exists p_variants_admin on public.variants;
create policy p_variants_admin on public.variants for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists p_zones_read on public.shipping_zones;
create policy p_zones_read on public.shipping_zones for select using (active or public.is_admin());
drop policy if exists p_zones_admin on public.shipping_zones;
create policy p_zones_admin on public.shipping_zones for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists p_settings_read on public.settings;
create policy p_settings_read on public.settings for select using (is_public or public.is_admin());
drop policy if exists p_settings_admin on public.settings;
create policy p_settings_admin on public.settings for all using (public.is_admin()) with check (public.is_admin());

-- orders: admins can read; they may only change fulfilment status + notes.
-- Payment status is written ONLY by the server functions (service role).
drop policy if exists p_orders_admin_read on public.orders;
create policy p_orders_admin_read on public.orders for select using (public.is_admin());
drop policy if exists p_orders_admin_update on public.orders;
create policy p_orders_admin_update on public.orders for update using (public.is_admin()) with check (public.is_admin());
drop policy if exists p_items_admin_read on public.order_items;
create policy p_items_admin_read on public.order_items for select using (public.is_admin());
drop policy if exists p_admins_self on public.admins;
create policy p_admins_self on public.admins for select using (public.is_admin());
-- payment_events: no policies = nobody but the server can touch it.

revoke all on public.orders, public.order_items, public.payment_events, public.admins from anon, authenticated;
grant select on public.orders, public.order_items, public.admins to authenticated;
grant update (fulfilment_status, admin_notes) on public.orders to authenticated;
grant select on public.products, public.product_colors, public.variants, public.shipping_zones, public.settings to anon, authenticated;
grant insert, update, delete on public.products, public.product_colors, public.variants, public.shipping_zones, public.settings to authenticated;
grant execute on function public.is_admin() to anon, authenticated;

-- ---------- server-only functions (called by Edge Functions) ----------
create or replace function public.release_expired_reservations() returns void
language plpgsql security definer set search_path = public as $$
declare o record;
begin
  for o in select id from public.orders
           where payment_status = 'pending' and reservation_active and expires_at < now() loop
    update public.variants v set reserved = greatest(v.reserved - i.qty, 0)
      from public.order_items i
      where i.order_id = o.id and v.product_id = i.product_id and v.color = i.color and v.size = i.size;
    update public.orders set reservation_active = false, payment_status = 'expired' where id = o.id;
  end loop;
end $$;

drop function if exists public.create_order_tx(jsonb,jsonb,text,int,text);
create or replace function public.create_order_tx(
  p_items jsonb, p_customer jsonb, p_idempotency_key text,
  p_expected_total int, p_ip_hash text, p_is_test boolean default false
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_rate numeric; v_enabled boolean; v_zone public.shipping_zones%rowtype;
  v_existing public.orders%rowtype;
  v_item jsonb; v_prod public.products%rowtype; v_var public.variants%rowtype;
  v_color public.product_colors%rowtype;
  v_qty int; v_base numeric; v_unit_usd numeric; v_unit_ngn int; v_line int;
  v_is_pre boolean; v_sub int := 0; v_total int; v_order public.orders%rowtype;
  v_num text; v_token text; v_count int; v_recent int;
begin
  perform public.release_expired_reservations();

  -- already created for this checkout attempt? return it (duplicate-submit guard)
  select * into v_existing from public.orders where idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object('order_number', v_existing.order_number, 'public_token', v_existing.public_token,
      'total_ngn', v_existing.total_ngn, 'payment_status', v_existing.payment_status, 'email', v_existing.customer_email,
      'authorization_url', v_existing.paystack_authorization_url, 'existing', true);
  end if;

  select coalesce((value #>> '{}')::boolean,false) into v_enabled from public.settings where key = 'checkout_enabled';
  if not coalesce(v_enabled,false) then raise exception 'ROBAT:CHECKOUT_CLOSED'; end if;
  select coalesce((value #>> '{}')::numeric,0) into v_rate from public.settings where key = 'usd_ngn_rate';
  if coalesce(v_rate,0) <= 0 then raise exception 'ROBAT:RATE_NOT_SET'; end if;

  select count(*) into v_recent from public.orders
    where ip_hash = p_ip_hash and created_at > now() - interval '10 minutes';
  if v_recent >= 8 then raise exception 'ROBAT:RATE_LIMIT'; end if;

  v_count := jsonb_array_length(p_items);
  if v_count < 1 or v_count > 10 then raise exception 'ROBAT:BAD_CART'; end if;

  select * into v_zone from public.shipping_zones where state = (p_customer->>'state') and active;
  if not found then raise exception 'ROBAT:BAD_STATE'; end if;

  v_num := 'ROBAT-' || to_char(now() at time zone 'Africa/Lagos','YYMMDD') || '-' ||
           upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  v_token := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');

  -- first pass computes totals (no writes yet)
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'qty')::int;
    if v_qty is null or v_qty < 1 or v_qty > 10 then raise exception 'ROBAT:BAD_CART'; end if;
    select * into v_prod from public.products where slug = (v_item->>'slug') and active;
    if not found then raise exception 'ROBAT:ITEM_UNAVAILABLE:%', coalesce(v_item->>'slug','?'); end if;
    select * into v_color from public.product_colors
      where product_id = v_prod.id and name = (v_item->>'color') and status = 'available';
    if not found then raise exception 'ROBAT:ITEM_UNAVAILABLE:%', v_prod.name; end if;
    v_is_pre := v_prod.preorder_enabled and v_prod.preorder_price_usd is not null;
    v_base := case when v_is_pre then v_prod.preorder_price_usd else v_prod.price_usd end;
    v_unit_usd := round(v_base * (1 - v_prod.discount_percent/100), 2);
    v_unit_ngn := round(v_unit_usd * v_rate)::int;
    v_sub := v_sub + v_unit_ngn * v_qty;
  end loop;
  v_total := v_sub + v_zone.fee_ngn;

  if p_expected_total is not null and p_expected_total <> v_total then
    raise exception 'ROBAT:PRICE_CHANGED:%', v_total;
  end if;

  insert into public.orders (order_number, public_token, idempotency_key, customer_name, customer_email,
      customer_phone, ship_line1, ship_city, ship_state, ship_notes, subtotal_ngn, shipping_ngn, total_ngn,
      exchange_rate, paystack_reference, expires_at, terms_accepted_at, ip_hash, is_test)
    values (v_num, v_token, p_idempotency_key, p_customer->>'name', lower(p_customer->>'email'),
      p_customer->>'phone', p_customer->>'line1', p_customer->>'city', v_zone.state, nullif(p_customer->>'notes',''),
      v_sub, v_zone.fee_ngn, v_total, v_rate, v_num, now() + interval '30 minutes', now(), p_ip_hash, coalesce(p_is_test,false))
    returning * into v_order;

  -- second pass: reserve stock atomically and write items
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'qty')::int;
    select * into v_prod from public.products where slug = (v_item->>'slug');
    v_is_pre := v_prod.preorder_enabled and v_prod.preorder_price_usd is not null;
    v_base := case when v_is_pre then v_prod.preorder_price_usd else v_prod.price_usd end;
    v_unit_usd := round(v_base * (1 - v_prod.discount_percent/100), 2);
    v_unit_ngn := round(v_unit_usd * v_rate)::int;
    update public.variants set reserved = reserved + v_qty
      where product_id = v_prod.id and color = (v_item->>'color') and size = (v_item->>'size')
        and stock - reserved >= v_qty
      returning * into v_var;
    if not found then raise exception 'ROBAT:OUT_OF_STOCK:% (% / %)', v_prod.name, v_item->>'color', v_item->>'size'; end if;
    insert into public.order_items (order_id, product_id, product_slug, product_name, color, size, qty,
        unit_usd, unit_ngn, is_preorder, line_ngn)
      values (v_order.id, v_prod.id, v_prod.slug, v_prod.name, v_item->>'color', v_item->>'size', v_qty,
        v_unit_usd, v_unit_ngn, v_is_pre, v_unit_ngn * v_qty);
  end loop;

  return jsonb_build_object('order_number', v_order.order_number, 'public_token', v_order.public_token,
    'total_ngn', v_order.total_ngn, 'email', v_order.customer_email, 'payment_status','pending', 'existing', false);
end $$;

create or replace function public.set_order_payment_init(p_order_number text, p_url text) returns void
language sql security definer set search_path = public as $$
  update public.orders set paystack_authorization_url = p_url where order_number = p_order_number;
$$;

create or replace function public.get_order_for_token(p_order_number text, p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number and public_token = p_token;
  if not found then return null; end if;
  return jsonb_build_object(
    'order_number', o.order_number, 'payment_status', o.payment_status, 'total_ngn', o.total_ngn,
    'subtotal_ngn', o.subtotal_ngn, 'shipping_ngn', o.shipping_ngn, 'email', o.customer_email,
    'name', o.customer_name, 'ship_state', o.ship_state, 'paid_at', o.paid_at, 'is_test', o.is_test,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', i.product_name, 'color', i.color,
       'size', i.size, 'qty', i.qty, 'line_ngn', i.line_ngn, 'is_preorder', i.is_preorder)),'[]'::jsonb)
       from public.order_items i where i.order_id = o.id));
end $$;

-- Marks an order paid ONLY if reference, amount and currency all match. Idempotent.
create or replace function public.mark_order_paid(p_order_number text, p_reference text,
  p_amount_kobo bigint, p_currency text, p_channel text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'order_not_found'); end if;
  if o.paystack_reference is distinct from p_reference then
    return jsonb_build_object('ok', false, 'reason', 'reference_mismatch'); end if;
  if o.payment_status = 'paid' then return jsonb_build_object('ok', true, 'already', true); end if;
  if p_amount_kobo <> o.total_ngn::bigint * 100 or upper(coalesce(p_currency,'')) <> 'NGN' then
    update public.orders set review_flag = 'amount_or_currency_mismatch' where id = o.id;
    return jsonb_build_object('ok', false, 'reason', 'amount_mismatch');
  end if;
  if o.reservation_active then
    update public.variants v set reserved = greatest(v.reserved - i.qty,0), stock = v.stock - i.qty
      from public.order_items i
      where i.order_id = o.id and v.product_id = i.product_id and v.color = i.color and v.size = i.size;
  else
    -- reservation had expired; money was received, so honour the order and flag it for review
    update public.variants v set stock = v.stock - i.qty
      from public.order_items i
      where i.order_id = o.id and v.product_id = i.product_id and v.color = i.color and v.size = i.size;
  end if;
  update public.orders set payment_status = 'paid', paid_at = now(), reservation_active = false,
      payment_channel = p_channel,
      review_flag = case when o.reservation_active then o.review_flag else 'paid_after_reservation_expired' end
    where id = o.id;
  return jsonb_build_object('ok', true, 'already', false);
end $$;

create or replace function public.mark_order_failed(p_order_number text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number for update;
  if not found or o.payment_status <> 'pending' then return; end if;
  if o.reservation_active then
    update public.variants v set reserved = greatest(v.reserved - i.qty,0)
      from public.order_items i
      where i.order_id = o.id and v.product_id = i.product_id and v.color = i.color and v.size = i.size;
  end if;
  update public.orders set payment_status = 'failed', reservation_active = false where id = o.id;
end $$;

create or replace function public.record_payment_event(p_key text, p_event text, p_ref text) returns void
language sql security definer set search_path = public as $$
  insert into public.payment_events (event_key, event, reference) values (p_key, p_event, p_ref)
  on conflict (event_key) do nothing;
$$;

-- only the server (service role) may call these
revoke all on function public.release_expired_reservations(), public.create_order_tx(jsonb,jsonb,text,int,text,boolean),
  public.set_order_payment_init(text,text), public.get_order_for_token(text,text),
  public.mark_order_paid(text,text,bigint,text,text), public.mark_order_failed(text),
  public.record_payment_event(text,text,text) from public, anon, authenticated;
grant execute on function public.release_expired_reservations(), public.create_order_tx(jsonb,jsonb,text,int,text,boolean),
  public.set_order_payment_init(text,text), public.get_order_for_token(text,text),
  public.mark_order_paid(text,text,bigint,text,text), public.mark_order_failed(text),
  public.record_payment_event(text,text,text) to service_role;

-- ---------- starting data (everything editable in the admin page) ----------
insert into public.admins (email) values ('info@robatfit.com') on conflict do nothing;

insert into public.products (slug, name, kind, price_usd, preorder_price_usd, preorder_enabled, sort_order) values
  ('performance-shirt', 'GENERA Performance Shirt', 'single', 40, 30, true, 1),
  ('performance-short', 'GENERA Performance Short', 'single', 45, 32, true, 2),
  ('genera-complete-set', 'GENERA Complete Set', 'bundle', 75, 55, true, 3)
on conflict (slug) do nothing;

insert into public.product_colors (product_id, name, status, sort_order)
select p.id, c.name, c.status, c.ord from public.products p
cross join (values ('Black','available',1), ('White','coming_soon',2), ('Sand','coming_soon',3)) as c(name,status,ord)
on conflict (product_id, name) do nothing;

-- Stock starts at 0 on purpose: nothing can be bought until YOU enter real stock in the admin page.
insert into public.variants (product_id, color, size, stock)
select p.id, 'Black', s.size, 0 from public.products p
cross join (values ('S'),('M'),('L'),('XL'),('XXL')) as s(size)
on conflict (product_id, color, size) do nothing;

insert into public.shipping_zones (state, fee_ngn)
select s, case when s = 'Lagos' then 5000 else 10000 end
from unnest(array['Abia','Adamawa','Akwa Ibom','Anambra','Bauchi','Bayelsa','Benue','Borno','Cross River','Delta',
 'Ebonyi','Edo','Ekiti','Enugu','FCT (Abuja)','Gombe','Imo','Jigawa','Kaduna','Kano','Katsina','Kebbi','Kogi','Kwara',
 'Lagos','Nasarawa','Niger','Ogun','Ondo','Osun','Oyo','Plateau','Rivers','Sokoto','Taraba','Yobe','Zamfara']) as s
on conflict (state) do nothing;

-- usd_ngn_rate = 0 and checkout_enabled = false on purpose: you switch the store on in the admin page.
insert into public.settings (key, value, is_public) values
  ('usd_ngn_rate', '0', true),
  ('checkout_enabled', 'false', true),
  ('returns_policy', '""', true),
  ('delivery_note', '"Delivery timelines will be confirmed after your order."', true)
on conflict (key) do nothing;

-- ROBAT fix 03: receipts.
-- Adds receipt tracking to orders, a "send once" claim used by the server
-- functions so each paid order is emailed exactly one receipt, and returns
-- the extra details the printable receipt needs.
-- Paste into Supabase SQL Editor and click Run. Safe to run more than once.

alter table public.orders add column if not exists receipt_sent_at timestamptz;
alter table public.orders add column if not exists receipt_error text;

-- Full order details for the receipt (customer's own order, via its private link token)
create or replace function public.get_order_for_token(p_order_number text, p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number and public_token = p_token;
  if not found then return null; end if;
  return jsonb_build_object(
    'order_number', o.order_number, 'payment_status', o.payment_status, 'total_ngn', o.total_ngn,
    'subtotal_ngn', o.subtotal_ngn, 'shipping_ngn', o.shipping_ngn, 'email', o.customer_email,
    'name', o.customer_name, 'phone', o.customer_phone,
    'ship_line1', o.ship_line1, 'ship_city', o.ship_city, 'ship_state', o.ship_state,
    'created_at', o.created_at, 'paid_at', o.paid_at, 'is_test', o.is_test,
    'reference', o.paystack_reference, 'channel', o.payment_channel,
    'exchange_rate', o.exchange_rate, 'receipt_sent', o.receipt_sent_at is not null,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', i.product_name, 'color', i.color,
       'size', i.size, 'qty', i.qty, 'unit_ngn', i.unit_ngn, 'line_ngn', i.line_ngn, 'is_preorder', i.is_preorder)),'[]'::jsonb)
       from public.order_items i where i.order_id = o.id));
end $$;

-- Claim the right to send a paid order's receipt. Returns the order (with its token)
-- only to the FIRST caller; everyone after that gets null. Prevents duplicate emails.
create or replace function public.claim_receipt(p_order_number text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  update public.orders set receipt_sent_at = now(), receipt_error = null
    where order_number = p_order_number and payment_status = 'paid' and receipt_sent_at is null
    returning * into o;
  if not found then return null; end if;
  return public.get_order_for_token(o.order_number, o.public_token)
         || jsonb_build_object('token', o.public_token);
end $$;

-- If sending failed, give the claim back so the next webhook/verify call retries.
create or replace function public.release_receipt_claim(p_order_number text, p_error text) returns void
language sql security definer set search_path = public as $$
  update public.orders set receipt_sent_at = null, receipt_error = left(p_error, 300)
    where order_number = p_order_number;
$$;

revoke all on function public.claim_receipt(text), public.release_receipt_claim(text,text) from public, anon, authenticated;
grant execute on function public.claim_receipt(text), public.release_receipt_claim(text,text) to service_role;
revoke all on function public.get_order_for_token(text,text) from public, anon, authenticated;
grant execute on function public.get_order_for_token(text,text) to service_role;

-- ROBAT fix 04: order tracking.
-- 1) The order page now also shows delivery progress (new / processing /
--    shipped / delivered / cancelled) that you set in admin.
-- 2) Customers can look up an order with their order number + email.
-- Paste into Supabase SQL Editor and click Run. Safe to run more than once.

create or replace function public.get_order_for_token(p_order_number text, p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number and public_token = p_token;
  if not found then return null; end if;
  return jsonb_build_object(
    'order_number', o.order_number, 'payment_status', o.payment_status,
    'fulfilment_status', o.fulfilment_status, 'total_ngn', o.total_ngn,
    'subtotal_ngn', o.subtotal_ngn, 'shipping_ngn', o.shipping_ngn, 'email', o.customer_email,
    'name', o.customer_name, 'phone', o.customer_phone,
    'ship_line1', o.ship_line1, 'ship_city', o.ship_city, 'ship_state', o.ship_state,
    'created_at', o.created_at, 'paid_at', o.paid_at, 'is_test', o.is_test,
    'reference', o.paystack_reference, 'channel', o.payment_channel,
    'exchange_rate', o.exchange_rate, 'receipt_sent', o.receipt_sent_at is not null,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', i.product_name, 'color', i.color,
       'size', i.size, 'qty', i.qty, 'unit_ngn', i.unit_ngn, 'line_ngn', i.line_ngn, 'is_preorder', i.is_preorder)),'[]'::jsonb)
       from public.order_items i where i.order_id = o.id));
end $$;

-- Order number + the email used at checkout -> the order's private link token.
create or replace function public.find_order_token(p_order_number text, p_email text) returns text
language sql stable security definer set search_path = public as $$
  select public_token from public.orders
  where order_number = upper(trim(p_order_number))
    and customer_email = lower(trim(p_email))
  limit 1;
$$;

revoke all on function public.get_order_for_token(text,text), public.find_order_token(text,text) from public, anon, authenticated;
grant execute on function public.get_order_for_token(text,text), public.find_order_token(text,text) to service_role;

-- ROBAT fix 06: the Complete Set uses Shirt + Short stock.
-- Selling 1 Complete Set now takes 1 Performance Shirt and 1 Performance
-- Short (same colour and size) out of stock. The set no longer has its
-- own stock: what you can sell = the lower of shirt and short stock.
-- Paste into Supabase SQL Editor and click Run. Safe to run more than once.

-- 1) What each set is made of
create table if not exists public.bundle_components (
  bundle_id uuid not null references public.products(id) on delete cascade,
  component_id uuid not null references public.products(id) on delete cascade,
  qty int not null default 1 check (qty > 0),
  primary key (bundle_id, component_id)
);
alter table public.bundle_components enable row level security;
drop policy if exists p_bundle_read on public.bundle_components;
create policy p_bundle_read on public.bundle_components for select using (true);
drop policy if exists p_bundle_admin on public.bundle_components;
create policy p_bundle_admin on public.bundle_components for all using (public.is_admin()) with check (public.is_admin());
grant select on public.bundle_components to anon, authenticated;
grant insert, update, delete on public.bundle_components to authenticated;

insert into public.bundle_components (bundle_id, component_id, qty)
select s.id, c.id, 1 from public.products s, public.products c
where s.slug = 'genera-complete-set' and c.slug in ('performance-shirt','performance-short')
on conflict (bundle_id, component_id) do nothing;

-- 2) Exactly which stock each order is holding (server only)
create table if not exists public.order_stock (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid not null,
  color text not null,
  size text not null,
  qty int not null check (qty > 0)
);
create index if not exists order_stock_order_idx on public.order_stock (order_id);
alter table public.order_stock enable row level security;
revoke all on public.order_stock from anon, authenticated;

-- existing orders: record what they were already holding (one-time, per order)
insert into public.order_stock (order_id, product_id, color, size, qty)
select i.order_id, i.product_id, i.color, i.size, i.qty from public.order_items i
where i.product_id is not null
  and not exists (select 1 from public.order_stock s where s.order_id = i.order_id);

-- 3) The set's own stock rows are no longer used
delete from public.variants where product_id in (select bundle_id from public.bundle_components);

-- 4) Checkout, payment, failure and expiry now use the recorded stock
create or replace function public.release_expired_reservations() returns void
language plpgsql security definer set search_path = public as $$
declare o record;
begin
  for o in select id from public.orders
           where payment_status = 'pending' and reservation_active and expires_at < now() loop
    update public.variants v set reserved = greatest(v.reserved - s.q, 0)
      from (select product_id, color, size, sum(qty) as q from public.order_stock where order_id = o.id group by product_id, color, size) s
      where v.product_id = s.product_id and v.color = s.color and v.size = s.size;
    update public.orders set reservation_active = false, payment_status = 'expired' where id = o.id;
  end loop;
end $$;

create or replace function public.create_order_tx(
  p_items jsonb, p_customer jsonb, p_idempotency_key text,
  p_expected_total int, p_ip_hash text, p_is_test boolean default false
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_rate numeric; v_enabled boolean; v_zone public.shipping_zones%rowtype;
  v_existing public.orders%rowtype;
  v_item jsonb; v_prod public.products%rowtype; v_var public.variants%rowtype;
  v_color public.product_colors%rowtype;
  v_qty int; v_base numeric; v_unit_usd numeric; v_unit_ngn int; v_line int;
  v_is_pre boolean; v_sub int := 0; v_total int; v_order public.orders%rowtype;
  v_num text; v_token text; v_count int; v_recent int; v_comp record;
begin
  perform public.release_expired_reservations();

  -- already created for this checkout attempt? return it (duplicate-submit guard)
  select * into v_existing from public.orders where idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object('order_number', v_existing.order_number, 'public_token', v_existing.public_token,
      'total_ngn', v_existing.total_ngn, 'payment_status', v_existing.payment_status, 'email', v_existing.customer_email,
      'authorization_url', v_existing.paystack_authorization_url, 'existing', true);
  end if;

  select coalesce((value #>> '{}')::boolean,false) into v_enabled from public.settings where key = 'checkout_enabled';
  if not coalesce(v_enabled,false) then raise exception 'ROBAT:CHECKOUT_CLOSED'; end if;
  select coalesce((value #>> '{}')::numeric,0) into v_rate from public.settings where key = 'usd_ngn_rate';
  if coalesce(v_rate,0) <= 0 then raise exception 'ROBAT:RATE_NOT_SET'; end if;

  select count(*) into v_recent from public.orders
    where ip_hash = p_ip_hash and created_at > now() - interval '10 minutes';
  if v_recent >= 8 then raise exception 'ROBAT:RATE_LIMIT'; end if;

  v_count := jsonb_array_length(p_items);
  if v_count < 1 or v_count > 10 then raise exception 'ROBAT:BAD_CART'; end if;

  select * into v_zone from public.shipping_zones where state = (p_customer->>'state') and active;
  if not found then raise exception 'ROBAT:BAD_STATE'; end if;

  v_num := 'ROBAT-' || to_char(now() at time zone 'Africa/Lagos','YYMMDD') || '-' ||
           upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  v_token := replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','');

  -- first pass computes totals (no writes yet)
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'qty')::int;
    if v_qty is null or v_qty < 1 or v_qty > 10 then raise exception 'ROBAT:BAD_CART'; end if;
    select * into v_prod from public.products where slug = (v_item->>'slug') and active;
    if not found then raise exception 'ROBAT:ITEM_UNAVAILABLE:%', coalesce(v_item->>'slug','?'); end if;
    select * into v_color from public.product_colors
      where product_id = v_prod.id and name = (v_item->>'color') and status = 'available';
    if not found then raise exception 'ROBAT:ITEM_UNAVAILABLE:%', v_prod.name; end if;
    v_is_pre := v_prod.preorder_enabled and v_prod.preorder_price_usd is not null;
    v_base := case when v_is_pre then v_prod.preorder_price_usd else v_prod.price_usd end;
    v_unit_usd := round(v_base * (1 - v_prod.discount_percent/100), 2);
    v_unit_ngn := round(v_unit_usd * v_rate)::int;
    v_sub := v_sub + v_unit_ngn * v_qty;
  end loop;
  v_total := v_sub + v_zone.fee_ngn;

  if p_expected_total is not null and p_expected_total <> v_total then
    raise exception 'ROBAT:PRICE_CHANGED:%', v_total;
  end if;

  insert into public.orders (order_number, public_token, idempotency_key, customer_name, customer_email,
      customer_phone, ship_line1, ship_city, ship_state, ship_notes, subtotal_ngn, shipping_ngn, total_ngn,
      exchange_rate, paystack_reference, expires_at, terms_accepted_at, ip_hash, is_test)
    values (v_num, v_token, p_idempotency_key, p_customer->>'name', lower(p_customer->>'email'),
      p_customer->>'phone', p_customer->>'line1', p_customer->>'city', v_zone.state, nullif(p_customer->>'notes',''),
      v_sub, v_zone.fee_ngn, v_total, v_rate, v_num, now() + interval '30 minutes', now(), p_ip_hash, coalesce(p_is_test,false))
    returning * into v_order;

  -- second pass: reserve stock atomically and write items
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'qty')::int;
    select * into v_prod from public.products where slug = (v_item->>'slug');
    v_is_pre := v_prod.preorder_enabled and v_prod.preorder_price_usd is not null;
    v_base := case when v_is_pre then v_prod.preorder_price_usd else v_prod.price_usd end;
    v_unit_usd := round(v_base * (1 - v_prod.discount_percent/100), 2);
    v_unit_ngn := round(v_unit_usd * v_rate)::int;
    if exists (select 1 from public.bundle_components b where b.bundle_id = v_prod.id) then
      -- a set: hold stock on each piece it is made of (e.g. 1 shirt + 1 short, same colour and size)
      for v_comp in select b.component_id, b.qty from public.bundle_components b where b.bundle_id = v_prod.id loop
        update public.variants set reserved = reserved + v_qty * v_comp.qty
          where product_id = v_comp.component_id and color = (v_item->>'color') and size = (v_item->>'size')
            and stock - reserved >= v_qty * v_comp.qty
          returning * into v_var;
        if not found then raise exception 'ROBAT:OUT_OF_STOCK:% (% / %)', v_prod.name, v_item->>'color', v_item->>'size'; end if;
        insert into public.order_stock (order_id, product_id, color, size, qty)
          values (v_order.id, v_comp.component_id, v_item->>'color', v_item->>'size', v_qty * v_comp.qty);
      end loop;
    else
      update public.variants set reserved = reserved + v_qty
        where product_id = v_prod.id and color = (v_item->>'color') and size = (v_item->>'size')
          and stock - reserved >= v_qty
        returning * into v_var;
      if not found then raise exception 'ROBAT:OUT_OF_STOCK:% (% / %)', v_prod.name, v_item->>'color', v_item->>'size'; end if;
      insert into public.order_stock (order_id, product_id, color, size, qty)
        values (v_order.id, v_prod.id, v_item->>'color', v_item->>'size', v_qty);
    end if;
    insert into public.order_items (order_id, product_id, product_slug, product_name, color, size, qty,
        unit_usd, unit_ngn, is_preorder, line_ngn)
      values (v_order.id, v_prod.id, v_prod.slug, v_prod.name, v_item->>'color', v_item->>'size', v_qty,
        v_unit_usd, v_unit_ngn, v_is_pre, v_unit_ngn * v_qty);
  end loop;

  return jsonb_build_object('order_number', v_order.order_number, 'public_token', v_order.public_token,
    'total_ngn', v_order.total_ngn, 'email', v_order.customer_email, 'payment_status','pending', 'existing', false);
end $$;

create or replace function public.mark_order_paid(p_order_number text, p_reference text,
  p_amount_kobo bigint, p_currency text, p_channel text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'order_not_found'); end if;
  if o.paystack_reference is distinct from p_reference then
    return jsonb_build_object('ok', false, 'reason', 'reference_mismatch'); end if;
  if o.payment_status = 'paid' then return jsonb_build_object('ok', true, 'already', true); end if;
  if p_amount_kobo <> o.total_ngn::bigint * 100 or upper(coalesce(p_currency,'')) <> 'NGN' then
    update public.orders set review_flag = 'amount_or_currency_mismatch' where id = o.id;
    return jsonb_build_object('ok', false, 'reason', 'amount_mismatch');
  end if;
  if o.reservation_active then
    update public.variants v set reserved = greatest(v.reserved - s.q,0), stock = v.stock - s.q
      from (select product_id, color, size, sum(qty) as q from public.order_stock where order_id = o.id group by product_id, color, size) s
      where v.product_id = s.product_id and v.color = s.color and v.size = s.size;
  else
    -- reservation had expired; money was received, so honour the order and flag it for review
    update public.variants v set stock = v.stock - s.q
      from (select product_id, color, size, sum(qty) as q from public.order_stock where order_id = o.id group by product_id, color, size) s
      where v.product_id = s.product_id and v.color = s.color and v.size = s.size;
  end if;
  update public.orders set payment_status = 'paid', paid_at = now(), reservation_active = false,
      payment_channel = p_channel,
      review_flag = case when o.reservation_active then o.review_flag else 'paid_after_reservation_expired' end
    where id = o.id;
  return jsonb_build_object('ok', true, 'already', false);
end $$;

create or replace function public.mark_order_failed(p_order_number text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number for update;
  if not found or o.payment_status <> 'pending' then return; end if;
  if o.reservation_active then
    update public.variants v set reserved = greatest(v.reserved - s.q,0)
      from (select product_id, color, size, sum(qty) as q from public.order_stock where order_id = o.id group by product_id, color, size) s
      where v.product_id = s.product_id and v.color = s.color and v.size = s.size;
  end if;
  update public.orders set payment_status = 'failed', reservation_active = false where id = o.id;
end $$;

-- Apply after fix-06 in the Supabase SQL Editor.
-- Payments that arrive after a stock hold ends must acquire stock again.
begin;

create or replace function public.release_expired_reservations() returns void
language plpgsql security definer set search_path = public as $$
declare
  o record;
begin
  for o in
    select id from public.orders
    where payment_status = 'pending' and reservation_active and expires_at <= now()
    order by id
    for update skip locked
  loop
    update public.variants v set reserved = greatest(v.reserved - s.qty, 0)
    from (select product_id, color, size, sum(qty) as qty from public.order_stock
          where order_id = o.id group by product_id, color, size) s
    where (v.product_id, v.color, v.size) = (s.product_id, s.color, s.size);
    update public.orders set reservation_active = false, payment_status = 'expired' where id = o.id;
  end loop;
end $$;

-- The caller holds the order lock. Conditional stock updates preserve other
-- orders' holds. Roll back every component if any item cannot be allocated.
create or replace function public.allocate_unreserved_order_stock(p_order_id uuid) returns boolean
language plpgsql set search_path = public as $$
declare
  v_needed int;
  v_allocated int;
begin
  with needed as (
    select product_id, color, size, sum(qty) as qty
    from public.order_stock where order_id = p_order_id
    group by product_id, color, size
  ), allocated as (
    update public.variants v set stock = v.stock - n.qty
    from needed n
    where (v.product_id, v.color, v.size) = (n.product_id, n.color, n.size)
      and v.stock - v.reserved >= n.qty
    returning v.id
  )
  select (select count(*) from needed), (select count(*) from allocated)
    into v_needed, v_allocated;

  if v_needed = 0 or v_allocated <> v_needed then
    raise no_data_found;
  end if;
  return true;
exception when no_data_found then
  return false;
end $$;

create or replace function public.mark_order_paid(p_order_number text, p_reference text,
  p_amount_kobo bigint, p_currency text, p_channel text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  o public.orders%rowtype;
  v_late boolean;
  v_needs_review boolean := false;
begin
  select * into o from public.orders where order_number = p_order_number for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'order_not_found'); end if;
  if o.paystack_reference is distinct from p_reference then
    return jsonb_build_object('ok', false, 'reason', 'reference_mismatch');
  end if;
  if o.payment_status = 'paid' then return jsonb_build_object('ok', true, 'already', true); end if;
  if p_amount_kobo is distinct from o.total_ngn::bigint * 100 or upper(coalesce(p_currency,'')) <> 'NGN' then
    update public.orders set review_flag = 'amount_or_currency_mismatch' where id = o.id;
    return jsonb_build_object('ok', false, 'reason', 'amount_mismatch');
  end if;

  v_late := not o.reservation_active or o.expires_at <= now();
  if o.reservation_active then
    update public.variants v
    set reserved = greatest(v.reserved - s.qty, 0),
        stock = case when v_late then v.stock else v.stock - s.qty end
    from (select product_id, color, size, sum(qty) as qty from public.order_stock
          where order_id = o.id group by product_id, color, size) s
    where (v.product_id, v.color, v.size) = (s.product_id, s.color, s.size);
  end if;
  if v_late then
    v_needs_review := not public.allocate_unreserved_order_stock(o.id);
  end if;

  update public.orders
  set payment_status = 'paid', paid_at = now(), reservation_active = false,
      payment_channel = p_channel,
      fulfilment_status = case when v_needs_review then 'new' else fulfilment_status end,
      review_flag = case
        when v_needs_review then 'late_payment_out_of_stock'
        when v_late then 'paid_after_reservation_expired'
        else o.review_flag
      end
  where id = o.id;
  return jsonb_build_object('ok', true, 'already', false);
end $$;

-- Admins resolve stock review here instead of bypassing allocation with a
-- fulfilment-status change. Cancelling records a refund already handled in Paystack.
create or replace function public.resolve_late_payment_stock_review(p_order_id uuid, p_action text)
returns text language plpgsql security definer set search_path = public as $$
declare
  o public.orders%rowtype;
begin
  if not public.is_admin() then
    raise insufficient_privilege using message = 'Admin access required';
  end if;
  if p_action is null or p_action not in ('approve', 'cancel') then
    raise invalid_parameter_value using message = 'Invalid stock review action';
  end if;
  select * into o from public.orders where id = p_order_id for update;
  if not found or o.payment_status <> 'paid' or o.review_flag is distinct from 'late_payment_out_of_stock' then
    return 'not_under_review';
  end if;

  if p_action = 'cancel' then
    update public.orders set fulfilment_status = 'cancelled', review_flag = 'late_payment_refund_recorded'
    where id = o.id;
    return 'cancelled';
  end if;
  if not public.allocate_unreserved_order_stock(o.id) then return 'stock_unavailable'; end if;
  update public.orders set fulfilment_status = 'processing', review_flag = null where id = o.id;
  return 'approved';
end $$;

alter policy p_orders_admin_update on public.orders using (public.is_admin())
with check (public.is_admin() and case review_flag
  when 'late_payment_out_of_stock' then fulfilment_status = 'new'
  when 'late_payment_refund_recorded' then fulfilment_status = 'cancelled'
  else true
end);

create or replace function public.get_order_for_token(p_order_number text, p_token text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where order_number = p_order_number and public_token = p_token;
  if not found then return null; end if;
  return jsonb_build_object(
    'order_number', o.order_number, 'payment_status', o.payment_status,
    'fulfilment_status', o.fulfilment_status,
    'stock_review_status', case o.review_flag
      when 'late_payment_out_of_stock' then 'pending'
      when 'late_payment_refund_recorded' then 'cancelled'
    end,
    'total_ngn', o.total_ngn, 'subtotal_ngn', o.subtotal_ngn, 'shipping_ngn', o.shipping_ngn,
    'email', o.customer_email, 'name', o.customer_name, 'phone', o.customer_phone,
    'ship_line1', o.ship_line1, 'ship_city', o.ship_city, 'ship_state', o.ship_state,
    'created_at', o.created_at, 'paid_at', o.paid_at, 'is_test', o.is_test,
    'reference', o.paystack_reference, 'channel', o.payment_channel,
    'exchange_rate', o.exchange_rate, 'receipt_sent', o.receipt_sent_at is not null,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', i.product_name, 'color', i.color,
       'size', i.size, 'qty', i.qty, 'unit_ngn', i.unit_ngn, 'line_ngn', i.line_ngn, 'is_preorder', i.is_preorder)), '[]'::jsonb)
       from public.order_items i where i.order_id = o.id));
end $$;

-- Existing Edge Functions use this claim before sending the confirmation email.
create or replace function public.claim_receipt(p_order_number text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  o public.orders%rowtype;
begin
  update public.orders set receipt_sent_at = now(), receipt_error = null
  where order_number = p_order_number and payment_status = 'paid' and receipt_sent_at is null
    and review_flag is distinct from 'late_payment_out_of_stock'
    and review_flag is distinct from 'late_payment_refund_recorded'
  returning * into o;
  if not found then return null; end if;
  return public.get_order_for_token(o.order_number, o.public_token)
         || jsonb_build_object('token', o.public_token);
end $$;

revoke all on function public.allocate_unreserved_order_stock(uuid) from public, anon, authenticated;
revoke all on function public.resolve_late_payment_stock_review(uuid,text) from public, anon, authenticated;
grant execute on function public.resolve_late_payment_stock_review(uuid,text) to authenticated;

revoke all on function public.release_expired_reservations(), public.mark_order_paid(text,text,bigint,text,text),
  public.get_order_for_token(text,text), public.claim_receipt(text) from public, anon, authenticated;
grant execute on function public.release_expired_reservations(), public.mark_order_paid(text,text,bigint,text,text),
  public.get_order_for_token(text,text), public.claim_receipt(text) to service_role;

commit;

-- Launch announcements and private notification ledger
begin;
-- Additive launch update system. Does not update orders or payment records.
create table if not exists public.launch_campaigns (
  id uuid primary key default gen_random_uuid(),
  name text not null check(length(name) between 1 and 120),
  subject text not null check(length(subject) between 1 and 200),
  body text not null check(length(body) between 1 and 12000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  locked_at timestamptz
);
create table if not exists public.launch_notifications (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.launch_campaigns(id),
  email text not null check(email = lower(trim(email))),
  is_test boolean not null default false,
  order_ids uuid[] not null default '{}',
  payload jsonb not null,
  status text not null default 'pending' check(status in ('pending','accepted','delivered','failed','unknown','bounced')),
  provider_id text,
  error text,
  retryable boolean not null default true,
  attempts integer not null default 0,
  first_attempt_at timestamptz not null default now(),
  last_attempt_at timestamptz not null default now(),
  lease_until timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists launch_one_customer_per_update on public.launch_notifications(campaign_id,email) where not is_test;
create index if not exists launch_notifications_campaign on public.launch_notifications(campaign_id,created_at);
create table if not exists public.launch_audiences (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.launch_campaigns(id),
  campaign_version timestamptz not null,
  emails text[] not null,
  created_by uuid not null,
  expires_at timestamptz not null default (now() + interval '10 minutes')
);
alter table public.launch_campaigns enable row level security;
alter table public.launch_notifications enable row level security;
alter table public.launch_audiences enable row level security;
revoke all on public.launch_campaigns,public.launch_notifications,public.launch_audiences from anon,authenticated;
grant all on public.launch_campaigns,public.launch_notifications,public.launch_audiences to service_role;
-- All access goes through an Edge Function which validates the admin's Auth token.

create or replace function public.launch_save_campaign(p_id uuid,p_name text,p_subject text,p_body text)
returns public.launch_campaigns language plpgsql security invoker set search_path=public as $$
declare c public.launch_campaigns;
begin
  if p_id is null then
    insert into public.launch_campaigns(name,subject,body) values(p_name,p_subject,p_body) returning * into c;
  else
    select * into c from public.launch_campaigns where id=p_id for update;
    if not found or c.locked_at is not null then raise exception 'Create a new update. This campaign is already locked.'; end if;
    update public.launch_campaigns set name=p_name,subject=p_subject,body=p_body,updated_at=clock_timestamp() where id=p_id returning * into c;
  end if;
  return c;
end $$;

create or replace function public.launch_claim_notification(p_campaign uuid,p_version timestamptz,p_email text,p_payload jsonb,p_orders uuid[],p_test boolean default false)
returns jsonb language plpgsql security invoker set search_path=public as $$
declare c public.launch_campaigns; n public.launch_notifications;
begin
  select * into c from public.launch_campaigns where id=p_campaign for update;
  if not found or c.updated_at<>p_version then raise exception 'Campaign changed. Preview and check recipients again.'; end if;
  if p_test then
    insert into public.launch_notifications(campaign_id,email,is_test,payload,order_ids)
    values(p_campaign,lower(trim(p_email)),true,p_payload,'{}') returning * into n;
  else
    insert into public.launch_notifications(campaign_id,email,payload,order_ids)
    values(p_campaign,lower(trim(p_email)),p_payload,p_orders) on conflict(campaign_id,email) where not is_test do nothing;
    select * into n from public.launch_notifications where campaign_id=p_campaign and email=lower(trim(p_email)) and not is_test for update;
    if n.status in ('accepted','delivered','bounced') or not n.retryable or n.lease_until>now() then return null; end if;
    -- Unknown provider outcomes must never be resent after its 24-hour idempotency window.
    if n.attempts>0 and n.status in ('pending','unknown') and n.first_attempt_at<now()-interval '23 hours' then
      update public.launch_notifications set status='unknown',retryable=false,error='Provider outcome requires manual verification. Automatic retry blocked.' where id=n.id;
      return null;
    end if;
    if n.status='failed' and n.first_attempt_at<now()-interval '23 hours' then
      update public.launch_notifications set first_attempt_at=now() where id=n.id;
    end if;
    update public.launch_campaigns set locked_at=coalesce(locked_at,now()) where id=p_campaign;
  end if;
  update public.launch_notifications set status='pending',attempts=attempts+1,last_attempt_at=now(),lease_until=now()+interval '2 minutes',error=null
    where id=n.id returning * into n;
  return to_jsonb(n);
end $$;
revoke all on function public.launch_save_campaign(uuid,text,text,text) from public,anon,authenticated;
revoke all on function public.launch_claim_notification(uuid,timestamptz,text,jsonb,uuid[],boolean) from public,anon,authenticated;
grant execute on function public.launch_save_campaign(uuid,text,text,text) to service_role;
grant execute on function public.launch_claim_notification(uuid,timestamptz,text,jsonb,uuid[],boolean) to service_role;

insert into public.settings(key,value,is_public) values ('launch_update','{"enabled":true,"officialDate":null,"heading":"A LITTLE MORE TIME. A BETTER ROBAT EXPERIENCE.","body":"To everyone who has been waiting for ROBAT GENERA, we have an important update.\n\nOur original launch was scheduled for December 7, 2026. However, we need a little more time to complete our final preparations.\n\nAt ROBAT, we''re building more than just clothing. We''re creating something that represents quality, confidence, and purpose. We want every detail to reflect that vision.\n\nRather than rush the process, we''ve decided to give ourselves a little more time to prepare for the release.\n\nThe good news is that we''re still targeting December 2026 for our official launch.\n\nTo everyone who has supported us and placed a preorder, thank you for believing in ROBAT.\n\nThe wait is almost over.","signoff":"ROBAT — BUILT FOR MORE."}'::jsonb,true) on conflict(key) do nothing;
insert into public.launch_campaigns(name,subject,body) select 'December 2026 launch update','An Important Update on Your ROBAT GENERA Preorder','A PERSONAL MESSAGE FROM ROBAT

Hi {{first_name}},

First, thank you for being one of the first people to believe in ROBAT.

When you placed your preorder for ROBAT GENERA, you became part of something we''re building with passion, purpose, and a commitment to quality.

Our original launch was scheduled for December 7, 2026. However, we need a little more time to complete our final preparations.

Rather than rush the release, we''ve decided to adjust our launch schedule so we can deliver the experience we want for everyone who has supported us.

**Our new target is still December 2026**, and we''ll announce the confirmed launch date as soon as it''s finalized.

Your preorder remains confirmed, and your payment has been successfully received. No additional action or payment is required.

We understand that you''ve trusted us with your money, and we genuinely appreciate your patience and support.

We''ll continue keeping you updated as we move closer to the official release.

Thank you for being part of the beginning.

**The wait will be worth it.**

With appreciation,

**Founder, ROBAT**

**ROBAT — BUILT FOR MORE.**' where not exists(select 1 from public.launch_campaigns where name='December 2026 launch update');

commit;

-- Recipient-bound, explicitly approved review emails
begin;
-- Scoped review sends approved through privileged administration.
-- Each capability authorizes one fixed recipient, campaign version and payload.
-- No public or authenticated client can create/read these requests.
create table public.launch_review_requests (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.launch_campaigns(id),
  campaign_version timestamptz not null,
  recipient_email text not null check(recipient_email=lower(trim(recipient_email))),
  first_name text not null check(length(first_name) between 1 and 100),
  token_hash text not null unique check(token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null default now()+interval '15 minutes',
  notification_id uuid references public.launch_notifications(id),
  created_at timestamptz not null default now()
);
alter table public.launch_review_requests enable row level security;
revoke all on public.launch_review_requests from public,anon,authenticated;
grant all on public.launch_review_requests to service_role;

create function public.launch_claim_review(p_id uuid,p_token_hash text,p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path=public as $$
declare j public.launch_review_requests; n public.launch_notifications; claimed jsonb;
begin
  select * into j from public.launch_review_requests where id=p_id and token_hash=p_token_hash for update;
  if not found or j.expires_at<=now() then raise exception 'Review authorization expired or invalid'; end if;
  if p_payload->'to' is distinct from jsonb_build_array(j.recipient_email) then raise exception 'Review recipient mismatch'; end if;
  if j.notification_id is null then
    claimed:=public.launch_claim_notification(j.campaign_id,j.campaign_version,j.recipient_email,p_payload,'{}',true);
    update public.launch_review_requests set notification_id=(claimed->>'id')::uuid where id=j.id;
    return claimed;
  end if;
  select * into n from public.launch_notifications where id=j.notification_id for update;
  if n.status in ('accepted','delivered','bounced') or not n.retryable or n.lease_until>now() then return null; end if;
  if n.first_attempt_at<now()-interval '23 hours' then return null; end if;
  update public.launch_notifications set status='pending',attempts=attempts+1,last_attempt_at=now(),lease_until=now()+interval '2 minutes',error=null
    where id=n.id returning * into n;
  return to_jsonb(n);
end $$;
revoke all on function public.launch_claim_review(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.launch_claim_review(uuid,text,jsonb) to service_role;

commit;

-- Explicit owner approval for individual paid-preorder notifications
begin;
-- A privileged approval may authorize a real customer notification. Existing
-- approvals stay test-only. The Edge Function rechecks live payment/refunds.
alter table public.launch_review_requests add column is_test boolean not null default true;

create function public.launch_claim_approved_email(p_id uuid,p_token_hash text,p_payload jsonb,p_orders uuid[])
returns jsonb language plpgsql security invoker set search_path=public as $$
declare j public.launch_review_requests; n public.launch_notifications; claimed jsonb;
begin
  select * into j from public.launch_review_requests where id=p_id and token_hash=p_token_hash for update;
  if not found or j.expires_at<=now() then raise exception 'Email approval expired or invalid'; end if;
  if p_payload->'to' is distinct from jsonb_build_array(j.recipient_email) then raise exception 'Approved recipient mismatch'; end if;
  if j.notification_id is null then
    if not j.is_test and coalesce(cardinality(p_orders),0)=0 then raise exception 'Verified preorder required'; end if;
    claimed:=public.launch_claim_notification(j.campaign_id,j.campaign_version,j.recipient_email,p_payload,p_orders,j.is_test);
    if claimed is null then
      select * into n from public.launch_notifications where campaign_id=j.campaign_id and email=j.recipient_email and not is_test;
      if found then update public.launch_review_requests set notification_id=n.id where id=j.id; end if;
      return null;
    end if;
    update public.launch_review_requests set notification_id=(claimed->>'id')::uuid where id=j.id;
    return claimed;
  end if;
  select * into n from public.launch_notifications where id=j.notification_id for update;
  if n.status in ('accepted','delivered','bounced') or not n.retryable or n.lease_until>now() then return null; end if;
  if n.first_attempt_at<now()-interval '23 hours' then return null; end if;
  update public.launch_notifications set status='pending',attempts=attempts+1,last_attempt_at=now(),lease_until=now()+interval '2 minutes',error=null
    where id=n.id returning * into n;
  return to_jsonb(n);
end $$;
revoke all on function public.launch_claim_approved_email(uuid,text,jsonb,uuid[]) from public,anon,authenticated;
grant execute on function public.launch_claim_approved_email(uuid,text,jsonb,uuid[]) to service_role;

commit;
