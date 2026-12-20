/* Included by pg_jis.c to share the repertoire scanner. */
#include "access/detoast.h"
#include "catalog/namespace.h"
#include "catalog/pg_class.h"
#include "catalog/pg_namespace_d.h"
#include "executor/spi.h"
#include "storage/lmgr.h"
#include "utils/lsyscache.h"
#include "utils/palloc.h"
#include "pg_jis_table_limits.h"

#define MAP_BATCH 64
#define MAP_BATCH_INPUT_LIMIT (32 * 1024 * 1024)
#define MAP_BATCH_ITEM_OUTPUT_LIMIT (8 * 1024 * 1024)
#define MAP_BATCH_OUTPUT_LIMIT (32 * 1024 * 1024)
#define MAP_BATCH_ITEM_LIMIT 10000
#define MAP_CHAIN_OUTPUT_LIMIT (32 * 1024 * 1024)

typedef struct ReplaceRule
{
    char *key;
    char *value;
    int key_len;
    int value_len;
} ReplaceRule;

static int
compare_rule(const void *left, const void *right)
{
    const ReplaceRule *a = left;
    const ReplaceRule *b = right;
    int shared = Min(a->key_len, b->key_len);
    int diff = memcmp(a->key, b->key, shared);

    return diff ? diff : a->key_len - b->key_len;
}

static char *
table_map_query(Oid relid, const char *src, const char *dst)
{
    Oid nsp = get_rel_namespace(relid);
    const char *relname;
    const char *nspname;
    const char *qsrc;
    const char *qdst;
    AttrNumber src_att;
    AttrNumber dst_att;
    Oid src_type;
    Oid dst_type;

    if (!OidIsValid(nsp))
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_TABLE),
                        errmsg("pg_jis mapping table does not exist")));

    /* Lock the schema name as well as the relation name before generating SQL. */
    LockDatabaseObject(NamespaceRelationId, nsp, 0, AccessShareLock);
    LockRelationOid(relid, AccessShareLock);
    if (get_rel_namespace(relid) != nsp ||
        (relname = get_rel_name(relid)) == NULL ||
        (nspname = get_namespace_name(nsp)) == NULL)
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_TABLE),
                        errmsg("pg_jis mapping table changed while acquiring its lock")));
    if (get_rel_relkind(relid) != RELKIND_RELATION)
        ereport(ERROR, (errcode(ERRCODE_WRONG_OBJECT_TYPE),
                        errmsg("pg_jis mapping source must be an ordinary table")));

    src_att = get_attnum(relid, src);
    dst_att = get_attnum(relid, dst);
    if (src_att <= 0 || dst_att <= 0)
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_COLUMN),
                        errmsg("pg_jis mapping columns must exist")));
    src_type = get_atttype(relid, src_att);
    dst_type = get_atttype(relid, dst_att);
    if ((src_type != TEXTOID && src_type != VARCHAROID) ||
        (dst_type != TEXTOID && dst_type != VARCHAROID))
        ereport(ERROR, (errcode(ERRCODE_DATATYPE_MISMATCH),
                        errmsg("pg_jis mapping columns must be text or varchar")));
    qsrc = quote_identifier(src);
    qdst = quote_identifier(dst);
    /* An oversized toasted field is not returned to SPI at all. Separate
       lengths distinguish genuine NULL from a clipped value. ONLY avoids
       inheriting arbitrary children or foreign scans. */
    return psprintf("SELECT CASE WHEN pg_catalog.octet_length(t.%s) OPERATOR(pg_catalog.<=) %d "
                    "THEN t.%s::pg_catalog.text END, "
                    "CASE WHEN pg_catalog.octet_length(t.%s) OPERATOR(pg_catalog.<=) %d "
                    "THEN t.%s::pg_catalog.text END, "
                    "pg_catalog.octet_length(t.%s), pg_catalog.octet_length(t.%s) "
                    "FROM ONLY %s AS t LIMIT %d",
                    qsrc, PG_JIS_KEY_BYTES, qsrc, qdst, PG_JIS_VALUE_BYTES, qdst,
                    qsrc, qdst, quote_qualified_identifier(nspname, relname),
                    PG_JIS_TABLE_ROWS + 1);
}

