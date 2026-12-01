-- ============================================================================
-- 「一句话记账」AI Agent — NexusHub 单 Supabase 项目独立 Schema (`ledger`) 迁移脚本
--
-- 设计原则：
--   1. 与 NexusHub 共享同一个 Supabase 项目及 `auth.users` / `public.profiles`，
--      零表名冲突、零触发器冲突，绝不触碰 `public.*` 下任何表与数据。
--   2. 全部记账业务表、枚举、函数、视图与 RLS 均严格隔离在 `ledger` Schema 内。
--   3. 不覆盖 `auth.users` 的 `on_auth_user_created` 触发器；改为由
--      `ledger.ensure_user_initialized()` 在用户首次通过 NexusHub 权限校验进入
--      ai-ledger 时幂等懒初始化（未授权用户零冗余数据）。
--
-- 执行后务必在 Supabase Dashboard 完成一步配置：
--   Project Settings -> Data API -> Exposed schemas -> 添加 `ledger`（保留 `public`）
-- ============================================================================

create schema if not exists ledger;

-- 1) 枚举（幂等创建）---------------------------------------------------------
do $do$
begin
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'transaction_type') then
    create type ledger.transaction_type as enum ('expense', 'income');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'ledger_role') then
    create type ledger.ledger_role as enum ('owner', 'editor', 'viewer');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'budget_period') then
    create type ledger.budget_period as enum ('week', 'month', 'year', 'custom');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'txn_source') then
    create type ledger.txn_source as enum ('ai', 'voice', 'manual', 'ocr', 'recurring', 'import');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'export_format') then
    create type ledger.export_format as enum ('csv', 'xlsx', 'pdf', 'png');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'export_status') then
    create type ledger.export_status as enum ('pending', 'running', 'done', 'failed');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'ocr_status') then
    create type ledger.ocr_status as enum ('pending', 'running', 'done', 'failed');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'recurring_frequency') then
    create type ledger.recurring_frequency as enum ('daily', 'weekly', 'monthly', 'yearly');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'ledger' and t.typname = 'notification_kind') then
    create type ledger.notification_kind as enum ('budget_alert', 'system');
  end if;
end
$do$;

-- 2) ledger.profiles：记账专属偏好（与 auth.users 1:1，不冲突 public.profiles）
create table if not exists ledger.profiles (
  id                    uuid primary key references auth.users (id) on delete cascade,
  nickname              text,
  email                 text,
  avatar_url            text,
  currency              char(3)  not null default 'CNY',
  timezone              text     not null default 'Asia/Shanghai',
  week_start            smallint not null default 1 check (week_start between 1 and 7),
  default_ledger_id     uuid,
  show_stats_quick_list boolean  not null default false,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

-- 3) ledgers：账本 -----------------------------------------------------------
create table if not exists ledger.ledgers (
  id            uuid primary key default gen_random_uuid(),
  owner_id      uuid not null references auth.users (id) on delete cascade,
  name          text not null default '默认账本',
  currency      char(3) not null default 'CNY',
  is_personal   boolean not null default true,
  archived_at   timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint ledgers_name_len check (char_length(name) between 1 and 40),
  constraint ledgers_currency check (currency ~ '^[A-Z]{3}$')
);
create index if not exists idx_ledger_ledgers_owner on ledger.ledgers (owner_id);

-- 4) ledger_members：账本共享成员 --------------------------------------------
create table if not exists ledger.ledger_members (
  ledger_id   uuid not null references ledger.ledgers (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  role        ledger.ledger_role not null default 'editor',
  invited_by  uuid references auth.users (id) on delete set null,
  joined_at   timestamptz not null default now(),
  primary key (ledger_id, user_id)
);
create index if not exists idx_ledger_members_user on ledger.ledger_members (user_id);

-- 5) categories：收支分类字典 ------------------------------------------------
create table if not exists ledger.categories (
  user_id      uuid not null references auth.users (id) on delete cascade,
  kind         ledger.transaction_type not null,
  name         text not null,
  icon         text,
  color        text,
  sort_order   smallint not null default 0,
  is_system    boolean not null default false,
  archived_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  primary key (user_id, kind, name),
  constraint categories_name_len check (char_length(name) between 1 and 24)
);

