#include "postgres.h"
#include "access/detoast.h"
#include "access/htup_details.h"
#include "catalog/namespace.h"
#include "catalog/pg_class.h"
#include "catalog/pg_namespace_d.h"
#include "catalog/pg_type_d.h"
#include "executor/spi.h"
#include "pg_jis_fmgr.h"
#include "funcapi.h"
#include "mb/pg_wchar.h"
#include "miscadmin.h"
#include "storage/lmgr.h"
#include "utils/builtins.h"
#include "utils/array.h"
#include "utils/tuplestore.h"
#include "utils/hsearch.h"
#include "utils/lsyscache.h"
#include "utils/memutils.h"
#include "pg_jis_table_limits.h"

#define CHARSET_FETCH_BATCH 256

typedef struct CharsetNode
{
    uint32 child;      /* zero denotes an absent edge */
    uint16 scalars;    /* zero denotes an incomplete token */
} CharsetNode;

typedef struct CharsetEdge
{
    uint64 key;
    CharsetNode next;
} CharsetEdge;

typedef struct CharsetTrie
{
    CharsetNode root[256];
    HTAB *edges;
} CharsetTrie;

typedef struct CharsetMatch
{
    const unsigned char *end;
    int32 scalars;
} CharsetMatch;

typedef struct CharsetStats
{
    int32 invalid_count;
    int32 first_scalar;
    int32 first_byte;
} CharsetStats;

/* The hash key is the parent node ID and one unsigned UTF-8 byte. */
static inline uint64
charset_edge_key(uint32 parent, unsigned char byte)
{
    return (((uint64) parent) << 8) | byte;
}

