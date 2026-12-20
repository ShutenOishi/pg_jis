"""Offline contract tests. Simulated tag metadata never creates a tag or requests signing."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from promotion import ASSETS, FILES, selection, sha

BASE = Path(__file__).resolve().parent
COMMIT, TREE, TAG, OTHER = (c * 40 for c in "abcd")


class RefTests(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.d = Path(t.name)
        stub = self.d / "git"
        stub.write_text("""#!/bin/sh
case "$*" in
 'cat-file -t refs/tags/v1.0.0') echo "${FIX_TAG_TYPE:-tag}";;
 "cat-file -t $FIX_TAG") echo tag;;
 "cat-file -t $FIX_HEAD"|"cat-file -t $FIX_OTHER") echo commit;;
 'rev-parse --verify refs/tags/v1.0.0') echo "${FIX_TAG_POINTER:-$FIX_TAG}";;
 'rev-parse --verify HEAD^{commit}'|'rev-parse --verify refs/tags/v1.0.0^{commit}') echo "$FIX_HEAD";;
 'rev-parse --verify HEAD^{tree}') echo "$FIX_TREE";;
 "rev-parse --verify ${FIX_HEAD}^{commit}"|"rev-parse --verify ${FIX_TAG}^{commit}") echo "$FIX_HEAD";;
 "rev-parse --verify ${FIX_OTHER}^{commit}") echo "$FIX_OTHER";;
 *) exit 2;;
esac
""")
        stub.chmod(0o700)
        self.event = {"ref": "refs/tags/v1.0.0", "after": TAG, "created": True,
                      "deleted": False, "forced": False, "repository": {"id": 123, "private": False}}
        self.env = dict(PATH=str(self.d) + os.pathsep + os.environ["PATH"],
                        GITHUB_EVENT_NAME="push", GITHUB_REF=self.event["ref"], GITHUB_SHA=COMMIT,
                        GITHUB_EVENT_PATH=str(self.d/"event.json"), GITHUB_REPOSITORY="ShutenOishi/pg_jis",
                        GITHUB_REPOSITORY_ID="123", EXPECTED_PUBLIC_REPO_ID="123",
                        EXPECTED_PUBLIC_COMMIT=COMMIT, EXPECTED_AUDITED_TREE=TREE,
                        FIX_HEAD=COMMIT, FIX_TREE=TREE, FIX_TAG=TAG, FIX_OTHER=OTHER)

    def status(self, **kwargs):
        (self.d/"event.json").write_text(json.dumps(self.event))
        return subprocess.run(["bash", BASE/"verify-ref.sh"], capture_output=True,
                              env={**self.env, **kwargs}).returncode

    def test_push_after_may_be_tag_object_or_commit(self):
        for after in (TAG, COMMIT):
            with self.subTest(after=after):
                self.event["after"] = after
                self.assertEqual(self.status(), 0)

    def test_missing_or_inconsistent_pins(self):
        for key, bad in (("EXPECTED_AUDITED_TREE", ""), ("EXPECTED_PUBLIC_COMMIT", OTHER),
                         ("EXPECTED_AUDITED_TREE", OTHER), ("GITHUB_SHA", OTHER),
                         ("EXPECTED_PUBLIC_REPO_ID", "124"), ("FIX_TAG_TYPE", "commit"),
                         ("FIX_TAG_POINTER", OTHER)):
            with self.subTest(key=key, bad=bad):
                self.assertNotEqual(self.status(**{key: bad}), 0)

    def test_wrong_event_target_and_noncreation(self):
        for key, value in (("after", OTHER), ("created", False), ("deleted", True), ("forced", True)):
            with self.subTest(key=key):
                old = self.event[key]
                self.event[key] = value
                self.assertNotEqual(self.status(), 0)
                self.event[key] = old

    def test_dry_run_needs_no_public_pin(self):
        self.assertEqual(self.status(GITHUB_EVENT_NAME="pull_request", EXPECTED_PUBLIC_COMMIT=""), 0)
        self.assertEqual(self.status(GITHUB_EVENT_NAME="workflow_dispatch", EXPECTED_PUBLIC_COMMIT=""), 0)
        self.assertNotEqual(self.status(GITHUB_EVENT_NAME="other"), 0)


class PromotionTests(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.d = Path(t.name)
        self.ref = "refs/heads/main"
        for name in FILES:
            (self.d/name).write_bytes(name.encode())
        self.lines = [f"{sha(self.d/n)}  {n}\n" for n in sorted(FILES)]
        self.sums = self.d/"SHA256SUMS.txt"
        self.sums.write_text("".join(self.lines))
        self.evidence = self.d/"build-evidence.json"
        self.evidence.write_text(json.dumps({"commit": COMMIT, "run_id": "12", "run_attempt": "2",
            "input_ref": self.ref, "assets": [{"artifact": n, "sha256": sha(self.d/n),
            "bytes": (self.d/n).stat().st_size} for n in sorted(ASSETS)]}))

    def pin(self, **kwargs):
        args = dict(repo_id="123", run="12", attempt="2", artifact_id="34", archive_sha="e"*64,
                    commit=COMMIT, ref=self.ref)
        return selection(self.d, **{**args, **kwargs})

    def test_exact_release_cohort(self):
        pin = self.pin()
        self.assertEqual((len(pin["files"]), pin["run_attempt"], pin["distribution_artifact_id"]),
                         (16, "2", "34"))
        self.assertNotEqual(pin, self.pin(artifact_id="35"))

    def test_foreign_attempt_or_missing_identifiers(self):
        for change in ({"attempt": "1"}, {"run": ""}, {"artifact_id": ""}, {"archive_sha": "bad"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.pin(**change)

    def test_missing_duplicate_and_extra_checksum(self):
        for lines in (self.lines[1:], self.lines + [self.lines[0]], self.lines + ["f"*64 + "  extra\n"]):
            with self.subTest(count=len(lines)), self.assertRaises(ValueError):
                self.sums.write_text("".join(lines))
                self.pin()

    def test_changed_sidecar_is_not_the_verified_file(self):
        (self.d/"pg_jis-api-ja.pdf.spdx.json").write_text("different")
        with self.assertRaises(ValueError):
            self.pin()


if __name__ == "__main__":
    unittest.main()
