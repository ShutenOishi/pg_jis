#include "postgres.h"
#include "access/htup_details.h"
#include "catalog/pg_class.h"
#include "catalog/pg_namespace_d.h"
#include "catalog/pg_type_d.h"
#include "executor/spi.h"
#include "pg_jis_fmgr.h"
#include "pg_jis_profile.h"
#include "funcapi.h"
#include "mb/pg_wchar.h"
#include "miscadmin.h"
#include "storage/lmgr.h"
#include "utils/builtins.h"
#include "utils/lsyscache.h"
#include "utils/tuplestore.h"
#include "pg_jis_table_limits.h"

#define AUDIT_BATCH 64
#define AUDIT_PRINT_MAX 10000

typedef struct AuditRule
{
    const char *key;
    const char *value;
    int klen;
    int vlen;
    bool conflicted;
} AuditRule;

typedef struct AuditFinding
{
    const char *code;
    const AuditRule *rule;
    const AuditRule *value_rule;
    int count;
    int first_invalid_scalar;
    bool blocks;
} AuditFinding;

typedef struct AuditState
{
    AuditRule *rules;
    int nrules;
    int rule_cap;
    AuditFinding *findings;
    int nfindings;
    int finding_cap;
    int blocked;
    int bad[5];
} AuditState;

static int
byte_cmp(const char *a, int alen, const char *b, int blen)
{
    int c = memcmp(a, b, Min(alen, blen));
    return c != 0 ? c : alen - blen;
}

static int
rule_cmp(const void *left, const void *right)
{
    const AuditRule *a = left, *b = right;
    int c = byte_cmp(a->key, a->klen, b->key, b->klen);
    return c != 0 ? c : byte_cmp(a->value, a->vlen, b->value, b->vlen);
}

static AuditFinding *
finding(AuditState *s, const char *code, const AuditRule *rule, int count, bool blocks)
{
    AuditFinding *out;
    if (!count)
        return NULL;
    if (s->nfindings == s->finding_cap)
    {
        s->finding_cap = s->finding_cap ? s->finding_cap * 2 : 32;
        s->findings = s->findings ? repalloc(s->findings, sizeof(*out) * s->finding_cap) :
            palloc(sizeof(*out) * s->finding_cap);
    }
    out = &s->findings[s->nfindings++];
    out->code = code;
    out->rule = out->value_rule = rule;
    out->count = count;
    out->first_invalid_scalar = 0;
    out->blocks = blocks;
    if (blocks)
        ++s->blocked;
    return out;
}

static void
check_audit_column(Oid table, const char *col)
{
    AttrNumber n = get_attnum(table, col);
    Oid type;
    if (n <= 0)
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_COLUMN),
                        errmsg("pg_jis audit column does not exist")));
    type = get_atttype(table, n);
    if (type != TEXTOID && type != VARCHAROID)
        ereport(ERROR, (errcode(ERRCODE_DATATYPE_MISMATCH),
                        errmsg("pg_jis audit columns must be text or varchar")));
}