-- 6) payment_methods：支付方式字典 -------------------------------------------
create table if not exists ledger.payment_methods (
  user_id      uuid not null references auth.users (id) on delete cascade,
  name         text not null,
  icon         text,
  sort_order   smallint not null default 0,
  is_system    boolean not null default false,
  archived_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  primary key (user_id, name),
  constraint payment_methods_name_len check (char_length(name) between 1 and 24)
);

-- 7) tags：自定义标签 --------------------------------------------------------
create table if not exists ledger.tags (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  name        text not null,
  color       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (user_id, name)
);

-- 8) receipts：小票 OCR ------------------------------------------------------
create table if not exists ledger.receipts (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users (id) on delete cascade,
  ledger_id       uuid references ledger.ledgers (id) on delete set null,
  storage_bucket  text not null default 'receipts',
  storage_path    text not null,
  mime_type       text,
  byte_size       bigint check (byte_size is null or byte_size >= 0),
  ocr_status      ledger.ocr_status not null default 'pending',
  ocr_text        text,
  ocr_result      jsonb,
  ocr_error       text,
  transaction_id  uuid,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

-- 9) recurring_rules：定期记账模板 -------------------------------------------
create table if not exists ledger.recurring_rules (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users (id) on delete cascade,
  ledger_id       uuid not null references ledger.ledgers (id) on delete cascade,
  kind            ledger.transaction_type not null default 'expense',
  amount          numeric(12, 2) not null check (amount > 0 and amount < 1000000),
  currency        char(3) not null default 'CNY',
  category        text not null,
  payment_method  text not null default '其他',
  note            text,
  frequency       ledger.recurring_frequency not null default 'monthly',
  interval_n      smallint not null default 1 check (interval_n between 1 and 31),
  day_of_month    smallint check (day_of_month between 1 and 31),
  next_run_date   date not null,
  last_run_date   date,
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  constraint recurring_category_fk foreign key (user_id, kind, category)
    references ledger.categories (user_id, kind, name),
  constraint recurring_payment_fk foreign key (user_id, payment_method)
    references ledger.payment_methods (user_id, name)
);

-- 10) transactions：记账流水 -------------------------------------------------
create table if not exists ledger.transactions (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references auth.users (id) on delete cascade,
  ledger_id          uuid not null references ledger.ledgers (id) on delete cascade,
  amount             numeric(12, 2) not null check (amount > 0 and amount < 1000000),
  currency           char(3) not null default 'CNY',
  type               ledger.transaction_type not null default 'expense',
  category           text not null,
  payment_method     text not null default '其他',
  occurred_date      date not null,
  note               text,
  raw_text           text,
  source             ledger.txn_source not null default 'manual',
  client_request_id  uuid,
  recurring_rule_id  uuid references ledger.recurring_rules (id) on delete set null,
  created_by         uuid not null references auth.users (id) on delete cascade,
  deleted_at         timestamptz,
  deleted_by         uuid references auth.users (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  constraint txn_category_fk foreign key (user_id, type, category)
    references ledger.categories (user_id, kind, name),
  constraint txn_payment_fk foreign key (user_id, payment_method)
    references ledger.payment_methods (user_id, name),
  constraint txn_currency    check (currency ~ '^[A-Z]{3}$'),
  constraint txn_note_len    check (note is null or char_length(note) <= 500),
  constraint txn_date_range  check (occurred_date between date '2000-01-01' and date '2100-12-31')
);

do $do$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'receipts_transaction_fk'
      and connamespace = 'ledger'::regnamespace
  ) then
    alter table ledger.receipts
      add constraint receipts_transaction_fk
      foreign key (transaction_id) references ledger.transactions (id) on delete set null;
  end if;
end
$do$;

