create extension if not exists pgcrypto;

create table public.roles (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  description text not null default ''
);

create table public.permissions (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  description text not null default ''
);

create table public.role_permissions (
  role_id uuid not null references public.roles(id) on delete cascade,
  permission_id uuid not null references public.permissions(id) on delete cascade,
  primary key (role_id, permission_id)
);

create table public.stores (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  address text not null default '',
  phone text not null default '',
  default_currency char(3) not null default 'MMK',
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.users (
  id uuid primary key references auth.users(id) on delete cascade,
  role_id uuid references public.roles(id),
  store_id uuid references public.stores(id),
  full_name text not null default '',
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  name text not null,
  parent_id uuid references public.categories(id),
  active boolean not null default true,
  unique (store_id, name)
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  category_id uuid references public.categories(id),
  sku text not null,
  barcode text,
  name text not null,
  description text not null default '',
  image_url text,
  cost_price numeric(14,2) not null default 0 check (cost_price >= 0),
  retail_price numeric(14,2) not null check (retail_price >= 0),
  wholesale_price numeric(14,2) not null check (wholesale_price >= 0),
  wholesale_min_qty numeric(14,3) not null default 1 check (wholesale_min_qty > 0),
  taxable boolean not null default true,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (store_id, sku),
  unique (store_id, barcode)
);

create index products_store_name_idx on public.products(store_id, name);

create table public.inventory (
  store_id uuid not null references public.stores(id),
  product_id uuid not null references public.products(id),
  quantity numeric(14,3) not null default 0 check (quantity >= 0),
  reorder_level numeric(14,3) not null default 0 check (reorder_level >= 0),
  updated_at timestamptz not null default now(),
  primary key (store_id, product_id)
);

create index inventory_low_stock_idx on public.inventory(store_id, quantity, reorder_level);

create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  product_id uuid not null references public.products(id),
  user_id uuid not null references public.users(id),
  movement_type text not null check (movement_type in ('opening','purchase','sale','refund','adjustment','transfer_in','transfer_out')),
  quantity_delta numeric(14,3) not null check (quantity_delta <> 0),
  batch_number text,
  expires_on date,
  reference_type text,
  reference_id uuid,
  note text not null default '',
  created_at timestamptz not null default now()
);

create index stock_movements_store_created_idx on public.stock_movements(store_id, created_at desc);
create index stock_movements_product_idx on public.stock_movements(product_id, created_at desc);

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  name text not null,
  phone text not null default '',
  email text not null default '',
  address text not null default '',
  balance numeric(14,2) not null default 0 check (balance >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (store_id, name)
);

create table public.purchase_orders (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  supplier_id uuid not null references public.suppliers(id),
  created_by uuid not null references public.users(id),
  order_number text not null,
  status text not null default 'draft' check (status in ('draft','ordered','partially_received','received','cancelled')),
  total numeric(14,2) not null default 0 check (total >= 0),
  created_at timestamptz not null default now(),
  unique (store_id, order_number)
);

create table public.purchase_order_items (
  id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders(id) on delete cascade,
  product_id uuid not null references public.products(id),
  quantity_ordered numeric(14,3) not null check (quantity_ordered > 0),
  quantity_received numeric(14,3) not null default 0 check (quantity_received >= 0 and quantity_received <= quantity_ordered),
  unit_cost numeric(14,2) not null check (unit_cost >= 0)
);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  name text not null,
  phone text not null default '',
  email text not null default '',
  tier text not null default 'retail' check (tier in ('retail','wholesale','vip')),
  credit_limit numeric(14,2) not null default 0 check (credit_limit >= 0),
  balance numeric(14,2) not null default 0 check (balance >= 0),
  loyalty_points bigint not null default 0 check (loyalty_points >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create unique index customers_store_phone_idx on public.customers(store_id, phone) where phone <> '';
create table public.sales (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  user_id uuid not null references public.users(id),
  customer_id uuid references public.customers(id),
  transaction_no text not null,
  idempotency_key uuid not null,
  sale_type text not null check (sale_type in ('retail','wholesale')),
  currency_code char(3) not null default 'MMK',
  subtotal numeric(14,2) not null check (subtotal >= 0),
  discount_amount numeric(14,2) not null default 0 check (discount_amount >= 0),
  change_amount numeric(14,2) not null default 0 check (change_amount >= 0),
  tax_rate numeric(5,4) not null default 0 check (tax_rate in (0,0.05)),
  tax_amount numeric(14,2) not null default 0 check (tax_amount >= 0),
  total numeric(14,2) not null check (total >= 0),
  status text not null default 'completed' check (status in ('completed','partially_refunded','refunded')),
  created_at timestamptz not null default now(),
  unique (store_id, transaction_no),
  unique (store_id, idempotency_key)
);

create index sales_store_created_idx on public.sales(store_id, created_at desc);
create index sales_customer_idx on public.sales(customer_id, created_at desc);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete restrict,
  product_id uuid not null references public.products(id),
  product_name text not null,
  sku text not null,
  quantity numeric(14,3) not null check (quantity > 0),
  unit_price numeric(14,2) not null check (unit_price >= 0),
  unit_cost numeric(14,2) not null check (unit_cost >= 0),
  line_subtotal numeric(14,2) not null check (line_subtotal >= 0),
  taxable boolean not null
);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete restrict,
  method text not null check (method in ('cash','card','mobile_money','credit')),
  amount numeric(14,2) not null check (amount > 0),
  currency_code char(3) not null default 'MMK',
  reference text,
  created_at timestamptz not null default now()
);

create table public.refunds (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  sale_id uuid not null references public.sales(id),
  user_id uuid not null references public.users(id),
  refund_number text not null,
  subtotal numeric(14,2) not null check (subtotal >= 0),
  discount_amount numeric(14,2) not null default 0 check (discount_amount >= 0),
  tax_amount numeric(14,2) not null default 0 check (tax_amount >= 0),
  amount numeric(14,2) not null check (amount > 0),
  payment_method text not null default 'cash' check (payment_method in ('cash','card','mobile_money','credit')),
  reason text not null,
  created_at timestamptz not null default now(),
  unique (store_id, refund_number)
);

create table public.refund_items (
  id uuid primary key default gen_random_uuid(),
  refund_id uuid not null references public.refunds(id) on delete cascade,
  sale_item_id uuid not null references public.sale_items(id),
  quantity numeric(14,3) not null check (quantity > 0),
  discount_amount numeric(14,2) not null default 0 check (discount_amount >= 0),
  tax_amount numeric(14,2) not null default 0 check (tax_amount >= 0),
  amount numeric(14,2) not null check (amount >= 0)
);

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  user_id uuid not null references public.users(id),
  category text not null,
  description text not null,
  amount numeric(14,2) not null check (amount > 0),
  currency_code char(3) not null default 'MMK',
  created_at timestamptz not null default now()
);

create table public.cash_sessions (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  user_id uuid not null references public.users(id),
  opening_amount numeric(14,2) not null check (opening_amount >= 0),
  closing_amount numeric(14,2),
  expected_amount numeric(14,2),
  difference numeric(14,2),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  check ((closed_at is null and closing_amount is null) or (closed_at is not null and closing_amount >= 0))
);

create unique index cash_sessions_one_open_per_user_idx
  on public.cash_sessions(user_id) where closed_at is null;

create table public.audit_logs (
  id bigint generated always as identity primary key,
  store_id uuid references public.stores(id),
  user_id uuid references public.users(id),
  action text not null,
  table_name text not null,
  record_id text,
  before_data jsonb,
  after_data jsonb,
  created_at timestamptz not null default now()
);

