#include "postgres.h"
#include "access/htup_details.h"
#include "access/detoast.h"
#include "pg_jis_fmgr.h"
#include "pg_jis_profile.h"
#include "catalog/pg_type_d.h"
#include "funcapi.h"
#include "lib/stringinfo.h"
#include "mb/pg_wchar.h"
#include "miscadmin.h"
#include "utils/builtins.h"
#include "utils/array.h"
#include "utils/jsonb.h"
#include "utils/hsearch.h"
#include "utils/tuplestore.h"
#if PG_VERSION_NUM >= 160000
/* PostgreSQL 16 moved the varlena layout API into this header. */
#include "varatt.h"
#endif

PG_MODULE_MAGIC;

#include "jis_tables.h"

#define JIS_0208_NONKANJI 1
#define JIS_0208_LEVEL1 2
#define JIS_0208_LEVEL2 16
#define JIS_0208 (JIS_0208_NONKANJI | JIS_0208_LEVEL1 | JIS_0208_LEVEL2)
#define JIS_0213_PLANE1 4
#define JIS_0213_PLANE2 8
#define JIS_0213 (JIS_0213_PLANE1 | JIS_0213_PLANE2)
#define CP932 32
#define PAIR_START 64

/* PostgreSQL text in a UTF-8 database has prevalidated UTF-8. */
static inline uint32
decode(const unsigned char **cursor)
{
    const unsigned char *p = *cursor;
    uint32 a = *p++;

    if (a >= 0xf0)
    {
        a = ((a & 7) << 18) | ((uint32) (p[0] & 63) << 12) |
            ((uint32) (p[1] & 63) << 6) | (p[2] & 63);
        p += 3;
    }
    else if (a >= 0xe0)
    {
        a = ((a & 15) << 12) | ((uint32) (p[0] & 63) << 6) | (p[1] & 63);
        p += 2;
    }
    else if (a >= 0xc0)
    {
        a = ((a & 31) << 6) | (p[0] & 63);
        p++;
    }
    *cursor = p;
    return a;
}

static inline unsigned
mask(uint32 cp)
{
    size_t lo = 0, hi = lengthof(jis_astral);

    if (cp <= 0xffff)
        return jis_bmp_data[jis_bmp_pages[cp >> 8]][cp & 255];
    while (lo < hi)
    {
        size_t mid = lo + (hi - lo) / 2;
        if (jis_astral[mid].cp < cp)
            lo = mid + 1;
        else
            hi = mid;
    }
    return lo < lengthof(jis_astral) && jis_astral[lo].cp == cp
        ? jis_astral[lo].mask : 0;
}

static inline bool
has_pair(uint32 a, uint32 b)
{
    size_t lo = 0, hi = lengthof(jis_pairs);
    uint32 key;

    if (b > 0xffff)
        return false;
    key = (a << 16) | b;
    while (lo < hi)
    {
        size_t mid = lo + (hi - lo) / 2;
        uint32 k = (jis_pairs[mid].a << 16) | jis_pairs[mid].b;
        if (k == key)
            return true;
        if (k < key)
            lo = mid + 1;
        else
            hi = mid;
    }
    return false;
}

static void
require_utf8(void)
{
    if (GetDatabaseEncoding() != PG_UTF8)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("pg_jis requires a UTF8 database")));
}

static unsigned
get_target(text *arg)
{
    int n = VARSIZE_ANY_EXHDR(arg);
    const char *p = VARDATA_ANY(arg);

    if (n == 4 && memcmp(p, "0208", 4) == 0)
        return JIS_0208;
    if (n == 4 && memcmp(p, "0213", 4) == 0)
        return JIS_0213;
    if (n == 5 && memcmp(p, "cp932", 5) == 0)
        return CP932;
    /* Common whole-repertoire targets above stay on the short path. */
    if (n == 11 && memcmp(p, "0208_level", 10) == 0)
    {
        if (p[10] == '1')
            return JIS_0208_LEVEL1;
        if (p[10] == '2')
            return JIS_0208_LEVEL2;
    }
    if (n == 13 && memcmp(p, "0208_nonkanji", 13) == 0)
        return JIS_0208_NONKANJI;
    if (n == 11 && memcmp(p, "0213_plane", 10) == 0)
    {
        if (p[10] == '1')
            return JIS_0213_PLANE1;
        if (p[10] == '2')
            return JIS_0213_PLANE2;
    }
    ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                    errmsg("invalid pg_jis target"),
                    errhint("Use '0208', '0208_nonkanji', '0208_level1', '0208_level2', '0213', '0213_plane1', '0213_plane2', or 'cp932'.")));
    pg_unreachable();
}

unsigned
pg_jis_parse_target(text *arg)
{
    return get_target(arg);
}

typedef struct JisUnit
{
    uint32 first;
    unsigned repertoire;
    int nscalar;
    bool valid;
} JisUnit;

static inline JisUnit
read_unit(const unsigned char **cursor, const unsigned char *end,
          unsigned target, bool allow_ascii)
{
    JisUnit u;

    u.first = decode(cursor);
    u.repertoire = mask(u.first);
    u.nscalar = 1;
    if ((target & JIS_0213) && (u.repertoire & PAIR_START) && *cursor < end)
    {
        const unsigned char *next = *cursor;
        if (has_pair(u.first, decode(&next)))
        {
            *cursor = next;
            u.repertoire = JIS_0213_PLANE1;
            u.nscalar = 2;
        }
    }
    u.repertoire &= ~PAIR_START;
    u.valid = (u.repertoire & target) != 0 || (allow_ascii && u.first < 128);
    return u;
}

/* Return 0 if valid, otherwise the 1-based scalar offset of first failure. */
static inline int
first_invalid_bytes(const char *data, int len, unsigned target, bool allow_ascii)
{
    const unsigned char *p = (const unsigned char *) data;
    const unsigned char *end = p + len;
    int pos = 1;
    int until_interrupt = 4096;

    if (target == CP932)
        allow_ascii = true;
    while (p < end)
    {
        if (*p < 128)
        {
            if (!allow_ascii)
                return pos;
            if (end - p >= (ptrdiff_t) sizeof(uint64))
            {
                uint64 octets;

                /* Unaligned-safe fast path; independent of host byte order. */
                memcpy(&octets, p, sizeof(octets));
                if ((octets & UINT64CONST(0x8080808080808080)) == 0)
                {
                    p += sizeof(octets);
                    pos += sizeof(octets);
                }
                else
                {
                    p++;
                    pos++;
                }
            }
            else
            {
                p++;
                pos++;
            }
        }
        else
        {
            JisUnit u = read_unit(&p, end, target, false);
            if (!u.valid)
                return pos;
            pos += u.nscalar;
        }
        if (--until_interrupt == 0)
        {
            CHECK_FOR_INTERRUPTS();
            until_interrupt = 4096;
        }
    }
    return 0;
}

static inline int
first_invalid(text *src, unsigned target, bool allow_ascii)
{
    return first_invalid_bytes(VARDATA_ANY(src), VARSIZE_ANY_EXHDR(src),
                               target, allow_ascii);
}

int
pg_jis_first_invalid_bytes(const char *data, int len, unsigned target, bool allow_ascii)
{
    return first_invalid_bytes(data, len, target, allow_ascii);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_is);
Datum
pg_jis_is(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    int n;

    require_utf8();
    n = first_invalid(src, get_target(profile), PG_GETARG_BOOL(2));
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_BOOL(n == 0);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_first_invalid);
Datum
pg_jis_first_invalid(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    int n;

    require_utf8();
    n = first_invalid(src, get_target(profile), PG_GETARG_BOOL(2));
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_INT32(n);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_mask);
Datum
pg_jis_mask(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    const unsigned char *p = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    JisUnit u;

    require_utf8();
    if (p == end)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("pg_jis_mask requires one scalar or one JIS X 0213 pair")));
    u = read_unit(&p, end, JIS_0213, false);
    if (p != end)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("pg_jis_mask requires one scalar or one JIS X 0213 pair")));
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_INT32(u.repertoire);
}

static inline int cp932_ascii_prefix(const unsigned char *start, const unsigned char *end);