static ReplaceRule *
read_replace_rules(Oid relid, const char *src, const char *dst,
                   unsigned target, bool allow_ascii, int *count)
{
    char *sql = table_map_query(relid, src, dst);
    MemoryContext caller = CurrentMemoryContext;
    int capacity = 64;
    int used = 0;
    int payload = 0;
    ReplaceRule *rules = palloc(sizeof(*rules) * capacity);
    Portal portal;
    int i;
    int unique = 0;

    if (SPI_connect() != SPI_OK_CONNECT)
        elog(ERROR, "pg_jis could not connect to SPI");
    portal = SPI_cursor_open_with_args(NULL, sql, 0, NULL, NULL, NULL,
                                       true, 0);
    if (!PortalIsValid(portal))
        elog(ERROR, "pg_jis could not open mapping cursor");
    for (;;)
    {
        uint64 j;

        SPI_cursor_fetch(portal, true, MAP_BATCH);
        if (SPI_processed == 0)
        {
            SPI_freetuptable(SPI_tuptable);
            break;
        }
        for (j = 0; j < SPI_processed; j++)
        {
            HeapTuple row = SPI_tuptable->vals[j];
            TupleDesc desc = SPI_tuptable->tupdesc;
            bool kn, vn, dummy;
            Datum klen = SPI_getbinval(row, desc, 3, &kn);
            Datum vlen = SPI_getbinval(row, desc, 4, &vn);
            int kl;
            int vl;
            text *key;
            text *value;
            MemoryContext old;

            if (kn || vn)
                ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
                                errmsg("pg_jis mapping columns cannot contain NULL")));
            kl = DatumGetInt32(klen);
            vl = DatumGetInt32(vlen);
            if (kl == 0)
                ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                                errmsg("pg_jis mapping keys cannot be empty")));
            if (used >= PG_JIS_TABLE_ROWS || kl > PG_JIS_KEY_BYTES ||
                vl > PG_JIS_VALUE_BYTES || kl + vl > PG_JIS_TABLE_BYTES - payload)
                ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                errmsg("pg_jis mapping exceeds its size limit"),
                                errdetail("At most %d visible rows, %d key bytes, %d value bytes, and %d total bytes are allowed.",
                                          PG_JIS_TABLE_ROWS, PG_JIS_KEY_BYTES, PG_JIS_VALUE_BYTES,
                                          PG_JIS_TABLE_BYTES)));

            key = DatumGetTextPP(SPI_getbinval(row, desc, 1, &dummy));
            value = DatumGetTextPP(SPI_getbinval(row, desc, 2, &dummy));
            if (target != 0 && first_invalid(value, target, allow_ascii) != 0)
                ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                                errmsg("pg_jis degradation target contains an out-of-range character")));
            old = MemoryContextSwitchTo(caller);
            if (used == capacity)
            {
                capacity *= 2;
                rules = repalloc(rules, sizeof(*rules) * capacity);
            }
            rules[used].key = pnstrdup(VARDATA_ANY(key), kl);
            rules[used].value = pnstrdup(VARDATA_ANY(value), vl);
            rules[used].key_len = kl;
            rules[used].value_len = vl;
            MemoryContextSwitchTo(old);
            payload += kl + vl;
            used++;
        }
        SPI_freetuptable(SPI_tuptable);
        CHECK_FOR_INTERRUPTS();
    }
    SPI_cursor_close(portal);
    SPI_finish();

    qsort(rules, used, sizeof(*rules), compare_rule);
    for (i = 0; i < used; i++)
    {
        ReplaceRule *r = &rules[i];
        if (unique > 0 && compare_rule(&rules[unique - 1], r) == 0)
        {
            const ReplaceRule *last = &rules[unique - 1];
            if (last->value_len != r->value_len ||
                memcmp(last->value, r->value, r->value_len) != 0)
                ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                                errmsg("pg_jis mapping assigns conflicting replacements to the same key")));
            pfree(r->key);
            pfree(r->value);
        }
        else
            rules[unique++] = *r;
    }
    *count = unique;
    return rules;
}