static void
audit_read(AuditState *s, Oid table, const char *key, const char *value)
{
    Oid schema = get_rel_namespace(table);
    const char *relation, *nspname, *qkey;
    char *query, *target_expr;
    MemoryContext caller = CurrentMemoryContext;
    Portal cursor;
    int rows = 0, bytes = 0;

    if (!OidIsValid(schema))
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_TABLE),
                        errmsg("pg_jis audit table no longer exists")));
    LockDatabaseObject(NamespaceRelationId, schema, 0, AccessShareLock);
    LockRelationOid(table, AccessShareLock);
    relation = get_rel_name(table);
    nspname = get_namespace_name(schema);
    if (!relation || !nspname || get_rel_namespace(table) != schema)
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_TABLE),
                        errmsg("pg_jis audit table changed during lookup")));
    if (get_rel_relkind(table) != RELKIND_RELATION)
        ereport(ERROR, (errcode(ERRCODE_WRONG_OBJECT_TYPE),
                        errmsg("pg_jis audit source must be an ordinary table")));
    check_audit_column(table, key);
    qkey = quote_identifier(key);
    if (value)
    {
        const char *qvalue;
        check_audit_column(table, value);
        qvalue = quote_identifier(value);
        target_expr = psprintf("CASE WHEN pg_catalog.octet_length(t.%s) OPERATOR(pg_catalog.<=) %d "
                               "THEN t.%s::pg_catalog.text END, pg_catalog.octet_length(t.%s)",
                               qvalue, PG_JIS_VALUE_BYTES, qvalue, qvalue);
    }
    else
        target_expr = "''::pg_catalog.text, 0::pg_catalog.int4";
    query = psprintf("SELECT CASE WHEN pg_catalog.octet_length(t.%s) OPERATOR(pg_catalog.<=) %d "
                     "THEN t.%s::pg_catalog.text END, pg_catalog.octet_length(t.%s), %s "
                     "FROM ONLY %s AS t LIMIT %d", qkey, PG_JIS_KEY_BYTES, qkey, qkey, target_expr,
                     quote_qualified_identifier(nspname, relation), PG_JIS_TABLE_ROWS + 1);
    if (SPI_connect() != SPI_OK_CONNECT)
        elog(ERROR, "could not connect to SPI");
    cursor = SPI_cursor_open_with_args(NULL, query, 0, NULL, NULL, NULL, true, 0);
    if (!PortalIsValid(cursor))
        elog(ERROR, "could not open pg_jis audit cursor");
    for (;;)
    {
        uint64 i;
        SPI_cursor_fetch(cursor, true, AUDIT_BATCH);
        if (!SPI_processed)
        {
            if (SPI_tuptable)
                SPI_freetuptable(SPI_tuptable);
            break;
        }
        for (i = 0; i < SPI_processed; ++i)
        {
            HeapTuple row = SPI_tuptable->vals[i];
            TupleDesc desc = SPI_tuptable->tupdesc;
            bool kn, vn, ignored;
            Datum kd = SPI_getbinval(row, desc, 2, &kn);
            Datum vd = SPI_getbinval(row, desc, 4, &vn);
            int kl = kn ? 0 : DatumGetInt32(kd);
            int vl = vn ? 0 : DatumGetInt32(vd);
            text *ks, *vs;
            MemoryContext old;
            AuditRule *rule;

            if (++rows > PG_JIS_TABLE_ROWS || kl > PG_JIS_TABLE_BYTES - bytes ||
                vl > PG_JIS_TABLE_BYTES - bytes - kl)
                ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                errmsg("pg_jis audit exceeds the table row or byte limit")));
            bytes += kl + vl;
            if (kn) ++s->bad[0];
            if (!kn && kl == 0) ++s->bad[1];
            if (vn) ++s->bad[2];
            if (kl > PG_JIS_KEY_BYTES) ++s->bad[3];
            if (vl > PG_JIS_VALUE_BYTES) ++s->bad[4];
            if (kn || vn || kl == 0 || kl > PG_JIS_KEY_BYTES || vl > PG_JIS_VALUE_BYTES)
                continue;
            ks = DatumGetTextPP(SPI_getbinval(row, desc, 1, &ignored));
            vs = DatumGetTextPP(SPI_getbinval(row, desc, 3, &ignored));
            old = MemoryContextSwitchTo(caller);
            if (s->nrules == s->rule_cap)
            {
                s->rule_cap = s->rule_cap ? 2 * s->rule_cap : 64;
                s->rules = s->rules ? repalloc(s->rules, sizeof(*rule) * s->rule_cap) :
                    palloc(sizeof(*rule) * s->rule_cap);
            }
            rule = &s->rules[s->nrules++];
            rule->key = pnstrdup(VARDATA_ANY(ks), kl);
            rule->value = pnstrdup(VARDATA_ANY(vs), vl);
            rule->klen = kl;
            rule->vlen = vl;
            rule->conflicted = false;
            MemoryContextSwitchTo(old);
        }
        SPI_freetuptable(SPI_tuptable);
        CHECK_FOR_INTERRUPTS();
    }
    SPI_cursor_close(cursor);
    SPI_finish();
}

static int
audit_lookup(const AuditRule *rules, int n, const char *k, int len)
{
    int lo = 0, hi = n;
    while (lo < hi)
    {
        int mid = lo + (hi - lo) / 2;
        if (byte_cmp(rules[mid].key, rules[mid].klen, k, len) < 0)
            lo = mid + 1;
        else
            hi = mid;
    }
    if (lo == n || byte_cmp(rules[lo].key, rules[lo].klen, k, len))
        return -1;
    return lo;
}

/* A finite exact-key graph. A conflicting successor has no unique
 * terminal; only actual cycle members are emitted as cycle findings. */