PG_JIS_FUNCTION_INFO_V1(pg_jis_invalid_count);
Datum
pg_jis_invalid_count(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    unsigned target = get_target(profile);
    bool allow_ascii = PG_GETARG_BOOL(2);
    const unsigned char *p = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    int count = 0, cycles = 0;

    require_utf8();
    if (end - p >= 8 && *p < 128)
    {
        int ascii = cp932_ascii_prefix(p, end);
        if (!allow_ascii && target != CP932)
            count += ascii;
        p += ascii;
    }
    while (p < end)
    {
        JisUnit u = read_unit(&p, end, target, allow_ascii);
        count += !u.valid;
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_INT32(count);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_scan);
Datum
pg_jis_scan(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    unsigned target = get_target(profile);
    bool allow_ascii = PG_GETARG_BOOL(2);
    bool only_invalid = PG_GETARG_BOOL(3);
    bool skip_ascii = only_invalid && (allow_ascii || target == CP932);
    int limit = PG_GETARG_INT32(4);
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start;
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    int pos = 1, rows = 0, cycles = 0;
    ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;

    require_utf8();
    if (limit < 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("pg_jis_scan max_rows must be nonnegative")));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    while (p < end && rows < limit)
    {
        const unsigned char *before;
        JisUnit u;

        if (*p < 128 && skip_ascii)
        {
            /* Skip only whole ASCII groups that cannot produce a result row. */
            while (end - p >= 8)
            {
                uint64 octets;

                memcpy(&octets, p, sizeof(octets));
                if (octets & UINT64CONST(0x8080808080808080))
                    break;
                p += 8;
                pos += 8;
                if ((++cycles & 4095) == 0)
                    CHECK_FOR_INTERRUPTS();
            }
            if (p == end)
                break;
        }
        before = p;
        u = read_unit(&p, end, target, allow_ascii);

        if (!only_invalid || !u.valid)
        {
            Datum vals[6];
            bool nulls[6] = {false};
            text *piece = cstring_to_text_with_len((const char *) before, (int) (p - before));
            vals[0] = Int32GetDatum(pos);
            vals[1] = Int32GetDatum((int) (before - start) + 1);
            vals[2] = PointerGetDatum(piece);
            vals[3] = Int32GetDatum(u.nscalar);
            vals[4] = Int32GetDatum(u.repertoire);
            vals[5] = BoolGetDatum(u.valid);
            tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, vals, nulls);
            pfree(piece);
            rows++;
        }
        pos += u.nscalar;
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_NULL();
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_replace_invalid);
Datum
pg_jis_replace_invalid(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    text *replacement = PG_GETARG_TEXT_PP(2);
    unsigned target = get_target(profile);
    bool allow_ascii = PG_GETARG_BOOL(3);
    const unsigned char *p = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    const unsigned char *run = p;
    StringInfoData out;
    int len = VARSIZE_ANY_EXHDR(replacement);
    int loops = 0;
    text *result = src;

    require_utf8();
    if (len > 4096)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("invalid-unit replacement exceeds 4096 bytes")));
    if (first_invalid(replacement, target, allow_ascii) != 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("replacement is not valid in the requested repertoire")));
    out.data = NULL;
    while (p < end)
    {
        const unsigned char *before = p;
        JisUnit u = read_unit(&p, end, target, allow_ascii);

        if (!u.valid)
        {
            if (!out.data)
            {
                initStringInfo(&out);
                appendBinaryStringInfo(&out, "\0\0\0\0", VARHDRSZ);
            }
            if ((Size) (out.len - VARHDRSZ) + (before - run) + len > 32 * (Size) 1024 * 1024)
                ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                errmsg("replacement output exceeds 32 MiB")));
            appendBinaryStringInfo(&out, (const char *) run, before - run);
            appendBinaryStringInfo(&out, VARDATA_ANY(replacement), len);
            run = p;
        }
        if ((++loops & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    if (out.data)
    {
        if ((Size) (out.len - VARHDRSZ) + (end - run) > 32 * (Size) 1024 * 1024)
            ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                            errmsg("replacement output exceeds 32 MiB")));
        appendBinaryStringInfo(&out, (const char *) run, end - run);
        result = (text *) out.data;
        SET_VARSIZE(result, out.len);
        /* An output boundary can change JIS X 0213 unit segmentation. */
        if ((target & JIS_0213) && first_invalid(result, target, allow_ascii) != 0)
            ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                            errmsg("replacement creates an out-of-range JIS X 0213 unit")));
        PG_FREE_IF_COPY(src, 0);
    }
    PG_FREE_IF_COPY(profile, 1);
    PG_FREE_IF_COPY(replacement, 2);
    PG_RETURN_TEXT_P(result);
}

typedef struct RepertoireProfile
{
    const char *name;
    unsigned mask;
} RepertoireProfile;

static const RepertoireProfile display_profiles[] = {
    {"0208", JIS_0208}, {"0208_nonkanji", JIS_0208_NONKANJI},
    {"0208_level1", JIS_0208_LEVEL1}, {"0208_level2", JIS_0208_LEVEL2},
    {"0213", JIS_0213}, {"0213_plane1", JIS_0213_PLANE1},
    {"0213_plane2", JIS_0213_PLANE2}, {"cp932", CP932}
};

PG_JIS_FUNCTION_INFO_V1(pg_jis_matching_profiles);
Datum
pg_jis_matching_profiles(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    bool allow_ascii = PG_GETARG_BOOL(1);
    const unsigned char *p = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    int loops = 0, i, n = 0;
    unsigned pending = (1U << lengthof(display_profiles)) - 1U;
    Datum result[lengthof(display_profiles)];
    ArrayType *array;

    require_utf8();
    while (p < end && pending)
    {
        const unsigned char *before = p;
        JisUnit u = read_unit(&p, end, JIS_0213, false);
        unsigned single = u.repertoire, second = u.repertoire;

        /* Only the 0213 profiles parse a registered pair as one unit. */
        if (u.nscalar == 2)
        {
            uint32 a = decode(&before);
            uint32 b = decode(&before);
            single = mask(a);
            second = mask(b);
        }
        if (u.first < 128)
        {
            if (!allow_ascii)
                pending &= (1U << (lengthof(display_profiles) - 1));
        }
        else
        {
            for (i = 0; i < lengthof(display_profiles); i++)
            {
                unsigned target = display_profiles[i].mask;
                if (target & JIS_0213 ? !(u.repertoire & target) :
                    !(single & target) || !(second & target))
                    pending &= ~(1U << i);
            }
        }
        if ((++loops & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    for (i = 0; i < lengthof(display_profiles); i++)
        if (pending & (1U << i))
            result[n++] = CStringGetTextDatum(display_profiles[i].name);
    array = construct_array(result, n, TEXTOID, -1, false, TYPALIGN_INT);
    for (i = 0; i < n; i++)
        pfree(DatumGetPointer(result[i]));
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_ARRAYTYPE_P(array);
}

typedef struct InvalidUnitFrequency
{
    uint64 key;
    int count;
    int scalar_position;
    int utf8_byte_position;
    int bytes;
} InvalidUnitFrequency;

static int
compare_invalid_frequency(const void *left, const void *right)
{
    const InvalidUnitFrequency *a = *(InvalidUnitFrequency * const *) left;
    const InvalidUnitFrequency *b = *(InvalidUnitFrequency * const *) right;

    if (a->count != b->count)
        return a->count < b->count ? 1 : -1;
    return a->scalar_position > b->scalar_position ? 1 : a->scalar_position < b->scalar_position ? -1 : 0;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_rank_invalid_units);
Datum
pg_jis_rank_invalid_units(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    unsigned target = get_target(profile);
    int limit = PG_GETARG_INT32(2);
    bool allow_ascii = PG_GETARG_BOOL(3);
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start, *end = start + VARSIZE_ANY_EXHDR(src);
    ReturnSetInfo *rs = (ReturnSetInfo *) fcinfo->resultinfo;
    HASHCTL ctl = {0};
    HTAB *freq;
    HASH_SEQ_STATUS seq;
    InvalidUnitFrequency *item;
    InvalidUnitFrequency **items;
    int scalar = 1, loops = 0, len, count = 0, i;

    require_utf8();
    if (limit < 0 || limit > 10000)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("rank row limit must be between 0 and 10000")));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    if (limit != 0)
    {
        ctl.keysize = sizeof(uint64);
        ctl.entrysize = sizeof(InvalidUnitFrequency);
        /* Make the executor own the table if an error bypasses hash_destroy. */
        ctl.hcxt = CurrentMemoryContext;
        freq = hash_create("pg_jis unit frequencies", 64, &ctl,
                           HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);
        while (p < end)
        {
            const unsigned char *first = p;
            JisUnit u = read_unit(&p, end, target, allow_ascii);

            if (!u.valid)
            {
                uint64 key = 0;
                bool found;

                len = p - first;
                Assert(len > 0 && len <= sizeof(key));
                memcpy(&key, first, len);
                if (count == 65536)
                {
                    item = hash_search(freq, &key, HASH_FIND, NULL);
                    if (!item)
                        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                                        errmsg("more than 65536 distinct invalid units")));
                    found = true;
                }
                else
                    item = hash_search(freq, &key, HASH_ENTER, &found);
                if (found)
                    item->count++;
                else
                {
                    item->count = 1;
                    item->scalar_position = scalar;
                    item->utf8_byte_position = (int) (first - start) + 1;
                    item->bytes = len;
                    count++;
                }
            }
            scalar += u.nscalar;
            if ((++loops & 4095) == 0)
                CHECK_FOR_INTERRUPTS();
        }
        items = palloc(sizeof(*items) * Max(count, 1));
        hash_seq_init(&seq, freq);
        for (i = 0; (item = hash_seq_search(&seq)) != NULL; i++)
            items[i] = item;
        qsort(items, count, sizeof(*items), compare_invalid_frequency);
        for (i = 0; i < Min(limit, count); i++)
        {
            Datum vals[4];
            bool nulls[4] = {false};
            item = items[i];
            vals[0] = PointerGetDatum(cstring_to_text_with_len((const char *) start + item->utf8_byte_position - 1, item->bytes));
            vals[1] = Int32GetDatum(item->count);
            vals[2] = Int32GetDatum(item->scalar_position);
            vals[3] = Int32GetDatum(item->utf8_byte_position);
            tuplestore_putvalues(rs->setResult, rs->setDesc, vals, nulls);
            pfree(DatumGetPointer(vals[0]));
        }
        pfree(items);
        hash_destroy(freq);
    }
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_NULL();
}

