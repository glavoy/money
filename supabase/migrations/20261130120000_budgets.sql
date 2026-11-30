-- Monthly budgets per expense category (app schema v4). Each row sets a
-- category's budget from start_month onward; a null amount removes it.
create table if not exists budgets (
  id text primary key,
  ledger_id text not null default 'ledger-personal',
  category_id text not null,
  start_month timestamptz not null,
  amount double precision,
  currency text not null default 'UGX',
  created_at timestamptz not null,
  updated_at timestamptz not null,
  deleted boolean not null default false,
  server_updated_at timestamptz not null default clock_timestamp()
);

create index if not exists budgets_ledger_id_idx on budgets (ledger_id);
create index if not exists budgets_server_updated_at_idx on budgets (server_updated_at);

drop trigger if exists budgets_stamp_server_updated_at on budgets;
create trigger budgets_stamp_server_updated_at
  before insert or update on budgets
  for each row execute function money_stamp_server_updated_at();

alter table budgets enable row level security;

drop policy if exists "authenticated full access" on budgets;
create policy "authenticated full access" on budgets
  for all to authenticated using (true) with check (true);
