EXTENSION = pg_jis
MODULE_big = pg_jis
OBJS = pg_jis.o pg_jis_charset.o pg_jis_table_audit.o
DATA = pg_jis--1.0.sql
PG_CONFIG ?= pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

pg_jis.o pg_jis.bc: jis_tables.h cp932_decoded.h cp932_scalars.h cp932_encoded.h table_map.inc pg_jis_table_limits.h pg_jis_fmgr.h pg_jis_profile.h
pg_jis_charset.o pg_jis_charset.bc pg_jis_table_audit.o pg_jis_table_audit.bc: pg_jis_table_limits.h pg_jis_fmgr.h pg_jis_profile.h

.PHONY: check-tables check-source-tables test-sql
check-tables:
	python3 tools/generate.py --check
	python3 tools/generate_cp932.py --check
	python3 tools/check_mapping_notices.py

check-source-tables:
	@test -n "$(MAPPING_SOURCE_DIR)" || { echo "Set MAPPING_SOURCE_DIR to the directory containing the pinned source files" >&2; exit 2; }
	python3 tools/generate.py --source-dir "$(MAPPING_SOURCE_DIR)" --check
	python3 tools/generate_cp932.py --source-dir "$(MAPPING_SOURCE_DIR)" --check
	python3 tools/audit_mapping_sources.py "$(MAPPING_SOURCE_DIR)"
	python3 tools/check_mapping_notices.py

test-sql:
	@set -e; for test in tests/test.sql tests/test_*.sql; do \
		printf 'Running %s\n' "$$test"; \
		psql -X -v ON_ERROR_STOP=1 -f "$$test"; \
	done
