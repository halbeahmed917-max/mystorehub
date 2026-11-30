-- =====================================================================
-- MyStore Hub — Phase 1: multi-tenant schema + RLS
-- Run once in Supabase Dashboard > SQL Editor (new project).
-- Model: single database, every tenant table carries shop_id, isolation via RLS.
-- =====================================================================

create extension if not exists pgcrypto;
create extension if not exists pg_trgm;

-- ---------------------------------------------------------------------
-- 1. ENUMS
-- ---------------------------------------------------------------------
create type shop_status    as enum ('pending','active','suspended','expired');
create type member_role    as enum ('owner','cashier','driver');
create type billing_cycle  as enum ('monthly','yearly');
create type order_status   as enum ('held','new','preparing','out_for_delivery','delivered','cancelled','refunded');
create type order_channel  as enum ('web','pos','whatsapp','messenger','app');
create type delivery_type  as enum ('delivery','pickup');
create type payment_status as enum ('unpaid','pending_verification','paid','failed','refunded');
create type payment_method as enum ('cash','cod','bank_transfer','bankak','pos_card','stripe','paypal');
create type msg_channel    as enum ('whatsapp','messenger','web');

-- ---------------------------------------------------------------------
-- 2. PLATFORM-LEVEL TABLES (not tenant-scoped)
-- ---------------------------------------------------------------------
create table public.plans (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,                 -- trial | basic | pro
  name text not null,
  name_en text,
  price_monthly numeric(10,2) not null default 0,
  price_yearly  numeric(10,2) not null default 0,
  currency text not null default 'USD',
  trial_days int not null default 0,
  max_products int,                          -- null = unlimited
  max_orders_per_month int,
  max_whatsapp_per_month int,
  max_staff int,
  features jsonb not null default '{}'::jsonb,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.plans (code,name,name_en,price_monthly,price_yearly,trial_days,max_products,max_orders_per_month,max_whatsapp_per_month,max_staff,sort_order) values
  ('trial','تجريبية 14 يوم','14-day trial',0,0,14,30,100,100,2,0),
  ('basic','أساسية','Basic',15,150,0,300,1000,1000,5,1),
  ('pro','احترافية','Pro',39,390,0,null,null,10000,20,2);

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  is_super_admin boolean not null default false,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 3. SHOPS (the tenants)
-- ---------------------------------------------------------------------
create table public.shops (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null check (slug ~ '^[a-z0-9][a-z0-9-]{1,28}[a-z0-9]$'),
  custom_domain text unique,
  name text not null,
  owner_id uuid not null references auth.users(id),
  status shop_status not null default 'pending',
  plan_id uuid references public.plans(id),
  billing_cycle billing_cycle not null default 'monthly',
  current_period_end timestamptz,            -- trial end or subscription end
  -- branding
  theme text not null default 'classic' check (theme in ('classic','modern','luxury','youth','minimal')),
  logo_url text,
  banner_url text,
  primary_color text not null default '#0F766E',
  secondary_color text not null default '#F59E0B',
  font text not null default 'cairo' check (font in ('cairo','tajawal','almarai')),
  -- contact / location
  whatsapp_number text,
  address text,
  google_maps_url text,
  lat double precision,
  lng double precision,
  working_hours jsonb not null default '{}'::jsonb,  -- {"sat":{"open":"09:00","close":"22:00"},...}
  currency text not null default 'SDG',
  default_lang text not null default 'ar' check (default_lang in ('ar','en')),
  settings jsonb not null default '{}'::jsonb,       -- non-sensitive settings
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.shops(owner_id);
create index on public.shops(status, current_period_end);

create table public.shop_counters (          -- per-shop order numbering (no policies = internal only)
  shop_id uuid primary key references public.shops(id) on delete cascade,
  order_counter int not null default 0
);

create table public.shop_members (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role member_role not null,
  display_name text,
  phone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (shop_id, user_id)
);
create index on public.shop_members(user_id);

-- Sensitive integration keys: owner-only
create table public.shop_secrets (
  shop_id uuid primary key references public.shops(id) on delete cascade,
  whatsapp_phone_number_id text,
  whatsapp_business_id text,
  whatsapp_access_token text,
  messenger_page_id text,
  messenger_page_token text,
  webhook_verify_token text default encode(gen_random_bytes(16),'hex'),
  stripe_account_id text,
  paypal_client_id text,
  extra jsonb not null default '{}'::jsonb
);

create table public.payment_methods (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  method payment_method not null,
  is_enabled boolean not null default false,
  label text,
  instructions text,                          -- e.g. bank account / Bankak number shown to customer
  sort_order int not null default 0,
  unique (shop_id, method)
);

create table public.subscription_invoices (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  plan_id uuid references public.plans(id),
  cycle billing_cycle not null,
  amount numeric(10,2) not null,
  currency text not null default 'USD',
  method text,
  reference text,
  period_start timestamptz not null,
  period_end timestamptz not null,
  created_at timestamptz not null default now()
);
create index on public.subscription_invoices(shop_id);

-- ---------------------------------------------------------------------
-- 4. CATALOG
-- ---------------------------------------------------------------------
create table public.categories (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  parent_id uuid references public.categories(id) on delete set null,
  name text not null,
  name_en text,
  image_url text,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index on public.categories(shop_id, sort_order);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  category_id uuid references public.categories(id) on delete set null,
  name text not null,
  name_en text,
  description text,
  description_en text,
  price numeric(12,2) not null check (price >= 0),
  compare_at_price numeric(12,2),             -- original price; discount shown when > price
  sku text,
  barcode text,
  unit text default 'piece',
  colors text[] not null default '{}',
  sizes text[] not null default '{}',
  track_stock boolean not null default true,
  stock_qty numeric(12,3) not null default 0,
  low_stock_threshold numeric(12,3) not null default 5,
  model_3d_url text,                          -- .glb / .gltf in storage
  spin_images text[] not null default '{}',   -- fallback "fake 3D": ordered frames
  is_featured boolean not null default false,
  is_active boolean not null default true,
  rating_avg numeric(3,2) not null default 0,
  rating_count int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.products(shop_id, is_active, is_featured);
create index on public.products(shop_id, category_id);
create unique index products_shop_sku_uq     on public.products(shop_id, sku)     where sku is not null;
create unique index products_shop_barcode_uq on public.products(shop_id, barcode) where barcode is not null;
create index products_name_trgm on public.products using gin (name gin_trgm_ops);

-- Cost is in its own table so cashiers (who can read products) never see profit data.
create table public.product_costs (
  product_id uuid primary key references public.products(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  cost_price numeric(12,2) not null default 0
);
create index on public.product_costs(shop_id);

create table public.product_images (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  url text not null,
  sort_order int not null default 0
);
create index on public.product_images(product_id, sort_order);

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  color text,
  size text,
  sku text,
  barcode text,
  price_override numeric(12,2),
  stock_qty numeric(12,3) not null default 0,
  is_active boolean not null default true
);
create index on public.product_variants(product_id);

-- ---------------------------------------------------------------------
-- 5. CUSTOMERS & WISHLIST
-- ---------------------------------------------------------------------
create table public.customers (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,   -- null = guest / created by POS or bot
  full_name text,
  phone text,
  email text,
  default_address text,
  lat double precision,
  lng double precision,
  notes text,
  created_at timestamptz not null default now()
);
create unique index customers_shop_user_uq  on public.customers(shop_id, user_id) where user_id is not null;
create unique index customers_shop_phone_uq on public.customers(shop_id, phone)   where phone is not null;

create table public.wishlists (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (customer_id, product_id)
);

-- ---------------------------------------------------------------------
-- 6. SHIFTS, ORDERS, PAYMENTS
-- ---------------------------------------------------------------------
create table public.shifts (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  cashier_id uuid not null references auth.users(id),
  status text not null default 'open' check (status in ('open','closed')),
  opening_cash numeric(12,2) not null default 0,
  counted_cash numeric(12,2),
  expected_cash numeric(12,2),
  report jsonb,
  opened_at timestamptz not null default now(),
  closed_at timestamptz
);
create index on public.shifts(shop_id, opened_at desc);
create unique index one_open_shift_per_cashier on public.shifts(shop_id, cashier_id) where status = 'open';

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  order_number int not null,                  -- per-shop sequence, set by trigger
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text,
  customer_phone text,
  channel order_channel not null default 'web',
  status order_status not null default 'new',
  delivery_type delivery_type not null default 'pickup',
  address_text text,
  lat double precision,
  lng double precision,
  notes text,
  subtotal numeric(12,2) not null default 0,
  discount_total numeric(12,2) not null default 0,
  delivery_fee numeric(12,2) not null default 0,
  total numeric(12,2) not null default 0,
  payment_method payment_method,
  payment_status payment_status not null default 'unpaid',
  cashier_id uuid references auth.users(id),
  shift_id uuid references public.shifts(id),
  driver_id uuid references auth.users(id),
  expected_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, order_number)
);
create index on public.orders(shop_id, created_at desc);
create index on public.orders(shop_id, status);
create index on public.orders(shop_id, customer_phone);
create index on public.orders(customer_id);
create index on public.orders(driver_id);
create index on public.orders(shift_id);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  variant_id uuid references public.product_variants(id) on delete set null,
  name text not null,                         -- snapshot
  color text,
  size text,
  unit_price numeric(12,2) not null,
  quantity numeric(12,3) not null check (quantity > 0),
  discount numeric(12,2) not null default 0,
  line_total numeric(12,2) not null
);
create index on public.order_items(order_id);
create index on public.order_items(shop_id, product_id);

