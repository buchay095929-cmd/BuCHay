alter table public.expenses
  add column if not exists payment_method text not null default 'cash'
  check (payment_method in ('cash','card','mobile_money','bank_transfer'));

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
  v_cash_expenses numeric(14,2) := 0;
  v_cash_supplier_payments numeric(14,2) := 0;
  v_expected numeric(14,2);
begin
  if v_store is null or not public.has_permission('cash.manage') then
    raise exception 'Not authorized to manage cash';
  end if;
  if p_closing_amount is null or p_closing_amount < 0 then
    raise exception 'Closing amount must not be negative';
  end if;
  select * into v_session
    from public.cash_sessions
    where store_id=v_store and user_id=auth.uid() and closed_at is null
    for update;
  if not found then raise exception 'No open cash session'; end if;
  select coalesce(sum(pay.amount),0) into v_cash_sales
    from public.payments pay
    join public.sales s on s.id=pay.sale_id
    where s.store_id=v_store and s.user_id=v_session.user_id
      and pay.method='cash' and s.created_at>=v_session.opened_at;
  select coalesce(sum(r.amount),0) into v_cash_refunds
    from public.refunds r
    where r.store_id=v_store and r.user_id=v_session.user_id
      and r.payment_method='cash' and r.created_at>=v_session.opened_at;
  select coalesce(sum(e.amount),0) into v_cash_expenses
    from public.expenses e
    where e.store_id=v_store and e.user_id=v_session.user_id
      and e.payment_method='cash' and e.created_at>=v_session.opened_at;
  select coalesce(sum(sp.amount),0) into v_cash_supplier_payments
    from public.supplier_payments sp
    where sp.store_id=v_store and sp.user_id=v_session.user_id
      and sp.method='cash' and sp.created_at>=v_session.opened_at;
  v_expected := v_session.opening_amount+v_cash_sales-v_cash_refunds-v_cash_expenses-v_cash_supplier_payments;
  update public.cash_sessions
    set closing_amount=p_closing_amount,
        expected_amount=v_expected,
        difference=p_closing_amount-v_expected,
        closed_at=now()
    where id=v_session.id;
  return jsonb_build_object(
    'opening',v_session.opening_amount,
    'cash_sales',v_cash_sales,
    'cash_refunds',v_cash_refunds,
    'cash_expenses',v_cash_expenses,
    'cash_supplier_payments',v_cash_supplier_payments,
    'expected',v_expected,
    'closing',p_closing_amount,
    'difference',p_closing_amount-v_expected
  );
end
$$;

create or replace function public.create_purchase_order(
  p_supplier_id uuid,
  p_order_number text,
  p_items jsonb
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
  v_order_id uuid := gen_random_uuid();
  v_item jsonb;
  v_product public.products%rowtype;
  v_quantity numeric(14,3);
  v_cost numeric(14,2);
  v_total numeric(14,2) := 0;
begin
  if v_store is null or not public.has_permission('purchasing.manage') then
    raise exception 'Not authorized to create purchase orders';
  end if;
  if not exists (select 1 from public.suppliers where id=p_supplier_id and store_id=v_store and active) then
    raise exception 'Supplier is unavailable in this store';
  end if;
  if length(trim(coalesce(p_order_number,'')))=0 or jsonb_typeof(p_items) is distinct from 'array'
     or jsonb_array_length(p_items)=0 then
    raise exception 'Order number and at least one item are required';
  end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_quantity := (v_item->>'quantity')::numeric;
    if v_quantity is null or v_quantity<=0 then raise exception 'Order quantities must be positive'; end if;
    select * into v_product from public.products
      where id=(v_item->>'product_id')::uuid and store_id=v_store and active;
    if not found then raise exception 'A product is unavailable in this store'; end if;
    v_cost := coalesce(nullif(v_item->>'unit_cost','')::numeric,v_product.cost_price);
    if v_cost<0 then raise exception 'Unit cost must not be negative'; end if;
    v_total := v_total+round(v_cost*v_quantity,2);
  end loop;
  insert into public.purchase_orders(id,store_id,supplier_id,created_by,order_number,status,total)
  values(v_order_id,v_store,p_supplier_id,auth.uid(),trim(p_order_number),'ordered',v_total);
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_quantity := (v_item->>'quantity')::numeric;
    select * into v_product from public.products
      where id=(v_item->>'product_id')::uuid and store_id=v_store and active;
    v_cost := coalesce(nullif(v_item->>'unit_cost','')::numeric,v_product.cost_price);
    insert into public.purchase_order_items(purchase_order_id,product_id,quantity_ordered,unit_cost)
    values(v_order_id,v_product.id,v_quantity,v_cost);
  end loop;
  return v_order_id;
end
$$;

create or replace function public.list_transfer_destinations()
returns table(id uuid,name text,code text)
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  v_store uuid := public.current_store_id();
begin
  if v_store is null or not public.has_permission('inventory.manage') then
    raise exception 'Not authorized to list transfer destinations';
  end if;
  return query
    select s.id,s.name,s.code
    from public.stores s
    where s.active and s.id<>v_store
    order by s.name;
end
$$;

revoke all on function public.create_purchase_order(uuid,text,jsonb) from public,anon;
revoke all on function public.list_transfer_destinations() from public,anon;
grant execute on function public.create_purchase_order(uuid,text,jsonb) to authenticated;
grant execute on function public.list_transfer_destinations() to authenticated;
