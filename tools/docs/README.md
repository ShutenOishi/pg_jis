# Generating the API reference

This directory contains the scripts that build and verify the bilingual SQL API reference (HTML for GitHub Pages and searchable A4 PDFs) for `pg_jis` DB version `1.0`.

## Canonical sources

The extension SQL definition and Markdown documentation remain authoritative:

- `pg_jis--1.0.sql` and `docs/sql-contract.md`: function signatures, return types, and line anchors for all 54 functions.
- `docs/api.md`: canonical Japanese API notes and per-function summaries.
- `tools/docs/reference-en.json`: English per-function summaries only.
- `docs/api-examples.sql`: shared fixture and runnable SQL examples used by both languages and both output formats, and executed in CI against an isolated PostgreSQL 19 database.

The generator cross-checks all 54 signatures, return types, source line anchors, summaries, and example arities before writing any output.

## Commands

Run the following commands from the repository root:

~~~sh
# Regenerate docs/api/index.html, docs/en/api/index.html, and docs/sitemap.xml.
python3 tools/docs/api_reference.py --write

# Verify generated HTML signatures, examples, SEO metadata, and sitemap entries.
python3 tools/docs/verify_api_output.py

# Emit an optional SQL assertion for an installed PostgreSQL catalog.
python3 tools/docs/api_reference.py --catalog-sql /tmp/pg-jis-api-catalog.sql

# Render both JA and EN PDFs from the same model (requires PyMuPDF, fontTools, and Noto Sans CJK JP).
python3 -m pip install 'PyMuPDF==1.26.6' 'fonttools==4.61.1'
python3 tools/docs/api_reference.py --pdf /tmp/pg-jis-api-pdf
~~~

## Fonts and PDF verification

By default, the PDF renderer looks for Noto Sans CJK TTC files in `/usr/share/fonts/opentype/noto` (Debian package: `fonts-noto-cjk`). Set `PG_JIS_FONT_DIR` to override that directory.

When rendering PDFs, `render_pdf.py` verifies that face 0 is Japanese (`JP`), retains glyph IDs when subsetting embedded fonts, and checks all 54 PDF bookmarks, text bounds, and displayed signatures/examples. Use the same toolchain versions and fonts when comparing or publishing PDFs.

## Editing and tracking policy

- **Do not edit generated API HTML by hand.** Edit the canonical Markdown (`docs/api.md`), English summaries (`tools/docs/reference-en.json`), shared examples (`docs/api-examples.sql`), stylesheets (`docs/pages.css`, `docs/api-reference.css`), or the generator template (`tools/docs/api_reference.py`), then rerun `python3 tools/docs/api_reference.py --write` and `python3 tools/docs/verify_api_output.py`.
- **HTML outputs are tracked** so GitHub Pages can serve `/docs` directly without a separate deployment workflow.
- **PDF outputs are not tracked** in Git to avoid duplicating a single source in binary form, inflating repository history, or obscuring copy changes in diffs. Regenerate and inspect them for each approved release.
- **No script publishes anything.** None of the scripts create a GitHub Release, enable GitHub Pages, or upload artifacts. The source/PGXN packaging allowlist excludes all generated website pages and PDFs.

## Pages analytics
- After deployment, verify the URL-prefix property for `https://shutenoishi.github.io/pg_jis/` in Search Console using the public homepage HTML token.
- Before deploying, confirm **Enhanced measurement is off** for the `G-FLK3ECPMFC` web stream (Admin → Data streams → the web stream), automatic Google tag event detection is off, and the tag has no additional destinations. These are account settings, not checked by repository CI. See [Enhanced measurement](https://support.google.com/analytics/answer/9216061) and [avoiding personal information](https://support.google.com/analytics/answer/6366371).
- `docs/analytics.js` measures one page view per page load without waiting for a click. It supplies a fixed canonical URL and suppresses referrer and advertising signals; it does not add inputs to Analytics events. Keep any input forms off measurement until they are reviewed. In a test browser, verify the reported URL stays canonical even when a query or fragment is present, without sending test data to production.