-- Cost snapshot at time of sale (owner-only) -> used for profit reports
create table public.order_item_costs (
  order_item_id uuid primary key references public.order_items(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  unit_cost numeric(12,2) not null default 0
);
create index on public.order_item_costs(shop_id);

create table public.order_status_history (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  status order_status not null,
  changed_by uuid,
  created_at timestamptz not null default now()
);
create index on public.order_status_history(order_id, created_at);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  method payment_method not null,
  amount numeric(12,2) not null,
  status payment_status not null default 'paid',
  reference text,                             -- transfer no. / Stripe PI / PayPal id
  proof_url text,                             -- bank transfer receipt
  created_at timestamptz not null default now()
);
create index on public.payments(shop_id, created_at desc);
create index on public.payments(order_id);

create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  variant_id uuid references public.product_variants(id) on delete set null,
  order_id uuid references public.orders(id) on delete set null,
  qty_change numeric(12,3) not null,
  reason text not null,                       -- sale | return | adjustment | purchase
  created_by uuid,
  created_at timestamptz not null default now()
);
create index on public.stock_movements(shop_id, product_id, created_at desc);

create table public.driver_locations (
  order_id uuid primary key references public.orders(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  driver_id uuid not null references auth.users(id),
  lat double precision not null,
  lng double precision not null,
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 7. REVIEWS
-- ---------------------------------------------------------------------
create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  customer_id uuid not null references public.customers(id) on delete cascade,
  rating int not null check (rating between 1 and 5),
  comment text,
  is_visible boolean not null default true,
  owner_reply text,
  replied_at timestamptz,
  created_at timestamptz not null default now(),
  unique (product_id, customer_id)
);
create index on public.reviews(product_id);

-- ---------------------------------------------------------------------
-- 8. UNIFIED INBOX, BROADCASTS, NOTIFICATIONS
-- ---------------------------------------------------------------------
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  channel msg_channel not null,
  external_id text not null,                  -- WhatsApp wa_id / Messenger PSID / web session
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text,
  status text not null default 'bot' check (status in ('bot','handoff','open','closed')),
  assigned_to uuid references auth.users(id),
  unread_count int not null default 0,
  last_message_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (shop_id, channel, external_id)
);
create index on public.conversations(shop_id, last_message_at desc);

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  direction text not null check (direction in ('in','out')),
  sender text not null check (sender in ('customer','bot','staff')),
  body text,
  media_url text,
  provider_message_id text,
  delivery_status text not null default 'sent' check (delivery_status in ('queued','sent','delivered','read','failed')),
  created_at timestamptz not null default now()
);
create index on public.messages(conversation_id, created_at);
create index on public.messages(provider_message_id);