static CharsetTrie *
load_charset(Oid table, const char *column, MemoryContext context)
{
    Oid nsp = get_rel_namespace(table);
    Oid type;
    AttrNumber attnum;
    char *relation;
    char *namespace;
    const char *identifier;
    char *query;
    int kind;
    int64 rows = 0;
    uint32 edges = 0;
    int bytes = 0;
    HASHCTL ctl;
    CharsetTrie *result;
    SPIPlanPtr plan;
    Portal portal;

    if (!OidIsValid(nsp))
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_TABLE),
                        errmsg("character set table no longer exists")));
    /* Keep the schema and relation names bound while SPI resolves them. */
    LockDatabaseObject(NamespaceRelationId, nsp, 0, AccessShareLock);
    LockRelationOid(table, AccessShareLock);
    relation = get_rel_name(table);
    namespace = get_namespace_name(nsp);
    if (!relation || !namespace || get_rel_namespace(table) != nsp)
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_TABLE),
                        errmsg("character set table changed during lookup")));
    kind = get_rel_relkind(table);
    if (kind != RELKIND_RELATION)
        ereport(ERROR, (errcode(ERRCODE_WRONG_OBJECT_TYPE),
                        errmsg("character set source must be an ordinary table")));
    attnum = get_attnum(table, column);
    if (attnum <= 0)
        ereport(ERROR, (errcode(ERRCODE_UNDEFINED_COLUMN),
                        errmsg("character set column does not exist")));
    type = get_atttype(table, attnum);
    if (type != TEXTOID && type != VARCHAROID)
        ereport(ERROR, (errcode(ERRCODE_DATATYPE_MISMATCH),
                        errmsg("character set column must be text or varchar")));

    memset(&ctl, 0, sizeof(ctl));
    ctl.keysize = sizeof(uint64);
    ctl.entrysize = sizeof(CharsetEdge);
    ctl.hcxt = context;
    result = MemoryContextAllocZero(context, sizeof(*result));
    result->edges = hash_create("pg_jis character set trie", 128, &ctl,
                                HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);

    identifier = quote_identifier(column);
    query = psprintf("SELECT %s::pg_catalog.text FROM ONLY %s", identifier,
                     quote_qualified_identifier(namespace, relation));
    if (SPI_connect() != SPI_OK_CONNECT)
        elog(ERROR, "could not connect to SPI");
    plan = SPI_prepare(query, 0, NULL);
    if (!plan)
        elog(ERROR, "could not prepare character set query");
    /* Read-only SPI cursor: retains the caller's snapshot, ACLs and RLS. */
    portal = SPI_cursor_open(NULL, plan, NULL, NULL, true);
    if (!portal)
        elog(ERROR, "could not open character set cursor");
    for (;;)
    {
        uint64 i;

        SPI_cursor_fetch(portal, true, CHARSET_FETCH_BATCH);
        if (SPI_processed == 0)
        {
            if (SPI_tuptable)
                SPI_freetuptable(SPI_tuptable);
            break;
        }
        for (i = 0; i < SPI_processed; ++i)
        {
            bool isnull;
            Datum value;
            text *token;
            const unsigned char *p, *end;
            uint32 parent = 0;
            uint16 scalars = 0;

            CHECK_FOR_INTERRUPTS();
            if (++rows > PG_JIS_TABLE_ROWS)
                ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                errmsg("character set exceeds the %d-row limit", PG_JIS_TABLE_ROWS)));
            value = SPI_getbinval(SPI_tuptable->vals[i], SPI_tuptable->tupdesc, 1, &isnull);
            if (isnull)
                continue;
            if (toast_raw_datum_size(value) > PG_JIS_KEY_BYTES + VARHDRSZ)
                ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                errmsg("character set entry exceeds the %d-byte limit",
                                       PG_JIS_KEY_BYTES)));
            token = DatumGetTextPP(value);
            p = (const unsigned char *) VARDATA_ANY(token);
            if (VARSIZE_ANY_EXHDR(token) > PG_JIS_TABLE_BYTES - bytes)
                ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                errmsg("character set exceeds its total byte limit")));
            bytes += VARSIZE_ANY_EXHDR(token);
            end = p + VARSIZE_ANY_EXHDR(token);
            while (p < end)
            {
                unsigned char byte = *p++;
                bool found;
                CharsetNode *node;

                if (parent == 0)
                {
                    node = &result->root[byte];
                    found = node->child != 0;
                }
                else
                {
                    uint64 key = charset_edge_key(parent, byte);
                    CharsetEdge *edge = hash_search(result->edges, &key, HASH_ENTER, &found);

                    node = &edge->next;
                }
                if (!found)
                {
                    if (++edges > PG_JIS_CHARSET_EDGES)
                        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                        errmsg("character set trie exceeds the %d-edge limit",
                                               PG_JIS_CHARSET_EDGES)));
                    node->child = edges;
                    node->scalars = 0;
                }
                if ((byte & 0xc0) != 0x80)
                    ++scalars;
                if (p == end)
                    node->scalars = scalars;
                parent = node->child;
            }
            if ((Pointer) token != DatumGetPointer(value))
                pfree(token);
        }
        SPI_freetuptable(SPI_tuptable);
    }
    SPI_cursor_close(portal);
    SPI_freeplan(plan);
    SPI_finish();
    return result;
}

/* p starts on a UTF-8 scalar; only complete keys may be returned. */
static inline CharsetMatch
longest_charset_match(const CharsetTrie *trie, const unsigned char *p,
                      const unsigned char *end)
{
    const CharsetNode *node = &trie->root[*p];
    CharsetMatch best = {NULL, 0};

    while (node->child != 0)
    {
        const CharsetEdge *edge;
        uint64 key;

        ++p;
        if (node->scalars != 0)
        {
            best.end = p;
            best.scalars = node->scalars;
        }
        if (p == end)
            break;
        key = charset_edge_key(node->child, *p);
        edge = hash_search(trie->edges, &key, HASH_FIND, NULL);
        if (edge == NULL)
            break;
        node = &edge->next;
    }
    return best;
}

