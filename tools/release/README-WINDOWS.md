# pg_jis Windows x64

Use the ZIP that matches the PostgreSQL server's major version. Verify its SHA-256, attestation and SBOM before use. Use that installation's pg_config to locate pkglibdir and sharedir. Copy lib/pg_jis.dll to pkglibdir and the two files from share/extension to sharedir/extension. On a UTF-8 database, run CREATE EXTENSION pg_jis. Database extension version: 1.0. The default schema is jis_ext.

The project license, mapping-data notices and provenance are included in this ZIP. Retain them with the package.