create index if not exists idx_ledger_txn_user_date
  on ledger.transactions (user_id, occurred_date desc, created_at desc) where deleted_at is null;
create index if not exists idx_ledger_txn_ledger_date
  on ledger.transactions (ledger_id, occurred_date desc) where deleted_at is null;
create index if not exists idx_ledger_txn_user_type_date
  on ledger.transactions (user_id, type, occurred_date desc) where deleted_at is null;
create index if not exists idx_ledger_txn_user_cat_date
  on ledger.transactions (user_id, category, occurred_date desc) where deleted_at is null;
create index if not exists idx_ledger_txn_recurring
  on ledger.transactions (recurring_rule_id) where recurring_rule_id is not null;
create unique index if not exists uq_ledger_txn_client_request
  on ledger.transactions (user_id, client_request_id) where client_request_id is not null;

-- 11) transaction_tags -------------------------------------------------------
create table if not exists ledger.transaction_tags (
  transaction_id uuid not null references ledger.transactions (id) on delete cascade,
  tag_id         uuid not null references ledger.tags (id) on delete cascade,
  created_at     timestamptz not null default now(),
  primary key (transaction_id, tag_id)
);

-- 12) transaction_revisions：审计快照 ----------------------------------------
create table if not exists ledger.transaction_revisions (
  id          bigserial primary key,
  txn_id      uuid not null,
  owner_id    uuid not null references auth.users (id) on delete cascade,
  operation   text not null check (operation in ('insert', 'update', 'delete', 'restore')),
  snapshot    jsonb not null,
  changed_by  uuid references auth.users (id) on delete set null,
  changed_at  timestamptz not null default now()
);
create index if not exists idx_ledger_txn_revisions_txn
  on ledger.transaction_revisions (txn_id, changed_at desc);

-- 13) budgets：预算 ----------------------------------------------------------
create table if not exists ledger.budgets (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users (id) on delete cascade,
  ledger_id        uuid references ledger.ledgers (id) on delete cascade,
  kind             ledger.transaction_type not null default 'expense',
  category         text,
  period           ledger.budget_period not null default 'month',
  start_date       date not null,
  end_date         date,
  amount           numeric(12, 2) not null check (amount > 0),
  alert_threshold  numeric(4, 3) not null default 0.800 check (alert_threshold between 0 and 1),
  is_active        boolean not null default true,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint budgets_range check (end_date is null or end_date >= start_date),
  constraint budgets_category_fk foreign key (user_id, kind, category)
    references ledger.categories (user_id, kind, name)
);
create index if not exists idx_ledger_budgets_user on ledger.budgets (user_id, is_active);

-- 14) notifications ----------------------------------------------------------
create table if not exists ledger.notifications (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  kind        ledger.notification_kind not null default 'budget_alert',
  title       text not null,
  body        text,
  data        jsonb,
  budget_id   uuid references ledger.budgets (id) on delete cascade,
  read_at     timestamptz,
  created_at  timestamptz not null default now()
);
create index if not exists idx_ledger_notifications_user
  on ledger.notifications (user_id, read_at, created_at desc);

-- 15) exports ----------------------------------------------------------------
create table if not exists ledger.exports (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users (id) on delete cascade,
  ledger_id       uuid references ledger.ledgers (id) on delete set null,
  format          ledger.export_format not null default 'xlsx',
  status          ledger.export_status not null default 'pending',
  period_start    date not null,
  period_end      date not null,
  storage_bucket  text default 'exports',
  storage_path    text,
  error           text,
  created_at      timestamptz not null default now(),
  finished_at     timestamptz,
  constraint exports_range check (period_end >= period_start)
);

