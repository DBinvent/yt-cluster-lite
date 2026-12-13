-- Grading helpers for test.sh, created per psql session (pg_temp). Every check
-- prints one line, PASS|FAIL <label>.<check>: ..., which test.sh counts.
--
-- A result is a SET of rows, each row its values in column order joined by '|'
-- (NULL as <null>): column names do not matter, row order does not. Both sides
-- are typed rows of this session - the nodes' answer typed by its column_desc
-- (as yt_llm() does), the reference by PostgreSQL - so a value prints the same
-- way on both when it is the same value.

-- the rows of `stmt` run here with search_path `path` (ref: the whole tables on yt1),
-- a name qualified by shop read in ref too
CREATE FUNCTION pg_temp.ref_rows(stmt text, path text) RETURNS text[] LANGUAGE plpgsql AS $f$
DECLARE w text[]; old text := current_setting('search_path');
BEGIN
    PERFORM set_config('search_path', path, true);
    EXECUTE format('SELECT array_agg(s ORDER BY s) FROM (SELECT (SELECT string_agg(coalesce(v, ''<null>''), ''|'' ORDER BY i)
                      FROM json_each_text(row_to_json(t)) WITH ORDINALITY x(k, v, i)) AS s FROM (%s) t) a',
                   regexp_replace(stmt, '\mshop\.', 'ref.', 'g')) INTO w;
    PERFORM set_config('search_path', old, true);
    RETURN coalesce(w, '{}');
END $f$;

-- the rows of a page of the nodes' answer, typed by its column_desc
CREATE FUNCTION pg_temp.page_rows(d json) RETURNS text[] LANGUAGE plpgsql AS $f$
DECLARE w text[]; defs text;
BEGIN
    SELECT string_agg(format('%I %s', n, t), ', ' ORDER BY i) INTO defs
      FROM json_array_elements_text(d->'column_names') WITH ORDINALITY AS a(n, i)
      JOIN json_array_elements_text(d->'column_desc') WITH ORDINALITY AS b(t, j) ON i = j;
    EXECUTE format('SELECT array_agg(s ORDER BY s) FROM (SELECT (SELECT string_agg(coalesce(v, ''<null>''), ''|'' ORDER BY i)
                      FROM json_each_text(row_to_json(t)) WITH ORDINALITY x(k, v, i)) AS s
                      FROM json_to_recordset($1) AS t(%s)) a', defs) INTO w USING d->'data';
    RETURN coalesce(w, '{}');
END $f$;

-- the nodes the plan of an answer reads on
CREATE FUNCTION pg_temp.plan_nodes(s json) RETURNS int LANGUAGE sql AS $f$
    SELECT count(DISTINCT p->>'node')::int FROM json_array_elements(s->'plan'->'tables') t, json_array_elements(t->'parts') p
$f$;

-- 'sql: <stmt>' run over the nodes as written (no model asked): the statement answer
-- is df with a plan of engine mpp on `nodes` nodes, and a page of its rows is the
-- statement's over ref. `note`, when given, must be in the page's notes.
CREATE FUNCTION pg_temp.run_sql(label text, stmt text, nodes int, note text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
    t0   timestamptz := clock_timestamp();
    s    json;
    d    json;
    got  text[];
    want text[];
    secs numeric;
BEGIN
    BEGIN
        s := yt_llm_query('sql: ' || stmt);
    EXCEPTION WHEN query_canceled OR others THEN
        RAISE NOTICE 'FAIL %.plan: %', label, SQLERRM;
        RETURN;
    END;
    RAISE NOTICE '%', format('%s %s.plan: %s, engine %s, on %s node(s) (want %s): %s',
        CASE WHEN s->>'type' = 'df' AND s->>'sql' = stmt AND s->'plan'->>'engine' = 'mpp'
                  AND pg_temp.plan_nodes(s) = nodes THEN 'PASS' ELSE 'FAIL' END,
        label, s->>'type', coalesce(s->'plan'->>'engine', '-'), pg_temp.plan_nodes(s), nodes, stmt);
    RAISE NOTICE 'INFO %.parts: %', label, (SELECT string_agg(t->>'name' || ': ' || (SELECT string_agg(left(p->>'node', 8)
        || ' ' || coalesce(p->>'where', ''), ', ') FROM json_array_elements(t->'parts') p), '; ')
        FROM json_array_elements(s->'plan'->'tables') t);
    t0 := clock_timestamp();
    BEGIN
        d := yt_llm_query('sql: ' || stmt, 0, 10000);
        secs := round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1);
        got := pg_temp.page_rows(d);
        want := pg_temp.ref_rows(stmt, 'ref, public');
        IF d->>'type' = 'data' AND d->>'engine' = 'df' AND got = want THEN
            RAISE NOTICE 'PASS %.rows: % rows, the same as over ref, columns % %, % s', label, d->>'total_rows',
                d->'column_names', d->'column_desc', secs;
        ELSE
            RAISE NOTICE 'FAIL %.rows: type % engine %, % s: got % want %', label, d->>'type', d->>'engine', secs,
                left(got::text, 600), left(want::text, 600);
            RETURN;
        END IF;
        IF note IS NOT NULL THEN
            RAISE NOTICE '%', format('%s %s.note: the answer says: %s', CASE WHEN coalesce(s->>'notes', '') || coalesce(d->>'notes', '')
                LIKE '%' || note || '%' THEN 'PASS' ELSE 'FAIL' END, label, coalesce(d->>'notes', s->>'notes', '(no notes)'));
        END IF;
    EXCEPTION WHEN query_canceled OR others THEN
        RAISE NOTICE 'FAIL %.rows: %', label, SQLERRM;
    END;
