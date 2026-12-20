#!/usr/bin/env python3
"""Stage one pair of tag-bound PDFs and verify their exact SPDX/evidence inputs."""
import argparse
from datetime import datetime,timezone
from importlib.metadata import version
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys

import fitz

from package import ROOT, digest, git, require, write_json

PDFS=("pg_jis-api-ja.pdf","pg_jis-api-en.pdf")
EVIDENCE="pdf-evidence.json"
SOURCES=("pg_jis--1.0.sql","docs/api.md","docs/sql-contract.md","docs/api-examples.sql",
         "tools/docs/api_reference.py","tools/docs/reference-en.json","tools/docs/render_pdf.py",
         "tools/release/pdf_assets.py","tools/release/pdf-dependencies.txt",".github/workflows/release.yml")
FONTS=("NotoSansCJK-Regular.ttc","NotoSansCJK-Bold.ttc")
EXPECTED_TOOLS={"PyMuPDF":"1.26.6","fonttools":"4.61.1"}
FONT_LICENSE="OFL-1.1"
FONT_UPSTREAM="https://github.com/notofonts/noto-cjk"
FONT_COPYRIGHT=Path("/usr/share/doc/fonts-noto-cjk/copyright")

def load(path):
    return json.loads(path.read_text(encoding="utf8"))

def source_hashes():
    sha256,spdx_sha1={},{}
    for name in SOURCES:
        actual=(ROOT/name).read_bytes()
        require(actual==git("show",f"HEAD:{name}"),f"PDF input differs from reviewed commit: {name}")
        sha256[name]=digest(actual)
        # SPDX 2.3 section 8.4 requires SHA1 for every SPDX File.
        # It is compatibility metadata only, never the asset-integrity check.
        spdx_sha1[name]=hashlib.sha1(actual,usedforsecurity=False).hexdigest()
    return sha256,spdx_sha1

def runtime():
    actual_tools={name:version(name) for name in EXPECTED_TOOLS}
    require(actual_tools==EXPECTED_TOOLS,"unreviewed PDF dependency version")
    return {"python":platform.python_version(),"packages":actual_tools,
            "runner_os":os.environ.get("RUNNER_OS",platform.system()),
            "runner_arch":platform.machine(),"runner_image":os.environ.get("ImageVersion","not recorded")}

def font_source():
    package_version=os.environ.get("PG_JIS_FONT_PACKAGE_VERSION")
    require(package_version or os.environ.get("GITHUB_ACTIONS")!="true","runner font package version not recorded")
    text=FONT_COPYRIGHT.read_bytes()
    require(b"Open Font License" in text and b"notofonts/noto-cjk" in text,"unrecognized Noto packaging notice")
    return {"upstream":FONT_UPSTREAM,"license":FONT_LICENSE,"package":"fonts-noto-cjk",
            "package_version":package_version or "local-unmanaged",
            "copyright_sha256":digest(text)}

def inspect(path):
    with fitz.open(path) as doc:
        headings=[x[1] for x in doc.get_toc() if x[0]==2]
        require(doc.page_count>0 and len(headings)==len(set(headings))==54,"PDF must contain 54 unique API bookmarks")
        refs={f[0] for p in doc for f in p.get_fonts()}
        found={}
        for xref in refs:
            name,kind,_,data=doc.extract_font(xref)
            require("Noto Sans CJK JP" in name and kind and data,"missing embedded Noto CJK JP font")
            key=digest(data)
            require(key not in found or found[key]["name"]==name,"conflicting font identity")
            found[key]={"name":name,"sha256":key,"bytes":len(data)}
        fonts=sorted(found.values(),key=lambda f:(f["name"],f["sha256"]))
        require(len(fonts)==2 and any("Regular" in f["name"] for f in fonts)
                and any("Bold" in f["name"] for f in fonts),"missing reviewed PDF fonts")
        return {"pages":doc.page_count,"api_bookmarks":54,"embedded_fonts":fonts}