-- 16) chat_sessions / chat_messages ------------------------------------------
create table if not exists ledger.chat_sessions (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  ledger_id   uuid references ledger.ledgers (id) on delete set null,
  title       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists idx_ledger_chat_sessions_user
  on ledger.chat_sessions (user_id, updated_at desc);

create table if not exists ledger.chat_messages (
  id               uuid primary key default gen_random_uuid(),
  session_id       uuid not null references ledger.chat_sessions (id) on delete cascade,
  user_id          uuid not null references auth.users (id) on delete cascade,
  role             text not null check (role in ('user', 'assistant', 'system', 'tool')),
  parts            jsonb not null default '[]'::jsonb,
  seq              integer not null default 0,
  tool_invocations jsonb,
  input_tokens     integer,
  output_tokens    integer,
  created_at       timestamptz not null default now()
);
create index if not exists idx_ledger_chat_messages_session
  on ledger.chat_messages (session_id, seq);

-- 17) 视图：活跃账单 ---------------------------------------------------------
create or replace view ledger.v_transactions_active
  with (security_invoker = true) as
  select * from ledger.transactions where deleted_at is null;

-- 18) 基础函数与懒初始化 -----------------------------------------------------
create or replace function ledger.set_updated_at()
returns trigger language plpgsql as $fn$
begin
  new.updated_at = now();
  return new;
end;
$fn$;

create or replace function ledger.is_ledger_member(p_ledger_id uuid)
returns boolean language sql stable security definer
set search_path = ledger, public, pg_temp as $fn$
  select exists (
    select 1 from ledger.ledger_members m
    where m.ledger_id = p_ledger_id and m.user_id = auth.uid()
  );
$fn$;

create or replace function ledger.is_ledger_admin(p_ledger_id uuid)
returns boolean language sql stable security definer
set search_path = ledger, public, pg_temp as $fn$
  select exists (
    select 1 from ledger.ledger_members m
    where m.ledger_id = p_ledger_id and m.user_id = auth.uid()
      and m.role in ('owner'::ledger.ledger_role, 'editor'::ledger.ledger_role)
  );
$fn$;

create or replace function ledger.can_access_transaction(p_txn_id uuid)
returns boolean language sql stable security definer
set search_path = ledger, public, pg_temp as $fn$
  select exists (
    select 1 from ledger.transactions t
    where t.id = p_txn_id
      and (t.user_id = auth.uid() or ledger.is_ledger_member(t.ledger_id))
  );
$fn$;

-- 幂等初始化用户记账资料、默认账本、分类与支付方式（优先复用 public.profiles 昵称与头像）
create or replace function ledger.setup_user_defaults(
  p_user_id uuid,
  p_email   text default null,
  p_meta    jsonb default '{}'::jsonb
) returns void language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
declare
  v_ledger      uuid;
  v_email       text;
  v_nick        text;
  v_avatar      text;
  v_hub_name    text;
  v_hub_email   text;
  v_hub_avatar  text;
begin
  select display_name, email, avatar_url
    into v_hub_name, v_hub_email, v_hub_avatar
  from public.profiles
  where id = p_user_id;

  v_email := coalesce(nullif(p_email, ''), nullif(v_hub_email, ''), '');
  v_nick := coalesce(
    nullif(v_hub_name, ''),
    nullif(p_meta ->> 'nickname', ''),
    nullif(split_part(v_email, '@', 1), ''),
    '用户'
  );
  v_avatar := coalesce(v_hub_avatar, p_meta ->> 'avatar_url');

  insert into ledger.profiles (id, nickname, email, avatar_url)
  values (p_user_id, v_nick, v_email, v_avatar)
  on conflict (id) do update
    set email = coalesce(nullif(ledger.profiles.email, ''), excluded.email);

  select id into v_ledger from ledger.ledgers
   where owner_id = p_user_id and is_personal
   order by created_at asc limit 1;

  if v_ledger is null then
    insert into ledger.ledgers (owner_id, name, is_personal)
    values (p_user_id, '默认账本', true)
    returning id into v_ledger;
  end if;

  update ledger.profiles
     set default_ledger_id = coalesce(default_ledger_id, v_ledger)
   where id = p_user_id;

  insert into ledger.ledger_members (ledger_id, user_id, role)
  values (v_ledger, p_user_id, 'owner')
  on conflict (ledger_id, user_id) do nothing;

  insert into ledger.categories (user_id, kind, name, sort_order, is_system)
  select p_user_id, k.kind, c.name, c.ord::smallint, true
  from (values
    ('expense'::ledger.transaction_type),
    ('income'::ledger.transaction_type)
  ) as k(kind)
  cross join (values
    ('餐饮', 1), ('交通', 2), ('购物', 3), ('居住', 4), ('娱乐', 5),
    ('医疗', 6), ('教育', 7), ('通讯', 8), ('人情', 9), ('其他', 10),
    ('工资', 11), ('奖金', 12), ('红包', 13), ('理财', 14), ('其他收入', 15)
  ) as c(name, ord)
  on conflict (user_id, kind, name) do nothing;

  insert into ledger.payment_methods (user_id, name, sort_order, is_system)
  select p_user_id, m.name, m.ord::smallint, true
  from (values ('微信', 1), ('支付宝', 2), ('银行卡', 3), ('现金', 4), ('其他', 5)) as m(name, ord)
  on conflict (user_id, name) do nothing;