create table public.broadcasts (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  title text not null,
  body text not null,
  media_url text,
  audience jsonb not null default '{"type":"all"}'::jsonb,   -- {"type":"all"} | {"type":"category","category_id":"..."}
  status text not null default 'draft' check (status in ('draft','scheduled','sending','done')),
  scheduled_at timestamptz,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table public.broadcast_recipients (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  broadcast_id uuid not null references public.broadcasts(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  phone text not null,
  status text not null default 'queued' check (status in ('queued','sent','delivered','read','failed')),
  provider_message_id text,
  sent_at timestamptz,
  read_at timestamptz
);
create index on public.broadcast_recipients(broadcast_id, status);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  user_id uuid references auth.users(id) on delete cascade,   -- null = all staff of the shop
  type text not null,                         -- new_order | handoff | low_stock | ...
  title text not null,
  body text,
  data jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index on public.notifications(shop_id, created_at desc);

create table public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  shop_id uuid references public.shops(id) on delete cascade,
  token text not null unique,
  platform text,
  created_at timestamptz not null default now()
);

-- =====================================================================
-- 9. HELPER FUNCTIONS (SECURITY DEFINER so RLS policies can call them)
-- =====================================================================
create or replace function public.reserved_slugs() returns text[]
language sql immutable as $$
  select array['www','app','admin','api','mail','support','dashboard','static','assets','cdn','blog',
               'help','status','docs','dev','staging','test','login','register','superadmin','mystorehub']
$$;

create or replace function public.is_super_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_super_admin from public.profiles where id = auth.uid()), false)
$$;

create or replace function public.has_shop_role(p_shop uuid, p_roles member_role[]) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or exists (
    select 1 from public.shop_members m
    where m.shop_id = p_shop and m.user_id = auth.uid() and m.is_active and m.role = any(p_roles)
  )
$$;

create or replace function public.is_shop_owner(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_shop_role(p_shop, array['owner']::member_role[])
$$;

create or replace function public.is_shop_staff(p_shop uuid) returns boolean   -- owner or cashier
language sql stable security definer set search_path = public as $$
  select public.has_shop_role(p_shop, array['owner','cashier']::member_role[])
$$;

create or replace function public.shop_is_live(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.shops where id = p_shop and status = 'active')
$$;

create or replace function public.is_my_customer(p_customer uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.customers where id = p_customer and user_id = auth.uid())
$$;

create or replace function public.is_my_order(p_order uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.orders o join public.customers c on c.id = o.customer_id
    where o.id = p_order and c.user_id = auth.uid()
  )
$$;

-- =====================================================================
-- 10. TRIGGERS
-- =====================================================================
create or replace function public.set_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

create trigger trg_shops_updated    before update on public.shops    for each row execute function public.set_updated_at();
create trigger trg_products_updated before update on public.products for each row execute function public.set_updated_at();
create trigger trg_orders_updated   before update on public.orders   for each row execute function public.set_updated_at();

-- profile on signup
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, phone)
  values (new.id, new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'phone')
  on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- users can't promote themselves
