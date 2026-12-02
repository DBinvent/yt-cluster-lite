/* SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com) */
/*
 * session.c - [session-lock] a pooled connection entered for one person.
 *
 * ytproxy's rls mode (yt-cluster secrets.md P3a): ytproxy logs in as a role of its own, and on a
 * connection it hands to a person it calls yt_session_enter(role, claims) - the person's role,
 * mapped by signon, set as SET ROLE sets it, and the person's labac claims (groups, ids, levels)
 * put into yt_cluster.labac_subject, which labac's policies read. Both stay locked until
 * yt_session_leave(code) with the one-time code yt_session_enter returned to ytproxy alone:
 *
 *  - the claims are set by yt_session_enter only (the setting's check hook): no client can write
 *    them, so nothing signs them and no key is needed in the database;
 *  - while entered, SET ROLE, RESET ROLE, SET SESSION AUTHORIZATION, RESET ALL and DISCARD are
 *    refused (the utility hook), and a role changed any other way - set_config('role', ...) in a
 *    function - ends the session at the next statement parsed or plan started, a cached plan of a
 *    function's loop among them (the post-parse and executor-start hooks; review 2026-11-26);
 *  - enter and leave run outside a transaction block, and an enter whose transaction aborts -
 *    its role and claims rolled back with it - leaves the session unentered (the xact callback);
 *  - a wrong code ends the session: the code is 256 random bits, guessed only by trying.
 *
 * yt_session_enter is revoked from PUBLIC: granted to ytproxy's login, it is not a person's to
 * call, even on a direct connection. yt_session_leave is anyone's: the code is what it asks.
 */
#include "yt_cluster.h"

#include "access/xact.h"
#include "executor/executor.h"
#include "miscadmin.h"
#include "nodes/parsenodes.h"
#include "parser/analyze.h"
#include "utils/builtins.h"
#include "utils/guc.h"
#include "utils/jsonb.h"

#include <string.h>

/* the labac claims of the person entered, as JSON; empty when none */
static char *g_subject = NULL;
/* entered: the role and the session user it was entered with, and its code */
static bool g_locked = false;
static Oid  g_role = InvalidOid;
static Oid  g_session = InvalidOid;
static char g_code[65];
/* yt_session_enter or yt_session_leave is setting the claims now */
static bool g_set_ok = false;

/* yt_session_enter ran in the transaction under way: undone with it if it aborts */
static bool g_entering = false;

static post_parse_analyze_hook_type prev_post_parse_analyze = NULL;
static ExecutorStart_hook_type prev_executor_start = NULL;

/* [session-lock] the claims are set by yt_session_enter and yt_session_leave only; unentered, the
 * default - empty - comes back as DISCARD ALL or RESET ALL brings it */
static bool
check_subject(char **newval, void **extra, GucSource source)
{
    if (g_set_ok)
        return true;
    if (!g_locked && (*newval == NULL || (*newval)[0] == '\0'))
        return true;
    /* the primary message, so a terse client says it too (the nightly of 2026-11-27, 34c L2, L6) */
    GUC_check_errmsg("yt_cluster.labac_subject is set by yt_session_enter only");
    return false;
}

/* [session-lock] entered: the role and the session user are the ones entered, or the session ends */
static void
session_check(void)
{
    if (g_locked && (GetUserId() != g_role || GetSessionUserId() != g_session))
        ereport(FATAL,
                (errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
                 errmsg("yt_session: the role changed while the session was entered - the connection is closed")));
}

/* PostgreSQL 19 hands the hook a const JumbleState */
#if PG_VERSION_NUM >= 190000
#define YT_JUMBLE const JumbleState
#else
#define YT_JUMBLE JumbleState
#endif

static void
session_post_parse_analyze(ParseState *pstate, Query *query, YT_JUMBLE *jstate)
{
    if (prev_post_parse_analyze)
        prev_post_parse_analyze(pstate, query, jstate);
    session_check();
}

/* [session-lock] every plan as it starts - a function's cached plans, which are not parsed again */
static void
session_executor_start(QueryDesc *queryDesc, int eflags)
{
    session_check();
    if (prev_executor_start)
        prev_executor_start(queryDesc, eflags);
    else
        standard_ExecutorStart(queryDesc, eflags);
}

/* [session-lock] an enter whose transaction aborts: the role and the claims went back with it, so
 * the lock goes too - the session is as before the enter; one that commits stands */
static void
session_xact_callback(XactEvent event, void *arg)
{
    if (!g_entering)
        return;
    if (event == XACT_EVENT_ABORT || event == XACT_EVENT_PARALLEL_ABORT)
    {
        g_locked = false;
        memset(g_code, 0, sizeof(g_code));
        g_entering = false;
    }
    else if (event == XACT_EVENT_COMMIT || event == XACT_EVENT_PARALLEL_COMMIT || event == XACT_EVENT_PREPARE)
        g_entering = false;
}

/* [session-lock] from the extension's utility hook: entered, nothing that changes the role, the
 * claims or every setting at once */
void
yt_session_utility(Node *parsetree)
{
    session_check();
    if (!g_locked || parsetree == NULL)
        return;
    if (IsA(parsetree, DiscardStmt))
        ereport(ERROR,
                (errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
                 errmsg("yt_session: DISCARD is refused while the session is entered")));
    if (IsA(parsetree, VariableSetStmt))
    {
        VariableSetStmt *s = (VariableSetStmt *) parsetree;

        if (s->kind == VAR_RESET_ALL
            || (s->name != NULL
                && (pg_strcasecmp(s->name, "role") == 0
                    || pg_strcasecmp(s->name, "session_authorization") == 0
                    || pg_strcasecmp(s->name, "yt_cluster.labac_subject") == 0)))
            ereport(ERROR,
                    (errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
                     errmsg("yt_session: %s is refused while the session is entered",
                            s->kind == VAR_RESET_ALL ? "RESET ALL" : s->name)));
    }
}