def spdx(name,sha,input_hashes,input_spdx_sha1,font_inputs,font_metadata,appearance,toolchain,stamp):
    def value(v):
        return {"algorithm":"SHA256","checksumValue":v}
    def item(ref,title,check=None,filename=None,ver=None):
        d={"SPDXID":ref,"name":title,"downloadLocation":"NOASSERTION","filesAnalyzed":False,
           "licenseConcluded":"NOASSERTION","licenseDeclared":"NOASSERTION","copyrightText":"NOASSERTION"}
        if check:
            d["checksums"]=[value(check)]
        if filename:
            d["packageFileName"]=filename
        if ver:
            d["versionInfo"]=ver
        return d
    packages=[item("SPDXRef-PDF","pg_jis API reference",sha,name,"1.0.0")]
    rels=[{"spdxElementId":"SPDXRef-DOCUMENT","relationshipType":"DESCRIBES","relatedSpdxElement":"SPDXRef-PDF"}]
    files=[]
    for i,(p,v) in enumerate(sorted(input_hashes.items()),1):
        fid=f"SPDXRef-Input-{i}"
        files.append({"SPDXID":fid,"fileName":"./"+p,
                      "checksums":[{"algorithm":"SHA1","checksumValue":input_spdx_sha1[p]},value(v)],
                      "licenseConcluded":"NOASSERTION",
                      "licenseInfoInFiles":["NOASSERTION"],"copyrightText":"NOASSERTION"})
        rels.append({"spdxElementId":"SPDXRef-PDF","relationshipType":"GENERATED_FROM","relatedSpdxElement":fid})
    for i,f in enumerate(appearance["embedded_fonts"],1):
        fid=f"SPDXRef-Font-{i}"; sid=f"SPDXRef-SourceFont-{i}"
        suffix="Bold" if "Bold" in f["name"] else "Regular"
        font="NotoSansCJK-"+suffix+".ttc"
        embedded=item(fid,f["name"],f["sha256"])
        source=item(sid,font,font_inputs[font],font,ver=font_metadata["package_version"])
        for package in (embedded,source):
            package.update(licenseDeclared=FONT_LICENSE,licenseConcluded=FONT_LICENSE)
        source["homepage"]=FONT_UPSTREAM
        source["comment"]="fonts-noto-cjk distribution copyright notice SHA-256: "+font_metadata["copyright_sha256"]
        packages += [embedded,source]
        rels += [{"spdxElementId":"SPDXRef-PDF","relationshipType":"CONTAINS","relatedSpdxElement":fid},
                 {"spdxElementId":fid,"relationshipType":"GENERATED_FROM","relatedSpdxElement":sid}]
    for i,(t,v) in enumerate(sorted({"Python":toolchain["python"],**toolchain["packages"]}.items()),1):
        tid=f"SPDXRef-Tool-{i}"
        packages.append(item(tid,t,ver=v))
        rels.append({"spdxElementId":tid,"relationshipType":"BUILD_TOOL_OF","relatedSpdxElement":"SPDXRef-PDF"})
    return {"SPDXID":"SPDXRef-DOCUMENT","spdxVersion":"SPDX-2.3","dataLicense":"CC0-1.0","name":name,
            "documentNamespace":f"https://github.com/ShutenOishi/pg_jis/spdx/{sha}",
            "creationInfo":{"created":stamp,"creators":["Tool: pg-jis-pdf-assets"]},
            "comment":"Embedded font packages are PDF components; source files and build tools are provenance inputs, not separately enclosed files.",
            "packages":packages,"files":files,"relationships":rels}