create or replace function public.protect_profile_columns() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_super_admin() then
    new.is_super_admin := old.is_super_admin;
  end if;
  return new;
end $$;
create trigger trg_protect_profile before update on public.profiles
  for each row execute function public.protect_profile_columns();

-- shop owners can't change status / plan / subscription / slug
create or replace function public.protect_shop_columns() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_super_admin() then
    new.status := old.status;
    new.plan_id := old.plan_id;
    new.billing_cycle := old.billing_cycle;
    new.current_period_end := old.current_period_end;
    new.owner_id := old.owner_id;
    new.slug := old.slug;
  end if;
  return new;
end $$;
create trigger trg_protect_shop before update on public.shops
  for each row execute function public.protect_shop_columns();

-- per-shop order number
create or replace function public.orders_set_number() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.shop_counters (shop_id, order_counter) values (new.shop_id, 1)
  on conflict (shop_id) do update set order_counter = public.shop_counters.order_counter + 1
  returning order_counter into new.order_number;
  return new;
end $$;
create trigger trg_orders_number before insert on public.orders
  for each row execute function public.orders_set_number();

-- stock helpers
create or replace function public.apply_item_stock(p_item uuid, p_sign int) returns void
language plpgsql security definer set search_path = public as $$
declare r public.order_items;
begin
  select * into r from public.order_items where id = p_item;
  if not found or r.product_id is null then return; end if;
  if r.variant_id is not null then
    update public.product_variants set stock_qty = stock_qty - p_sign * r.quantity where id = r.variant_id;
  end if;
  update public.products set stock_qty = stock_qty - p_sign * r.quantity
   where id = r.product_id and track_stock;
  insert into public.stock_movements (shop_id, product_id, variant_id, order_id, qty_change, reason, created_by)
  values (r.shop_id, r.product_id, r.variant_id, r.order_id, -p_sign * r.quantity,
          case when p_sign = 1 then 'sale' else 'return' end, auth.uid());
end $$;

create or replace function public.apply_order_stock(p_order uuid, p_sign int) returns void
language plpgsql security definer set search_path = public as $$
declare i uuid;
begin
  for i in select id from public.order_items where order_id = p_order loop
    perform public.apply_item_stock(i, p_sign);
  end loop;
end $$;

-- on item insert: snapshot cost; deduct stock unless the order is a held POS invoice
create or replace function public.order_items_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare st order_status;
begin
  insert into public.order_item_costs (order_item_id, shop_id, unit_cost)
  select new.id, new.shop_id, coalesce(pc.cost_price, 0)
  from (select 1) x left join public.product_costs pc on pc.product_id = new.product_id;

  select status into st from public.orders where id = new.order_id;
  if st not in ('held','cancelled','refunded') then
    perform public.apply_item_stock(new.id, 1);
  end if;
  return new;
end $$;
create trigger trg_order_items_after_insert after insert on public.order_items
  for each row execute function public.order_items_after_insert();

-- order lifecycle: history + stock transitions
create or replace function public.orders_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.order_status_history (shop_id, order_id, status, changed_by)
  values (new.shop_id, new.id, new.status, auth.uid());
  return new;
end $$;
create trigger trg_orders_after_insert after insert on public.orders
  for each row execute function public.orders_after_insert();

create or replace function public.orders_after_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    insert into public.order_status_history (shop_id, order_id, status, changed_by)
    values (new.shop_id, new.id, new.status, auth.uid());

    if old.status = 'held' and new.status not in ('held','cancelled','refunded') then
      perform public.apply_order_stock(new.id, 1);
    elsif old.status not in ('held','cancelled','refunded') and new.status in ('cancelled','refunded') then
      perform public.apply_order_stock(new.id, -1);
    end if;
  end if;
  return new;
end $$;
create trigger trg_orders_after_update after update on public.orders
  for each row execute function public.orders_after_update();

-- product rating aggregate
create or replace function public.reviews_recalc() returns trigger
language plpgsql security definer set search_path = public as $$
declare pid uuid := coalesce(new.product_id, old.product_id);
begin
  update public.products p set
    rating_avg   = coalesce((select round(avg(rating)::numeric, 2) from public.reviews where product_id = pid and is_visible), 0),
    rating_count = (select count(*) from public.reviews where product_id = pid and is_visible)
  where p.id = pid;
  return null;
end $$;
create trigger trg_reviews_recalc after insert or update or delete on public.reviews
  for each row execute function public.reviews_recalc();

