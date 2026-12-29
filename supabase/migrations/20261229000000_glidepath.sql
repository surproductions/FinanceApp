-- Glidepath keeps its tables in a private schema that the Supabase Data API does not
-- expose. Row level security is on with no policies, and all rights are revoked, so the
-- anon and authenticated roles are shut out three times over. Only the Edge Function,
-- which connects as the database owner, can read them.

create schema if not exists glidepath;
revoke all on schema glidepath from public;

create table glidepath.items (
  id uuid primary key default gen_random_uuid(),
  plaid_item_id text not null unique,
  environment text not null check (environment in ('sandbox', 'production')),
  kind text not null check (kind in ('bank', 'invest')),
  institution_id text,
  institution_name text not null default 'Your bank',
  -- AES-256-GCM, encrypted by the function. Null once disconnected.
  access_token_enc text,
  cursor text,
  status text not null default 'loading' check (status in ('ok', 'loading', 'login_required', 'error')),
  error_code text,
  last_updated timestamptz,
  consent_expires_at timestamptz,
  syncing_since timestamptz,
  created_at timestamptz not null default now(),
  -- Rows stay after disconnecting: Plaid's Trial plan never gives a connection back.
  removed_at timestamptz
);

create table glidepath.accounts (
  id text primary key,
  item_id uuid not null references glidepath.items (id) on delete cascade,
  name text not null,
  mask text,
  type text not null,
  subtype text,
  current_cents bigint not null default 0,
  available_cents bigint,
  limit_cents bigint,
  updated_at timestamptz not null default now()
);
create index on glidepath.accounts (item_id);

create table glidepath.transactions (
  id text primary key,
  item_id uuid not null references glidepath.items (id) on delete cascade,
  account_id text not null,
  day date not null,
  -- Positive is money in. This is the opposite of Plaid.
  amount_cents bigint not null,
  name text not null,
  merchant text,
  category_primary text,
  category_detailed text,
  pending boolean not null default false,
  pending_id text
);
create index on glidepath.transactions (item_id);
create index on glidepath.transactions (account_id, day);

create table glidepath.balance_history (
  account_id text not null references glidepath.accounts (id) on delete cascade,
  day date not null,
  balance_cents bigint not null,
  primary key (account_id, day)
);

create table glidepath.link_sessions (
  id uuid primary key default gen_random_uuid(),
  environment text not null,
  kind text not null check (kind in ('bank', 'invest')),
  -- Set when repairing an existing connection.
  item_id uuid references glidepath.items (id) on delete cascade,
  link_token_enc text not null,
  status text not null default 'open' check (status in ('open', 'working', 'connected', 'cancelled', 'expired')),
  claimed_at timestamptz,
  -- SHA-256 of public tokens already exchanged, so a retry never exchanges one twice.
  exchanged text[] not null default '{}',
  created_at timestamptz not null default now()
);

alter table glidepath.items enable row level security;
alter table glidepath.accounts enable row level security;
alter table glidepath.transactions enable row level security;
alter table glidepath.balance_history enable row level security;
alter table glidepath.link_sessions enable row level security;

revoke all on all tables in schema glidepath from public;

do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on schema glidepath from %I', r);
      execute format('revoke all on all tables in schema glidepath from %I', r);
      execute format('alter default privileges in schema glidepath revoke all on tables from %I', r);
    end if;
  end loop;
end $$;