/* A prefix's matches are contiguous in byte order. The first-byte directory
 * has already proved byte 0 for every candidate. An exact prefix sorts
 * before longer keys, so remove it after recording it as the fallback.
 * When only one candidate remains, compare its full suffix at once. */
static inline const ReplaceRule *
longest_rule(const ReplaceRule *rules, const int offsets[257],
             const unsigned char *p, const unsigned char *end)
{
    int lo = offsets[*p];
    int hi = offsets[*p + 1];
    const ReplaceRule *result = NULL;
    int depth = 1;

    if (lo < hi && rules[lo].key_len == depth)
        result = &rules[lo++];
    while (lo < hi && depth < end - p)
    {
        int lb = lo;
        int ub = hi;
        int wanted;

        if (hi - lo == 1)
        {
            const ReplaceRule *only = &rules[lo];

            if (only->key_len <= end - p &&
                memcmp(p + depth, only->key + depth, only->key_len - depth) == 0)
                return only;
            break;
        }

        wanted = p[depth];
        /* All remaining keys extend beyond depth, share the matched prefix,
         * and are sorted by an unsigned byte at this depth. */
        while (lb < ub)
        {
            int mid = lb + (ub - lb) / 2;
            int byte = (unsigned char) rules[mid].key[depth];

            if (byte < wanted)
                lb = mid + 1;
            else
                ub = mid;
        }
        lo = lb;
        ub = hi;
        while (lb < ub)
        {
            int mid = lb + (ub - lb) / 2;
            int byte = (unsigned char) rules[mid].key[depth];

            if (byte <= wanted)
                lb = mid + 1;
            else
                ub = mid;
        }
        hi = lb;
        depth++;
        if (lo < hi && rules[lo].key_len == depth)
            result = &rules[lo++];
    }
    return result;
}

/*
 * Build the terminal-value plan of the exact-key graph.  Every key has at most
 * one successor; selecting terminals never copies or expands a value.
 * -1 = unvisited, -2 = active on this path, otherwise the terminal rule index.
 */
static int *
plan_exact_chains(const ReplaceRule *rules, int count,
                  unsigned target, bool allow_ascii)
{
    int *terminal = palloc(sizeof(*terminal) * Max(count, 1));
    int *path = palloc(sizeof(*path) * Max(count, 1));
    int i;
    int steps = 0;

    for (i = 0; i < count; i++)
        terminal[i] = -1;
    for (i = 0; i < count; i++)
    {
        int node = i;
        int depth = 0;
        int end;

        if (terminal[i] >= 0)
            continue;
        while (terminal[node] == -1)
        {
            ReplaceRule query;
            const ReplaceRule *next;

            if ((++steps & 4095) == 0)
                CHECK_FOR_INTERRUPTS();
            path[depth++] = node;
            terminal[node] = -2;
            query.key = rules[node].value;
            query.key_len = rules[node].value_len;
            next = query.key_len > 0 && query.key_len <= PG_JIS_KEY_BYTES
                ? bsearch(&query, rules, count, sizeof(*rules), compare_rule)
                : NULL;
            if (next == NULL)
            {
                terminal[node] = node;
                if (target != 0)
                {
                    text *value = cstring_to_text_with_len(rules[node].value,
                                                           rules[node].value_len);
                    if (first_invalid(value, target, allow_ascii) != 0)
                        ereport(ERROR,
                                (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                                 errmsg("pg_jis degradation terminal value contains an out-of-range character")));
                    pfree(value);
                }
                break;
            }
            node = next - rules;
        }
        if (terminal[node] == -2)
            ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                            errmsg("pg_jis mapping contains a replacement cycle")));
        end = terminal[node];
        while (depth > 0)
            terminal[path[--depth]] = end;
    }
    pfree(path);
    return terminal;
}

static void
build_rule_offsets(const ReplaceRule *rules, int count, int offsets[257])
{
    int i = 0;
    int byte;

    for (byte = 0; byte <= 256; byte++)
    {
        while (i < count && (unsigned char) rules[i].key[0] < byte)
            i++;
        offsets[byte] = i;
    }
}