-- plan limit: max products
create or replace function public.enforce_product_limit() returns trigger
language plpgsql security definer set search_path = public as $$
declare lim int; cnt int;
begin
  select p.max_products into lim from public.shops s join public.plans p on p.id = s.plan_id where s.id = new.shop_id;
  if lim is not null then
    select count(*) into cnt from public.products where shop_id = new.shop_id;
    if cnt >= lim then raise exception 'plan_limit_products'; end if;
  end if;
  return new;
end $$;
create trigger trg_product_limit before insert on public.products
  for each row execute function public.enforce_product_limit();

-- =====================================================================
-- 11. PUBLIC VIEW + RPCs
-- =====================================================================
-- Safe subset of shops for storefronts (runs with owner rights on purpose; exposes no secrets).
create or replace view public.shops_public as
  select id, slug, custom_domain, name, status, theme, logo_url, banner_url, primary_color, secondary_color,
         font, whatsapp_number, address, google_maps_url, lat, lng, working_hours, currency, default_lang
  from public.shops;
grant select on public.shops_public to anon, authenticated;

create or replace function public.get_shop_public(p_key text) returns setof public.shops_public
language sql stable security definer set search_path = public as $$
  select * from public.shops_public where slug = lower(p_key) or custom_domain = lower(p_key) limit 1
$$;

create or replace function public.is_slug_available(p_slug text) returns boolean
language sql stable security definer set search_path = public as $$
  select lower(p_slug) ~ '^[a-z0-9][a-z0-9-]{1,28}[a-z0-9]$'
     and not (lower(p_slug) = any(public.reserved_slugs()))
     and not exists (select 1 from public.shops where slug = lower(p_slug))
$$;