create index audit_logs_store_created_idx on public.audit_logs(store_id, created_at desc);

create table public.loyalty_transactions (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  customer_id uuid not null references public.customers(id),
  sale_id uuid references public.sales(id),
  user_id uuid references public.users(id),
  points_delta bigint not null check (points_delta <> 0),
  note text not null default '',
  created_at timestamptz not null default now()
);

create table public.tax_settings (
  store_id uuid primary key references public.stores(id),
  tax_rate numeric(5,4) not null default 0.05 check (tax_rate in (0,0.05)),
  currency_code char(3) not null default 'MMK',
  updated_at timestamptz not null default now()
);

create table public.currencies (
  store_id uuid not null references public.stores(id),
  code char(3) not null,
  name text not null,
  exchange_rate numeric(14,6) not null default 1 check (exchange_rate > 0),
  enabled boolean not null default true,
  primary key (store_id, code)
);

create table public.stock_transfers (
  id uuid primary key default gen_random_uuid(),
  from_store_id uuid not null references public.stores(id),
  to_store_id uuid not null references public.stores(id),
  created_by uuid not null references public.users(id),
  status text not null default 'pending' check (status in ('pending','in_transit','received','cancelled')),
  created_at timestamptz not null default now(),
  check (from_store_id <> to_store_id)
);

create table public.stock_transfer_items (
  id uuid primary key default gen_random_uuid(),
  transfer_id uuid not null references public.stock_transfers(id) on delete cascade,
  product_id uuid not null references public.products(id),
  quantity numeric(14,3) not null check (quantity > 0)
);

create table public.supplier_payments (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id),
  supplier_id uuid not null references public.suppliers(id),
  purchase_order_id uuid references public.purchase_orders(id),
  user_id uuid not null references public.users(id),
  amount numeric(14,2) not null check (amount > 0),
  method text not null check (method in ('cash','card','mobile_money','bank_transfer')),
  reference text,
  created_at timestamptz not null default now()
);

create or replace function public.current_store_id()
returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $$
  select store_id from public.users where id = auth.uid() and active
$$;

create or replace function public.has_permission(permission_code text)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.users u
    join public.role_permissions rp on rp.role_id = u.role_id
    join public.permissions p on p.id = rp.permission_id
    where u.id = auth.uid() and u.active and p.code = permission_code
  )
$$;

create or replace function public.audit_row_change()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  old_row jsonb;
  new_row jsonb;
  row_data jsonb;
  row_store_id uuid;
begin
  if tg_op <> 'INSERT' then old_row := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then new_row := to_jsonb(new); end if;
  row_data := coalesce(new_row, old_row);
  row_store_id := coalesce(
    nullif(row_data->>'store_id','')::uuid,
    nullif(row_data->>'from_store_id','')::uuid,
    nullif(row_data->>'to_store_id','')::uuid
  );
  if row_store_id is null and tg_table_name in ('payments','sale_items') then
    select s.store_id into row_store_id from public.sales s where s.id = (row_data->>'sale_id')::uuid;
  elsif row_store_id is null and tg_table_name = 'refund_items' then
    select r.store_id into row_store_id from public.refunds r where r.id = (row_data->>'refund_id')::uuid;
  elsif row_store_id is null and tg_table_name = 'purchase_order_items' then
    select po.store_id into row_store_id from public.purchase_orders po where po.id = (row_data->>'purchase_order_id')::uuid;
  end if;
  insert into public.audit_logs (store_id, user_id, action, table_name, record_id, before_data, after_data)
  values (
    row_store_id,
    auth.uid(),
    tg_op,
    tg_table_name,
    coalesce(row_data->>'id', row_data->>'product_id', row_data->>'customer_id',
      row_data->>'sale_item_id', row_data->>'sale_id', row_data->>'refund_id',
      row_data->>'purchase_order_id'),
    old_row,
    new_row
  );
  return coalesce(new, old);
end
$$;

create trigger audit_products after insert or update or delete on public.products
  for each row execute function public.audit_row_change();
create trigger audit_inventory after insert or update or delete on public.inventory
  for each row execute function public.audit_row_change();
create trigger audit_expenses after insert or update or delete on public.expenses
  for each row execute function public.audit_row_change();
create trigger audit_sales after insert or update or delete on public.sales
  for each row execute function public.audit_row_change();
create trigger audit_refunds after insert or update or delete on public.refunds
  for each row execute function public.audit_row_change();
create trigger audit_cash_sessions after insert or update or delete on public.cash_sessions
  for each row execute function public.audit_row_change();
create trigger audit_purchases after insert or update or delete on public.purchase_orders
  for each row execute function public.audit_row_change();
create trigger audit_customers after insert or update or delete on public.customers
  for each row execute function public.audit_row_change();
create trigger audit_payments after insert or update or delete on public.payments
  for each row execute function public.audit_row_change();
create trigger audit_sale_items after insert or update or delete on public.sale_items
  for each row execute function public.audit_row_change();
create trigger audit_refund_items after insert or update or delete on public.refund_items
  for each row execute function public.audit_row_change();
create trigger audit_supplier_payments after insert or update or delete on public.supplier_payments
  for each row execute function public.audit_row_change();
create trigger audit_users after insert or update or delete on public.users
  for each row execute function public.audit_row_change();
create trigger audit_suppliers after insert or update or delete on public.suppliers
  for each row execute function public.audit_row_change();
create trigger audit_tax_settings after insert or update or delete on public.tax_settings
  for each row execute function public.audit_row_change();
create trigger audit_transfers after insert or update or delete on public.stock_transfers
  for each row execute function public.audit_row_change();
create trigger audit_loyalty after insert or update or delete on public.loyalty_transactions
  for each row execute function public.audit_row_change();

create or replace function public.create_sale(
  p_idempotency_key uuid,
  p_sale_type text,
  p_items jsonb,
  p_payments jsonb,
  p_customer_id uuid default null,
  p_discount_amount numeric default 0,
  p_cash_received numeric default 0
)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_user uuid := auth.uid();
  v_sale_id uuid;
  v_transaction_no text;
  v_currency char(3);
  v_tax_rate numeric(5,4);
  v_subtotal numeric(14,2) := 0;
  v_taxable_subtotal numeric(14,2) := 0;
  v_credit_limit numeric(14,2) := 0;
  v_customer_balance numeric(14,2) := 0;
  v_tax numeric(14,2) := 0;
  v_total numeric(14,2);
  v_paid numeric(14,2) := 0;
  v_cash_paid numeric(14,2) := 0;
  v_credit numeric(14,2) := 0;
  v_outstanding numeric(14,2) := 0;
  v_change numeric(14,2) := 0;
  v_discount numeric(14,2) := coalesce(p_discount_amount, 0);
  v_line jsonb;
  v_payment jsonb;
  v_product public.products%rowtype;
  v_qty numeric(14,3);
  v_unit_price numeric(14,2);
  v_line_total numeric(14,2);
  v_payment_method text;
  v_payment_amount numeric(14,2);
  v_existing public.sales%rowtype;
