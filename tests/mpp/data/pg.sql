-- The data of the mpp suite, loaded on EVERY node by up.sh before ytserv starts
-- (psql -v node_index=0|1|2 -v node_uuid=<this node's uuid>). Deterministic: the
-- functions gen.* make each table whole, the same on every node; a node keeps all
-- of a whole table and its own third (id % 3 = node_index) of a sharded one.
-- data/ref.sql copies every table whole into schema ref on yt1: the answer a
-- statement over the nodes must give is that statement's over ref.
--
-- Whole on every node (synced, not sharded): read in ranges over the nodes
--   shop.customers   text with NULL, '', the text \N, quotes, commas, newlines
--   shop.orders      numeric(10,2), dates
--   shop.big         the cancel check: a join too big to finish, rows wide enough
--                    that a holder is still reading when it is cancelled
-- Pinned shards (module A shard=owner; outer=pin): each holder counts its own rows
--   shop.clicks      timestamptz, integers
--   shop.events      numeric(12,2), timestamp, boolean, double precision
-- A ring-hash shard (shard=id; outer=reject): owners follow the live ring - refused
--   shop.refunds

set client_min_messages = warning;
drop schema if exists shop cascade;
drop schema if exists gen cascade;
create schema shop;
create schema gen;

create function gen.customers() returns table (id int, name text, country text, created_at date, vip boolean, note text)
language sql immutable as $$
    select g, 'customer ' || g, (array['US','DE','FR','JP','BR'])[g % 5 + 1],
           date '2025-01-01' + (g * 3) % 365, g % 7 = 0,
           case g % 6 when 0 then null when 1 then '' when 2 then '\N' when 3 then 'a,b "quoted"'
                      when 4 then E'two\nlines' else 'plain' end
    from generate_series(1, 300) g
$$;

create function gen.orders() returns table (id int, customer_id int, order_date date, amount numeric, status text)
language sql immutable as $$
    select g, (g * 7) % 300 + 1, date '2026-01-01' + g % 120, ((g * 37) % 10000) / 100.0 + 1,
           (array['new','paid','shipped','delivered','cancelled'])[g % 5 + 1]
    from generate_series(1, 3000) g
$$;

create function gen.clicks() returns table (id bigint, customer_id int, page text, button text, at timestamptz, ms int)
language sql immutable as $$
    select g, ((g * 11) % 300 + 1)::int, (array['/home','/search','/product','/cart','/checkout'])[(g * 3) % 5 + 1],
           (array['buy','buy','add','add','add','share'])[g % 6 + 1],
           timestamptz '2026-02-01 00:00:00+00' + make_interval(secs => g * 37), ((g * 13) % 500)::int
    from generate_series(1::bigint, 6000) g
$$;

create function gen.events() returns table (id bigint, click_id bigint, kind text, amount numeric, at timestamp, flag boolean, ratio double precision)
language sql immutable as $$
    select g, (g * 5) % 6000 + 1, (array['view','view','cart','buy','refund'])[g % 5 + 1],
           ((g * 91) % 50000) / 100.0, timestamp '2026-03-01 00:00:00' + make_interval(mins => g::int),
           g % 4 <> 0, g / 8.0
    from generate_series(1::bigint, 9000) g
$$;

create table shop.customers (
    id         int primary key,
    name       text not null,
    country    text not null,
    created_at date not null,
    vip        boolean not null,
    note       text
);
create table shop.orders (
    id          int primary key,
    customer_id int not null,
    order_date  date not null,
    amount      numeric(10,2) not null,
    status      text not null
);
create table shop.big (
    id  bigint primary key,
    v   int not null,
    pad text not null
);
create table shop.clicks (
    id          bigint primary key,
    owner       uuid not null,
    customer_id int not null,
    page        text not null,
    button      text not null,
    at          timestamptz not null,
    ms          int not null
);
create table shop.events (
    id       bigint primary key,
    owner    uuid not null,
    click_id bigint not null,
    kind     text not null,
    amount   numeric(12,2) not null,
    at       timestamp not null,
    flag     boolean not null,
    ratio    double precision not null
);
create table shop.refunds (
    id     bigint primary key,
    amount numeric(10,2) not null
);

insert into shop.customers select * from gen.customers();
insert into shop.orders select * from gen.orders();
insert into shop.big select g, g % 4, repeat('x', 200) from generate_series(1, 1000000) g;
insert into shop.clicks (id, owner, customer_id, page, button, at, ms)
select id, :'node_uuid', customer_id, page, button, at, ms from gen.clicks() where id % 3 = :node_index;
insert into shop.events (id, owner, click_id, kind, amount, at, flag, ratio)
select id, :'node_uuid', click_id, kind, amount, at, flag, ratio from gen.events() where id % 3 = :node_index;
insert into shop.refunds select g, (g % 200) + 0.5 from generate_series(1, 300) g where g % 3 = :node_index;

-- What the model is told besides names and types (the round with the model)
comment on table shop.customers is 'customers of the web shop: one row per customer';
comment on table shop.orders is 'orders of the web shop: one row per order, amount = what it cost';
comment on table shop.clicks is 'button clicks on the web shop pages: one row per click, ms = time to the click';
comment on table shop.events is 'events of the web shop: one row per event, kind = view, cart, buy or refund';
comment on table shop.refunds is 'refunds paid to customers: one row per refund';
comment on table shop.big is 'a synthetic table for load tests';

-- a role that reads two of the tables only; the nodes read as the caller
do $$ begin
    if not exists (select 1 from pg_roles where rolname = 'mpp_reader') then create role mpp_reader nologin; end if;
end $$;
grant usage on schema shop to mpp_reader;
grant select on shop.customers, shop.clicks to mpp_reader;
grant execute on function public.yt_llm_query(text, int, int) to mpp_reader;

analyze shop.customers, shop.orders, shop.big, shop.clicks, shop.events, shop.refunds;

select 'customers' t, count(*) from shop.customers
union all select 'orders', count(*) from shop.orders
union all select 'big', count(*) from shop.big
union all select 'clicks (this node''s third)', count(*) from shop.clicks
union all select 'events (this node''s third)', count(*) from shop.events
union all select 'refunds (this node''s third)', count(*) from shop.refunds;
