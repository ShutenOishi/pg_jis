#!/usr/bin/env python3
"""Re-inspect a same-run cohort and output checksums and explicitly unsigned build evidence."""
import argparse
import json
import os
import shutil
from pathlib import Path

from package import (MAJORS, SOURCE, digest, git, inspect_zip, require, source_files,
                     win_name, windows_layout, write_json)
from pdf_assets import PDFS, EVIDENCE as PDF_EVIDENCE, verify as verify_pdf

def load(p):
    return json.loads(p.read_text(encoding="utf-8-sig"))

def verify_sbom(sbom, name, data, sha):
    require(sbom["spdxVersion"]=="SPDX-2.3" and len(sbom["packages"])==1,"invalid SPDX envelope")
    package=sbom["packages"][0]
    require(package["packageFileName"]==name and
            {"algorithm":"SHA256","checksumValue":sha} in package["checksums"],"SPDX ZIP hash mismatch")
    files={e["fileName"]:{c["algorithm"]:c["checksumValue"] for c in e["checksums"]}.get("SHA256")
           for e in sbom["files"]}
    require(len(files)==len(sbom["files"]) and files=={"./"+n:digest(b) for n,b in data.items()},
            "SPDX file inventory mismatch")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--input",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args()
    a.out.mkdir(parents=True,exist_ok=False)
    refs=set()
    assets=[]
    checksums=[]
    release_ref=git("rev-parse","HEAD").decode().strip()
    run=os.environ.get("GITHUB_RUN_ID")
    attempt=os.environ.get("GITHUB_RUN_ATTEMPT")
    if run is not None:
        require(attempt and attempt.isdecimal() and int(attempt)>0,"missing run attempt")
    staged="staged" if attempt in (None, "1") else f"staged-attempt-{attempt}"
    for m in (None,*MAJORS):
        folder=a.input/(f"{staged}-source" if m is None else f"{staged}-pg{m}")
        name=SOURCE if m is None else win_name(m)
        expected=source_files() if m is None else windows_layout()
        zip_file=folder/name
        data=inspect_zip(zip_file,expected,m)
        sha=digest(zip_file.read_bytes())
        i=load(folder/"inspection.json")
        sbom=folder/(name+".spdx.json")
        verify_sbom(load(sbom),name,data,sha)
        require(i["sha256"]==sha and i["commit"]==release_ref and i["db_version"]=="1.0"
                and i["frozen_sql_functions"]==54 and i["run_id"]==run and i["run_attempt"]==attempt and i["files"]==len(data),
                f"invalid post-build receipt: {name}")
        refs.add((i["commit"],i["input_ref"],i["run_id"]))
        evidence={"artifact":name,"sha256":sha,"bytes":zip_file.stat().st_size,"inspection":i}
        files=[zip_file,sbom]
        if m is not None:
            r=load(folder/"runtime.json")
            require(r["artifact"]==name and r["postgresql_major"]==m and r["server_version_num"]//10000==m
                    and r["package_sha256"]==sha and r["zip_install_test"]=="passed"
                    and r["schema"]=="jis_ext" and r["installed_functions"]==54 and r["db_version"]=="1.0"
                    and r["server_encoding"]=="UTF8" and r["run_id"]==run and r["run_attempt"]==attempt and r["repeat_build_same_dll"] is True
                    and r["dll_sha256"]==digest(data["lib/pg_jis.dll"]),"invalid Windows runtime receipt")
            evidence["windows_runtime"]=r
            evidence["pgextwin_candidate"]={
                "pgMajor":str(m),"sourceRepo":"ShutenOishi/pg_jis","releaseTag":"v1.0.0","assetName":name,
                "originalProviderUrl":f"https://github.com/ShutenOishi/pg_jis/releases/download/v1.0.0/{name}",
                "originalBytes":zip_file.stat().st_size,"originalSha256":sha,
                "repositoryId":None,"releaseId":None,"assetId":None,"admissible":False}
            shutil.copyfile(folder/"abi.txt",a.out/f"abi-pg{m}.txt")
        assets.append(evidence)
        for f in files:
            shutil.copyfile(f,a.out/f.name)
            checksums.append(f"{digest(f.read_bytes())}  {f.name}\n")
    folder=a.input/f"{staged}-pdf"
    pdf=verify_pdf(folder)
    for name,info in sorted(pdf["assets"].items()):
        assets.append({"artifact":name,"sha256":info["sha256"],"bytes":info["bytes"],
                       "kind":"api-reference-pdf","inspection":info["inspection"]})
        for f in (folder/name,folder/(name+".spdx.json")):
            shutil.copyfile(f,a.out/f.name)
            checksums.append(f"{digest(f.read_bytes())}  {f.name}\n")
    shutil.copyfile(folder/PDF_EVIDENCE,a.out/PDF_EVIDENCE)
    require(len(refs)==1, "mixed commit, ref or run in release cohort")
    (a.out/"SHA256SUMS.txt").write_text("".join(sorted(checksums)),encoding="ascii",newline="\n")
    _,ref,_=next(iter(refs))
    write_json(a.out/"build-evidence.json",{"format":"pg-jis-build-evidence/v1","attestation":False,
              "state":"ARTIFACTS_ONLY_NOT_PUBLISHED","commit":release_ref,"requested_package_tag":"v1.0.0",
              "input_ref":ref,"run_id":run,"run_attempt":attempt,"assets":assets})
    print(f"PASS: {len(assets)} release assets (6 ZIPs and 2 PDFs), 8 SPDX inventories, 5 installed Windows runtime receipts")
    for a in assets:
        print(a["sha256"],a["artifact"],a["bytes"])
if __name__=="__main__":
    main()