end;
$fn$;

-- 懒初始化入口：授权用户首次访问 ai-ledger 时调用，零 auth.users 触发器冲突
create or replace function ledger.ensure_user_initialized()
returns void language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_meta jsonb;
begin
  if v_uid is null then
    raise exception 'UNAUTHENTICATED';
  end if;

  if exists (
    select 1 from ledger.profiles
    where id = v_uid and default_ledger_id is not null
  ) then
    return;
  end if;

  select email, raw_user_meta_data
    into v_email, v_meta
  from auth.users
  where id = v_uid;

  perform ledger.setup_user_defaults(v_uid, v_email, coalesce(v_meta, '{}'::jsonb));
end;
$fn$;

create or replace function ledger.set_transaction_defaults()
returns trigger language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
declare
  v_currency char(3);
  v_ledger   uuid;
begin
  if tg_op = 'INSERT' then
    if new.ledger_id is null then
      select default_ledger_id into v_ledger
      from ledger.profiles where id = new.user_id;
      new.ledger_id := v_ledger;
    end if;
    if new.ledger_id is null then
      select id into v_ledger from ledger.ledgers
       where owner_id = new.user_id order by created_at asc limit 1;
      new.ledger_id := v_ledger;
    end if;
    if new.created_by is null then new.created_by := new.user_id; end if;
    select currency into v_currency from ledger.ledgers where id = new.ledger_id;
    if v_currency is not null and new.currency = 'CNY' then
      new.currency := v_currency;
    end if;
  else
    if new.deleted_at is distinct from old.deleted_at then
      new.deleted_by := case when new.deleted_at is null then null else auth.uid() end;
    end if;
  end if;
  return new;
end;
$fn$;

create or replace function ledger.log_transaction_revision()
returns trigger language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
begin
  if tg_op = 'DELETE' then
    insert into ledger.transaction_revisions (txn_id, owner_id, operation, snapshot, changed_by)
    values (old.id, old.user_id, 'delete', to_jsonb(old), auth.uid());
    return old;
  elsif tg_op = 'UPDATE' then
    insert into ledger.transaction_revisions (txn_id, owner_id, operation, snapshot, changed_by)
    values (
      new.id,
      new.user_id,
      case
        when new.deleted_at is not null and old.deleted_at is null then 'delete'
        when new.deleted_at is null and old.deleted_at is not null then 'restore'
        else 'update'
      end,
      to_jsonb(old), auth.uid()
    );
    return new;
  else
    insert into ledger.transaction_revisions (txn_id, owner_id, operation, snapshot, changed_by)
    values (new.id, new.user_id, 'insert', to_jsonb(new), auth.uid());
    return new;
  end if;
end;
$fn$;