-- Register a new shop (called by the signed-in user). Status = pending until super admin approves.
create or replace function public.create_shop(
  p_name text, p_slug text,
  p_whatsapp text default null,
  p_theme text default 'classic',
  p_primary_color text default '#0F766E',
  p_currency text default 'SDG',
  p_lang text default 'ar'
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_slug text := lower(trim(p_slug));
  v_plan uuid;
  v_shop uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'invalid_name'; end if;
  if not public.is_slug_available(v_slug) then
    if v_slug = any(public.reserved_slugs()) then raise exception 'reserved_slug'; end if;
    if exists (select 1 from public.shops where slug = v_slug) then raise exception 'slug_taken'; end if;
    raise exception 'invalid_slug';
  end if;
  if (select count(*) from public.shops where owner_id = v_uid) >= 3 then raise exception 'shop_limit'; end if;

  select id into v_plan from public.plans where code = 'trial' and is_active limit 1;

  insert into public.shops (slug, name, owner_id, plan_id, theme, primary_color, whatsapp_number, currency, default_lang)
  values (v_slug, trim(p_name), v_uid, v_plan, coalesce(p_theme,'classic'),
          coalesce(p_primary_color,'#0F766E'), p_whatsapp, coalesce(p_currency,'SDG'), coalesce(p_lang,'ar'))
  returning id into v_shop;

  insert into public.shop_members (shop_id, user_id, role, display_name)
  select v_shop, v_uid, 'owner', full_name from public.profiles where id = v_uid;

  insert into public.shop_secrets (shop_id) values (v_shop);
  insert into public.shop_counters (shop_id) values (v_shop);

  insert into public.payment_methods (shop_id, method, is_enabled, sort_order) values
    (v_shop,'cash',true,0), (v_shop,'cod',true,1), (v_shop,'bank_transfer',false,2),
    (v_shop,'bankak',false,3), (v_shop,'pos_card',false,4), (v_shop,'stripe',false,5), (v_shop,'paypal',false,6);

  return v_shop;
end $$;
revoke execute on function public.create_shop(text,text,text,text,text,text,text) from public, anon;
grant  execute on function public.create_shop(text,text,text,text,text,text,text) to authenticated;

-- Super admin actions
create or replace function public.approve_shop(p_shop uuid) returns void
language plpgsql security definer set search_path = public as $$
declare days int;
begin
  if not public.is_super_admin() then raise exception 'forbidden'; end if;
  select coalesce(p.trial_days, 14) into days from public.shops s left join public.plans p on p.id = s.plan_id where s.id = p_shop;
  update public.shops set status = 'active', current_period_end = now() + make_interval(days => days) where id = p_shop;
end $$;

create or replace function public.set_shop_status(p_shop uuid, p_status shop_status) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_super_admin() then raise exception 'forbidden'; end if;
  update public.shops set status = p_status where id = p_shop;
end $$;

-- Record a subscription payment and extend the period (reactivates an expired shop)
create or replace function public.renew_shop(
  p_shop uuid, p_plan uuid, p_cycle billing_cycle, p_amount numeric, p_method text default null, p_reference text default null
) returns void
language plpgsql security definer set search_path = public as $$
declare v_start timestamptz; v_end timestamptz;
begin
  if not public.is_super_admin() then raise exception 'forbidden'; end if;
  select greatest(now(), coalesce(current_period_end, now())) into v_start from public.shops where id = p_shop;
  v_end := v_start + case when p_cycle = 'yearly' then interval '1 year' else interval '1 month' end;
  insert into public.subscription_invoices (shop_id, plan_id, cycle, amount, method, reference, period_start, period_end)
  values (p_shop, p_plan, p_cycle, p_amount, p_method, p_reference, v_start, v_end);
  update public.shops set plan_id = p_plan, billing_cycle = p_cycle, current_period_end = v_end, status = 'active' where id = p_shop;
end $$;

-- Auto-expire (schedule with pg_cron, see bottom)
create or replace function public.expire_overdue_shops() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.shops set status = 'expired' where status = 'active' and current_period_end < now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.expire_overdue_shops() from public, anon, authenticated;

-- Public order tracking: order number + phone, no login
create or replace function public.track_order(p_shop uuid, p_order_number int, p_phone text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders
   where shop_id = p_shop and order_number = p_order_number and status <> 'held'
     and right(regexp_replace(coalesce(customer_phone,''), '\D', '', 'g'), 9)
       = right(regexp_replace(coalesce(p_phone,''), '\D', '', 'g'), 9)
     and length(regexp_replace(coalesce(p_phone,''), '\D', '', 'g')) >= 7;
  if not found then return null; end if;
  return jsonb_build_object(
    'order_number', o.order_number, 'status', o.status, 'payment_status', o.payment_status,
    'total', o.total, 'delivery_type', o.delivery_type, 'expected_at', o.expected_at, 'created_at', o.created_at,
    'history', coalesce((select jsonb_agg(jsonb_build_object('status', h.status, 'at', h.created_at) order by h.created_at)
                         from public.order_status_history h where h.order_id = o.id), '[]'::jsonb),
    'driver', (select jsonb_build_object('name', m.display_name, 'phone', m.phone)
               from public.shop_members m where m.user_id = o.driver_id and m.shop_id = o.shop_id),
    'location', (select jsonb_build_object('lat', d.lat, 'lng', d.lng, 'at', d.updated_at)
                 from public.driver_locations d where d.order_id = o.id)
  );
end $$;
grant execute on function public.track_order(uuid,int,text) to anon, authenticated;

-- Driver: only these two transitions, only on own orders
create or replace function public.driver_set_status(p_order uuid, p_status order_status) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_status not in ('out_for_delivery','delivered') then raise exception 'invalid_status'; end if;
  update public.orders set status = p_status
   where id = p_order and driver_id = auth.uid()
     and public.has_shop_role(shop_id, array['driver']::member_role[]);
  if not found then raise exception 'forbidden'; end if;
end $$;

-- Cashier: close shift and get the end-of-day report (no profit data)
create or replace function public.close_shift(p_shift uuid, p_counted numeric default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.shifts; rep jsonb; by_method jsonb; cash numeric;
begin
  select * into s from public.shifts where id = p_shift for update;
  if not found then raise exception 'shift_not_found'; end if;
  if not (public.is_shop_owner(s.shop_id)
          or (s.cashier_id = auth.uid() and public.is_shop_staff(s.shop_id))) then
    raise exception 'forbidden';
  end if;
  if s.status = 'closed' then raise exception 'already_closed'; end if;

  select jsonb_build_object('invoices_count', count(*), 'total_sales', coalesce(sum(total), 0))
    into rep from public.orders
   where shift_id = p_shift and status not in ('held','cancelled','refunded');

  select coalesce(jsonb_object_agg(method::text, amt), '{}'::jsonb) into by_method
  from (select p.method, sum(p.amount) amt
          from public.payments p join public.orders o on o.id = p.order_id
         where o.shift_id = p_shift and o.status not in ('held','cancelled','refunded') and p.status = 'paid'
         group by p.method) x;

  cash := coalesce((by_method->>'cash')::numeric, 0);
  rep := rep || jsonb_build_object('by_method', by_method, 'cash_sales', cash,
                                   'transfers', coalesce((by_method->>'bank_transfer')::numeric,0) + coalesce((by_method->>'bankak')::numeric,0));

  update public.shifts set status = 'closed', closed_at = now(), counted_cash = p_counted,
         expected_cash = s.opening_cash + cash, report = rep where id = p_shift;
  return rep || jsonb_build_object('opening_cash', s.opening_cash, 'expected_cash', s.opening_cash + cash, 'counted_cash', p_counted);
end $$;

-- =====================================================================
-- 12. ROW LEVEL SECURITY
-- =====================================================================
alter table public.plans                enable row level security;
alter table public.profiles             enable row level security;
alter table public.shops                enable row level security;
alter table public.shop_counters        enable row level security;
alter table public.shop_members         enable row level security;
alter table public.shop_secrets         enable row level security;
alter table public.payment_methods      enable row level security;
alter table public.subscription_invoices enable row level security;
alter table public.categories           enable row level security;
alter table public.products             enable row level security;
alter table public.product_costs        enable row level security;
alter table public.product_images       enable row level security;
alter table public.product_variants     enable row level security;
alter table public.customers            enable row level security;
alter table public.wishlists            enable row level security;
alter table public.shifts               enable row level security;
alter table public.orders               enable row level security;
alter table public.order_items          enable row level security;
alter table public.order_item_costs     enable row level security;
alter table public.order_status_history enable row level security;
alter table public.payments             enable row level security;
alter table public.stock_movements      enable row level security;
alter table public.driver_locations     enable row level security;
alter table public.reviews              enable row level security;
alter table public.conversations        enable row level security;
alter table public.messages             enable row level security;
alter table public.broadcasts           enable row level security;
alter table public.broadcast_recipients enable row level security;
alter table public.notifications        enable row level security;
alter table public.push_tokens          enable row level security;

-- plans: everyone reads, super admin writes
create policy plans_read  on public.plans for select using (true);
create policy plans_admin on public.plans for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());

-- profiles
create policy profiles_read   on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_super_admin());
create policy profiles_update on public.profiles for update to authenticated
  using (id = auth.uid() or public.is_super_admin()) with check (id = auth.uid() or public.is_super_admin());

-- shops: owner (full settings) or super admin. Storefronts/cashiers use shops_public.
create policy shops_read   on public.shops for select to authenticated
  using (public.is_shop_owner(id));
create policy shops_update on public.shops for update to authenticated
  using (public.is_shop_owner(id)) with check (public.is_shop_owner(id));
create policy shops_delete on public.shops for delete to authenticated
  using (public.is_super_admin());

-- shop_members
create policy members_read  on public.shop_members for select to authenticated
  using (user_id = auth.uid() or public.is_shop_owner(shop_id));
create policy members_write on public.shop_members for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));