static CharsetStats
match_charset(text *src, const CharsetTrie *trie, bool stop_early)
{
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start;
    const unsigned char *end = start + VARSIZE_ANY_EXHDR(src);
    CharsetStats s = {0, 0, 0};
    int32 scalar = 1;
    unsigned cycles = 0;

    while (p < end)
    {
        CharsetMatch found = longest_charset_match(trie, p, end);

        if (found.end != NULL)
        {
            p = found.end;
            scalar += found.scalars;
        }
        else
        {
            if (++s.invalid_count == 1)
            {
                s.first_scalar = scalar;
                s.first_byte = (int32) (p - start) + 1;
            }
            if (stop_early)
                break;
            p += pg_utf_mblen(p);
            ++scalar;
        }
        if ((++cycles & 1023U) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    return s;
}

static CharsetStats
charset_eval(FunctionCallInfo fcinfo, bool stop_early)
{
    text *src = PG_GETARG_TEXT_PP(0);
    Oid table = PG_GETARG_OID(1);
    Name column = PG_GETARG_NAME(2);
    MemoryContext context;
    CharsetStats result;
    CharsetTrie *trie;

    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
    context = AllocSetContextCreate(CurrentMemoryContext, "pg_jis character set",
                                    ALLOCSET_DEFAULT_SIZES);
    trie = load_charset(table, NameStr(*column), context);
    result = match_charset(src, trie, stop_early);
    MemoryContextDelete(context);
    PG_FREE_IF_COPY(src, 0);
    return result;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_is_in_charset);
Datum
pg_jis_is_in_charset(PG_FUNCTION_ARGS)
{
    CharsetStats result = charset_eval(fcinfo, true);

    PG_RETURN_BOOL(result.invalid_count == 0);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_charset_diagnose);
Datum
pg_jis_charset_diagnose(PG_FUNCTION_ARGS)
{
    CharsetStats result = charset_eval(fcinfo, false);
    Datum values[4] = {0};
    bool nulls[4] = {false};
    TupleDesc desc;

    if (get_call_result_type(fcinfo, NULL, &desc) != TYPEFUNC_COMPOSITE)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("charset_diagnose requires a composite return context")));
    values[0] = BoolGetDatum(result.invalid_count == 0);
    values[1] = Int32GetDatum(result.invalid_count);
    if (result.invalid_count != 0)
    {
        values[2] = Int32GetDatum(result.first_scalar);
        values[3] = Int32GetDatum(result.first_byte);
    }
    else
        nulls[2] = nulls[3] = true;
    PG_RETURN_DATUM(HeapTupleGetDatum(heap_form_tuple(BlessTupleDesc(desc), values, nulls)));
}

static ArrayType *
charset_batch_input(Datum arg)
{
    ArrayType *input;

    if (toast_raw_datum_size(arg) > 32 * 1024 * 1024)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("charset batch input array exceeds 32 MiB")));
    input = DatumGetArrayTypeP(arg);
    if (ARR_NDIM(input) > 1)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("charset batch requires a one-dimensional array")));
    if (ARR_NDIM(input) == 1 && ARR_DIMS(input)[0] > 100000)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("charset batch is limited to 100000 inputs")));
    return input;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_diagnose_charset_batch);
