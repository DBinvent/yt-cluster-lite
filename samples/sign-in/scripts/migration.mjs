// SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
// Prints the tables Better Auth and its plugins need, as D1's SQL: migrations/0001_init.sql. After an upgrade of
// Better Auth: compare, and put what is new into a file of the next number - an applied one is never rewritten.
import { DatabaseSync } from "node:sqlite";
import { getMigrations } from "better-auth/db/migration";
import { makeAuth } from "../src/auth.mjs";

const auth = makeAuth({ database: new DatabaseSync(":memory:"), baseURL: "https://id.example.com", secret: "for the tables' names alone, no key" });
process.stdout.write((await (await getMigrations(auth.options)).compileMigrations()) + "\n");