-- owner-only tables
create policy secrets_owner on public.shop_secrets for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));
create policy costs_owner on public.product_costs for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));
create policy item_costs_owner on public.order_item_costs for select to authenticated
  using (public.is_shop_owner(shop_id));
create policy sub_invoices_read  on public.subscription_invoices for select to authenticated
  using (public.is_shop_owner(shop_id));
create policy sub_invoices_admin on public.subscription_invoices for all to authenticated
  using (public.is_super_admin()) with check (public.is_super_admin());
create policy broadcasts_owner on public.broadcasts for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));
create policy broadcast_rcpt_owner on public.broadcast_recipients for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));

-- payment methods: public sees enabled ones of live shops; owner manages
create policy paymeth_read on public.payment_methods for select
  using ((is_enabled and public.shop_is_live(shop_id)) or public.is_shop_staff(shop_id));
create policy paymeth_owner on public.payment_methods for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));

-- catalog: public reads (live shops only), owner writes
create policy categories_read on public.categories for select
  using ((is_active and public.shop_is_live(shop_id)) or public.is_shop_staff(shop_id));
create policy products_read on public.products for select
  using ((is_active and public.shop_is_live(shop_id)) or public.is_shop_staff(shop_id));
create policy categories_owner on public.categories for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));
create policy products_owner on public.products for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));

create policy images_read on public.product_images for select
  using (public.shop_is_live(shop_id) or public.is_shop_staff(shop_id));
create policy images_owner on public.product_images for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));
create policy variants_read on public.product_variants for select
  using (public.shop_is_live(shop_id) or public.is_shop_staff(shop_id));
create policy variants_owner on public.product_variants for all to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));

-- customers
create policy customers_read on public.customers for select to authenticated
  using (user_id = auth.uid() or public.is_shop_staff(shop_id));
create policy customers_insert on public.customers for insert to authenticated
  with check (public.is_shop_staff(shop_id) or (user_id = auth.uid() and public.shop_is_live(shop_id)));
create policy customers_update on public.customers for update to authenticated
  using (user_id = auth.uid() or public.is_shop_staff(shop_id))
  with check (user_id = auth.uid() or public.is_shop_staff(shop_id));
create policy customers_delete on public.customers for delete to authenticated
  using (public.is_shop_owner(shop_id));

create policy wishlists_own on public.wishlists for all to authenticated
  using (public.is_my_customer(customer_id)) with check (public.is_my_customer(customer_id) and public.shop_is_live(shop_id));
create policy wishlists_staff_read on public.wishlists for select to authenticated
  using (public.is_shop_owner(shop_id));

-- orders: staff (owner+cashier) full access except delete; customers read own; drivers read assigned.
-- NOTE: storefront checkout must go through a server route (service role) that re-prices items.
create policy orders_read on public.orders for select to authenticated
  using (public.is_shop_staff(shop_id)
         or (customer_id is not null and public.is_my_customer(customer_id))
         or (driver_id = auth.uid() and public.has_shop_role(shop_id, array['driver']::member_role[])));
create policy orders_insert on public.orders for insert to authenticated
  with check (public.is_shop_staff(shop_id));
create policy orders_update on public.orders for update to authenticated
  using (public.is_shop_staff(shop_id)) with check (public.is_shop_staff(shop_id));
create policy orders_delete on public.orders for delete to authenticated
  using (public.is_shop_owner(shop_id));

create policy items_staff on public.order_items for all to authenticated
  using (public.is_shop_staff(shop_id)) with check (public.is_shop_staff(shop_id));