Datum
pg_jis_diagnose_charset_batch(PG_FUNCTION_ARGS)
{
    ArrayType *input;
    Oid table = PG_GETARG_OID(1);
    Name column = PG_GETARG_NAME(2);
    ReturnSetInfo *ri = (ReturnSetInfo *) fcinfo->resultinfo;
    MemoryContext ctx;
    CharsetTrie *trie;
    ArrayIterator it;
    Datum item;
    bool isnull;
    int64 ix;

    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
    input = charset_batch_input(PG_GETARG_DATUM(0));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    /* Check access even for an empty array, as we do for empty text. */
    ctx = AllocSetContextCreate(CurrentMemoryContext, "pg_jis charset batch",
                                ALLOCSET_DEFAULT_SIZES);
    trie = load_charset(table, NameStr(*column), ctx);
    if (ARR_NDIM(input) == 1)
    {
        ix = ARR_LBOUND(input)[0];
        it = array_create_iterator(input, 0, NULL);
        while (array_iterate(it, &item, &isnull))
        {
            Datum values[5] = {0};
            bool nulls[5] = {false};

            CHECK_FOR_INTERRUPTS();
            values[0] = Int32GetDatum((int32) ix++);
            if (isnull)
                nulls[1] = nulls[2] = nulls[3] = nulls[4] = true;
            else
            {
                text *src = DatumGetTextPP(item);
                CharsetStats s = match_charset(src, trie, false);

                values[1] = BoolGetDatum(s.invalid_count == 0);
                values[2] = Int32GetDatum(s.invalid_count);
                values[3] = Int32GetDatum(s.first_scalar);
                values[4] = Int32GetDatum(s.first_byte);
                nulls[3] = nulls[4] = s.invalid_count == 0;
                if ((Pointer) src != DatumGetPointer(item))
                    pfree(src);
            }
            tuplestore_putvalues(ri->setResult, ri->setDesc, values, nulls);
        }
        array_free_iterator(it);
    }
    MemoryContextDelete(ctx);
    PG_FREE_IF_COPY(input, 0);
    PG_RETURN_NULL();
}

