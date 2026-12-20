#!/usr/bin/env bash
# Only the release owner records these pins, outside the candidate revision.
set -euo pipefail
fail() { printf 'release identity: %s\n' "$1" >&2; exit 1; }
oid() { [[ "$1" =~ ^[0-9a-f]{40}$ && "$1" != 0000000000000000000000000000000000000000 ]]; }

head=$(git rev-parse --verify 'HEAD^{commit}')
case "$GITHUB_EVENT_NAME" in
  pull_request|workflow_dispatch)
    printf 'dry-run on commit %s; no native signature or Release upload\n' "$head"
    exit 0;;
  push) ;;
  *) fail "unknown event";;
esac
ref=refs/tags/v1.0.0
[[ "$GITHUB_REF" == "$ref" && "$GITHUB_REPOSITORY" == ShutenOishi/pg_jis ]] || fail "unexpected tag or repository"
[[ "${EXPECTED_PUBLIC_REPO_ID:-}" =~ ^[1-9][0-9]*$ && "$EXPECTED_PUBLIC_REPO_ID" == "$GITHUB_REPOSITORY_ID" ]] || fail "public repository ID"
jq -e --arg ref "$ref" --arg rid "$EXPECTED_PUBLIC_REPO_ID" '
  .ref == $ref and .created == true and .deleted == false and .forced == false and
  .repository.private == false and (.repository.id|tostring) == $rid
' "$GITHUB_EVENT_PATH" >/dev/null || fail "not a creation in the approved public repository"
after=$(jq -er '.after' "$GITHUB_EVENT_PATH")
for value in "$after" "$GITHUB_SHA" "${EXPECTED_PUBLIC_COMMIT:-}" "${EXPECTED_AUDITED_TREE:-}"; do
  oid "$value" || fail "missing or invalid public commit, audited tree or event object"
done
[[ "$(git cat-file -t "$ref")" == tag ]] || fail "annotated release tag required"
# GitHub can supply a peeled commit or an annotated tag object for the push.
case "$(git cat-file -t "$after")" in
  commit) ;;
  tag) [[ "$(git rev-parse --verify "$ref")" == "$after" ]] || fail "event tag object changed";;
  *) fail "event object is neither tag nor commit";;
esac
for object in "$after" "$GITHUB_SHA" "$ref"; do
  [[ "$(git rev-parse --verify "${object}^{commit}")" == "$head" ]] || fail "event/tag does not resolve to checked-out commit"
done
[[ "$head" == "$EXPECTED_PUBLIC_COMMIT" && "$(git rev-parse --verify 'HEAD^{tree}')" == "$EXPECTED_AUDITED_TREE" ]] || fail "release was not approved for this commit and tree"
printf 'approved release commit %s, tree %s\n' "$head" "$EXPECTED_AUDITED_TREE"
