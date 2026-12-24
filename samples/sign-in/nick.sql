-- SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
-- Nicks your users choose on their devices, approved by your function (nick.py). Run as your database's owner.

-- what a user's device writes, and the answer it reads: opened to the devices by its owner column, user_id
create table if not exists public.profile (
    user_id text primary key,
    nick text not null,
    answer text not null default ''      -- '' asks; then `approved`, `taken` or `not allowed`
);

-- the nicks given, one user each. Never opened to the devices: a user may write anything into its own row above, an
-- answer too, so this is the table you go by
create table if not exists public.nick (
    nick text primary key,               -- in lower case
    user_id text not null unique
);