static inline void
check_output_limit(Size bytes, int limit, bool batch)
{
    if (limit >= 0 && bytes > (Size) limit)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("pg_jis replacement output exceeds its byte limit"),
                        errdetail("%s", batch
                                  ? "A batch item may produce up to 8 MiB, and the full batch up to 32 MiB."
                                  : "Chained replacement may produce up to 32 MiB.")));
}

static text *
replace_with_rules(text *input, const ReplaceRule *rules, const int offsets[257],
                   const int *terminal, int max_output, bool batch)
{
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(input);
    const unsigned char *run = start;
    const unsigned char *p = start;
    const unsigned char *end = start + VARSIZE_ANY_EXHDR(input);
    int interrupt_at = 4096;
    StringInfoData out;
    bool changed = false;

    if (offsets[256] == 0)
    {
        check_output_limit(end - start, max_output, batch);
        return input;
    }

    out.data = NULL;
    while (p < end)
    {
        const ReplaceRule *r;
        const ReplaceRule *value;
        if (--interrupt_at == 0)
        {
            CHECK_FOR_INTERRUPTS();
            interrupt_at = 4096;
        }
        r = longest_rule(rules, offsets, p, end);
        if (r == NULL)
        {
            (void) decode(&p);
            continue;
        }
        value = terminal == NULL ? r : &rules[terminal[r - rules]];
        if (r->key_len == value->value_len &&
            memcmp((const char *) p, value->value, value->value_len) == 0)
            p += r->key_len;
        else
        {
            if (!changed)
            {
                initStringInfo(&out);
                changed = true;
            }
            check_output_limit((Size) out.len + (p - run) + value->value_len,
                               max_output, batch);
            appendBinaryStringInfo(&out, (const char *) run, p - run);
            appendBinaryStringInfo(&out, value->value, value->value_len);
            p += r->key_len;
            run = p;
        }
    }
    if (changed)
    {
        text *result;

        check_output_limit((Size) out.len + (end - run), max_output, batch);
        appendBinaryStringInfo(&out, (const char *) run, end - run);
        result = cstring_to_text_with_len(out.data, out.len);
        pfree(out.data);
        return result;
    }
    check_output_limit(end - start, max_output, batch);
    return input;
}

static void
require_degraded_output(text *value, unsigned target, bool allow_ascii, const int *index)
{
    int pos = first_invalid(value, target, allow_ascii);
    if (pos)
    {
        if (index)
            ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                            errmsg("pg_jis degradation output contains an out-of-range unit"),
                            errdetail("Array index %d, output scalar %d.", *index, pos)));
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("pg_jis degradation output contains an out-of-range unit"),
                        errdetail("Output scalar %d.", pos)));
    }
}