/* the claims set or cleared, by this file only */
static void
set_subject(const char *claims)
{
    PG_TRY();
    {
        g_set_ok = true;
        (void) set_config_option("yt_cluster.labac_subject", claims, PGC_USERSET, PGC_S_SESSION,
                                 GUC_ACTION_SET, true, 0, false);
    }
    PG_FINALLY();
    {
        g_set_ok = false;
    }
    PG_END_TRY();
}

/* compared in time that does not depend on where the two differ */
static bool
code_equal(const char *a, const char *b)
{
    size_t      la = strlen(a);
    size_t      lb = strlen(b);
    unsigned char d = (unsigned char) (la != lb);
    size_t      i;

    for (i = 0; i < la && i < lb; i++)
        d |= (unsigned char) (a[i] ^ b[i]);
    return d == 0;
}

PG_FUNCTION_INFO_V1(yt_session_enter);
PG_FUNCTION_INFO_V1(yt_session_leave);

/*
 * yt_session_enter(role, claims) - the person's role (as SET ROLE), its labac claims, both locked;
 * returns the one-time code yt_session_leave takes
 */
Datum
yt_session_enter(PG_FUNCTION_ARGS)
{
    char       *role;
    char       *claims;
    uint8       raw[32];
    int         i;

    if (PG_ARGISNULL(0))
        ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED), errmsg("yt_session_enter: no role")));
    if (g_locked)
        ereport(ERROR,
                (errcode(ERRCODE_INVALID_TRANSACTION_STATE),
                 errmsg("yt_session_enter: the session is entered already - yt_session_leave first")));
    /* a transaction block could roll the role and the claims back under the lock */
    if (IsTransactionBlock())
        ereport(ERROR,
                (errcode(ERRCODE_ACTIVE_SQL_TRANSACTION),
                 errmsg("yt_session_enter: outside a transaction block only")));
    role = text_to_cstring(PG_GETARG_TEXT_PP(0));
    claims = PG_ARGISNULL(1) ? pstrdup("") : text_to_cstring(PG_GETARG_TEXT_PP(1));
    /* the claims are JSON, or the call is refused - labac's policies read them as jsonb */
    if (claims[0] != '\0')
        (void) DirectFunctionCall1(jsonb_in, CStringGetDatum(claims));
    if (!pg_strong_random(raw, sizeof(raw)))
        ereport(ERROR, (errcode(ERRCODE_INTERNAL_ERROR), errmsg("yt_session_enter: no randomness for the code")));

    /* SET ROLE, with its own check: the login must be a member with SET */
    (void) set_config_option("role", role, PGC_USERSET, PGC_S_SESSION, GUC_ACTION_SET, true, 0, false);
    set_subject(claims);

    for (i = 0; i < (int) sizeof(raw); i++)
        snprintf(g_code + 2 * i, 3, "%02x", raw[i]);
    memset(raw, 0, sizeof(raw));
    g_role = GetUserId();
    g_session = GetSessionUserId();
    g_locked = true;
    g_entering = true;
    PG_RETURN_TEXT_P(cstring_to_text(g_code));
}

/*
 * yt_session_leave(code) - the claims cleared and the role reset (RESET ROLE), with the code
 * yt_session_enter returned; not entered: nothing to do. A wrong code ends the session.
 */
Datum
yt_session_leave(PG_FUNCTION_ARGS)
{
    char       *code = text_to_cstring(PG_GETARG_TEXT_PP(0));

    if (!g_locked)
        PG_RETURN_VOID();
    if (IsTransactionBlock())
        ereport(ERROR,
                (errcode(ERRCODE_ACTIVE_SQL_TRANSACTION),
                 errmsg("yt_session_leave: outside a transaction block only")));
    if (!code_equal(code, g_code))
        ereport(FATAL,
                (errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
                 errmsg("yt_session_leave: not the code this session was entered with - the connection is closed")));
    g_locked = false;
    memset(g_code, 0, sizeof(g_code));
    set_subject("");
    (void) set_config_option("role", "none", PGC_USERSET, PGC_S_SESSION, GUC_ACTION_SET, true, 0, false);
    PG_RETURN_VOID();
}

/* [session-lock] the claims' setting and the post-parse check, from _PG_init */
void
yt_session_init(void)
{
    DefineCustomStringVariable("yt_cluster.labac_subject",
                               "The labac claims of the person this session is entered for.",
                               "Set by yt_session_enter only (ytproxy's rls mode): what labac's "
                               "policies read. Empty: no person, no row of a labac table.",
                               &g_subject,
                               "",
                               PGC_USERSET,
                               GUC_NOT_IN_SAMPLE | GUC_DISALLOW_IN_FILE,
                               check_subject, NULL, NULL);
    prev_post_parse_analyze = post_parse_analyze_hook;
    post_parse_analyze_hook = session_post_parse_analyze;
    prev_executor_start = ExecutorStart_hook;
    ExecutorStart_hook = session_executor_start;
    RegisterXactCallback(session_xact_callback, NULL);
}

void
yt_session_fini(void)
{
    post_parse_analyze_hook = prev_post_parse_analyze;
    ExecutorStart_hook = prev_executor_start;
    UnregisterXactCallback(session_xact_callback, NULL);
}