static int *
audit_chains(AuditState *s, const AuditRule *rules, int n)
{
    enum { UNKNOWN = -1, UNVISITED = -2, ACTIVE = -3 };
    int *next = palloc(sizeof(*next) * n);
    int *terminal = palloc(sizeof(*terminal) * n);
    int *path = palloc(sizeof(*path) * n);
    int i;

    for (i = 0; i < n; i++)
    {
        next[i] = rules[i].conflicted || rules[i].vlen > PG_JIS_KEY_BYTES ? -1 :
            audit_lookup(rules, n, rules[i].value, rules[i].vlen);
        terminal[i] = rules[i].conflicted ? UNKNOWN : UNVISITED;
        if ((i & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    for (i = 0; i < n; i++)
    {
        int node = i;
        int depth = 0;
        int resolved;

        while (terminal[node] == UNVISITED)
        {
            CHECK_FOR_INTERRUPTS();
            path[depth++] = node;
            terminal[node] = ACTIVE;
            if (next[node] < 0)
            {
                terminal[node] = node;
                break;
            }
            node = next[node];
        }
        resolved = terminal[node];
        if (resolved == ACTIVE)
        {
            int k = node;

            do
            {
                finding(s, next[k] == k ? "self_cycle" : "cycle", &rules[k], 1, true);
                k = next[k];
                CHECK_FOR_INTERRUPTS();
            } while (k != node);
            resolved = UNKNOWN;
        }
        while (depth > 0)
            terminal[path[--depth]] = resolved;
        if ((i & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    pfree(next);
    pfree(path);
    return terminal;
}

static void
audit_destinations(AuditState *s, const AuditRule *rules, int n,
                   const int *terminal, unsigned target, bool allow_ascii)
{
    /* Validate each shared terminal just once, even if many keys reach it. */
    int *results = palloc0(sizeof(*results) * n);
    int i;

    for (i = 0; i < n; i++)
    {
        const AuditRule *value_rule;
        int idx = terminal ? terminal[i] : i;
        int position;

        if ((i & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
        if (idx < 0 || rules[i].conflicted)
            continue;
        value_rule = &rules[idx];
        if (results[idx] == 0)
        {
            position = pg_jis_first_invalid_bytes(value_rule->value, value_rule->vlen,
                                                  target, allow_ascii);
            results[idx] = position > 0 ? position : -1;
        }
        position = results[idx];
        if (position > 0)
        {
            AuditFinding *out = finding(s, "out_of_range", &rules[i], 1, true);

            out->value_rule = value_rule;
            out->first_invalid_scalar = position;
        }
    }
    pfree(results);
}

static void
audit_group(AuditState *s, bool map, bool chain, unsigned target, bool allow_ascii)
{
    /* Findings from grouping retain pointers, so use a separate canonical array. */
    AuditRule *unique;
    int i, n = 0;

    finding(s, "null_key", NULL, s->bad[0], true);
    finding(s, "empty_key", NULL, s->bad[1], true);
    finding(s, "null_value", NULL, s->bad[2], true);
    finding(s, "oversize_key", NULL, s->bad[3], true);
    finding(s, "oversize_value", NULL, s->bad[4], true);
    if (!s->nrules)
        return;
    qsort(s->rules, s->nrules, sizeof(*s->rules), rule_cmp);
    unique = palloc(sizeof(*unique) * s->nrules);
    for (i = 0; i < s->nrules;)
    {
        int j = i + 1;
        const AuditRule *first = &s->rules[i];
        int variants = 1;
        int start = i;

        while (j < s->nrules &&
               !byte_cmp(first->key, first->klen, s->rules[j].key, s->rules[j].klen))
        {
            if (rule_cmp(&s->rules[j - 1], &s->rules[j]))
            {
                finding(s, "duplicate", &s->rules[start], j - start - 1, false);
                ++variants;
                start = j;
            }
            ++j;
        }
        finding(s, "duplicate", &s->rules[start], j - start - 1, false);
        if (variants > 1)
            finding(s, "conflicting_key", first, variants, true);
        unique[n] = *first;
        unique[n++].conflicted = variants > 1;
        i = j;
        CHECK_FOR_INTERRUPTS();
    }
    s->rules = unique;
    s->nrules = n;

    if (!map)
    {
        int edges = 0;

        /* Sorted unique keys share a trie path only with their adjacent prefix. */
        for (i = 0; i < n; ++i)
        {
            const AuditRule *cur = &unique[i];
            int shared = 0;

            if (i > 0)
            {
                const AuditRule *prev = &unique[i - 1];
                int limit = Min(cur->klen, prev->klen);

                while (shared < limit && cur->key[shared] == prev->key[shared])
                    ++shared;
            }
            edges += cur->klen - shared;
            if ((i & 4095) == 0)
                CHECK_FOR_INTERRUPTS();
        }
        if (edges > PG_JIS_CHARSET_EDGES)
            finding(s, "charset_trie_limit", NULL, edges - PG_JIS_CHARSET_EDGES, true);
    }
    else
    {
        int *terminal = chain ? audit_chains(s, unique, n) : NULL;

        if (target != 0)
            audit_destinations(s, unique, n, terminal, target, allow_ascii);
        if (terminal)
            pfree(terminal);
    }
}

static Datum
table_audit(FunctionCallInfo fcinfo, bool map, bool structure, bool degradation)
{
    ReturnSetInfo *ri = (ReturnSetInfo *) fcinfo->resultinfo;
    Oid table = PG_GETARG_OID(0);
    const char *key = NameStr(*PG_GETARG_NAME(1));
    const char *value = map ? NameStr(*PG_GETARG_NAME(2)) : NULL;
    int limit = structure ? 0 : PG_GETARG_INT32(degradation ? 6 : map ? 3 : 2);
    unsigned target = 0;
    bool allow_ascii = false;
    bool chain = map;
    AuditState state = {0};
    MemoryContext context;
    MemoryContext old;
    int i;

    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
    if (limit < 0 || limit > AUDIT_PRINT_MAX)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("audit example limit must be between 0 and %d", AUDIT_PRINT_MAX)));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    context = AllocSetContextCreate(CurrentMemoryContext, "pg_jis table audit",
                                    ALLOCSET_DEFAULT_SIZES);
    old = MemoryContextSwitchTo(context);
    audit_read(&state, table, key, value);
    if (degradation)
    {
        text *profile = PG_GETARG_TEXT_PP(3);

        target = pg_jis_parse_target(profile);
        allow_ascii = PG_GETARG_BOOL(4);
        chain = PG_GETARG_BOOL(5);
        PG_FREE_IF_COPY(profile, 3);
    }
    audit_group(&state, map, chain, target, allow_ascii);
    if (structure && state.blocked)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("cannot structure a table with invalid, conflicting, or cyclic entries"),
                        errhint("Run the corresponding pg_jis table audit first.")));
    if (structure)
    {
        for (i = 0; i < state.nrules; ++i)
        {
            const AuditRule *r = &state.rules[i];
            Datum vals[2] = {0};
            bool nulls[2] = {false};
            vals[0] = PointerGetDatum(cstring_to_text_with_len(r->key, r->klen));
            if (map)
                vals[1] = PointerGetDatum(cstring_to_text_with_len(r->value, r->vlen));
            tuplestore_putvalues(ri->setResult, ri->setDesc, vals, nulls);
            pfree(DatumGetPointer(vals[0]));
            if (map)
                pfree(DatumGetPointer(vals[1]));
            CHECK_FOR_INTERRUPTS();
        }
    }
    else
    {
        Datum summary[7] = {CStringGetTextDatum("summary"), 0, 0, 0,
                            Int32GetDatum(state.nfindings), BoolGetDatum(!state.blocked), 0};
        bool sn[7] = {false, true, true, true, false, false, true};

        tuplestore_putvalues(ri->setResult, ri->setDesc, summary, sn);
        for (i = 0; i < Min(state.nfindings, limit); ++i)
        {
            const AuditFinding *f = &state.findings[i];
            Datum vals[7] = {CStringGetTextDatum(f->code), 0, 0, Int32GetDatum(f->count),
                             Int32GetDatum(state.nfindings), BoolGetDatum(!state.blocked),
                             Int32GetDatum(f->first_invalid_scalar)};
            bool nulls[7] = {false, !f->rule, !f->rule || !map, false, false, false,
                             f->first_invalid_scalar == 0};
            if (f->rule)
            {
                vals[1] = PointerGetDatum(cstring_to_text_with_len(f->rule->key, f->rule->klen));
                if (map)
                    vals[2] = PointerGetDatum(cstring_to_text_with_len(f->value_rule->value, f->value_rule->vlen));
            }
            tuplestore_putvalues(ri->setResult, ri->setDesc, vals, nulls);
        }
    }
    MemoryContextSwitchTo(old);
    MemoryContextDelete(context);
    PG_RETURN_NULL();
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_audit_charset_table);
Datum pg_jis_audit_charset_table(PG_FUNCTION_ARGS)
{
    return table_audit(fcinfo, false, false, false);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_audit_map_table);
Datum pg_jis_audit_map_table(PG_FUNCTION_ARGS)
{
    return table_audit(fcinfo, true, false, false);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_structured_charset);
Datum pg_jis_structured_charset(PG_FUNCTION_ARGS)
{
    return table_audit(fcinfo, false, true, false);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_structured_map);
Datum pg_jis_structured_map(PG_FUNCTION_ARGS)
{
    return table_audit(fcinfo, true, true, false);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_audit_degrade_table);
Datum
pg_jis_audit_degrade_table(PG_FUNCTION_ARGS)
{
    return table_audit(fcinfo, true, false, true);
}