typedef struct CP932BudgetIssue
{
    const char *status;
    int scalar_position;
    int byte_position;
    int64 bytes_before;
} CP932BudgetIssue;

/* A single pass: no encoded allocation or second repertoire validation. */
static int64
cp932_width(text *src, int64 maximum, int *invalid, CP932BudgetIssue *issue)
{
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start;
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    int64 bytes = 0;
    int pos = 0, cycles = 0;

    *invalid = 0;
    while (p < end)
    {
        const unsigned char *first = p;
        int width;

        if (*p < 128 && end - p >= 8)
        {
            uint64 word;

            memcpy(&word, p, sizeof(word));
            if ((word & UINT64CONST(0x8080808080808080)) == 0)
            {
                bytes += 8;
                p += 8;
                pos += 8;
                if (bytes > maximum)
                {
                    if (issue)
                    {
                        int spill = (int) (bytes - maximum);
                        issue->status = "byte_limit";
                        issue->scalar_position = pos - spill + 1;
                        issue->byte_position = (int) (p - start) - spill + 1;
                        issue->bytes_before = maximum;
                    }
                    return bytes;
                }
                if ((++cycles & 4095) == 0)
                    CHECK_FOR_INTERRUPTS();
                continue;
            }
        }
        if (*p < 128)
        {
            p++;
            width = 1;
        }
        else
        {
            uint32 cp = decode(&p);

            if (!(mask(cp) & CP932))
            {
                *invalid = pos + 1;
                if (issue)
                {
                    issue->status = "unrepresentable";
                    issue->scalar_position = *invalid;
                    issue->byte_position = (int) (first - start) + 1;
                    issue->bytes_before = bytes;
                }
                return bytes;
            }
            width = cp >= 0xff61 && cp <= 0xff9f ? 1 : 2;
        }
        bytes += width;
        pos++;
        if (bytes > maximum)
        {
            if (issue)
            {
                issue->status = "byte_limit";
                issue->scalar_position = pos;
                issue->byte_position = (int) (first - start) + 1;
                issue->bytes_before = bytes - width;
            }
            return bytes;
        }
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    return bytes;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_cp932_octet_length);
Datum
pg_jis_cp932_octet_length(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    int invalid;
    int64 bytes;

    require_utf8();
    bytes = cp932_width(src, PG_INT64_MAX, &invalid, NULL);
    if (invalid)
        ereport(ERROR, (errcode(ERRCODE_UNTRANSLATABLE_CHARACTER),
                        errmsg("text cannot be represented in CP932"),
                        errdetail("First unsupported Unicode scalar is at position %d.", invalid)));
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_INT64(bytes);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_cp932_fits);
Datum
pg_jis_cp932_fits(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    int64 maximum = PG_GETARG_INT64(1);
    int invalid;
    int64 bytes;

    require_utf8();
    if (maximum < 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 byte budget must be nonnegative")));
    bytes = cp932_width(src, maximum, &invalid, NULL);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_BOOL(bytes <= maximum && invalid == 0);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_cp932_diagnose);
Datum
pg_jis_cp932_diagnose(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    int64 maximum = PG_GETARG_INT64(1);
    CP932BudgetIssue issue = {0};
    int invalid;
    int64 bytes;
    Datum vals[4] = {0};
    bool nulls[4] = {false};
    TupleDesc desc;
    HeapTuple tuple;

    require_utf8();
    if (maximum < 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 byte budget must be nonnegative")));
    bytes = cp932_width(src, maximum, &invalid, &issue);
    vals[0] = CStringGetTextDatum(issue.status ? issue.status : "ok");
    vals[1] = Int64GetDatum(issue.status ? issue.bytes_before : bytes);
    if (issue.status)
    {
        vals[2] = Int32GetDatum(issue.scalar_position);
        vals[3] = Int32GetDatum(issue.byte_position);
    }
    else
        nulls[2] = nulls[3] = true;
    if (get_call_result_type(fcinfo, NULL, &desc) != TYPEFUNC_COMPOSITE)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("cp932_diagnose requires a composite return context")));
    tuple = heap_form_tuple(BlessTupleDesc(desc), vals, nulls);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_DATUM(HeapTupleGetDatum(tuple));
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_clip_cp932);
Datum
pg_jis_clip_cp932(PG_FUNCTION_ARGS)
{
    int64 maximum = PG_GETARG_INT64(1);
    CP932BudgetIssue issue = {0};
    int invalid;
    text *src;
    text *result;

    require_utf8();
    if (maximum < 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 byte budget must be nonnegative")));
    if (maximum == 0)
        PG_RETURN_TEXT_P(cstring_to_text_with_len("", 0));
    src = PG_GETARG_TEXT_PP(0);
    (void) cp932_width(src, maximum, &invalid, &issue);
    if (!issue.status)
        PG_RETURN_TEXT_P(src);
    if (invalid && issue.bytes_before < maximum)
        ereport(ERROR, (errcode(ERRCODE_UNTRANSLATABLE_CHARACTER),
                        errmsg("text cannot be represented in CP932"),
                        errdetail("First unsupported Unicode scalar is at position %d.", invalid)));
    result = cstring_to_text_with_len(VARDATA_ANY(src), issue.byte_position - 1);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_TEXT_P(result);
}

typedef struct AuditStats
{
    int bad_count;
    int first_scalar;
    int first_byte;
} AuditStats;

static AuditStats
audit_value(text *src, unsigned target, bool allow_ascii)
{
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start;
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    AuditStats total = {0, 0, 0};
    int scalar = 1, cycles = 0;

    bool ascii_allowed = allow_ascii || target == CP932;

    while (p < end)
    {
        const unsigned char *first = p;
        JisUnit u;

        if (ascii_allowed && *p < 128)
        {
            if (end - p >= 8)
            {
                uint64 word;

                memcpy(&word, p, sizeof(word));
                if ((word & UINT64CONST(0x8080808080808080)) == 0)
                {
                    p += 8;
                    scalar += 8;
                    if ((++cycles & 4095) == 0)
                        CHECK_FOR_INTERRUPTS();
                    continue;
                }
            }
            p++;
            scalar++;
            if ((++cycles & 4095) == 0)
                CHECK_FOR_INTERRUPTS();
            continue;
        }
        u = read_unit(&p, end, target, allow_ascii);

        if (!u.valid)
        {
            if (total.bad_count++ == 0)
            {
                total.first_scalar = scalar;
                total.first_byte = (int) (first - start) + 1;
            }
        }
        scalar += u.nscalar;
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    return total;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_diagnose);
Datum
pg_jis_diagnose(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    AuditStats s;
    Datum values[4];
    bool nulls[4] = {false};
    TupleDesc desc;

    require_utf8();
    s = audit_value(src, get_target(profile), PG_GETARG_BOOL(2));
    values[0] = BoolGetDatum(s.bad_count == 0);
    values[1] = Int32GetDatum(s.bad_count);
    values[2] = Int32GetDatum(s.first_scalar);
    values[3] = Int32GetDatum(s.first_byte);
    nulls[2] = nulls[3] = s.bad_count == 0;
    if (get_call_result_type(fcinfo, NULL, &desc) != TYPEFUNC_COMPOSITE)
        elog(ERROR, "diagnose requires a composite return context");
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_DATUM(HeapTupleGetDatum(heap_form_tuple(BlessTupleDesc(desc), values, nulls)));
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_audit);
Datum
pg_jis_audit(PG_FUNCTION_ARGS)
{
    ArrayType *input = PG_GETARG_ARRAYTYPE_P(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    unsigned target = get_target(profile);
    bool allow_ascii = PG_GETARG_BOOL(2);
    ArrayIterator it;
    Datum item;
    bool isnull;
    int64 index;
    ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;

    require_utf8();
    if (ARR_NDIM(input) > 1)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("pg_jis audit accepts only a one-dimensional array")));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    if (ARR_NDIM(input) == 0)
    {
        PG_FREE_IF_COPY(input, 0);
        PG_FREE_IF_COPY(profile, 1);
        PG_RETURN_NULL();
    }
    index = ARR_LBOUND(input)[0];
    it = array_create_iterator(input, 0, NULL);
    while (array_iterate(it, &item, &isnull))
    {
        Datum vals[5] = {0};
        bool nulls[5] = {false};

        CHECK_FOR_INTERRUPTS();
        vals[0] = Int32GetDatum((int32) index++);
        if (isnull)
            nulls[1] = nulls[2] = nulls[3] = nulls[4] = true;
        else
        {
            text *s = DatumGetTextPP(item);
            AuditStats a = audit_value(s, target, allow_ascii);

            vals[1] = BoolGetDatum(a.bad_count == 0);
            vals[2] = Int32GetDatum(a.bad_count);
            vals[3] = Int32GetDatum(a.first_scalar);
            vals[4] = Int32GetDatum(a.first_byte);
            if ((Pointer) s != DatumGetPointer(item))
                pfree(s);
        }
        tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, vals, nulls);
    }
    array_free_iterator(it);
    PG_FREE_IF_COPY(input, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_NULL();
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_audit_summary);
Datum
pg_jis_audit_summary(PG_FUNCTION_ARGS)
{
    ArrayType *input = PG_GETARG_ARRAYTYPE_P(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    int limit = PG_GETARG_INT32(2);
    bool allow_ascii = PG_GETARG_BOOL(3);
    unsigned target = get_target(profile);
    ArrayBuildState *examples = NULL;
    int emitted = 0;
    int64 rows = 0, null_rows = 0, invalid_rows = 0, invalid_units = 0;
    Datum vals[6];
    bool nulls[6] = {false};
    TupleDesc desc;
    HeapTuple tuple;

    require_utf8();
    if (limit < 0 || ARR_NDIM(input) > 1)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("audit_summary requires a one-dimensional array and a nonnegative example limit")));
    if (ARR_NDIM(input) != 0)
    {
        int64 index = ARR_LBOUND(input)[0];
        ArrayIterator it = array_create_iterator(input, 0, NULL);
        Datum item;
        bool isnull;

        while (array_iterate(it, &item, &isnull))
        {
            CHECK_FOR_INTERRUPTS();
            if (isnull)
                ++null_rows;
            else
            {
                text *row = DatumGetTextPP(item);
                AuditStats stats = audit_value(row, target, allow_ascii);

                if ((Pointer) row != DatumGetPointer(item))
                    pfree(row);
                if (stats.bad_count != 0)
                {
                    ++invalid_rows;
                    invalid_units += stats.bad_count;
                    if (emitted < limit)
                    {
                        examples = accumArrayResult(examples, Int32GetDatum((int32) index),
                                                    false, INT4OID, CurrentMemoryContext);
                        ++emitted;
                    }
                }
            }
            ++rows;
            ++index;
        }
        array_free_iterator(it);
    }
    vals[0] = BoolGetDatum(invalid_rows == 0);
    vals[1] = Int64GetDatum(rows);
    vals[2] = Int64GetDatum(null_rows);
    vals[3] = Int64GetDatum(invalid_rows);
    vals[4] = Int64GetDatum(invalid_units);
    vals[5] = examples ? makeArrayResult(examples, CurrentMemoryContext) :
        PointerGetDatum(construct_empty_array(INT4OID));
    if (get_call_result_type(fcinfo, NULL, &desc) != TYPEFUNC_COMPOSITE)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("audit_summary requires a composite return context")));
    tuple = heap_form_tuple(BlessTupleDesc(desc), vals, nulls);
    PG_FREE_IF_COPY(input, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_RETURN_DATUM(HeapTupleGetDatum(tuple));
}