static Datum
replace_from_table(FunctionCallInfo fcinfo, bool degradation, bool chain)
{
    text *input;
    text *result;
    unsigned target = 0;
    bool allow_ascii = false;
    ReplaceRule *rules;
    int *terminal = NULL;
    int count;
    int i;
    int offsets[257];

    require_utf8();
    input = PG_GETARG_TEXT_PP(0);
    if (degradation)
    {
        text *profile = PG_GETARG_TEXT_PP(4);
        target = get_target(profile);
        PG_FREE_IF_COPY(profile, 4);
        allow_ascii = PG_GETARG_BOOL(5);
    }
    rules = read_replace_rules(PG_GETARG_OID(1),
                               NameStr(*PG_GETARG_NAME(2)),
                               NameStr(*PG_GETARG_NAME(3)),
                               chain ? 0 : target, allow_ascii, &count);
    if (chain)
        terminal = plan_exact_chains(rules, count, target, allow_ascii);
    build_rule_offsets(rules, count, offsets);
    result = replace_with_rules(input, rules, offsets, terminal,
                                chain ? MAP_CHAIN_OUTPUT_LIMIT : -1, false);
    if (degradation && PG_NARGS() > 7 && PG_GETARG_BOOL(7))
        require_degraded_output(result, target, allow_ascii, NULL);
    if (terminal != NULL)
        pfree(terminal);
    for (i = 0; i < count; i++)
    {
        pfree(rules[i].key);
        pfree(rules[i].value);
    }
    pfree(rules);
    if (result != input)
        PG_FREE_IF_COPY(input, 0);
    PG_RETURN_TEXT_P(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_replace_from_table_chain);
Datum
pg_jis_replace_from_table_chain(PG_FUNCTION_ARGS)
{
    return replace_from_table(fcinfo, false, PG_GETARG_BOOL(4));
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_degrade_from_table_chain);
Datum
pg_jis_degrade_from_table_chain(PG_FUNCTION_ARGS)
{
    return replace_from_table(fcinfo, true, PG_GETARG_BOOL(6));
}


static Datum
replace_batch_from_table(FunctionCallInfo fcinfo, bool degradation)
{
    const bool chain = PG_GETARG_BOOL(degradation ? 6 : 4);
    const bool require_valid = degradation && PG_GETARG_BOOL(7);
    ArrayType *input;
    ArrayType *result;
    ArrayIterator iter;
    Datum *values;
    bool *nulls;
    unsigned target = 0;
    bool allow_ascii = false;
    ReplaceRule *rules;
    int *terminal = NULL;
    int input_count;
    int rule_count;
    int total_output = 0;
    int offsets[257];
    int i;
    Datum value;
    bool isnull;

    require_utf8();
    if (toast_raw_datum_size(PG_GETARG_DATUM(0)) > MAP_BATCH_INPUT_LIMIT)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("pg_jis batch input array exceeds 32 MiB")));
    input = PG_GETARG_ARRAYTYPE_P(0);
    if (ARR_NDIM(input) > 1)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("pg_jis batch input must be a one-dimensional array")));
    input_count = ARR_NDIM(input) == 0 ? 0 : ARR_DIMS(input)[0];
    if (input_count > MAP_BATCH_ITEM_LIMIT)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("pg_jis batch input exceeds 10000 elements")));

    if (degradation)
    {
        text *profile = PG_GETARG_TEXT_PP(4);

        target = get_target(profile);
        PG_FREE_IF_COPY(profile, 4);
        allow_ascii = PG_GETARG_BOOL(5);
    }
    rules = read_replace_rules(PG_GETARG_OID(1),
                               NameStr(*PG_GETARG_NAME(2)),
                               NameStr(*PG_GETARG_NAME(3)),
                               chain ? 0 : target, allow_ascii, &rule_count);
    if (chain)
        terminal = plan_exact_chains(rules, rule_count, target, allow_ascii);
    build_rule_offsets(rules, rule_count, offsets);
    values = palloc(sizeof(*values) * Max(input_count, 1));
    nulls = palloc(sizeof(*nulls) * Max(input_count, 1));
    iter = array_create_iterator(input, 0, NULL);
    i = 0;
    while (array_iterate(iter, &value, &isnull))
    {
        nulls[i] = isnull;
        values[i] = (Datum) 0;
        if (!isnull)
        {
            text *src = DatumGetTextPP(value);
            int remaining = Min(MAP_BATCH_ITEM_OUTPUT_LIMIT,
                                MAP_BATCH_OUTPUT_LIMIT - total_output);
            text *out = replace_with_rules(src, rules, offsets, terminal,
                                           remaining, true);
            int len = VARSIZE_ANY_EXHDR(out);

            if (require_valid)
            {
                int index = ARR_LBOUND(input)[0] + i;
                require_degraded_output(out, target, allow_ascii, &index);
            }
            total_output += len;
            if (out != src && src != (text *) DatumGetPointer(value))
                pfree(src);
            values[i] = PointerGetDatum(out);
        }
        i++;
        CHECK_FOR_INTERRUPTS();
    }
    array_free_iterator(iter);
    Assert(i == input_count);
    result = construct_md_array(values, nulls, ARR_NDIM(input),
                                ARR_DIMS(input), ARR_LBOUND(input),
                                TEXTOID, -1, false, TYPALIGN_INT);
    for (i = 0; i < rule_count; i++)
    {
        pfree(rules[i].key);
        pfree(rules[i].value);
    }
    pfree(rules);
    if (terminal != NULL)
        pfree(terminal);
    pfree(values);
    pfree(nulls);
    PG_FREE_IF_COPY(input, 0);
    PG_RETURN_ARRAYTYPE_P(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_replace_batch_from_table);