-- 19) 聚合与协作 RPC ---------------------------------------------------------
create or replace function ledger.tx_stats(
  p_start  date,
  p_end    date,
  p_type   ledger.transaction_type default 'expense',
  p_ledger uuid default null
) returns table (category text, total numeric, cnt bigint)
language sql stable security invoker
set search_path = ledger, public, pg_temp as $fn$
  select t.category,
         sum(t.amount)::numeric(14, 2) as total,
         count(*)::bigint as cnt
  from ledger.transactions t
  where t.deleted_at is null
    and (t.user_id = auth.uid() or ledger.is_ledger_member(t.ledger_id))
    and t.type = p_type
    and t.occurred_date between p_start and p_end
    and (p_ledger is null or t.ledger_id = p_ledger)
  group by t.category
  order by total desc;
$fn$;

create or replace function ledger.tx_daily_trend(
  p_days   integer default 7,
  p_type   ledger.transaction_type default 'expense',
  p_ledger uuid default null
) returns table (d date, total numeric)
language sql stable security invoker
set search_path = ledger, public, pg_temp as $fn$
  select t.occurred_date as d, sum(t.amount)::numeric(14, 2) as total
  from ledger.transactions t
  where t.deleted_at is null
    and (t.user_id = auth.uid() or ledger.is_ledger_member(t.ledger_id))
    and t.type = p_type
    and t.occurred_date between
        ((now() at time zone 'Asia/Shanghai')::date - (greatest(p_days, 1) - 1))
        and (now() at time zone 'Asia/Shanghai')::date
    and (p_ledger is null or t.ledger_id = p_ledger)
  group by t.occurred_date
  order by d;
$fn$;

create or replace function ledger.budget_usage(p_budget_id uuid)
returns table (spent numeric, remaining numeric, ratio numeric)
language sql stable security invoker
set search_path = ledger, public, pg_temp as $fn$
  select coalesce(sum(t.amount), 0)::numeric(14, 2),
         (b.amount - coalesce(sum(t.amount), 0))::numeric(14, 2),
         (coalesce(sum(t.amount), 0) / b.amount)::numeric(8, 4)
  from ledger.budgets b
  left join ledger.transactions t
    on t.user_id = b.user_id
   and t.deleted_at is null
   and t.type = b.kind
   and t.occurred_date between b.start_date
       and coalesce(b.end_date, (now() at time zone 'Asia/Shanghai')::date)
   and (b.category is null or t.category = b.category)
   and (b.ledger_id is null or t.ledger_id = b.ledger_id)
  where b.id = p_budget_id and b.user_id = auth.uid()
  group by b.amount;
$fn$;

-- 邀请成员时从 NexusHub 的 public.profiles 查找邮箱（即使对方尚未打开过 ai-ledger 也可邀请）
create or replace function ledger.invite_ledger_member(
  p_ledger_id uuid,
  p_email     text,
  p_role      ledger.ledger_role default 'editor'
) returns uuid language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
declare
  v_user_id uuid;
  v_email   text;
begin
  if not ledger.is_ledger_admin(p_ledger_id) then
    raise exception '无权管理该账本成员';
  end if;

  select id, email into v_user_id, v_email
  from public.profiles
  where lower(coalesce(email, '')) = lower(trim(p_email))
  limit 1;

  if v_user_id is null then
    select id, email into v_user_id, v_email
    from ledger.profiles
    where lower(coalesce(email, '')) = lower(trim(p_email))
    limit 1;
  end if;

  if v_user_id is null then
    raise exception '未找到该邮箱对应的用户';
  end if;

  perform ledger.setup_user_defaults(v_user_id, v_email, '{}'::jsonb);

  insert into ledger.ledger_members (ledger_id, user_id, role, invited_by)
  values (p_ledger_id, v_user_id, p_role, auth.uid())
  on conflict (ledger_id, user_id) do update
    set role = excluded.role, invited_by = excluded.invited_by;
  return v_user_id;
end;
$fn$;