END $f$;

-- yt_llm(), the function a user calls, typed by the caller: its rows are the statement's over ref
CREATE FUNCTION pg_temp.typed(label text, stmt text, defs text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE got text[]; want text[];
BEGIN
    EXECUTE format('SELECT array_agg(s ORDER BY s) FROM (SELECT (SELECT string_agg(coalesce(v, ''<null>''), ''|'' ORDER BY i)
                      FROM json_each_text(row_to_json(t)) WITH ORDINALITY x(k, v, i)) AS s FROM yt_llm($1) AS t(%s)) a', defs)
       INTO got USING 'sql: ' || stmt;
    want := pg_temp.ref_rows(stmt, 'ref, public');
    RAISE NOTICE '%', format('%s %s.yt_llm: AS t(%s): %s rows%s', CASE WHEN coalesce(got, '{}') = want THEN 'PASS' ELSE 'FAIL' END,
        label, defs, coalesce(cardinality(got), 0),
        CASE WHEN coalesce(got, '{}') = want THEN '' ELSE format(' - got %s want %s', left(got::text, 400), left(want::text, 400)) END);
EXCEPTION WHEN query_canceled OR others THEN
    RAISE NOTICE 'FAIL %.yt_llm: %', label, SQLERRM;
END $f$;

-- A question or statement the node must refuse, with `expect` in the message: a refusal
-- is the right answer - never a partial number.
CREATE FUNCTION pg_temp.refused(label text, nl text, expect text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE s json;
BEGIN
    s := yt_llm_query(nl);
    RAISE NOTICE 'FAIL %.refused: answered instead (%): %', label, s->>'type', replace(s->>'sql', E'\n', ' ');
EXCEPTION WHEN query_canceled OR others THEN
    RAISE NOTICE '%', format('%s %s.refused: %s', CASE WHEN SQLERRM LIKE '%' || expect || '%'
        THEN 'PASS' ELSE 'FAIL' END, label, SQLERRM);
END $f$;

-- [model] A question the model writes the statement of. `engine`: where the node
-- must answer it - df (the nodes, plan engine mpp, `note` in its notes) or sql (this
-- node's PostgreSQL: every table of it whole here). The rows, whatever statement the
-- model wrote, must be that statement's over ref: the nodes read it right.
CREATE FUNCTION pg_temp.ask(label text, nl text, engine text, note text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
    t0   timestamptz := clock_timestamp();
    s    json;
    d    json;
    got  text[];
    want text[];
    secs numeric;
BEGIN
    BEGIN
        s := yt_llm_query(nl);
    EXCEPTION WHEN query_canceled OR others THEN
        RAISE NOTICE 'FAIL %.type: %', label, SQLERRM;
        RETURN;
    END;
    secs := round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1);
    RAISE NOTICE '%', format('%s %s.type: %s in %s s: %s', CASE WHEN s->>'type' = engine
        AND (engine <> 'df' OR s->'plan'->>'engine' = 'mpp') THEN 'PASS' ELSE 'FAIL' END,
        label, s->>'type', secs, replace(s->>'sql', E'\n', ' '));
    IF s->'notes' IS NOT NULL THEN
        RAISE NOTICE 'INFO %.notes: %', label, s->'notes';
    END IF;
    IF s->>'type' IS DISTINCT FROM engine THEN
        RETURN;
    END IF;
    BEGIN
        want := pg_temp.ref_rows(s->>'sql', 'ref, public');
    EXCEPTION WHEN others THEN
        RAISE NOTICE 'INFO %.ref: the model''s statement does not run over ref (%): not graded', label, SQLERRM;
        RETURN;
    END;
    t0 := clock_timestamp();
    BEGIN
        d := yt_llm_query(nl, 0, 10000);
        secs := round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1);
        got := pg_temp.page_rows(d);
        RAISE NOTICE '%', format('%s %s.rows: %s rows by %s, %s s%s', CASE WHEN d->>'engine' = engine AND got = want
            THEN 'PASS' ELSE 'FAIL' END, label, d->>'total_rows', d->>'engine', secs,
            CASE WHEN got = want THEN ', the same as over ref' ELSE format(' - got %s want %s', left(got::text, 400), left(want::text, 400)) END);
        IF note IS NOT NULL THEN
            RAISE NOTICE '%', format('%s %s.note: the answer says: %s', CASE WHEN coalesce(s->>'notes', '') || coalesce(d->>'notes', '')
                LIKE '%' || note || '%' THEN 'PASS' ELSE 'FAIL' END, label, coalesce(d->>'notes', s->>'notes', '(no notes)'));
        END IF;
    EXCEPTION WHEN query_canceled OR others THEN
        RAISE NOTICE 'FAIL %.rows: %', label, SQLERRM;
    END;
END $f$;