Datum
pg_jis_replace_batch_from_table(PG_FUNCTION_ARGS)
{
    return replace_batch_from_table(fcinfo, false);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_degrade_batch_from_table);
Datum
pg_jis_degrade_batch_from_table(PG_FUNCTION_ARGS)
{
    return replace_batch_from_table(fcinfo, true);
}

static Datum
preview_from_table(FunctionCallInfo fcinfo, bool degradation)
{
    const int limit = PG_GETARG_INT32(degradation ? 6 : 4);
    const bool chain = PG_GETARG_BOOL(degradation ? 7 : 5);
    unsigned target = 0;
    bool allow_ascii = false;
    ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
    text *input;
    const unsigned char *start, *p, *end;
    ReplaceRule *rules;
    int *terminal = NULL;
    int count;
    int offsets[257];
    int pos = 1, emitted = 0, ticks = 0, i;

    require_utf8();
    if (limit < 0 || limit > 1000)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("preview max_matches must be between 0 and 1000")));
    if (toast_raw_datum_size(PG_GETARG_DATUM(0)) > MAP_BATCH_INPUT_LIMIT + VARHDRSZ)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("pg_jis preview input exceeds 32 MiB")));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    input = PG_GETARG_TEXT_PP(0);
    start = (const unsigned char *) VARDATA_ANY(input);
    end = start + VARSIZE_ANY_EXHDR(input);
    if (degradation)
    {
        text *profile = PG_GETARG_TEXT_PP(4);
        target = get_target(profile);
        PG_FREE_IF_COPY(profile, 4);
        allow_ascii = PG_GETARG_BOOL(5);
    }
    rules = read_replace_rules(PG_GETARG_OID(1),
                               NameStr(*PG_GETARG_NAME(2)),
                               NameStr(*PG_GETARG_NAME(3)),
                               chain ? 0 : target, allow_ascii, &count);
    if (chain)
        terminal = plan_exact_chains(rules, count, target, allow_ascii);
    build_rule_offsets(rules, count, offsets);
    for (p = start; count != 0 && p < end && emitted < limit;)
    {
        const ReplaceRule *r = longest_rule(rules, offsets, p, end);
        const ReplaceRule *value;
        const unsigned char *stop;

        if ((++ticks & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
        if (r == NULL)
        {
            (void) decode(&p);
            pos++;
            continue;
        }
        value = terminal == NULL ? r : &rules[terminal[r - rules]];
        stop = p + r->key_len;
        if (r->key_len != value->value_len ||
            memcmp(p, value->value, r->key_len) != 0)
        {
            Datum values[4];
            bool nulls[4] = {false, false, false, false};

            values[0] = Int32GetDatum(pos);
            values[1] = Int32GetDatum((int) (p - start) + 1);
            values[2] = PointerGetDatum(cstring_to_text_with_len((const char *) p, r->key_len));
            values[3] = PointerGetDatum(cstring_to_text_with_len(value->value, value->value_len));
            tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
            pfree(DatumGetPointer(values[2]));
            pfree(DatumGetPointer(values[3]));
            emitted++;
        }
        while (p < stop)
        {
            (void) decode(&p);
            pos++;
        }
    }
    for (i = 0; i < count; i++)
    {
        pfree(rules[i].key);
        pfree(rules[i].value);
    }
    pfree(rules);
    if (terminal != NULL)
        pfree(terminal);
    PG_FREE_IF_COPY(input, 0);
    PG_RETURN_NULL();
}


PG_JIS_FUNCTION_INFO_V1(pg_jis_preview_replace_from_table);
Datum
pg_jis_preview_replace_from_table(PG_FUNCTION_ARGS)
{
    return preview_from_table(fcinfo, false);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_preview_degrade_from_table);
Datum
pg_jis_preview_degrade_from_table(PG_FUNCTION_ARGS)
{
    return preview_from_table(fcinfo, true);
}