static text *
filter_charset_value(text *src, const CharsetTrie *trie, bool keep)
{
    const unsigned char *p, *end, *run;
    unsigned char *out = NULL;
    unsigned cycles = 0;
    text *result = NULL;
    int len;

    run = p = (const unsigned char *) VARDATA_ANY(src);
    len = VARSIZE_ANY_EXHDR(src);
    end = p + len;
    while (p < end)
    {
        CharsetMatch match = longest_charset_match(trie, p, end);
        bool valid = match.end != NULL;
        const unsigned char *next = valid ? match.end : p + pg_utf_mblen(p);

        if (valid != keep)
        {
            if (result == NULL)
            {
                /* Filtering never grows its input and allocates only on a change. */
                result = palloc(VARHDRSZ + len);
                out = (unsigned char *) VARDATA(result);
            }
            memcpy(out, run, p - run);
            out += p - run;
            run = next;
        }
        p = next;
        if ((++cycles & 1023U) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    if (!result)
        return src;
    memcpy(out, run, end - run);
    SET_VARSIZE(result, VARHDRSZ + (out - (unsigned char *) VARDATA(result)) + (end - run));
    return result;
}

static Datum
filter_charset(FunctionCallInfo fcinfo, bool keep)
{
    text *src, *result;
    MemoryContext context;
    CharsetTrie *trie;

    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
    context = AllocSetContextCreate(CurrentMemoryContext, "pg_jis character set filter",
                                    ALLOCSET_DEFAULT_SIZES);
    trie = load_charset(PG_GETARG_OID(1), NameStr(*PG_GETARG_NAME(2)), context);
    src = PG_GETARG_TEXT_PP(0);
    result = filter_charset_value(src, trie, keep);
    MemoryContextDelete(context);
    if (result != src)
        PG_FREE_IF_COPY(src, 0);
    PG_RETURN_TEXT_P(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_keep_chars_in_charset);
Datum
pg_jis_keep_chars_in_charset(PG_FUNCTION_ARGS)
{
    return filter_charset(fcinfo, true);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_drop_chars_in_charset);
Datum
pg_jis_drop_chars_in_charset(PG_FUNCTION_ARGS)
{
    return filter_charset(fcinfo, false);
}


PG_JIS_FUNCTION_INFO_V1(pg_jis_scan_charset);
Datum
pg_jis_scan_charset(PG_FUNCTION_ARGS)
{
    ReturnSetInfo *ri = (ReturnSetInfo *) fcinfo->resultinfo;
    bool only_invalid = PG_GETARG_BOOL(3);
    int limit = PG_GETARG_INT32(4);
    MemoryContext ctx;
    CharsetTrie *trie;
    text *src;
    const unsigned char *start, *p, *end;
    int scalar = 1, emitted = 0;
    unsigned cycles = 0;

    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
    if (limit < 0 || limit > 10000)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("charset scan row limit must be between 0 and 10000")));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    ctx = AllocSetContextCreate(CurrentMemoryContext, "pg_jis character set scan", ALLOCSET_DEFAULT_SIZES);
    trie = load_charset(PG_GETARG_OID(1), NameStr(*PG_GETARG_NAME(2)), ctx);
    src = PG_GETARG_TEXT_PP(0);
    start = p = (const unsigned char *) VARDATA_ANY(src);
    end = start + VARSIZE_ANY_EXHDR(src);
    while (p < end && emitted < limit)
    {
        CharsetMatch found = longest_charset_match(trie, p, end);
        bool valid = found.end != NULL;
        const unsigned char *next = valid ? found.end : p + pg_utf_mblen(p);
        int scalars = valid ? found.scalars : 1;

        if (!only_invalid || !valid)
        {
            Datum vals[5];
            bool nulls[5] = {false};
            text *unit = cstring_to_text_with_len((const char *) p, next - p);
            vals[0] = Int32GetDatum(scalar);
            vals[1] = Int32GetDatum((int) (p - start) + 1);
            vals[2] = PointerGetDatum(unit);
            vals[3] = Int32GetDatum(scalars);
            vals[4] = BoolGetDatum(valid);
            tuplestore_putvalues(ri->setResult, ri->setDesc, vals, nulls);
            pfree(unit);
            emitted++;
        }
        scalar += scalars;
        p = next;
        if ((++cycles & 1023U) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    PG_FREE_IF_COPY(src, 0);
    MemoryContextDelete(ctx);
    PG_RETURN_NULL();
}

static Datum
filter_charset_batch(FunctionCallInfo fcinfo, bool keep)
{
    ArrayType *input, *result;
    Datum *values;
    bool *nulls;
    int count, i;
    CharsetTrie *trie;
    MemoryContext ctx, old;

    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
    input = charset_batch_input(PG_GETARG_DATUM(0));
    ctx = AllocSetContextCreate(CurrentMemoryContext, "pg_jis character set filter batch", ALLOCSET_DEFAULT_SIZES);
    trie = load_charset(PG_GETARG_OID(1), NameStr(*PG_GETARG_NAME(2)), ctx);
    /* Intermediate strings live only until the compact result is constructed. */
    old = MemoryContextSwitchTo(ctx);
    deconstruct_array(input, TEXTOID, -1, false, TYPALIGN_INT, &values, &nulls, &count);
    for (i = 0; i < count; ++i)
    {
        CHECK_FOR_INTERRUPTS();
        if (!nulls[i])
        {
            text *src = DatumGetTextPP(values[i]);
            values[i] = PointerGetDatum(filter_charset_value(src, trie, keep));
        }
    }
    MemoryContextSwitchTo(old);
    result = construct_md_array(values, nulls, ARR_NDIM(input), ARR_DIMS(input),
                                ARR_LBOUND(input), TEXTOID, -1, false, TYPALIGN_INT);
    MemoryContextDelete(ctx);
    PG_FREE_IF_COPY(input, 0);
    PG_RETURN_ARRAYTYPE_P(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_keep_batch_in_charset);
Datum
pg_jis_keep_batch_in_charset(PG_FUNCTION_ARGS)
{
    return filter_charset_batch(fcinfo, true);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_drop_batch_in_charset);
Datum
pg_jis_drop_batch_in_charset(PG_FUNCTION_ARGS)
{
    return filter_charset_batch(fcinfo, false);
}
