-- The reference on yt1 (up.sh, after data/pg.sql): every table whole, in schema ref,
-- local - no module A row, so never synced and never on the lists the node reads.
-- A statement's answer over the nodes (search_path shop) must be its answer over
-- ref (search_path ref), row for row. shop.big is not here: its statement never ends.
set client_min_messages = warning;
drop schema if exists ref cascade;
create schema ref;
create table ref.customers (like shop.customers);
create table ref.orders (like shop.orders);
create table ref.clicks (like shop.clicks);
create table ref.events (like shop.events);
insert into ref.customers select * from shop.customers;
insert into ref.orders select * from shop.orders;
insert into ref.clicks (id, owner, customer_id, page, button, at, ms)
select id, :'node_uuid', customer_id, page, button, at, ms from gen.clicks();
insert into ref.events (id, owner, click_id, kind, amount, at, flag, ratio)
select id, :'node_uuid', click_id, kind, amount, at, flag, ratio from gen.events();
analyze ref.customers, ref.orders, ref.clicks, ref.events;
-- the role of the permission checks reads the same tables here as on the nodes
grant usage on schema ref to mpp_reader;
grant select on ref.customers, ref.clicks to mpp_reader;
select 'ref: clicks ' || (select count(*) from ref.clicks) || ', events ' || (select count(*) from ref.events);