begin
  if v_store is null or not public.has_permission('sales.create') then
    raise exception 'Not authorized to create sales';
  end if;
  if p_idempotency_key is null or jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'A unique transaction key and at least one item are required';
  end if;
  if p_sale_type not in ('retail','wholesale') then raise exception 'Invalid sale type'; end if;
  if v_discount < 0 or (v_discount > 0 and not public.has_permission('sales.discount')) then
    raise exception 'Discount is not permitted';
  end if;
  if p_customer_id is not null and not exists (
    select 1 from public.customers c where c.id = p_customer_id and c.store_id = v_store and c.active
  ) then raise exception 'Customer is not available in this store'; end if;
  if p_sale_type = 'wholesale' and not exists (
    select 1 from public.customers c
    where c.id = p_customer_id and c.store_id = v_store and c.active and c.tier in ('wholesale','vip')
  ) then raise exception 'Wholesale sales require a wholesale or VIP customer'; end if;

  select * into v_existing from public.sales
    where store_id = v_store and idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object('sale_id', v_existing.id, 'transaction_no', v_existing.transaction_no,
      'subtotal', v_existing.subtotal, 'tax', v_existing.tax_amount, 'total', v_existing.total,
      'change', v_existing.change_amount, 'duplicate', true);
  end if;

  select coalesce(ts.tax_rate, 0.05), coalesce(ts.currency_code, s.default_currency)
    into v_tax_rate, v_currency
    from public.stores s left join public.tax_settings ts on ts.store_id = s.id
    where s.id = v_store and s.active;
  if v_currency is null then raise exception 'Store configuration is unavailable'; end if;

  for v_line in select value from jsonb_array_elements(p_items) loop
    if not (v_line ? 'product_id') or not (v_line ? 'quantity') then raise exception 'Invalid sale item'; end if;
    v_qty := (v_line->>'quantity')::numeric;
    if v_qty is null or v_qty <= 0 then raise exception 'Quantity must be greater than zero'; end if;
    select p.* into v_product
      from public.products p
      where p.id = (v_line->>'product_id')::uuid and p.store_id = v_store and p.active
      for share;
    if not found then raise exception 'A product is unavailable in this store'; end if;
    if p_sale_type = 'wholesale' and v_qty < v_product.wholesale_min_qty then
      raise exception 'Wholesale minimum quantity was not met for %', v_product.name;
    end if;
    v_unit_price := case when p_sale_type = 'wholesale' then v_product.wholesale_price else v_product.retail_price end;
    v_line_total := round(v_unit_price * v_qty, 2);
    v_subtotal := v_subtotal + v_line_total;
    if v_product.taxable then v_taxable_subtotal := v_taxable_subtotal + v_line_total; end if;
  end loop;

  if v_discount > v_subtotal then raise exception 'Discount cannot exceed subtotal'; end if;
  v_tax := round(greatest(v_taxable_subtotal -
    case when v_subtotal > 0 then v_discount * (v_taxable_subtotal / v_subtotal) else 0 end, 0) * v_tax_rate, 2);
  v_total := greatest(v_subtotal - v_discount, 0) + v_tax;

  if p_payments is null or jsonb_typeof(p_payments) <> 'array' then raise exception 'Payment methods are required'; end if;
  for v_payment in select value from jsonb_array_elements(p_payments) loop
    v_payment_method := v_payment->>'method';
    v_payment_amount := (v_payment->>'amount')::numeric;
    if v_payment_method is null or v_payment_method not in ('cash','card','mobile_money','credit')
       or v_payment_amount is null or v_payment_amount <= 0 then
      raise exception 'Invalid payment';
    end if;
    if v_payment_method = 'credit' then
      if p_customer_id is null or not public.has_permission('customers.credit') then
        raise exception 'Customer credit is not permitted';
      end if;
      v_credit := v_credit + v_payment_amount;
    else
      v_paid := v_paid + v_payment_amount;
      if v_payment_method = 'cash' then v_cash_paid := v_cash_paid + v_payment_amount; end if;
    end if;
  end loop;
  if v_paid + v_credit > v_total then raise exception 'Payments cannot exceed the sale total'; end if;
  if v_paid + v_credit < v_total and not (p_customer_id is not null and public.has_permission('customers.credit')) then
    raise exception 'Payment total is less than sale total';
  end if;
  v_outstanding := greatest(v_total - v_paid - v_credit, 0);
  if p_customer_id is not null and v_total - v_paid > 0 then
    select c.credit_limit, c.balance into v_credit_limit, v_customer_balance
      from public.customers c where c.id = p_customer_id and c.store_id = v_store for update;
    if v_customer_balance + (v_total - v_paid) > v_credit_limit then raise exception 'Customer credit limit would be exceeded'; end if;
  end if;
  if p_cash_received is null or p_cash_received < v_cash_paid then
    raise exception 'Cash received cannot be less than the recorded cash payment';
  end if;
  v_change := p_cash_received - v_cash_paid;

  v_sale_id := gen_random_uuid();
  v_transaction_no := 'S-' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDD-HH24MISS') || '-' || upper(substr(replace(v_sale_id::text,'-',''),1,6));
  begin
    insert into public.sales (id, store_id, user_id, customer_id, transaction_no, idempotency_key,
      sale_type, currency_code, subtotal, discount_amount, tax_rate, tax_amount, total, change_amount)
    values (v_sale_id, v_store, v_user, p_customer_id, v_transaction_no, p_idempotency_key,
      p_sale_type, v_currency, v_subtotal, v_discount, v_tax_rate, v_tax, v_total, v_change);
  exception when unique_violation then
    select * into v_existing from public.sales where store_id = v_store and idempotency_key = p_idempotency_key;
    if found then
      return jsonb_build_object('sale_id', v_existing.id, 'transaction_no', v_existing.transaction_no,
        'subtotal', v_existing.subtotal, 'tax', v_existing.tax_amount, 'total', v_existing.total,
        'change', v_existing.change_amount, 'duplicate', true);
    end if;
    raise;
  end;

  for v_line in select value from jsonb_array_elements(p_items) loop
    v_qty := (v_line->>'quantity')::numeric;
    select p.* into v_product from public.products p
      where p.id = (v_line->>'product_id')::uuid and p.store_id = v_store and p.active;
    v_unit_price := case when p_sale_type = 'wholesale' then v_product.wholesale_price else v_product.retail_price end;
    v_line_total := round(v_unit_price * v_qty, 2);
    update public.inventory set quantity = quantity - v_qty, updated_at = now()
      where store_id = v_store and product_id = v_product.id and quantity >= v_qty;
    if not found then raise exception 'Insufficient stock for %', v_product.name; end if;
    insert into public.sale_items (sale_id, product_id, product_name, sku, quantity, unit_price,
      unit_cost, line_subtotal, taxable)
    values (v_sale_id, v_product.id, v_product.name, v_product.sku, v_qty, v_unit_price,
      v_product.cost_price, v_line_total, v_product.taxable);
    insert into public.stock_movements (store_id, product_id, user_id, movement_type, quantity_delta, reference_type, reference_id)
    values (v_store, v_product.id, v_user, 'sale', -v_qty, 'sale', v_sale_id);
  end loop;

  for v_payment in select value from jsonb_array_elements(p_payments) loop
    v_payment_amount := (v_payment->>'amount')::numeric;
    insert into public.payments (sale_id, method, amount, currency_code, reference)
    values (v_sale_id, v_payment->>'method', v_payment_amount, v_currency, v_payment->>'reference');
  end loop;

  if p_customer_id is not null and v_total - v_paid > 0 then
    update public.customers set balance = balance + (v_total - v_paid)
      where id = p_customer_id and store_id = v_store;
  end if;
  return jsonb_build_object('sale_id', v_sale_id, 'transaction_no', v_transaction_no,
    'subtotal', v_subtotal, 'discount', v_discount, 'tax', v_tax, 'total', v_total, 'change', v_change, 'duplicate', false);
end
$$;

