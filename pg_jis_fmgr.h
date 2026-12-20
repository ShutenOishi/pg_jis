#ifndef PG_JIS_FMGR_H
#define PG_JIS_FMGR_H

#include "fmgr.h"

/*
 * On PostgreSQL 15, PG_FUNCTION_INFO_V1 declares the SQL function without
 * PGDLLEXPORT. MSVC rejects adding the attribute on a subsequent definition.
 * Define the same V1 metadata with consistent export declarations on 15;
 * the PostgreSQL macro handles both annotations starting with 16.
 */
#if PG_VERSION_NUM < 160000
#define PG_JIS_FUNCTION_INFO_V1(fn) \
    extern PGDLLEXPORT Datum fn(PG_FUNCTION_ARGS); \
    extern PGDLLEXPORT const Pg_finfo_record *pg_finfo_##fn(void); \
    const Pg_finfo_record * \
    pg_finfo_##fn(void) \
    { \
        static const Pg_finfo_record info = {1}; \
        return &info; \
    } \
    extern int pg_jis_fmgr_declaration
#else
#define PG_JIS_FUNCTION_INFO_V1(fn) PG_FUNCTION_INFO_V1(fn)
#endif

#endif