create or replace function ledger.remove_ledger_member(
  p_ledger_id uuid,
  p_user_id   uuid
) returns void language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
begin
  if not ledger.is_ledger_admin(p_ledger_id) then
    raise exception '无权管理该账本成员';
  end if;
  if exists (select 1 from ledger.ledgers l
             where l.id = p_ledger_id and l.owner_id = p_user_id) then
    raise exception '不能移除账本所有者';
  end if;
  delete from ledger.ledger_members
   where ledger_id = p_ledger_id and user_id = p_user_id;
end;
$fn$;

create or replace function ledger.replace_chat_messages(
  p_session_id uuid,
  p_messages   jsonb
) returns void language plpgsql security definer
set search_path = ledger, public, pg_temp as $fn$
declare
  m jsonb;
  v_seq integer := 0;
begin
  if not exists (
    select 1 from ledger.chat_sessions s
    where s.id = p_session_id and s.user_id = auth.uid()
  ) then
    raise exception '会话不存在或无权访问';
  end if;

  delete from ledger.chat_messages where session_id = p_session_id;

  for m in select value from jsonb_array_elements(coalesce(p_messages, '[]'::jsonb)) loop
    insert into ledger.chat_messages (session_id, user_id, role, parts, seq)
    values (
      p_session_id,
      auth.uid(),
      case when m ->> 'role' in ('user', 'assistant', 'system', 'tool')
           then m ->> 'role' else 'user' end,
      coalesce(m -> 'parts', '[]'::jsonb),
      v_seq
    );
    v_seq := v_seq + 1;
  end loop;

  update ledger.chat_sessions set title = coalesce(
    title,
    nullif(
      (select left(p.value ->> 'text', 40)
       from jsonb_array_elements(coalesce(p_messages, '[]'::jsonb)) m
       cross join lateral jsonb_array_elements(coalesce(m.value -> 'parts', '[]'::jsonb)) p
       where m.value ->> 'role' = 'user' and p.value ->> 'type' = 'text'
       limit 1),
      ''
    )
  ) where id = p_session_id;
end;
$fn$;

-- 20) 业务表触发器（不碰 auth.users）-----------------------------------------
drop trigger if exists trg_transactions_defaults on ledger.transactions;
create trigger trg_transactions_defaults
  before insert or update on ledger.transactions
  for each row execute function ledger.set_transaction_defaults();

drop trigger if exists trg_transactions_revision on ledger.transactions;
create trigger trg_transactions_revision
  after insert or update or delete on ledger.transactions
  for each row execute function ledger.log_transaction_revision();

do $do$
declare t text;
begin
  foreach t in array array[
    'profiles', 'ledgers', 'categories', 'payment_methods', 'tags',
    'transactions', 'recurring_rules', 'budgets', 'receipts', 'chat_sessions'
  ] loop
    execute format('drop trigger if exists trg_%s_updated_at on ledger.%I', t, t);
    execute format(
      'create trigger trg_%s_updated_at before update on ledger.%I '
      || 'for each row execute function ledger.set_updated_at()', t, t);
  end loop;
end
$do$;

-- 21) RLS 策略 ---------------------------------------------------------------
do $do$
declare t text;
begin
  foreach t in array array[
    'profiles', 'ledgers', 'ledger_members', 'categories', 'payment_methods',
    'tags', 'receipts', 'recurring_rules', 'transactions', 'transaction_tags',
    'transaction_revisions', 'budgets', 'notifications', 'exports',
    'chat_sessions', 'chat_messages'
  ] loop
    execute format('alter table ledger.%I enable row level security', t);
  end loop;
end
$do$;

do $do$
declare t text;
begin
  foreach t in array array[
    'categories', 'payment_methods', 'tags', 'receipts', 'recurring_rules',
    'budgets', 'notifications', 'exports', 'chat_sessions', 'chat_messages'
  ] loop
    execute format('drop policy if exists own_rows on ledger.%I', t);
    execute format(
      'create policy own_rows on ledger.%I for all '
      || 'using (user_id = auth.uid()) with check (user_id = auth.uid())', t);
  end loop;
end
$do$;

