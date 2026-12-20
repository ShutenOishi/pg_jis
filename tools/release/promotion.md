# Release identity and byte-for-byte handoff

A dry run produces inspection evidence, not a published or signed release. The procedure below requires separate owner approval. A green private CI run does not authorize any public operation.

## Before the first public tag

1. From the allowlisted public snapshot (not the entire development tree), record the approved **Git tree**. After creating the new public repository, independently record its numeric repository ID and bootstrap commit. Compare `git rev-parse 'HEAD^{tree}'` on the public checkout with the approved snapshot tree. The public commit may differ from the private commit; do not substitute the private commit or an assumed tree. If any byte or mode differs, stop for a new audit.
2. The owner records the exact ID as `PG_JIS_PUBLIC_REPOSITORY_ID`, bootstrap commit as `PG_JIS_V100_PUBLIC_COMMIT`, and audited tree as `PG_JIS_V100_AUDITED_TREE` in the public **repository** Actions variables, not in a file shipped by the candidate or an environment-only variable. Limit who may change these independent pins. Do not configure conflicting overrides.
3. Before allowing the first tag, enable tag rules for `v1.0.0`: constrain creation to the designated owner/release actor; independently prohibit updates and deletions (do not grant that actor a blanket bypass of all rules). Configure the `approved-release-proof` environment with a required, independent reviewer, prevention of self-review and deployment restricted to the intended tag. Confirm actual enforcement on this account/plan, including bypass privileges. If these protections or independent pins are unavailable, do not proceed.
4. The annotated tag must point to that very commit. The tag-creation event and runner event SHA are peeled independently to commits, never trusted by tag name alone. A mismatched repository ID, push target, commit or tree stops the build. A manual dispatch or pull request cannot issue native proofs.

## Promote the same bytes only

1. For a successful authorized tag build, record the repository ID, public commit/tree, tag, Actions run ID and **attempt**. Obtain the separate `release-pin` artifact from this run and record both its artifact ID and the SHA-256 of its `release-pin.json`. Read the distribution artifact ID and archive digest from the same run's upload output, not from a file name alone. Attempt 1 uses `verified-distribution-artifacts` and `release-pin`; later attempts add `-attempt-N`. If a partial retry lacks another stage from the same attempt, stop: never reuse an earlier attempt's receipts.
2. Compare those values with the JSON pin. Download the Actions archive **by its immutable ID** and check its archive SHA-256 before extraction. For example, on a clean Linux checkout of the approved public commit, with the independently recorded variables set:

   ```sh
   R=ShutenOishi/pg_jis
   gh api "repos/$R/actions/artifacts/$ARTIFACT_ID/zip" > distribution.actions.zip
   printf '%s  distribution.actions.zip\n' "$ARCHIVE_SHA256" | sha256sum --strict --check
   printf '%s  release-pin.json\n' "$PIN_SHA256" | sha256sum --strict --check
   unzip -q distribution.actions.zip -d distribution
   python3 tools/release/promotion.py check --root distribution --receipt release-pin.json \
     --repo-id "$REPOSITORY_ID" --commit "$PUBLIC_COMMIT" --ref refs/tags/v1.0.0 \
     --run "$RUN_ID" --attempt "$RUN_ATTEMPT" --artifact-id "$ARTIFACT_ID" --archive-sha "$ARCHIVE_SHA256"
   ```

3. Require successful native SLSA and SPDX proofs for each of the eight assets in that same run/attempt. Record the eight proof artifact IDs and archive digests; verify the subject, expected repository/workflow/commit and SPDX predicate for each. The private dry-run pin and hashes do not replace these proofs.
4. A separately authorized operator attaches the six original ZIPs, the two original PDFs, **all eight** matching `.spdx.json` sidecars and `SHA256SUMS.txt` from the inspected distribution, and provides the eight matching SLSA and eight SPDX attestation bundles. Never re-render a PDF, rebuild, re-compress or rewrite a sidecar. Do not use GitHub's automatic source archives in place of the inspected source/PGXN ZIP.
5. Download the final attachments and compare the published checksum file to the pinned checksum-file digest, then verify all **16** files byte-for-byte against it and the pin. Check native proofs for every subject and preserve the pin/IDs with the release record. Use that exact source ZIP for PGXN; pgextwin may admit the five original Windows URLs only after fixed-URL GETs, IDs, lengths, SHA-256s, notices and proofs all match. Missing evidence means stop, not regenerate.

[GitHub Actions artifact REST endpoints](https://docs.github.com/en/rest/actions/artifacts) and [repository rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/about-rulesets).