create or replace function public.get_refundable_items(p_sale_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_items jsonb;
begin
  if v_store is null or not public.has_permission('sales.refund') then raise exception 'Not authorized to inspect refunds'; end if;
  if not exists (select 1 from public.sales where id = p_sale_id and store_id = v_store) then
    raise exception 'Original sale is unavailable in this store';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'sale_item_id', si.id,
    'product_name', si.product_name,
    'sku', si.sku,
    'quantity', si.quantity,
    'unit_price', si.unit_price,
    'remaining_quantity', si.quantity - coalesce((
      select sum(ri.quantity) from public.refund_items ri
      join public.refunds r on r.id = ri.refund_id
      where r.sale_id = p_sale_id and ri.sale_item_id = si.id
    ), 0)
  )), '[]'::jsonb)
  into v_items
  from public.sale_items si
  where si.sale_id = p_sale_id;
  return v_items;
end
$$;

create or replace function public.refund_sale(
  p_sale_id uuid,
  p_items jsonb,
  p_reason text,
  p_payment_method text default 'cash'
)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_refund_id uuid := gen_random_uuid();
  v_refund_number text;
  v_subtotal numeric(14,2) := 0;
  v_discount numeric(14,2) := 0;
  v_tax numeric(14,2) := 0;
  v_total numeric(14,2) := 0;
  v_item jsonb;
  v_sale public.sales%rowtype;
  v_sale_item public.sale_items%rowtype;
  v_qty numeric(14,3);
  v_already numeric(14,3);
  v_line_amount numeric(14,2);
  v_line_discount numeric(14,2);
  v_line_tax numeric(14,2);
  v_original_credit numeric(14,2) := 0;
  v_refund_credit numeric(14,2) := 0;
  v_customer_debt numeric(14,2) := 0;
begin
  if v_store is null or not public.has_permission('sales.refund') then raise exception 'Not authorized to refund sales'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or length(trim(coalesce(p_reason,''))) = 0 then
    raise exception 'Refund items and a reason are required';
  end if;
  if p_payment_method not in ('cash','card','mobile_money','credit') then raise exception 'Invalid refund payment method'; end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) as line(value)
    group by line.value->>'sale_item_id' having count(*) > 1
  ) then raise exception 'A sale line may only appear once per refund'; end if;
  select * into v_sale from public.sales where id = p_sale_id and store_id = v_store for update;
  if not found then
    raise exception 'Original sale is unavailable in this store';
  end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    select si.* into v_sale_item from public.sale_items si
      join public.sales s on s.id = si.sale_id
      where si.id = (v_item->>'sale_item_id')::uuid and si.sale_id = p_sale_id and s.store_id = v_store
      for update;
    if not found then raise exception 'Refund line does not belong to original sale'; end if;
    v_qty := (v_item->>'quantity')::numeric;
    if v_qty is null or v_qty <= 0 then raise exception 'Refund quantity must be positive'; end if;
    select coalesce(sum(ri.quantity),0) into v_already
      from public.refund_items ri join public.refunds r on r.id = ri.refund_id
      where r.sale_id = p_sale_id and ri.sale_item_id = v_sale_item.id;
    if v_already + v_qty > v_sale_item.quantity then raise exception 'Refund quantity exceeds original sale quantity'; end if;
    v_line_amount := round(v_sale_item.unit_price * v_qty, 2);
    v_line_discount := case when v_sale.subtotal > 0
      then round(v_sale.discount_amount * (v_line_amount / v_sale.subtotal), 2) else 0 end;
    v_line_tax := case when v_sale_item.taxable
      then round(greatest(v_line_amount - v_line_discount, 0) * v_sale.tax_rate, 2) else 0 end;
    v_subtotal := v_subtotal + v_line_amount;
    v_discount := v_discount + v_line_discount;
    v_tax := v_tax + v_line_tax;
    v_total := v_total + greatest(v_line_amount - v_line_discount, 0) + v_line_tax;
  end loop;
  if v_total <= 0 then raise exception 'Refund amount must be positive'; end if;
  v_refund_number := 'R-' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDD-HH24MISS') || '-' || upper(substr(replace(v_refund_id::text,'-',''),1,6));
  insert into public.refunds (id, store_id, sale_id, user_id, refund_number, subtotal, discount_amount, tax_amount, amount, payment_method, reason)
    values (v_refund_id, v_store, p_sale_id, auth.uid(), v_refund_number, v_subtotal, v_discount, v_tax, v_total, p_payment_method, trim(p_reason));
  for v_item in select value from jsonb_array_elements(p_items) loop
    select si.* into v_sale_item from public.sale_items si where si.id = (v_item->>'sale_item_id')::uuid;
    v_qty := (v_item->>'quantity')::numeric;
    v_line_amount := round(v_sale_item.unit_price * v_qty, 2);
    v_line_discount := case when v_sale.subtotal > 0
      then round(v_sale.discount_amount * (v_line_amount / v_sale.subtotal), 2) else 0 end;
    v_line_tax := case when v_sale_item.taxable
      then round(greatest(v_line_amount - v_line_discount, 0) * v_sale.tax_rate, 2) else 0 end;
    insert into public.refund_items (refund_id, sale_item_id, quantity, discount_amount, tax_amount, amount)
      values (v_refund_id, v_sale_item.id, v_qty, v_line_discount, v_line_tax,
        greatest(v_line_amount - v_line_discount, 0) + v_line_tax);
    update public.inventory set quantity = quantity + v_qty, updated_at = now()
      where store_id = v_store and product_id = v_sale_item.product_id;
    insert into public.stock_movements (store_id, product_id, user_id, movement_type, quantity_delta, reference_type, reference_id)
      values (v_store, v_sale_item.product_id, auth.uid(), 'refund', v_qty, 'refund', v_refund_id);
  end loop;
  update public.sales s set status = case
      when not exists (
        select 1 from public.sale_items si
        where si.sale_id = s.id and
          (select coalesce(sum(ri.quantity),0) from public.refund_items ri
           join public.refunds r on r.id = ri.refund_id
           where r.sale_id = s.id and ri.sale_item_id = si.id) < si.quantity
      ) then 'refunded'
      else 'partially_refunded' end
    where s.id = p_sale_id;
  if v_sale.customer_id is not null then
    select coalesce(sum(p.amount),0) into v_original_credit
      from public.payments p where p.sale_id = v_sale.id and p.method <> 'credit';
    v_customer_debt := greatest(v_sale.total - v_original_credit, 0);
    if p_payment_method='credit' and v_customer_debt<=0 then
      raise exception 'Credit refund is only valid for a sale with customer debt';
    end if;
    if v_customer_debt > 0 then
      v_refund_credit := least(v_customer_debt,
        round(v_total * (v_customer_debt / greatest(v_sale.total,0.01)), 2));
      if p_payment_method <> 'credit' then
        raise exception 'Refunds for customer credit must be applied to customer credit';
      end if;
      update public.customers c set balance = greatest(c.balance - v_refund_credit, 0)
        where c.id = v_sale.customer_id and c.store_id = v_store;
    end if;
  end if;
  return jsonb_build_object('refund_id', v_refund_id, 'refund_number', v_refund_number, 'amount', v_total);
end
$$;

