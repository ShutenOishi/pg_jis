#!/usr/bin/env python3
"""Pin a single Actions artifact after upload; check the same 16 files before promotion."""
import argparse
import hashlib
import json
from pathlib import Path
import re

from package import MAJORS, SOURCE, win_name

ASSETS = {SOURCE, *(win_name(m) for m in MAJORS), "pg_jis-api-ja.pdf", "pg_jis-api-en.pdf"}
FILES = ASSETS | {n + ".spdx.json" for n in ASSETS}


def checked(condition, message):
    if not condition:
        raise ValueError(message)


def sha(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def selection(root, repo_id, commit, run, attempt, artifact_id, archive_sha, ref):
    for value in (repo_id, run, attempt, artifact_id):
        checked(re.fullmatch("[1-9][0-9]*", value), "expected positive numeric identity")
    checked(re.fullmatch("[0-9a-f]{40}", commit), "invalid commit")
    checked(re.fullmatch("[0-9a-f]{64}", archive_sha), "invalid Actions artifact digest")
    checked(ref.startswith("refs/"), "missing ref")
    manifest = root / "SHA256SUMS.txt"
    entries = {}
    for line in manifest.read_text("ascii").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  ([\w.-]+)", line, re.ASCII)
        checked(match is not None, "invalid checksum line")
        digest, name = match.groups()
        checked(name in FILES and name not in entries, "unknown or duplicate checksum entry")
        path = root / name
        checked(not path.is_symlink() and path.is_file() and sha(path) == digest, f"wrong bytes: {name}")
        entries[name] = {"sha256": digest, "bytes": path.stat().st_size}
    checked(set(entries) == FILES, "expected checksums for precisely 8 assets and 8 SPDX sidecars")
    evidence = json.loads((root / "build-evidence.json").read_bytes())
    checked((evidence["commit"], evidence["input_ref"], evidence["run_id"], evidence["run_attempt"]) ==
            (commit, ref, run, attempt), "wrong build receipt identity")
    assets = evidence["assets"]
    checked(len(assets) == 8 and {a["artifact"] for a in assets} == ASSETS, "incorrect build subjects")
    checked(all(entries[a["artifact"]] == {"bytes": a["bytes"], "sha256": a["sha256"]} for a in assets),
            "subject differs from verified build receipt")
    return {"format": "pg-jis-promotion-pin/v1", "repository_id": repo_id, "commit": commit, "ref": ref,
            "run_id": run, "run_attempt": attempt, "distribution_artifact_id": artifact_id,
            "actions_archive_sha256": archive_sha, "checksum_file_sha256": sha(manifest), "files": entries}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("operation", choices=["seal", "check"])
    p.add_argument("--root", type=Path, required=True)
    p.add_argument("--receipt", type=Path, required=True)
    for key in ("repo-id", "commit", "ref", "run", "attempt", "artifact-id", "archive-sha"):
        p.add_argument("--" + key, required=True)
    a = p.parse_args()
    pin = selection(a.root, a.repo_id, a.commit, a.run, a.attempt, a.artifact_id,
                    a.archive_sha.removeprefix("sha256:"), a.ref)
    if a.operation == "seal":
        with a.receipt.open("x", encoding="utf8", newline="\n") as fh:
            json.dump(pin, fh, indent=2, sort_keys=True)
            fh.write("\n")
    else:
        checked(pin == json.loads(a.receipt.read_bytes()), "promotion pin differs from the exact cohort")
    print(f"{a.operation}: 8 assets and 8 sidecars; run {a.run} attempt {a.attempt}, artifact {a.artifact_id}")


if __name__ == "__main__":
    main()