#include "cp932_decoded.h"
#include "cp932_scalars.h"
#include "cp932_encoded.h"

#define CP932_FIXED_MAX (32 * 1024 * 1024)
#define CP932_RECORD_MAX_FIELDS 10000

/* Read exactly eight bytes, independent of pointer alignment and byte order.
 * UTF-8 text already excludes NUL; raw CP932 must check it as well. */
static inline bool
cp932_ascii8(const unsigned char *p, bool reject_nul)
{
    const uint64 high = UINT64CONST(0x8080808080808080);
    uint64 bytes;

    memcpy(&bytes, p, sizeof(bytes));
    return (bytes & high) == 0 &&
        (!reject_nul || ((bytes - UINT64CONST(0x0101010101010101)) & ~bytes & high) == 0);
}

/* Try the initial ASCII run once. Non-ASCII workloads then enter the
 * scalar loop without paying for a fast-path branch per character. */
static inline int
cp932_ascii_prefix(const unsigned char *start, const unsigned char *end)
{
    const unsigned char *p = start;

    while (end - p >= 8 && *p < 128 && cp932_ascii8(p, false))
    {
        p += 8;
        if (((p - start) & 32767) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    return (int) (p - start);
}

static inline int
cp932_codepoint(uint32 scalar)
{
    uint64 present, bit, below;
    unsigned block;

    if (scalar < 128)
        return (int) scalar;
    if (scalar >= 0xff61 && scalar <= 0xff9f)
        return 0xa1 + (int) (scalar - 0xff61);
    if (scalar > 65535)
        return -1;
    /* Canonical codes are sorted by scalar. A block mask lets us find the
     * slot directly without searching 9,206 scalars. Use unsigned arithmetic
     * only; no CPU-specific instruction, alignment or byte order required. */
    block = scalar >> 6;
    present = cp932_present[block];
    bit = UINT64CONST(1) << (scalar & 63);
    if ((present & bit) == 0)
        return -1;
    below = present & (bit - 1);
    below -= (below >> 1) & UINT64CONST(0x5555555555555555);
    below = (below & UINT64CONST(0x3333333333333333)) +
        ((below >> 2) & UINT64CONST(0x3333333333333333));
    below = (below + (below >> 4)) & UINT64CONST(0x0f0f0f0f0f0f0f0f);
    return cp932_encoded[cp932_base[block] +
                         ((below * UINT64CONST(0x0101010101010101)) >> 56)];
}

/* Return zero on a malformed codeword or NUL, and never read beyond end. */
static inline uint32
cp932_read(const unsigned char **cursor, const unsigned char *end)
{
    const unsigned char *p = *cursor;
    unsigned lead = *p++, trail, row, column;

    *cursor = p;
    if (lead < 0x80)
        return lead;
    if (lead >= 0xa1 && lead <= 0xdf)
        return 0xff61 + lead - 0xa1;
    if (lead >= 0x81 && lead <= 0x9f)
        row = lead - 0x81;
    else if (lead >= 0xe0 && lead <= 0xfc)
        row = 31 + lead - 0xe0;
    else
        return 0;
    if (p == end)
        return 0;
    trail = *p;
    if (trail >= 0x40 && trail <= 0x7e)
        column = trail - 0x40;
    else if (trail >= 0x80 && trail <= 0xfc)
        column = 63 + trail - 0x80;
    else
        return 0;
    *cursor = p + 1;
    return cp932_decoded[row * 188 + column];
}

static inline unsigned char *
cp932_emit(unsigned char *out, int code)
{
    if (code > 255)
        *out++ = (unsigned char) (code >> 8);
    *out++ = (unsigned char) code;
    return out;
}

static void
cp932_encode_error(int pos)
{
    ereport(ERROR, (errcode(ERRCODE_UNTRANSLATABLE_CHARACTER),
                    errmsg("text cannot be represented in CP932"),
                    errdetail("First unsupported Unicode scalar is at position %d.", pos)));
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_cp932_encode);
Datum
pg_jis_cp932_encode(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    const unsigned char *p = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    bytea *result;
    unsigned char *out;
    int pos;

    require_utf8();
    /* Each encoded codeword is no wider than its source UTF-8 scalar. */
    result = palloc(VARHDRSZ + VARSIZE_ANY_EXHDR(src));
    out = (unsigned char *) VARDATA(result);
    pos = cp932_ascii_prefix(p, end);
    if (pos != 0)
    {
        memcpy(out, p, pos);
        p += pos;
        out += pos;
    }
    while (p < end)
    {
        int code = cp932_codepoint(decode(&p));

        pos++;
        if (code < 0)
            cp932_encode_error(pos);
        out = cp932_emit(out, code);
        if ((pos & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    SET_VARSIZE(result, (char *) out - (char *) result);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_BYTEA_P(result);
}

/* The caller has checked the destination layout. No intermediate field bytea. */
static void
cp932_write_fixed(text *src, int width, unsigned char *out, const int *field)
{
    const unsigned char *first = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = first, *end = p + VARSIZE_ANY_EXHDR(src);
    unsigned char *limit = out + width;
    int pos;

    pos = cp932_ascii_prefix(p, p + Min(end - p, width));
    if (pos != 0)
    {
        memcpy(out, p, pos);
        p += pos;
        out += pos;
    }
    while (p < end)
    {
        const unsigned char *before = p;
        int code = cp932_codepoint(decode(&p));

        pos++;
        if (code < 0)
        {
            if (field)
                ereport(ERROR, (errcode(ERRCODE_UNTRANSLATABLE_CHARACTER),
                                errmsg("text cannot be represented in CP932"),
                                errdetail("Field %d, scalar %d (UTF-8 byte %d).", *field, pos, (int) (before - first) + 1)));
            cp932_encode_error(pos);
        }
        if (limit - out < (code > 255 ? 2 : 1))
        {
            if (field)
                ereport(ERROR, (errcode(ERRCODE_STRING_DATA_RIGHT_TRUNCATION),
                                errmsg("text does not fit the CP932 field width"),
                                errdetail("Field %d, scalar %d (UTF-8 byte %d).", *field, pos, (int) (before - first) + 1)));
            ereport(ERROR, (errcode(ERRCODE_STRING_DATA_RIGHT_TRUNCATION),
                            errmsg("text does not fit the CP932 field width"),
                            errdetail("First scalar exceeding the field width is at position %d (UTF-8 byte %d).",
                                      pos, (int) (before - first) + 1)));
        }
        out = cp932_emit(out, code);
        if ((pos & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    memset(out, 0x20, limit - out);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_encode_cp932_fixed);
Datum
pg_jis_encode_cp932_fixed(PG_FUNCTION_ARGS)
{
    int64 width = PG_GETARG_INT64(1);
    text *src;
    bytea *result;

    require_utf8();
    if (width < 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 field width must be nonnegative")));
    if (width > CP932_FIXED_MAX)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("CP932 field width exceeds 32 MiB")));

    src = PG_GETARG_TEXT_PP(0);
    result = palloc(VARHDRSZ + (Size) width);
    cp932_write_fixed(src, (int) width, (unsigned char *) VARDATA(result), NULL);
    SET_VARSIZE(result, VARHDRSZ + (Size) width);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_BYTEA_P(result);
}

static text *
cp932_decode_range(const unsigned char *start, int len, int offset, const int *field)
{
    const unsigned char *p = start, *end = start + len;
    StringInfoData out;
    text *result;
    int cycles = 0;

    if (len == 0)
        return cstring_to_text_with_len("", 0);
    /* Reserve the varlena header in the growable buffer. The buffer becomes
     * the result; no second copy of the full decoded text is needed. */
    out.maxlen = Max(Min(len, 32768), 16) + VARHDRSZ + 1;
    out.data = palloc(out.maxlen);
    out.len = VARHDRSZ;
    out.cursor = 0;
    while (p < end)
    {
        if (*p < 128 && end - p >= 8 && cp932_ascii8(p, true))
        {
            if (out.maxlen - out.len <= 8)
                enlargeStringInfo(&out, 8);
            memcpy(out.data + out.len, p, 8);
            out.len += 8;
            p += 8;
        }
        else
        {
            const unsigned char *before = p;
            uint32 scalar = cp932_read(&p, end);
            char *dest;

            if (!scalar)
            {
                int byte = offset + (int) (before - start) + 1;

                if (field)
                    ereport(ERROR, (errcode(ERRCODE_CHARACTER_NOT_IN_REPERTOIRE),
                                    errmsg("invalid CP932 codeword in fixed-width field"),
                                    errdetail("Field %d, record byte %d.", *field, byte)));
                ereport(ERROR, (errcode(ERRCODE_CHARACTER_NOT_IN_REPERTOIRE),
                                errmsg("invalid CP932 codeword for PostgreSQL text"),
                                errdetail("First invalid codeword starts at byte %d.", byte)));
            }
            if (out.maxlen - out.len <= 3)
                enlargeStringInfo(&out, 3);
            dest = out.data + out.len;
            if (scalar < 0x80)
            {
                *dest = (char) scalar;
                out.len++;
            }
            else if (scalar < 0x800)
            {
                dest[0] = (char) (0xc0 | (scalar >> 6));
                dest[1] = (char) (0x80 | (scalar & 63));
                out.len += 2;
            }
            else
            {
                dest[0] = (char) (0xe0 | (scalar >> 12));
                dest[1] = (char) (0x80 | ((scalar >> 6) & 63));
                dest[2] = (char) (0x80 | (scalar & 63));
                out.len += 3;
            }
        }
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    result = (text *) out.data;
    SET_VARSIZE(result, out.len);
    return result;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_cp932_decode);
Datum
pg_jis_cp932_decode(PG_FUNCTION_ARGS)
{
    bytea *src = PG_GETARG_BYTEA_PP(0);
    text *result;

    require_utf8();
    result = cp932_decode_range((const unsigned char *) VARDATA_ANY(src),
                                VARSIZE_ANY_EXHDR(src), 0, NULL);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_TEXT_P(result);
}

/* Shared layout validation precedes payload interpretation. */
typedef struct CpLayout
{
    ArrayType *array;
    Datum *widths;
    int count;
    int total;
} CpLayout;

static CpLayout
cp932_layout(Datum arg)
{
    CpLayout l = {0};
    bool *nulls;
    int i;

    if (toast_raw_datum_size(arg) > (Size) CP932_RECORD_MAX_FIELDS * sizeof(int32) + 8192)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("CP932 record exceeds 10000 fields")));
    l.array = DatumGetArrayTypeP(arg);
    if (ARR_NDIM(l.array) > 1)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 field widths must be a one-dimensional array")));
    if (ARR_NDIM(l.array) && ARR_DIMS(l.array)[0] > CP932_RECORD_MAX_FIELDS)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("CP932 record exceeds 10000 fields")));
    deconstruct_array(l.array, INT4OID, sizeof(int32), true, TYPALIGN_INT,
                      &l.widths, &nulls, &l.count);
    for (i = 0; i < l.count; ++i)
    {
        int w = DatumGetInt32(l.widths[i]);
        if (nulls[i] || w < 0)
            ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                            errmsg("CP932 field widths must be nonnegative and not NULL")));
        if (w > CP932_FIXED_MAX - l.total)
            ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                            errmsg("CP932 record layout exceeds 32 MiB")));
        l.total += w;
    }
    pfree(nulls);
    return l;
}

