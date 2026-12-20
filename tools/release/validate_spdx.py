#!/usr/bin/env python3
"""Fail closed on the official SPDX 2.3 schema and SPDX semantic validation."""
import argparse
import json
from pathlib import Path
import re

from jsonschema import Draft7Validator
from spdx_tools.spdx.parser.parse_anything import parse_file
from spdx_tools.spdx.validation.document_validator import validate_full_spdx_document

from package import MAJORS, SOURCE, digest, require, win_name
from pdf_assets import PDFS

# Official spdx/spdx-spec v2.3 at aadf3b0b8dbbabdb4d880b0fc714255fea436ff7.
SCHEMA_SHA256 = "239208b7ac287b3cf5d9a9af23f9d69863971102a5e1587a27a398b43490b89b"


def validate(directory, schema_path):
    schema_bytes = schema_path.read_bytes()
    require(digest(schema_bytes) == SCHEMA_SHA256, "official SPDX 2.3 schema digest mismatch")
    schema = json.loads(schema_bytes)
    Draft7Validator.check_schema(schema)
    validator = Draft7Validator(schema)
    names = {SOURCE, *(win_name(major) for major in MAJORS), *PDFS}
    expected = {directory / (name + ".spdx.json") for name in names}
    require(set(directory.glob("*.spdx.json")) == expected, "expected exactly eight release SPDX files")
    for path in sorted(expected):
        value = json.loads(path.read_text(encoding="utf-8"))
        schema_error = next(validator.iter_errors(value), None)
        if schema_error is not None:
            raise ValueError(f"{path.name}: official SPDX 2.3 schema violation at "
                             f"{list(schema_error.absolute_path)}: {schema_error.message}")
        require(value.get("spdxVersion") == "SPDX-2.3", f"{path.name}: SPDX version mismatch")
        for entry in value.get("files", []):
            sha1 = [row["checksumValue"] for row in entry["checksums"] if row["algorithm"] == "SHA1"]
            require(len(sha1) == 1 and re.fullmatch(r"[0-9a-f]{40}", sha1[0]),
                    f"{path.name}: SPDX 2.3 section 8.4 requires exactly one SHA1 for {entry['fileName']}")
        errors = validate_full_spdx_document(parse_file(str(path)))
        require(not errors, f"{path.name}: SPDX semantic validation failed: "
                + "; ".join(violation.validation_message for violation in errors))
        print(f"PASS: {path.name}: official SPDX 2.3 JSON schema, section 8.4 and spdx-tools semantics")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--schema", type=Path, required=True)
    parser.add_argument("--directory", type=Path, required=True)
    args = parser.parse_args()
    validate(args.directory, args.schema)


if __name__ == "__main__":
    main()