def stamp():
    return datetime.fromtimestamp(int(git("show","-s","--format=%ct","HEAD")),timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def context():
    return {"commit":git("rev-parse","HEAD").decode().strip(),
            "input_ref":os.environ.get("GITHUB_REF"),"run_id":os.environ.get("GITHUB_RUN_ID"),
            "run_attempt":os.environ.get("GITHUB_RUN_ATTEMPT"),"workflow":os.environ.get("GITHUB_WORKFLOW_REF")}

def stage(out):
    require(not out.exists(),"PDF staging target must not exist")
    toolchain=runtime()
    pins,spdx_sha1=source_hashes()
    font_dir=Path(os.getenv("PG_JIS_FONT_DIR","/usr/share/fonts/opentype/noto"))
    fonts={f:digest((font_dir/f).read_bytes()) for f in FONTS}
    font_metadata=font_source()
    subprocess.run([sys.executable,str(ROOT/"tools/docs/api_reference.py"),"--pdf",str(out.resolve())],check=True)
    records={}
    for name in PDFS:
        p=out/name
        s=digest(p.read_bytes())
        detail=inspect(p)
        sbom=p.with_name(name+".spdx.json")
        write_json(sbom,spdx(name,s,pins,spdx_sha1,fonts,font_metadata,detail,toolchain,stamp()))
        records[name]={"sha256":s,"bytes":p.stat().st_size,"inspection":detail,"sbom_sha256":digest(sbom.read_bytes())}
    write_json(out/EVIDENCE,{"format":"pg-jis-pdf-build/v1","context":context(),"input_sha256":pins,
                            "input_spdx_sha1":spdx_sha1,"build_tools":toolchain,
                            "source_font_sha256":fonts,"font_distribution":font_metadata,
                            "assets":records,"native_attestation_issued":False})
    verify(out)
    print("PASS: produced and verified 2 PDFs; one sealed staging copy for manifest, attestation and delivery")

def verify(folder):
    require({p.name for p in folder.iterdir()}=={EVIDENCE,*PDFS,*(n+".spdx.json" for n in PDFS)},"unexpected PDF staging inventory")
    e=load(folder/EVIDENCE)
    pins,spdx_sha1=source_hashes()
    require(e["format"]=="pg-jis-pdf-build/v1" and e["native_attestation_issued"] is False
            and e["context"]==context() and e["input_sha256"]==pins and e["input_spdx_sha1"]==spdx_sha1,
            "PDF staged bytes have wrong run or sources")
    require(e["build_tools"]["packages"]==EXPECTED_TOOLS and bool(e["build_tools"]["python"]),"unreviewed PDF build tools")
    require(set(e["source_font_sha256"])==set(FONTS)
            and all(re.fullmatch(r"[a-f0-9]{64}",v) for v in e["source_font_sha256"].values()),"missing source-font SHA")
    fm=e["font_distribution"]
    require(fm["upstream"]==FONT_UPSTREAM and fm["license"]==FONT_LICENSE and fm["package"]=="fonts-noto-cjk"
            and bool(fm["package_version"]) and re.fullmatch(r"[a-f0-9]{64}",fm["copyright_sha256"]),
            "missing font package identity or notice")
    require(fm["package_version"]!="local-unmanaged" or os.environ.get("GITHUB_ACTIONS")!="true",
            "runner font package version not recorded")
    require(set(e["assets"])==set(PDFS),"wrong PDF receipts")
    for name in PDFS:
        p=folder/name
        info=e["assets"][name]
        sbom=p.with_name(name+".spdx.json")
        sha=digest(p.read_bytes())
        detail=inspect(p)
        require(info=={"sha256":sha,"bytes":p.stat().st_size,"inspection":detail,"sbom_sha256":digest(sbom.read_bytes())},
                f"PDF or evidence was modified after staging: {name}")
        expected=spdx(name,sha,pins,spdx_sha1,e["source_font_sha256"],fm,detail,e["build_tools"],stamp())
        require(load(sbom)==expected,f"SPDX does not describe the PDF and actual fonts: {name}")
    return e

def main():
    p=argparse.ArgumentParser(description=__doc__)
    action=p.add_mutually_exclusive_group(required=True)
    action.add_argument("--out",type=Path)
    action.add_argument("--verify",type=Path)
    a=p.parse_args()
    if a.out:
        stage(a.out)
    else:
        verify(a.verify)
        print("PASS: both PDF byte streams, SPDX inventories, sources, fonts and context")

if __name__=="__main__":
    main()