create policy items_customer_read on public.order_items for select to authenticated
  using (public.is_my_order(order_id));
create policy items_driver_read on public.order_items for select to authenticated
  using (exists (select 1 from public.orders o where o.id = order_id and o.driver_id = auth.uid()));

create policy history_read on public.order_status_history for select to authenticated
  using (public.is_shop_staff(shop_id) or public.is_my_order(order_id));

create policy payments_read on public.payments for select to authenticated
  using (public.is_shop_staff(shop_id) or public.is_my_order(order_id));
create policy payments_insert on public.payments for insert to authenticated
  with check (public.is_shop_staff(shop_id));
create policy payments_update on public.payments for update to authenticated
  using (public.is_shop_staff(shop_id)) with check (public.is_shop_staff(shop_id));
create policy payments_delete on public.payments for delete to authenticated
  using (public.is_shop_owner(shop_id));

create policy stock_read on public.stock_movements for select to authenticated
  using (public.is_shop_staff(shop_id));
create policy stock_owner_insert on public.stock_movements for insert to authenticated
  with check (public.is_shop_owner(shop_id));

-- shifts: owner sees all, cashier sees/creates own
create policy shifts_read on public.shifts for select to authenticated
  using (public.is_shop_owner(shop_id) or (cashier_id = auth.uid() and public.is_shop_staff(shop_id)));
create policy shifts_insert on public.shifts for insert to authenticated
  with check (cashier_id = auth.uid() and public.is_shop_staff(shop_id));
create policy shifts_update_owner on public.shifts for update to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));

-- driver live location
create policy dloc_driver on public.driver_locations for all to authenticated
  using (driver_id = auth.uid() and public.has_shop_role(shop_id, array['driver']::member_role[]))
  with check (driver_id = auth.uid() and public.has_shop_role(shop_id, array['driver']::member_role[]));
create policy dloc_staff on public.driver_locations for select to authenticated
  using (public.is_shop_staff(shop_id));

-- reviews
create policy reviews_read on public.reviews for select
  using ((is_visible and public.shop_is_live(shop_id)) or public.is_shop_staff(shop_id));
create policy reviews_insert on public.reviews for insert to authenticated
  with check (public.is_my_customer(customer_id) and public.shop_is_live(shop_id));
create policy reviews_owner_update on public.reviews for update to authenticated
  using (public.is_shop_owner(shop_id)) with check (public.is_shop_owner(shop_id));
create policy reviews_owner_delete on public.reviews for delete to authenticated
  using (public.is_shop_owner(shop_id));

-- unified inbox (bot webhooks write with the service role)
create policy conv_staff on public.conversations for all to authenticated
  using (public.is_shop_staff(shop_id)) with check (public.is_shop_staff(shop_id));
create policy msgs_staff on public.messages for all to authenticated
  using (public.is_shop_staff(shop_id)) with check (public.is_shop_staff(shop_id));

-- notifications & push tokens
create policy notif_read on public.notifications for select to authenticated
  using (user_id = auth.uid() or (user_id is null and public.is_shop_staff(shop_id)));
create policy notif_update on public.notifications for update to authenticated
  using (user_id = auth.uid() or (user_id is null and public.is_shop_staff(shop_id)))
  with check (user_id = auth.uid() or (user_id is null and public.is_shop_staff(shop_id)));
create policy push_own on public.push_tokens for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- =====================================================================
-- 13. STORAGE (logos, banners, product images, .glb models)
-- Path convention: <shop_id>/<anything>
-- =====================================================================
insert into storage.buckets (id, name, public) values
  ('shop-assets','shop-assets', true),
  ('product-models','product-models', true)
on conflict (id) do nothing;

create policy "assets_public_read" on storage.objects for select
  using (bucket_id in ('shop-assets','product-models'));
create policy "assets_owner_insert" on storage.objects for insert to authenticated
  with check (bucket_id in ('shop-assets','product-models')
              and public.is_shop_owner(((storage.foldername(name))[1])::uuid));
create policy "assets_owner_update" on storage.objects for update to authenticated
  using (bucket_id in ('shop-assets','product-models')
         and public.is_shop_owner(((storage.foldername(name))[1])::uuid));
create policy "assets_owner_delete" on storage.objects for delete to authenticated
  using (bucket_id in ('shop-assets','product-models')
         and public.is_shop_owner(((storage.foldername(name))[1])::uuid));

-- =====================================================================
-- 14. REALTIME (new-order sound alerts, inbox, live tracking)
-- =====================================================================
alter publication supabase_realtime add table public.orders, public.messages,
  public.conversations, public.notifications, public.driver_locations;

-- =====================================================================
-- 15. AFTER FIRST SIGN-UP: make yourself Super Admin (run manually, replace email)
-- update public.profiles set is_super_admin = true
--  where id = (select id from auth.users where email = 'you@example.com');
--
-- Optional daily expiry job (enable pg_cron extension first):
-- select cron.schedule('expire-shops', '5 0 * * *', $$select public.expire_overdue_shops()$$);
-- =====================================================================
