#ifndef PG_JIS_PROFILE_H
#define PG_JIS_PROFILE_H

/* Internal scanner bridge for table diagnostics. Inputs are prevalidated UTF-8. */
extern unsigned pg_jis_parse_target(text *arg);
extern int pg_jis_first_invalid_bytes(const char *data, int len,
                                     unsigned target, bool allow_ascii);

#endif