static void
cp932_check_record_size(Datum arg)
{
    if (toast_raw_datum_size(arg) > CP932_FIXED_MAX + VARHDRSZ)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("CP932 record exceeds 32 MiB")));
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_decode_cp932_record);
Datum
pg_jis_decode_cp932_record(PG_FUNCTION_ARGS)
{
    CpLayout l;
    bytea *src;
    const unsigned char *start;
    int i, offset = 0;
    ArrayType *out;

    require_utf8();
    cp932_check_record_size(PG_GETARG_DATUM(0));
    l = cp932_layout(PG_GETARG_DATUM(1));
    src = PG_GETARG_BYTEA_PP(0);
    start = (const unsigned char *) VARDATA_ANY(src);
    if (l.total != VARSIZE_ANY_EXHDR(src))
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("sum of CP932 field widths must match the input length")));
    for (i = 0; i < l.count; i++)
    {
        int width = DatumGetInt32(l.widths[i]);
        int index = ARR_LBOUND(l.array)[0] + i;

        l.widths[i] = PointerGetDatum(cp932_decode_range(start + offset, width, offset, &index));
        offset += width;
        CHECK_FOR_INTERRUPTS();
    }
    out = construct_md_array(l.widths, NULL, ARR_NDIM(l.array), ARR_DIMS(l.array),
                             ARR_LBOUND(l.array), TEXTOID, -1, false, TYPALIGN_INT);
    for (i = 0; i < l.count; i++)
        pfree(DatumGetPointer(l.widths[i]));
    pfree(l.widths);
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(l.array, 1);
    PG_RETURN_ARRAYTYPE_P(out);
}