create or replace function public.adjust_stock(p_product_id uuid, p_quantity_delta numeric, p_note text default '')
returns numeric
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_quantity numeric(14,3);
begin
  if v_store is null or not public.has_permission('inventory.manage') then
    raise exception 'Not authorized to adjust inventory';
  end if;
  if p_quantity_delta = 0 then raise exception 'Quantity change must not be zero'; end if;
  if not exists (select 1 from public.products where id = p_product_id and store_id = v_store and active) then
    raise exception 'Product is unavailable in this store';
  end if;
  insert into public.inventory (store_id, product_id, quantity, reorder_level)
    values (v_store, p_product_id, p_quantity_delta, 0)
    on conflict (store_id, product_id) do update
      set quantity = public.inventory.quantity + excluded.quantity, updated_at = now()
      where public.inventory.quantity + excluded.quantity >= 0
    returning quantity into v_quantity;
  if not found then raise exception 'Adjustment would make stock negative'; end if;
  insert into public.stock_movements (store_id, product_id, user_id, movement_type, quantity_delta, note)
    values (v_store, p_product_id, auth.uid(),
      case when p_quantity_delta > 0 then 'opening' else 'adjustment' end,
      p_quantity_delta, coalesce(p_note,''));
  return v_quantity;
end
$$;

