# BU CHAY MARKT MSRC v8.0

Mobile-first supermarket POS and management application built with React, Vite, TypeScript, Tailwind CSS, and Supabase. The repository is under active development; use test data until each workflow has been deployed and verified against your Supabase project.

## Current implementation status

| Area | Status |
| --- | --- |
| React + Vite + TypeScript + Tailwind foundation | Implemented; production build verified |
| English, Myanmar Unicode, Simplified Chinese | Implemented for current screens |
| Supabase email/password sign-in and store-scoped roles | Implemented; requires project setup |
| Product catalogue, SKU/barcode search and product editing | Implemented; requires migration and role assignment |
| Customer records, tiers, credit limits and visible sales history | Implemented; loyalty accrual/adjustment workflows remain |
| Retail/wholesale cart, configurable tax, split payments, cash change | Implemented; sale rules run in a PostgreSQL RPC |
| Atomic checkout, stock protection, idempotency | Implemented in SQL; must be exercised against a configured Supabase project |
| Refund transaction and UI | Permission-checked SQL RPC references original lines, caps quantities, restores stock and records tax/discount; needs project-level tests |
| Offline product cache and queued checkout sync | Implemented with IndexedDB; orders remain explicitly pending until server sync succeeds |
| PWA install metadata and offline app shell | Implemented; production hosting must use HTTPS |
| Inventory adjustment, low-stock display | Implemented with an audited SQL RPC |
| Suppliers, purchase orders, batch/expiry receiving and supplier payments | Implemented in application and permission-checked SQL RPCs; requires project-level tests |
| Cash opening/closing and expenses | Implemented; cash closing counts only cash expenses, cash supplier payments, refunds and sales for the current employee |
| Inter-store stock transfers | Send and receive workflows implemented; destination products are matched by SKU |
| Employee role assignment | Implemented with store checks; owner-level roles cannot be assigned from the employee screen |
| Customer loyalty accrual, customer credit settlement and analytics | Not implemented |

This is not yet a production-ready supermarket system. No module is marked complete solely because its tables exist. Refunds, purchasing, cash-session closeout, employee administration and multi-store transfers still require testing against a configured Supabase project. Customer credit settlement, loyalty workflows, backup/restore, printer hardware and production offline conflict resolution still require implementation.

## Requirements

- Node.js 20.19+ (or a current supported Node LTS) and npm
- A free-tier Supabase project
- GitHub, Cloudflare Pages, or another static host for deployment

No Supabase service-role key or paid API is needed by the frontend.

## Run locally

```sh
npm install
cp .env.example .env
```

Set these public browser variables in `.env`:

```dotenv
VITE_SUPABASE_URL=https://YOUR_PROJECT.supabase.co
VITE_SUPABASE_ANON_KEY=YOUR_SUPABASE_PUBLISHABLE_OR_ANON_KEY
```

Then run:

```sh
npm run dev
npm run build
```

The app intentionally shows setup instructions instead of demo data when Supabase variables are missing. Never put a `service_role` key in `.env` values prefixed with `VITE_`, browser code, or a public repository.

## Supabase setup

1. Create a Supabase project and enable the email/password sign-in provider.
2. Open the SQL Editor and run each SQL migration in filename order from `supabase/migrations`.
3. Create an initial Auth user in the Supabase dashboard. Copy that user's Auth UUID.
4. In the SQL Editor, replace the example UUID and store information in this bootstrap script, then run it:

```sql
do $$
declare
  v_auth_user uuid := '00000000-0000-0000-0000-000000000000';
  v_store uuid;
begin
  insert into public.stores(name, code, default_currency)
  values ('BU CHAY Main Store', 'MAIN', 'MMK')
  on conflict (code) do update set name = excluded.name
  returning id into v_store;

  insert into public.users(id, role_id, store_id, full_name)
  values (v_auth_user, (select id from public.roles where name = 'owner'), v_store, 'Store Owner')
  on conflict (id) do update
    set role_id = excluded.role_id, store_id = excluded.store_id, full_name = excluded.full_name, active = true;

  insert into public.tax_settings(store_id, tax_rate, currency_code)
  values (v_store, 0.05, 'MMK')
  on conflict (store_id) do nothing;

  insert into public.currencies(store_id, code, name, exchange_rate, enabled)
  values (v_store, 'MMK', 'Myanmar Kyat', 1, true)
  on conflict (store_id, code) do nothing;
end
$$;
```

5. Add staff accounts through Supabase Auth, then assign each employee's first store and role through an administrator-controlled workflow. Existing employees can be assigned a permitted role from the Employees screen. Do not expose administrator/service credentials in the client.
6. Add products with the Products screen. Stock changes are written through the Inventory screen and its permission-checked RPC.

RLS is enabled on application tables. The migration seeds roles and permissions, but account provisioning, password recovery policy, backups, and your Supabase project's production security settings still need review.

## Free deployment

Build with `npm run build`, then deploy the generated `dist/` folder to a free static hosting tier (for example Cloudflare Pages or Netlify). Configure the same two public Supabase variables in the host's build settings and require HTTPS. The PWA service worker is generated for production builds; local development does not register it.

## Data and offline behavior

- PostgreSQL is the source of truth. IndexedDB is used only for a product cache and a durable offline sale queue.
- Offline orders display as pending and are not represented as completed until the server confirms the transaction.
- Each queued order has an idempotency UUID. PostgreSQL re-checks permissions, prices, tax, customer credit, and stock at sync time. A conflict stays queued and is surfaced for resolution; it is not silently discarded.
- Browser printing uses the system print dialog. Dedicated receipt-printer integration is not included.

## Validation

`npm run build` type-checks and builds the frontend. The SQL migration must additionally be tested in a Supabase project before using real sales or stock. This repository does not yet include automated end-to-end tests for database transactions or hardware.