static ArrayType *
cp932_record_values(Datum arg, const CpLayout *l)
{
    ArrayType *input;

    /* Even halfwidth kana need at most 3 UTF-8 bytes per encoded byte.
     * Additionally allow per-field varlena headers/alignment and array header. */
    if (toast_raw_datum_size(arg) > 3 * (Size) CP932_FIXED_MAX +
        (Size) CP932_RECORD_MAX_FIELDS * 16 + 128)
        ereport(ERROR, (errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
                        errmsg("text array exceeds the CP932 record input limit")));
    input = DatumGetArrayTypeP(arg);
    if (ARR_NDIM(input) != ARR_NDIM(l->array) ||
        (ARR_NDIM(input) && (ARR_DIMS(input)[0] != l->count ||
                             ARR_LBOUND(input)[0] != ARR_LBOUND(l->array)[0])))
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 values and widths must have identical one-dimensional bounds")));
    return input;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_fits_cp932_record);
Datum
pg_jis_fits_cp932_record(PG_FUNCTION_ARGS)
{
    CpLayout layout;
    ArrayType *input;
    ArrayIterator it;
    Datum value;
    bool isnull;
    bool fits = true;
    int i = 0;

    require_utf8();
    layout = cp932_layout(PG_GETARG_DATUM(1));
    input = cp932_record_values(PG_GETARG_DATUM(0), &layout);
    it = array_create_iterator(input, 0, NULL);
    while (array_iterate(it, &value, &isnull))
    {
        text *field;
        int invalid;
        int32 width = DatumGetInt32(layout.widths[i++]);
        int64 bytes;

        if (isnull)
        {
            fits = false;
            break;
        }
        field = DatumGetTextPP(value);
        bytes = cp932_width(field, width, &invalid, NULL);
        if ((Pointer) field != DatumGetPointer(value))
            pfree(field);
        if (invalid || bytes > width)
        {
            fits = false;
            break;
        }
        CHECK_FOR_INTERRUPTS();
    }
    array_free_iterator(it);
    pfree(layout.widths);
    PG_FREE_IF_COPY(input, 0);
    PG_FREE_IF_COPY(layout.array, 1);
    PG_RETURN_BOOL(fits);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_diagnose_cp932_fields);
Datum
pg_jis_diagnose_cp932_fields(PG_FUNCTION_ARGS)
{
    ReturnSetInfo *rs = (ReturnSetInfo *) fcinfo->resultinfo;
    CpLayout l;
    ArrayType *input;
    ArrayIterator it;
    Datum val;
    bool isnull;
    int i = 0;

    require_utf8();
    l = cp932_layout(PG_GETARG_DATUM(1));
    input = cp932_record_values(PG_GETARG_DATUM(0), &l);
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    it = array_create_iterator(input, 0, NULL);
    while (array_iterate(it, &val, &isnull))
    {
        Datum v[6] = {0};
        bool n[6] = {false, false, false, true, true, true};
        int width = DatumGetInt32(l.widths[i]);
        const char *status = "null_field";

        v[0] = Int32GetDatum(ARR_LBOUND(l.array)[0] + i);
        v[2] = Int32GetDatum(width);
        if (!isnull)
        {
            text *src = DatumGetTextPP(val);
            CP932BudgetIssue issue = {0};
            int invalid;
            int64 bytes = cp932_width(src, width, &invalid, &issue);

            status = issue.status ? issue.status : "ok";
            v[3] = Int32GetDatum((int32) (issue.status ? issue.bytes_before : bytes));
            n[3] = false;
            if (issue.status)
            {
                n[4] = n[5] = false;
                v[4] = Int32GetDatum(issue.scalar_position);
                v[5] = Int32GetDatum(issue.byte_position);
            }
            if ((Pointer) src != DatumGetPointer(val))
                pfree(src);
        }
        v[1] = CStringGetTextDatum(status);
        tuplestore_putvalues(rs->setResult, rs->setDesc, v, n);
        pfree(DatumGetPointer(v[1]));
        i++;
        CHECK_FOR_INTERRUPTS();
    }
    array_free_iterator(it);
    pfree(l.widths);
    PG_FREE_IF_COPY(input, 0);
    PG_FREE_IF_COPY(l.array, 1);
    PG_RETURN_NULL();
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_encode_cp932_record);
Datum
pg_jis_encode_cp932_record(PG_FUNCTION_ARGS)
{
    CpLayout l;
    ArrayType *input;
    ArrayIterator it;
    Datum value;
    bool isnull;
    bytea *record;
    int i = 0, offset = 0;

    require_utf8();
    l = cp932_layout(PG_GETARG_DATUM(1));
    input = cp932_record_values(PG_GETARG_DATUM(0), &l);
    record = palloc(VARHDRSZ + l.total);
    it = array_create_iterator(input, 0, NULL);
    while (array_iterate(it, &value, &isnull))
    {
        int width = DatumGetInt32(l.widths[i]);
        int index = ARR_LBOUND(l.array)[0] + i;
        text *v;

        if (isnull)
            ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                            errmsg("CP932 record fields must not be NULL"),
                            errdetail("Field %d is NULL; use empty text for a blank field.", index)));
        v = DatumGetTextPP(value);
        cp932_write_fixed(v, width, (unsigned char *) VARDATA(record) + offset, &index);
        if ((Pointer) v != DatumGetPointer(value))
            pfree(v);
        offset += width;
        ++i;
        CHECK_FOR_INTERRUPTS();
    }
    array_free_iterator(it);
    pfree(l.widths);
    PG_FREE_IF_COPY(input, 0);
    PG_FREE_IF_COPY(l.array, 1);
    SET_VARSIZE(record, VARHDRSZ + offset);
    PG_RETURN_BYTEA_P(record);
}

