# pg_jis release artifacts (maintainers only)

This workflow cannot publish. A same-repository draft pull request that touches it runs the normal CI and a separate, read-only artifact dry run. Manual dispatch can be used after this workflow is on the default branch; dispatch never attests or publishes. The only native provenance and SPDX signing route requires a push of the **annotated** v1.0.0 tag to the verified public repository ID, with approval of the `approved-release-proof` environment. Private dry-run provenance JSON is useful build evidence but is explicitly **not an attestation**. GitHub does not offer native artifact attestation for ordinary Free/Pro/Team private repositories.

## Artifacts

The public release requires **eight distribution files**: one source ZIP (also the PGXN archive), five Windows x64 ZIPs (one each for PostgreSQL 15–19), and the Japanese and English API reference PDFs. The SPDX documents, checksums and attestations are verification evidence, not additional distributions.

The artifact names below are for attempt 1. Before attaching release files, follow [the release handoff checklist](promotion.md) to record the run and attempt, identify the matching `release-pin` and distribution artifact, and verify the original files.

| Actions artifact | What to inspect |
| --- | --- |
| `staged-source`, `staged-pg15` … `staged-pg19` | Each ZIP, its file-level SPDX 2.3 inventory and its inspection receipt. Each Windows artifact also includes an installation receipt and ABI output. |
| `staged-pdf` | Both API PDFs, an SPDX 2.3 inventory per PDF, and their rendering and inspection evidence. |
| `verified-distribution-artifacts` | The six ZIPs and two PDFs, eight matching `.spdx.json` files, `SHA256SUMS.txt`, and build evidence. The checksum list has 16 entries: one for each distribution file and one for each SPDX file. |
| `public-proof-*` (approved public tag only) | Each of the eight distributions has two attestations: SLSA build provenance and an SPDX SBOM attestation (eight of each). Private dry runs do not produce these bundles. |

For a release, attach the eight inspected distributions, their eight SPDX files and `SHA256SUMS.txt` from the same verified artifact. Do not rebuild the ZIPs or render the PDFs again. On the approved public route, retain both bundles for each distribution so that its provenance and SBOM can be verified. The workflow itself does not create a GitHub Release or publish to PGXN or pgextwin.

For each Windows ZIP, the candidate evidence records its versioned URL, byte length and SHA-256. Private dry-run evidence contains no public repository, release or asset IDs and does not qualify the ZIP for the pgextwin catalog. Admission requires a separate check of all five published upstream ZIPs and their attestations.

The source/PGXN ZIP contains 92 files: the 91 paths in [the source allowlist](source-files.txt) and the committed `META.json`. Two local builds from the same checkout must match before upload. The release tools, Git-only files, `SECURITY.md`, generated Pages and PDFs, and raw mapping inputs are not part of this ZIP. Existing third-party notices retain their exact upstream attribution. The Windows stack reuses the frozen CI's pinned EDB and chooses MSVC via its existing developer-shell setup. The release runner enables reproducible linking, compares a same-run rebuild in a second directory, and records exact MSVC, toolset, Windows SDK and runner image for support and reruns. Same inputs and toolchain are required; hosted runner changes may change the binaries. Treat such output differences as distinct builds, not additional copies of a fixed release.

Re-run locally inside the audited checkout with Python 3.11 or later: python tools/release/package.py source --out stage; inspect the ZIP with python tools/release/package.py inspect stage/pg_jis-1.0.0.zip. For Windows, use the same five checksum pins and a disposable Windows Actions runner. PGXN official META validation and Windows/PGXN public GET verification are separate final release gates. Package version is 1.0.0, installed DB version 1.0.