drop policy if exists "profiles_all_own" on ledger.profiles;
drop policy if exists "profiles_select_own_or_shared" on ledger.profiles;
create policy "profiles_select_own_or_shared" on ledger.profiles
  for select using (
    auth.uid() = id
    or exists (
      select 1 from ledger.ledger_members m1
      join ledger.ledger_members m2 on m1.ledger_id = m2.ledger_id
      where m1.user_id = auth.uid() and m2.user_id = ledger.profiles.id
    )
  );
drop policy if exists "profiles_insert_own" on ledger.profiles;
create policy "profiles_insert_own" on ledger.profiles
  for insert with check (auth.uid() = id);
drop policy if exists "profiles_update_own" on ledger.profiles;
create policy "profiles_update_own" on ledger.profiles
  for update using (auth.uid() = id) with check (auth.uid() = id);

drop policy if exists "ledgers_select" on ledger.ledgers;
create policy "ledgers_select" on ledger.ledgers
  for select using (owner_id = auth.uid() or ledger.is_ledger_member(id));
drop policy if exists "ledgers_insert" on ledger.ledgers;
create policy "ledgers_insert" on ledger.ledgers
  for insert with check (owner_id = auth.uid());
drop policy if exists "ledgers_update" on ledger.ledgers;
create policy "ledgers_update" on ledger.ledgers
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());
drop policy if exists "ledgers_delete" on ledger.ledgers;
create policy "ledgers_delete" on ledger.ledgers
  for delete using (owner_id = auth.uid());

drop policy if exists "members_select" on ledger.ledger_members;
create policy "members_select" on ledger.ledger_members
  for select using (user_id = auth.uid() or ledger.is_ledger_admin(ledger_id));
drop policy if exists "members_insert" on ledger.ledger_members;
create policy "members_insert" on ledger.ledger_members
  for insert with check (ledger.is_ledger_admin(ledger_id));
drop policy if exists "members_update" on ledger.ledger_members;
create policy "members_update" on ledger.ledger_members
  for update using (ledger.is_ledger_admin(ledger_id))
  with check (ledger.is_ledger_admin(ledger_id));
drop policy if exists "members_delete" on ledger.ledger_members;
create policy "members_delete" on ledger.ledger_members
  for delete using (ledger.is_ledger_admin(ledger_id));

drop policy if exists "txns_select" on ledger.transactions;
create policy "txns_select" on ledger.transactions
  for select using (user_id = auth.uid() or ledger.is_ledger_member(ledger_id));
drop policy if exists "txns_insert" on ledger.transactions;
create policy "txns_insert" on ledger.transactions
  for insert with check (user_id = auth.uid() and ledger.is_ledger_member(ledger_id));
drop policy if exists "txns_update" on ledger.transactions;
create policy "txns_update" on ledger.transactions
  for update using (user_id = auth.uid())
  with check (user_id = auth.uid() and ledger.is_ledger_member(ledger_id));
drop policy if exists "txns_delete" on ledger.transactions;
create policy "txns_delete" on ledger.transactions
  for delete using (user_id = auth.uid());

drop policy if exists "txn_tags_all" on ledger.transaction_tags;
create policy "txn_tags_all" on ledger.transaction_tags
  for all using (ledger.can_access_transaction(transaction_id))
  with check (ledger.can_access_transaction(transaction_id));

drop policy if exists "txn_revisions_select" on ledger.transaction_revisions;
create policy "txn_revisions_select" on ledger.transaction_revisions
  for select using (owner_id = auth.uid());
drop policy if exists "txn_revisions_insert" on ledger.transaction_revisions;
create policy "txn_revisions_insert" on ledger.transaction_revisions
  for insert with check (owner_id = auth.uid());

-- 22) 授予 Schema、表、序列、函数权限 ----------------------------------------
grant usage on schema ledger to anon, authenticated, service_role;
grant select, insert, update, delete on all tables in schema ledger to authenticated, service_role;
grant usage, select on all sequences in schema ledger to authenticated, service_role;
grant execute on all functions in schema ledger to authenticated, service_role;