/* Return the 1-based first failing byte or 0. Raw CP932 ASCII excludes NUL. */
static int
cp932_invalid_range(const unsigned char *start, int len)
{
    const unsigned char *p = start, *end = p + len;
    int cycles = 0;

    /* Check only the initial ASCII run: Japanese-only fields stay on the
     * scalar loop. Reject NUL even within an 8-byte word. */
    while (end - p >= 8 && *p < 128 && cp932_ascii8(p, true))
    {
        p += 8;
        if (((p - start) & 32767) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    while (p < end)
    {
        const unsigned char *before = p;
        if (!cp932_read(&p, end))
            return (int) (before - start) + 1;
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    return 0;
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_cp932_first_invalid);
Datum
pg_jis_cp932_first_invalid(PG_FUNCTION_ARGS)
{
    bytea *src = PG_GETARG_BYTEA_PP(0);
    int result = cp932_invalid_range((const unsigned char *) VARDATA_ANY(src),
                                     VARSIZE_ANY_EXHDR(src));
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_INT32(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_is_valid_cp932_record);
Datum
pg_jis_is_valid_cp932_record(PG_FUNCTION_ARGS)
{
    CpLayout layout;
    bytea *src;
    const unsigned char *p;
    int i;
    bool valid;

    require_utf8();
    cp932_check_record_size(PG_GETARG_DATUM(0));
    layout = cp932_layout(PG_GETARG_DATUM(1));
    src = PG_GETARG_BYTEA_PP(0);
    p = (const unsigned char *) VARDATA_ANY(src);
    valid = VARSIZE_ANY_EXHDR(src) == layout.total;
    for (i = 0; valid && i < layout.count; i++)
    {
        int width = DatumGetInt32(layout.widths[i]);

        valid = cp932_invalid_range(p, width) == 0;
        p += width;
        CHECK_FOR_INTERRUPTS();
    }
    pfree(layout.widths);
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(layout.array, 1);
    PG_RETURN_BOOL(valid);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_diagnose_cp932_record);
Datum
pg_jis_diagnose_cp932_record(PG_FUNCTION_ARGS)
{
    CpLayout l;
    bytea *src;
    const unsigned char *start;
    int size, offset = 0, i;
    const char *status = "ok";
    Datum v[4] = {0};
    bool n[4] = {false, true, true, true};
    TupleDesc desc;
    HeapTuple out;

    require_utf8();
    cp932_check_record_size(PG_GETARG_DATUM(0));
    l = cp932_layout(PG_GETARG_DATUM(1));
    src = PG_GETARG_BYTEA_PP(0);
    start = (const unsigned char *) VARDATA_ANY(src);
    size = VARSIZE_ANY_EXHDR(src);
    for (i = 0; i < l.count; i++)
    {
        int w = DatumGetInt32(l.widths[i]);
        int bad;
        /* Layout mismatch takes precedence, just as in decode_cp932_record. */
        if (size != l.total)
            bad = w > size - offset ? size - offset + 1 : 0;
        else
            bad = cp932_invalid_range(start + offset, w);
        if (bad)
        {
            status = size < l.total ? "short_record" : "invalid_codeword";
            v[1] = Int32GetDatum(ARR_LBOUND(l.array)[0] + i);
            v[2] = Int32GetDatum(bad);
            v[3] = Int32GetDatum(offset + bad);
            n[1] = n[2] = n[3] = false;
            break;
        }
        offset += w;
        CHECK_FOR_INTERRUPTS();
    }
    if (size > l.total)
    {
        status = "long_record";
        v[3] = Int32GetDatum(l.total + 1);
        n[3] = false;
    }
    v[0] = CStringGetTextDatum(status);
    if (get_call_result_type(fcinfo, NULL, &desc) != TYPEFUNC_COMPOSITE)
        elog(ERROR, "diagnose_cp932_record requires a composite return context");
    out = heap_form_tuple(BlessTupleDesc(desc), v, n);
    pfree(l.widths);
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(l.array, 1);
    PG_RETURN_DATUM(HeapTupleGetDatum(out));
}

static inline int
raw_cp932_code(const unsigned char *p, int width)
{
    return width == 1 ? p[0] : (p[0] << 8) | p[1];
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_scan_cp932);
Datum
pg_jis_scan_cp932(PG_FUNCTION_ARGS)
{
    ReturnSetInfo *rs = (ReturnSetInfo *) fcinfo->resultinfo;
    int limit = PG_GETARG_INT32(2);
    bool only_issues = PG_GETARG_BOOL(1);
    bytea *src;
    const unsigned char *start, *p, *end;
    int emitted = 0, loops = 0;

    require_utf8();
    if (limit < 0 || limit > 10000)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("CP932 scan row limit must be between 0 and 10000")));
    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    src = PG_GETARG_BYTEA_PP(0);
    start = p = (const unsigned char *) VARDATA_ANY(src);
    end = start + VARSIZE_ANY_EXHDR(src);
    while (p < end && emitted < limit)
    {
        const unsigned char *before = p;
        uint32 scalar;
        int width, code, canonical;
        const char *status;

        if (only_issues && end - p >= 8 && *p < 128 && cp932_ascii8(p, true))
        {
            p += 8;
            if ((++loops & 4095) == 0)
                CHECK_FOR_INTERRUPTS();
            continue;
        }
        scalar = cp932_read(&p, end);
        width = scalar ? p - before : 1;
        code = raw_cp932_code(before, width);
        canonical = width == 1 ? code : cp932_codepoint(scalar);
        status = !scalar ? "invalid_codeword" : canonical != code ? "noncanonical" : "ok";
        if (!only_issues || !scalar || canonical != code)
        {
            Datum vals[6] = {0};
            bool nulls[6] = {false, false, false, !scalar, !scalar, false};
            bytea *raw = palloc(VARHDRSZ + width);

            SET_VARSIZE(raw, VARHDRSZ + width);
            memcpy(VARDATA(raw), before, width);
            vals[0] = Int32GetDatum((int) (before - start) + 1);
            vals[1] = Int32GetDatum(width);
            vals[2] = PointerGetDatum(raw);
            vals[3] = Int32GetDatum(scalar);
            vals[4] = Int32GetDatum(canonical);
            vals[5] = CStringGetTextDatum(status);
            tuplestore_putvalues(rs->setResult, rs->setDesc, vals, nulls);
            pfree(raw);
            pfree(DatumGetPointer(vals[5]));
            emitted++;
        }
        /* Do not guess where a damaged stream resumes. */
        if (!scalar)
            break;
        if ((++loops & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_NULL();
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_canonicalize_cp932);
Datum
pg_jis_canonicalize_cp932(PG_FUNCTION_ARGS)
{
    bytea *src = PG_GETARG_BYTEA_PP(0);
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = start + VARSIZE_ANY_EXHDR(src);
    const unsigned char *p = start;
    unsigned char *out = NULL;
    bytea *result = NULL;
    int loops = 0;

    require_utf8();
    while (p < end)
    {
        const unsigned char *before = p;
        uint32 scalar;
        int width, code;
        bool differs;

        if (end - p >= 8 && *p < 128 && cp932_ascii8(p, true))
        {
            if (out != NULL)
            {
                memcpy(out, p, 8);
                out += 8;
            }
            p += 8;
        }
        else
        {
            scalar = cp932_read(&p, end);
            if (!scalar)
                ereport(ERROR, (errcode(ERRCODE_CHARACTER_NOT_IN_REPERTOIRE),
                                errmsg("invalid CP932 byte sequence"),
                                errdetail("First invalid codeword starts at byte %d.", (int) (before - start) + 1)));
            width = p - before;
            code = width == 1 ? before[0] : cp932_codepoint(scalar);
            /* All one-byte codewords are canonical. Valid two-byte words always
             * encode to one or two bytes, so this operation cannot expand. */
            Assert(code > 0 && code <= 65535);
            differs = code != raw_cp932_code(before, width);
            if (differs && result == NULL)
            {
                result = palloc(VARHDRSZ + (end - start));
                out = (unsigned char *) VARDATA(result);
                memcpy(out, start, before - start);
                out += before - start;
            }
            if (out != NULL)
                out = cp932_emit(out, code);
        }
        if ((++loops & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    if (result == NULL)
        PG_RETURN_BYTEA_P(src);
    SET_VARSIZE(result, (char *) out - (char *) result);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_BYTEA_P(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_is_canonical_cp932);
Datum
pg_jis_is_canonical_cp932(PG_FUNCTION_ARGS)
{
    bytea *src = PG_GETARG_BYTEA_PP(0);
    const unsigned char *p = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    int cycles = 0;
    bool valid = true;

    while (p < end)
    {
        const unsigned char *before = p;
        uint32 scalar;
        if (end - p >= 8 && *p < 128 && cp932_ascii8(p, true))
            p += 8;
        else
        {
            scalar = cp932_read(&p, end);
            if (!scalar || (p - before == 2 &&
                cp932_codepoint(scalar) != raw_cp932_code(before, 2)))
            {
                valid = false;
                break;
            }
        }
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_BOOL(valid);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_inspect_unit);
Datum
pg_jis_inspect_unit(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    const unsigned char *first = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = first;
    const unsigned char *end = p + VARSIZE_ANY_EXHDR(src);
    JisUnit u;
    Datum units[2], vals[5] = {0};
    bool nulls[5] = {false};
    int code;
    TupleDesc desc;
    HeapTuple tuple;

    require_utf8();
    if (p == end)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("inspect_unit requires one scalar or one JIS X 0213 pair")));
    u = read_unit(&p, end, JIS_0213, false);
    if (p != end)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("inspect_unit requires one scalar or one JIS X 0213 pair")));
    units[0] = Int32GetDatum((int32) u.first);
    if (u.nscalar == 2)
    {
        p = first;
        (void) decode(&p);
        units[1] = Int32GetDatum((int32) decode(&p));
    }
    vals[0] = PointerGetDatum(construct_array(units, u.nscalar, INT4OID, 4, true, 'i'));
    vals[1] = Int32GetDatum(u.repertoire);
    vals[2] = Int32GetDatum((u.repertoire & 1) ? 0 : (u.repertoire & 2) ? 1 :
                            (u.repertoire & 16) ? 2 : -1);
    vals[3] = Int32GetDatum((u.repertoire & 4) ? 1 : (u.repertoire & 8) ? 2 : 0);
    code = u.nscalar == 1 ? cp932_codepoint(u.first) : -1;
    if (code < 0)
        nulls[4] = true;
    else
        vals[4] = Int32GetDatum(code);
    if (get_call_result_type(fcinfo, NULL, &desc) != TYPEFUNC_COMPOSITE)
        ereport(ERROR, (errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
                        errmsg("inspect_unit requires a composite return context")));
    tuple = heap_form_tuple(BlessTupleDesc(desc), vals, nulls);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_DATUM(HeapTupleGetDatum(tuple));
}

static JsonbValue *
lookup_replacement(Jsonb *mapping, const unsigned char *start, const unsigned char *end)
{
    JsonbValue key;

    key.type = jbvString;
    key.val.string.val = (char *) start;
    key.val.string.len = (int) (end - start);
    return findJsonbValueFromContainer(&mapping->root, JB_FOBJECT, &key);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_preview_replacements);
Datum
pg_jis_preview_replacements(PG_FUNCTION_ARGS)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    Jsonb *mapping = PG_GETARG_JSONB_P(2);
    bool allow_ascii = PG_GETARG_BOOL(3);
    int limit = PG_GETARG_INT32(4);
    unsigned target = get_target(profile);
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start, *end = start + VARSIZE_ANY_EXHDR(src);
    ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
    int pos = 1, emitted = 0, cycles = 0;
    JsonbIterator *it;
    JsonbIteratorToken token;
    JsonbValue field;

    require_utf8();
    if (!JB_ROOT_IS_OBJECT(mapping) || limit < 0)
        ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                        errmsg("preview requires a JSON object and a nonnegative row limit")));
    it = JsonbIteratorInit(&mapping->root);
    while ((token = JsonbIteratorNext(&it, &field, true)) != WJB_DONE)
    {
        if (token == WJB_KEY)
        {
            int n = pg_mbstrlen_with_len(field.val.string.val, field.val.string.len);

            if (n < 1 || n > 2)
                ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                                errmsg("mapping keys must contain one or two Unicode scalars")));
        }
        if (token == WJB_VALUE && field.type != jbvString)
            ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                            errmsg("mapping values must be JSON strings")));
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }

    InitMaterializedSRF(fcinfo, MAT_SRF_USE_EXPECTED_DESC);
    while (p < end && emitted < limit)
    {
        const unsigned char *before = p;
        JisUnit u = read_unit(&p, end, target, allow_ascii);
        JsonbValue *found = NULL;

        if (u.nscalar == 1 && p < end)
        {
            const unsigned char *next = p;
            JisUnit v = read_unit(&next, end, target, allow_ascii);

            /* A valid next pair must remain atomic; otherwise prefer an explicit 2-scalar key. */
            if (v.nscalar == 1 && (!u.valid || !v.valid))
            {
                found = lookup_replacement(mapping, before, next);
                if (found != NULL)
                {
                    p = next;
                    u.nscalar = 2;
                    u.valid = false;
                }
            }
        }
        if (!u.valid)
        {
            Datum vals[6] = {0};
            bool nulls[6] = {false};
            text *original = cstring_to_text_with_len((const char *) before, (int) (p - before));
            text *replacement = NULL;
            text *status;

            if (found == NULL)
                found = lookup_replacement(mapping, before, p);
            vals[0] = Int32GetDatum(pos);
            vals[1] = Int32GetDatum((int) (before - start) + 1);
            vals[2] = Int32GetDatum(u.nscalar);
            vals[3] = PointerGetDatum(original);
            if (found == NULL)
            {
                nulls[4] = true;
                status = cstring_to_text("unmapped");
            }
            else
            {
                replacement = cstring_to_text_with_len(found->val.string.val, found->val.string.len);
                vals[4] = PointerGetDatum(replacement);
                status = cstring_to_text(first_invalid(replacement, target, allow_ascii)
                                         ? "invalid_replacement" : "mapped");
                pfree(found);
            }
            vals[5] = PointerGetDatum(status);
            tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, vals, nulls);
            pfree(original);
            if (replacement != NULL)
                pfree(replacement);
            pfree(status);
            emitted++;
        }
        pos += u.nscalar;
        if ((++cycles & 4095) == 0)
            CHECK_FOR_INTERRUPTS();
    }
    PG_FREE_IF_COPY(src, 0);
    PG_FREE_IF_COPY(profile, 1);
    PG_FREE_IF_COPY(mapping, 2);
    PG_RETURN_NULL();
}