create or replace function public.save_product(
  p_product_id uuid,
  p_name text,
  p_sku text,
  p_barcode text,
  p_cost_price numeric,
  p_retail_price numeric,
  p_wholesale_price numeric,
  p_wholesale_min_qty numeric,
  p_taxable boolean
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_product_id uuid;
begin
  if v_store is null or not public.has_permission('products.manage') then
    raise exception 'Not authorized to manage products';
  end if;
  if length(trim(coalesce(p_name,''))) = 0 or length(trim(coalesce(p_sku,''))) = 0 then
    raise exception 'Product name and SKU are required';
  end if;
  if p_cost_price < 0 or p_retail_price < 0 or p_wholesale_price < 0 or p_wholesale_min_qty <= 0 then
    raise exception 'Invalid product price or wholesale quantity';
  end if;
  if p_product_id is null then
    insert into public.products (store_id, name, sku, barcode, cost_price, retail_price,
      wholesale_price, wholesale_min_qty, taxable)
    values (v_store, trim(p_name), trim(p_sku), nullif(trim(coalesce(p_barcode,'')), ''),
      p_cost_price, p_retail_price, p_wholesale_price, p_wholesale_min_qty, coalesce(p_taxable,true))
    returning id into v_product_id;
    insert into public.inventory (store_id, product_id, quantity, reorder_level) values (v_store, v_product_id, 0, 0);
  else
    update public.products set name = trim(p_name), sku = trim(p_sku),
      barcode = nullif(trim(coalesce(p_barcode,'')), ''), cost_price = p_cost_price,
      retail_price = p_retail_price, wholesale_price = p_wholesale_price,
      wholesale_min_qty = p_wholesale_min_qty, taxable = coalesce(p_taxable,true),
      updated_at = now()
      where id = p_product_id and store_id = v_store
      returning id into v_product_id;
    if not found then raise exception 'Product is unavailable in this store'; end if;
  end if;
  return v_product_id;
end
$$;

create or replace function public.assign_employee(
  p_user_id uuid,
  p_full_name text,
  p_role_id uuid
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_role_name text;
begin
  if v_store is null or not public.has_permission('users.manage') then
    raise exception 'Not authorized to manage employees';
  end if;
  if p_user_id is null or length(trim(coalesce(p_full_name,''))) = 0 or p_role_id is null then
    raise exception 'Employee ID, name and role are required';
  end if;
  if not exists (select 1 from auth.users where id = p_user_id) then
    raise exception 'Auth user does not exist';
  end if;
  if exists (
    select 1 from public.users
    where id=p_user_id and store_id is distinct from v_store
  ) then raise exception 'Existing employee belongs to another store'; end if;
  select r.name into v_role_name from public.roles r where r.id = p_role_id;
  if v_role_name is null then raise exception 'Role is unavailable'; end if;
  if v_role_name = 'owner' or exists (
    select 1
    from public.role_permissions rp
    join public.permissions p on p.id = rp.permission_id
    where rp.role_id = p_role_id
      and p.code in ('stores.manage','users.manage')
  ) then raise exception 'This role cannot be assigned through the employee screen'; end if;
  insert into public.users(id, role_id, store_id, full_name, active)
  values (p_user_id, p_role_id, v_store, trim(p_full_name), true)
  on conflict (id) do update
    set role_id = excluded.role_id,
        store_id = excluded.store_id,
        full_name = excluded.full_name,
        active = true;
  return p_user_id;
end
$$;

create or replace function public.validate_purchase_order_item()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid;
  v_supplier_store uuid;
  v_product_store uuid;
begin
  select po.store_id, s.store_id into v_store, v_supplier_store
    from public.purchase_orders po
    join public.suppliers s on s.id = po.supplier_id
    where po.id = new.purchase_order_id;
  if v_store is null then raise exception 'Purchase order is unavailable'; end if;
  if v_supplier_store is distinct from v_store then
    raise exception 'Supplier does not belong to the purchase order store';
  end if;
  select p.store_id into v_product_store from public.products p where p.id = new.product_id;
  if v_product_store is distinct from v_store then
    raise exception 'Product does not belong to the purchase order store';
  end if;
  return new;
end
$$;

create trigger validate_purchase_order_items
  before insert or update on public.purchase_order_items
  for each row execute function public.validate_purchase_order_item();

create or replace function public.validate_purchase_order()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (
    select 1 from public.suppliers s
    where s.id=new.supplier_id and s.store_id=new.store_id
  ) then raise exception 'Supplier does not belong to the purchase order store'; end if;
  if not exists (
    select 1 from public.users u
    where u.id=new.created_by and u.store_id=new.store_id and u.active
  ) then raise exception 'Creator does not belong to the purchase order store'; end if;
  return new;
end
$$;

create trigger validate_purchase_orders
  before insert or update on public.purchase_orders
  for each row execute function public.validate_purchase_order();

create or replace function public.open_cash_session(p_opening_amount numeric)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_session uuid;
begin
  if v_store is null or not public.has_permission('cash.manage') then raise exception 'Not authorized to manage cash'; end if;
  if p_opening_amount is null or p_opening_amount < 0 then raise exception 'Opening amount must not be negative'; end if;
  insert into public.cash_sessions(store_id, user_id, opening_amount)
  values (v_store, auth.uid(), p_opening_amount)
  on conflict do nothing
  returning id into v_session;
  if v_session is null then raise exception 'This employee already has an open cash session'; end if;
  return v_session;
end
$$;

create or replace function public.close_cash_session(p_closing_amount numeric)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_session public.cash_sessions%rowtype;
  v_cash_sales numeric(14,2) := 0;
  v_cash_refunds numeric(14,2) := 0;
  v_expenses numeric(14,2) := 0;
  v_expected numeric(14,2);
begin
  if v_store is null or not public.has_permission('cash.manage') then raise exception 'Not authorized to manage cash'; end if;
  if p_closing_amount is null or p_closing_amount < 0 then raise exception 'Closing amount must not be negative'; end if;
  select * into v_session
    from public.cash_sessions
    where store_id = v_store and user_id = auth.uid() and closed_at is null
    for update;
  if not found then raise exception 'No open cash session'; end if;
  select coalesce(sum(pay.amount),0) into v_cash_sales
    from public.payments pay
    join public.sales s on s.id = pay.sale_id
    where s.store_id = v_store and s.user_id=v_session.user_id
      and pay.method = 'cash' and s.created_at >= v_session.opened_at;
  select coalesce(sum(r.amount),0) into v_cash_refunds
    from public.refunds r
    where r.store_id = v_store and r.user_id=v_session.user_id
      and r.payment_method = 'cash' and r.created_at >= v_session.opened_at;
  select coalesce(sum(e.amount),0) into v_expenses
    from public.expenses e
    where e.store_id = v_store and e.user_id=v_session.user_id
      and e.created_at >= v_session.opened_at;
  v_expected := v_session.opening_amount + v_cash_sales - v_cash_refunds - v_expenses;
  update public.cash_sessions
    set closing_amount = p_closing_amount,
        expected_amount = v_expected,
        difference = p_closing_amount - v_expected,
        closed_at = now()
    where id = v_session.id;
  return jsonb_build_object('opening',v_session.opening_amount,'cash_sales',v_cash_sales,
    'cash_refunds',v_cash_refunds,'expenses',v_expenses,'expected',v_expected,
    'closing',p_closing_amount,'difference',p_closing_amount-v_expected);
end
$$;

create or replace function public.receive_purchase_order(p_purchase_order_id uuid, p_receipts jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_po public.purchase_orders%rowtype;
  v_receipt jsonb;
  v_item public.purchase_order_items%rowtype;
  v_quantity numeric(14,3);
  v_received_total numeric(14,3) := 0;
  v_received_cost numeric(14,2) := 0;
begin
  if v_store is null or not public.has_permission('purchasing.manage') then raise exception 'Not authorized to receive purchases'; end if;
  if jsonb_typeof(p_receipts) is distinct from 'array' or jsonb_array_length(p_receipts)=0 then
    raise exception 'At least one received item is required';
  end if;
  select * into v_po from public.purchase_orders where id=p_purchase_order_id and store_id=v_store for update;
  if not found then raise exception 'Purchase order is unavailable'; end if;
  if v_po.status not in ('ordered','partially_received') then
    raise exception 'Purchase order must be ordered before receiving';
  end if;
  for v_receipt in select value from jsonb_array_elements(p_receipts) loop
    select * into v_item from public.purchase_order_items
      where id=(v_receipt->>'purchase_order_item_id')::uuid
        and purchase_order_id=p_purchase_order_id
      for update;
    if not found then raise exception 'Purchase order item is invalid'; end if;
    v_quantity := (v_receipt->>'quantity')::numeric;
    if v_quantity is null or v_quantity<=0 or v_item.quantity_received+v_quantity>v_item.quantity_ordered then
      raise exception 'Received quantity exceeds the ordered quantity';
    end if;
    update public.purchase_order_items set quantity_received=quantity_received+v_quantity where id=v_item.id;
    insert into public.inventory(store_id,product_id,quantity,reorder_level)
      values(v_store,v_item.product_id,v_quantity,0)
      on conflict(store_id,product_id) do update
        set quantity=public.inventory.quantity+excluded.quantity,updated_at=now();
    insert into public.stock_movements(store_id,product_id,user_id,movement_type,quantity_delta,
      batch_number,expires_on,reference_type,reference_id,note)
    values(v_store,v_item.product_id,auth.uid(),'purchase',v_quantity,
      nullif(trim(coalesce(v_receipt->>'batch_number','')), ''),
      nullif(v_receipt->>'expires_on','')::date,
      'purchase_order',p_purchase_order_id,coalesce(v_receipt->>'note',''));
    v_received_total := v_received_total+v_quantity;
    v_received_cost := v_received_cost+round(v_item.unit_cost*v_quantity,2);
  end loop;
  if exists (
    select 1 from public.purchase_order_items where purchase_order_id=p_purchase_order_id and quantity_received<quantity_ordered
  ) then
    update public.purchase_orders set status='partially_received' where id=p_purchase_order_id;
  else
    update public.purchase_orders set status='received' where id=p_purchase_order_id;
  end if;
  update public.suppliers set balance=balance+v_received_cost where id=v_po.supplier_id and store_id=v_store;
  return jsonb_build_object('purchase_order_id',p_purchase_order_id,'received_quantity',v_received_total);
end
$$;

create or replace function public.pay_supplier(
  p_supplier_id uuid,
  p_purchase_order_id uuid,
  p_amount numeric,
  p_method text,
  p_reference text default null
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_supplier public.suppliers%rowtype;
  v_payment_id uuid;
begin
  if v_store is null or not public.has_permission('purchasing.manage') then raise exception 'Not authorized to manage purchasing'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Payment amount must be positive'; end if;
  if p_method not in ('cash','card','mobile_money','bank_transfer') then raise exception 'Invalid payment method'; end if;
  select * into v_supplier from public.suppliers where id=p_supplier_id and store_id=v_store for update;
  if not found then raise exception 'Supplier is unavailable'; end if;
  if p_purchase_order_id is not null and not exists (
    select 1 from public.purchase_orders where id=p_purchase_order_id and store_id=v_store and supplier_id=p_supplier_id
  ) then raise exception 'Purchase order does not belong to this supplier'; end if;
  if p_amount>v_supplier.balance then raise exception 'Payment exceeds supplier outstanding balance'; end if;
  insert into public.supplier_payments(store_id,supplier_id,purchase_order_id,user_id,amount,method,reference)
  values(v_store,p_supplier_id,p_purchase_order_id,auth.uid(),p_amount,p_method,p_reference)
  returning id into v_payment_id;
  update public.suppliers set balance=balance-p_amount where id=p_supplier_id;
  return v_payment_id;
end
$$;

create or replace function public.create_stock_transfer(p_to_store_id uuid, p_items jsonb)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_from uuid := public.current_store_id();
  v_transfer uuid := gen_random_uuid();
  v_item jsonb;
  v_product public.products%rowtype;
  v_quantity numeric(14,3);
begin
  if v_from is null or not public.has_permission('inventory.manage') then raise exception 'Not authorized to transfer inventory'; end if;
  if p_to_store_id is null or p_to_store_id=v_from then raise exception 'Destination store must be different'; end if;
  if not exists (select 1 from public.stores where id=p_to_store_id and active) then raise exception 'Destination store is unavailable'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Transfer items are required'; end if;
  insert into public.stock_transfers(id,from_store_id,to_store_id,created_by,status)
  values(v_transfer,v_from,p_to_store_id,auth.uid(),'in_transit');
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_quantity := (v_item->>'quantity')::numeric;
    if v_quantity is null or v_quantity<=0 then raise exception 'Transfer quantity must be positive'; end if;
    select p.* into v_product from public.products p where p.id=(v_item->>'product_id')::uuid and p.store_id=v_from;
    if not found then raise exception 'Product is unavailable at the source store'; end if;
    update public.inventory set quantity=quantity-v_quantity,updated_at=now()
      where store_id=v_from and product_id=v_product.id and quantity>=v_quantity;
    if not found then raise exception 'Insufficient stock for %',v_product.name; end if;
    insert into public.stock_transfer_items(transfer_id,product_id,quantity)
    values(v_transfer,v_product.id,v_quantity);
    insert into public.stock_movements(store_id,product_id,user_id,movement_type,quantity_delta,
      reference_type,reference_id,note)
    values(v_from,v_product.id,auth.uid(),'transfer_out',-v_quantity,'stock_transfer',v_transfer,
      'Inter-store transfer to destination');
  end loop;
  return v_transfer;
end
$$;

create or replace function public.receive_stock_transfer(p_transfer_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_transfer public.stock_transfers%rowtype;
  v_item public.stock_transfer_items%rowtype;
  v_dest_product public.products%rowtype;
  v_source_product public.products%rowtype;
begin
  if v_store is null or not public.has_permission('inventory.manage') then raise exception 'Not authorized to receive inventory'; end if;
  select * into v_transfer from public.stock_transfers where id=p_transfer_id and to_store_id=v_store and status='in_transit' for update;
  if not found then raise exception 'Transfer is unavailable for this store'; end if;
  for v_item in select * from public.stock_transfer_items where transfer_id=p_transfer_id loop
    select * into v_source_product from public.products where id=v_item.product_id;
    select * into v_dest_product
      from public.products
      where store_id=v_store and sku=v_source_product.sku and active;
    if not found then raise exception 'Destination store has no matching product SKU %', v_source_product.sku; end if;
    insert into public.inventory(store_id,product_id,quantity,reorder_level)
      values(v_store,v_dest_product.id,v_item.quantity,0)
      on conflict(store_id,product_id) do update
        set quantity=public.inventory.quantity+excluded.quantity,updated_at=now();
    insert into public.stock_movements(store_id,product_id,user_id,movement_type,quantity_delta,
      reference_type,reference_id,note)
    values(v_store,v_dest_product.id,auth.uid(),'transfer_in',v_item.quantity,'stock_transfer',p_transfer_id,
      'Inter-store transfer received');
  end loop;
  update public.stock_transfers set status='received' where id=p_transfer_id;
  return jsonb_build_object('transfer_id',p_transfer_id,'status','received');
end
$$;

insert into public.roles(name, description) values
  ('owner','Full access'),
  ('manager','Store operations and reporting'),
  ('cashier','Point of sale'),
  ('inventory','Inventory and purchasing')
on conflict (name) do nothing;

insert into public.permissions(code, description) values
  ('sales.create','Create sales'),
  ('sales.discount','Apply sale discounts'),
  ('sales.refund','Process sale refunds'),
  ('products.read','View products'),
  ('products.manage','Create and edit products'),
  ('inventory.read','View inventory'),
  ('inventory.manage','Adjust inventory'),
  ('purchasing.manage','Manage purchase orders'),
  ('customers.read','View customers'),
  ('customers.manage','Manage customers'),
  ('customers.credit','Charge customer credit'),
  ('finance.read','View finance reports'),
  ('finance.manage','Manage expenses and cash'),
  ('cash.manage','Open and close cash sessions'),
  ('users.manage','Manage users and roles'),
  ('stores.manage','Manage stores'),
  ('reports.read','View reports'),
  ('settings.manage','Manage store settings')
on conflict (code) do nothing;

insert into public.role_permissions(role_id, permission_id)
select r.id, p.id from public.roles r cross join public.permissions p where r.name = 'owner'
on conflict do nothing;

insert into public.role_permissions(role_id, permission_id)
select r.id, p.id from public.roles r join public.permissions p on p.code in
  ('sales.create','sales.discount','sales.refund','products.read','products.manage','inventory.read','inventory.manage',
   'purchasing.manage','customers.read','customers.manage','customers.credit','finance.read','finance.manage','cash.manage','reports.read')
where r.name = 'manager'
on conflict do nothing;

insert into public.role_permissions(role_id, permission_id)
select r.id, p.id from public.roles r join public.permissions p on p.code in
  ('sales.create','products.read','customers.read')
where r.name = 'cashier'
on conflict do nothing;

insert into public.role_permissions(role_id, permission_id)
select r.id, p.id from public.roles r join public.permissions p on p.code in
  ('products.read','products.manage','inventory.read','inventory.manage','purchasing.manage')
where r.name = 'inventory'
on conflict do nothing;

alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.stores enable row level security;
alter table public.users enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.inventory enable row level security;
alter table public.stock_movements enable row level security;
alter table public.suppliers enable row level security;
alter table public.purchase_orders enable row level security;
alter table public.purchase_order_items enable row level security;
alter table public.customers enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.payments enable row level security;
alter table public.refunds enable row level security;
alter table public.refund_items enable row level security;
alter table public.expenses enable row level security;
alter table public.cash_sessions enable row level security;
alter table public.audit_logs enable row level security;
alter table public.loyalty_transactions enable row level security;
alter table public.tax_settings enable row level security;
alter table public.currencies enable row level security;
alter table public.stock_transfers enable row level security;
alter table public.stock_transfer_items enable row level security;
alter table public.supplier_payments enable row level security;

create policy "authenticated roles readable" on public.roles for select to authenticated using (true);
create policy "permissions readable" on public.permissions for select to authenticated using (true);
create policy "role permissions readable" on public.role_permissions for select to authenticated using (true);
create policy "users read own or authorized" on public.users for select to authenticated
  using (id = auth.uid() or (store_id = public.current_store_id() and public.has_permission('users.manage')));
create policy "store visible to members" on public.stores for select to authenticated
  using (id = public.current_store_id());
create policy "store managed by owners" on public.stores for all to authenticated
  using (id = public.current_store_id() and public.has_permission('stores.manage'))
  with check (id = public.current_store_id() and public.has_permission('stores.manage'));

create policy "categories read scoped" on public.categories for select to authenticated
  using (store_id = public.current_store_id() and (public.has_permission('products.read') or public.has_permission('products.manage')));
create policy "categories insert managed" on public.categories for insert to authenticated
  with check (store_id = public.current_store_id() and public.has_permission('products.manage'));
create policy "categories update managed" on public.categories for update to authenticated
  using (store_id = public.current_store_id() and public.has_permission('products.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('products.manage'));
create policy "categories delete managed" on public.categories for delete to authenticated
  using (store_id = public.current_store_id() and public.has_permission('products.manage'));
create policy "products readable" on public.products for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('products.read'));
create policy "products manageable" on public.products for insert to authenticated
  with check (store_id = public.current_store_id() and public.has_permission('products.manage'));
create policy "products update by managers" on public.products for update to authenticated
  using (store_id = public.current_store_id() and public.has_permission('products.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('products.manage'));
create policy "products delete by managers" on public.products for delete to authenticated
  using (store_id = public.current_store_id() and public.has_permission('products.manage'));
create policy "inventory read scoped" on public.inventory for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('inventory.read'));
create policy "empty inventory rows for products" on public.inventory for insert to authenticated
  with check (store_id = public.current_store_id() and quantity = 0 and public.has_permission('products.manage'));
create policy "stock movements read scoped" on public.stock_movements for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('inventory.read'));
create policy "supplier operations scoped" on public.suppliers for all to authenticated
  using (store_id = public.current_store_id() and public.has_permission('purchasing.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('purchasing.manage'));
create policy "purchase orders scoped" on public.purchase_orders for all to authenticated
  using (store_id = public.current_store_id() and public.has_permission('purchasing.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('purchasing.manage'));
create policy "purchase items read scoped" on public.purchase_order_items for select to authenticated
  using (exists (select 1 from public.purchase_orders po where po.id = purchase_order_id and po.store_id = public.current_store_id() and public.has_permission('purchasing.manage')));
create policy "purchase items insert managed" on public.purchase_order_items for insert to authenticated
  with check (exists (select 1 from public.purchase_orders po where po.id = purchase_order_id and po.store_id = public.current_store_id() and public.has_permission('purchasing.manage')));
create policy "purchase items update managed" on public.purchase_order_items for update to authenticated
  using (exists (select 1 from public.purchase_orders po where po.id = purchase_order_id and po.store_id = public.current_store_id() and public.has_permission('purchasing.manage')))
  with check (exists (select 1 from public.purchase_orders po where po.id = purchase_order_id and po.store_id = public.current_store_id() and public.has_permission('purchasing.manage')));
create policy "purchase items delete managed" on public.purchase_order_items for delete to authenticated
  using (exists (select 1 from public.purchase_orders po where po.id = purchase_order_id and po.store_id = public.current_store_id() and public.has_permission('purchasing.manage')));
create policy "customers read scoped" on public.customers for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('customers.read'));
create policy "customers insert managed" on public.customers for insert to authenticated
  with check (store_id = public.current_store_id() and public.has_permission('customers.manage'));
create policy "customers update managed" on public.customers for update to authenticated
  using (store_id = public.current_store_id() and public.has_permission('customers.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('customers.manage'));
create policy "customers delete managed" on public.customers for delete to authenticated
  using (store_id = public.current_store_id() and public.has_permission('customers.manage'));

create policy "sales read scoped" on public.sales for select to authenticated
  using (store_id = public.current_store_id() and (public.has_permission('sales.create') or public.has_permission('finance.read')));
create policy "sale items read scoped" on public.sale_items for select to authenticated
  using (exists (select 1 from public.sales s where s.id = sale_id and s.store_id = public.current_store_id() and (public.has_permission('sales.create') or public.has_permission('finance.read'))));
create policy "payments read scoped" on public.payments for select to authenticated
  using (exists (select 1 from public.sales s where s.id = sale_id and s.store_id = public.current_store_id() and (public.has_permission('sales.create') or public.has_permission('finance.read'))));
create policy "refunds read scoped" on public.refunds for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('sales.refund'));
create policy "refund items read scoped" on public.refund_items for select to authenticated
  using (exists (select 1 from public.refunds r where r.id = refund_id and r.store_id = public.current_store_id() and public.has_permission('sales.refund')));
create policy "expenses read scoped" on public.expenses for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('finance.read'));
create policy "expenses insert managed" on public.expenses for insert to authenticated
  with check (store_id = public.current_store_id() and public.has_permission('finance.manage'));
create policy "expenses update managed" on public.expenses for update to authenticated
  using (store_id = public.current_store_id() and public.has_permission('finance.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('finance.manage'));
create policy "expenses delete managed" on public.expenses for delete to authenticated
  using (store_id = public.current_store_id() and public.has_permission('finance.manage'));
create policy "cash sessions read own" on public.cash_sessions for select to authenticated
  using (store_id = public.current_store_id() and user_id = auth.uid() and public.has_permission('cash.manage'));
create policy "cash sessions insert own" on public.cash_sessions for insert to authenticated
  with check (store_id = public.current_store_id() and user_id = auth.uid() and public.has_permission('cash.manage'));
create policy "cash sessions update own" on public.cash_sessions for update to authenticated
  using (store_id = public.current_store_id() and user_id = auth.uid() and public.has_permission('cash.manage'))
  with check (store_id = public.current_store_id() and user_id = auth.uid() and public.has_permission('cash.manage'));
create policy "audit logs read scoped" on public.audit_logs for select to authenticated
  using (store_id = public.current_store_id() and (public.has_permission('reports.read') or public.has_permission('users.manage')));
create policy "loyalty read scoped" on public.loyalty_transactions for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('customers.read'));
create policy "tax settings scoped" on public.tax_settings for select to authenticated
  using (store_id = public.current_store_id());
create policy "tax settings managed" on public.tax_settings for all to authenticated
  using (store_id = public.current_store_id() and public.has_permission('settings.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('settings.manage'));
create policy "currencies scoped" on public.currencies for select to authenticated
  using (store_id = public.current_store_id());
create policy "currencies managed" on public.currencies for all to authenticated
  using (store_id = public.current_store_id() and public.has_permission('settings.manage'))
  with check (store_id = public.current_store_id() and public.has_permission('settings.manage'));
create policy "transfers scoped" on public.stock_transfers for select to authenticated
  using ((from_store_id = public.current_store_id() or to_store_id = public.current_store_id()) and public.has_permission('inventory.read'));
create policy "transfer items scoped" on public.stock_transfer_items for select to authenticated
  using (exists (select 1 from public.stock_transfers t where t.id = transfer_id and (t.from_store_id = public.current_store_id() or t.to_store_id = public.current_store_id()) and public.has_permission('inventory.read')));
create policy "supplier payments scoped" on public.supplier_payments for select to authenticated
  using (store_id = public.current_store_id() and public.has_permission('finance.read'));

grant execute on function public.current_store_id() to authenticated;
grant execute on function public.has_permission(text) to authenticated;
grant execute on function public.create_sale(uuid,text,jsonb,jsonb,uuid,numeric,numeric) to authenticated;
grant execute on function public.get_refundable_items(uuid) to authenticated;
grant execute on function public.refund_sale(uuid,jsonb,text,text) to authenticated;
grant execute on function public.adjust_stock(uuid,numeric,text) to authenticated;
grant execute on function public.save_product(uuid,text,text,text,numeric,numeric,numeric,numeric,boolean) to authenticated;
grant execute on function public.assign_employee(uuid,text,uuid) to authenticated;
grant execute on function public.open_cash_session(numeric) to authenticated;
grant execute on function public.close_cash_session(numeric) to authenticated;
grant execute on function public.receive_purchase_order(uuid,jsonb) to authenticated;
grant execute on function public.pay_supplier(uuid,uuid,numeric,text,text) to authenticated;
grant execute on function public.create_stock_transfer(uuid,jsonb) to authenticated;
grant execute on function public.receive_stock_transfer(uuid) to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
revoke insert, update, delete on public.inventory from authenticated;
revoke insert, update, delete on public.stock_movements from authenticated;
revoke all on function public.current_store_id() from public, anon;
revoke all on function public.has_permission(text) from public, anon;
revoke all on function public.create_sale(uuid,text,jsonb,jsonb,uuid,numeric,numeric) from public, anon;
revoke all on function public.get_refundable_items(uuid) from public, anon;
revoke all on function public.refund_sale(uuid,jsonb,text,text) from public, anon;
revoke all on function public.adjust_stock(uuid,numeric,text) from public, anon;
revoke all on function public.save_product(uuid,text,text,text,numeric,numeric,numeric,numeric,boolean) from public, anon;
revoke all on function public.assign_employee(uuid,text,uuid) from public, anon;
revoke all on function public.open_cash_session(numeric) from public, anon;
revoke all on function public.close_cash_session(numeric) from public, anon;
revoke all on function public.receive_purchase_order(uuid,jsonb) from public, anon;
revoke all on function public.pay_supplier(uuid,uuid,numeric,text,text) from public, anon;
revoke all on function public.create_stock_transfer(uuid,jsonb) from public, anon;
revoke all on function public.receive_stock_transfer(uuid) from public, anon;
grant execute on function public.current_store_id() to authenticated;
grant execute on function public.has_permission(text) to authenticated;
grant execute on function public.create_sale(uuid,text,jsonb,jsonb,uuid,numeric,numeric) to authenticated;
grant execute on function public.get_refundable_items(uuid) to authenticated;
grant execute on function public.refund_sale(uuid,jsonb,text,text) to authenticated;
grant execute on function public.adjust_stock(uuid,numeric,text) to authenticated;
grant execute on function public.save_product(uuid,text,text,text,numeric,numeric,numeric,numeric,boolean) to authenticated;
grant execute on function public.assign_employee(uuid,text,uuid) to authenticated;
grant execute on function public.open_cash_session(numeric) to authenticated;
grant execute on function public.close_cash_session(numeric) to authenticated;
grant execute on function public.receive_purchase_order(uuid,jsonb) to authenticated;
grant execute on function public.pay_supplier(uuid,uuid,numeric,text,text) to authenticated;
grant execute on function public.create_stock_transfer(uuid,jsonb) to authenticated;
grant execute on function public.receive_stock_transfer(uuid) to authenticated;