/* Preserve input bytes; buffer only when at least one unit is removed. */
static Datum
filter_chars(FunctionCallInfo fcinfo, bool keep)
{
    text *src = PG_GETARG_TEXT_PP(0);
    text *profile = PG_GETARG_TEXT_PP(1);
    unsigned target = get_target(profile);
    bool ascii_valid = PG_GETARG_BOOL(2) || target == CP932;
    const unsigned char *start = (const unsigned char *) VARDATA_ANY(src);
    const unsigned char *p = start;
    const unsigned char *end = start + VARSIZE_ANY_EXHDR(src);
    const unsigned char *run = start;
    StringInfoData output = {0};
    bool removed = false;
    int until_interrupt = 4096;
    text *result;

    require_utf8();
    while (p < end)
    {
        const unsigned char *first = p;
        bool retain;

        if (*p < 128)
        {
            p++;
            if (end - first >= 8)
            {
                uint64 word;

                memcpy(&word, first, sizeof(word));
                if ((word & UINT64CONST(0x8080808080808080)) == 0)
                    p = first + sizeof(word);
            }
            retain = ascii_valid == keep;
        }
        else
            retain = read_unit(&p, end, target, false).valid == keep;

        if (!retain)
        {
            removed = true;
            if (first != run)
            {
                if (!output.data)
                    initStringInfo(&output);
                appendBinaryStringInfo(&output, (const char *) run, (int) (first - run));
            }
            run = p;
        }
        if (--until_interrupt == 0)
        {
            CHECK_FOR_INTERRUPTS();
            until_interrupt = 4096;
        }
    }
    PG_FREE_IF_COPY(profile, 1);
    if (!removed)
        PG_RETURN_TEXT_P(src);
    if (p != run)
    {
        if (!output.data)
            initStringInfo(&output);
        appendBinaryStringInfo(&output, (const char *) run, (int) (p - run));
    }
    result = output.data ? cstring_to_text_with_len(output.data, output.len) :
        cstring_to_text_with_len("", 0);
    if (output.data)
        pfree(output.data);
    PG_FREE_IF_COPY(src, 0);
    PG_RETURN_TEXT_P(result);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_keep_chars);
Datum
pg_jis_keep_chars(PG_FUNCTION_ARGS)
{
    return filter_chars(fcinfo, true);
}

PG_JIS_FUNCTION_INFO_V1(pg_jis_drop_chars);
Datum
pg_jis_drop_chars(PG_FUNCTION_ARGS)
{
    return filter_chars(fcinfo, false);
}

#include "table_map.inc"
