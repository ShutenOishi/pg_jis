#!/usr/bin/env python3
"""Deterministic pg_jis distribution packer and strict extracted-byte inspector."""
import argparse
import datetime
import hashlib
import json
import os
import re
import stat
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS = Path(__file__).resolve().parent
DB_VERSION, VERSION = "1.0", "1.0.0"
PREFIX = f"pg_jis-{VERSION}/"
SOURCE = f"pg_jis-{VERSION}.zip"
DLL = "lib/pg_jis.dll"
MAJORS = range(15, 20)
LICENSE_NAMES = ("CPython.txt", "ICU-Data.txt", "JIS0208.txt", "JIS0213-2004.txt",
                 "Unicode-3.0.txt", "Windows-932-2000-NOTICE.txt")
PROV = ("LICENSE", "DATA-SOURCES.md", *(f"LICENSES/{x}" for x in LICENSE_NAMES))
SQL = "pg_jis--1.0.sql"
DEF = "pg_jis.control"
SQL_PIN = "56a7a409abf31ae34315047ca103c18b5be79f9aee7b13f4d7febd0044362cca"
CONTROL_PIN = "532c8db838285ab1fc63ace32d4469268df570c1bd8a4c6626ee53c092c3fc7d"
LICENSE_PIN = "d0ac107ffd00f955d0fad80246f58ecaa9fea4fd07c9ee7f355f0879c2dce1b6"
CLEAN_COMPONENT = re.compile(r"^[A-Za-z0-9_.-]+$")
PERSONAL_CONTACT = re.compile(rb"\b[A-Za-z0-9_.+-]+@[A-Za-z0-9.-]+\.[a-zA-Z]{2,}\b")

def require(x, why):
    if not x:
        raise ValueError(why)

def digest(b):
    return hashlib.sha256(b).hexdigest()

def git(*args):
    return subprocess.check_output(("git", "-C", str(ROOT), *args))

def blob(path):
    return git("show", f"HEAD:{path}")

def source_files():
    paths = (TOOLS/"source-files.txt").read_text().splitlines()
    require(len(paths)==91 and len(set(paths))==91 and paths==sorted(paths) and "META.json" not in paths,
            "unexpected v1.0 source allowlist")
    tracked = set(git("ls-tree", "-r", "--name-only", "HEAD").decode().splitlines())
    require(set(paths+["META.json"]).issubset(tracked), "v1.0 allowlist contains untracked paths")
    out = {}
    for p in paths+["META.json"]:
        valid(p)
        require(not p.startswith((".", "tools/release/")) and
                not p.endswith((".dll",".o",".so",".pyc",".zip",".tar",".tgz",".orig"))
                and not any(x in p.lower() for x in ("__pycache__","raw-data","original-data")),
                f"forbidden source path: {p}")
        mode = git("ls-tree", "HEAD", "--",p).decode().split()[0]
        require(mode in ("100644","100755"), f"non-regular source path: {p}")
        b = blob(p)
        if p not in PROV:
            # Published project contact information must stay on GitHub. Required third-party notices
            # are preserved as-is, including any copyright attribution addresses.
            require(not PERSONAL_CONTACT.search(b), f"address-like string needs review in {p}")
        out[PREFIX+p]=b
    return out

def valid(name):
    parts=name.split("/")
    require(all(p not in {".",".."} and CLEAN_COMPONENT.fullmatch(p) and not p.endswith(".")
                and p.split(".")[0].upper() not in {"CON","PRN","AUX","NUL",*(f"COM{i}" for i in range(1,10)),*(f"LPT{i}" for i in range(1,10))}
                for p in parts), f"unsafe archive path: {name}")

def win_name(major):
    return f"pg_jis-v{VERSION}-pg{major}-windows-x64.zip"

def windows_layout():
    return {DLL, f"share/extension/{SQL}",f"share/extension/{DEF}",*PROV,
            "README-WINDOWS.md","PACKAGE-INFO.json"}

def amd64_dll(b):
    require(len(b)>64 and b[:2]==b"MZ","expected PE DLL")
    ofs=struct.unpack_from("<I",b,60)[0]
    require(64<=ofs<=len(b)-26 and b[ofs:ofs+4]==b"PE\0\0","invalid PE header")
    machine, _, _, _, _, oplen, bits = struct.unpack_from("<HHIIIHH",b,ofs+4)
    require(machine==0x8664 and bits&0x2000 and 2<=oplen<=len(b)-ofs-24
            and struct.unpack_from("<H",b,ofs+24)[0]==0x20b,"expected AMD64 PE32+ DLL")

def check_payload(files, major=None):
    p=PREFIX if major is None else ""
    q=p if major is None else "share/extension/"
    for n in PROV:
        require(files[p+n]==blob(n), f"provenance content differs: {n}")
    require(digest(files[p+"LICENSE"])==LICENSE_PIN, "frozen license changed")
    for n, h in ((SQL,SQL_PIN),(DEF,CONTROL_PIN)):
        require(digest(files[q+n])==h, f"frozen SQL contract changed: {n}")
    require(len(re.findall(rb"(?im)^\s*CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\b",files[q+SQL]))==54,
            "expected 54 SQL function declarations")
    require(re.search(rb"(?m)^default_version\s*=\s*'1\.0'\s*$",files[q+DEF]),"expected DB 1.0")
    provenance=files[p+"DATA-SOURCES.md"]
    require(all(("LICENSES/"+x).encode() in provenance for x in LICENSE_NAMES), "missing mapping-notice references")
    if major is None:
        meta=json.loads(files[p+"META.json"])
        require(meta["version"]==VERSION and meta["name"]=="pg_jis" and meta["license"]=="postgresql"
                and meta["maintainer"]==["Shuten Oishi"] and meta["provides"]["pg_jis"]["file"]==SQL,
                "unexpected META contract")
    else:
        amd64_dll(files[DLL])
        meta=json.loads(files["PACKAGE-INFO.json"])
        require(meta["db_version"]==DB_VERSION and meta["postgresql_major"]==major
                and meta["dll_sha256"]==digest(files[DLL]),"Windows package metadata does not match bytes")

def zip_exact(path, files):
    seen=set()
    with zipfile.ZipFile(path,"x",compression=zipfile.ZIP_STORED) as arc:
        for n,b in sorted(files.items()):
            valid(n)
            require(n.casefold() not in seen,"case collision")
            seen.add(n.casefold())
            entry=zipfile.ZipInfo(n,(1980,1,1,0,0,0))
            entry.create_system=3
            entry.external_attr=(stat.S_IFREG|0o644)<<16
            arc.writestr(entry,b)

def inspect_zip(path, expected, major=None):
    require(path.name==(SOURCE if major is None else win_name(major)), "incorrect archive name")
    data={}
    with tempfile.TemporaryDirectory() as folder, zipfile.ZipFile(path) as arc:
        for e in arc.infolist():
            n=e.orig_filename
            valid(n)
            require(e.filename==n and n not in data and n in expected and not e.is_dir()
                    and e.compress_type==zipfile.ZIP_STORED and e.file_size<=24*1024*1024
                    and stat.S_IFMT(e.external_attr>>16)==stat.S_IFREG,f"unexpected ZIP member: {n}")
            b=arc.read(e)  # validated ZIP CRC
            if isinstance(expected,dict):
                require(b==expected[n], f"ZIP content differs: {n}")
            target=Path(folder)/n
            target.parent.mkdir(parents=True,exist_ok=True)
            target.write_bytes(b)
            data[n]=target.read_bytes()
        require(data.keys()==set(expected),"ZIP paths differ from allowlist")
    check_payload(data,major)
    return data

def write_json(p,value):
    p.write_bytes((json.dumps(value,indent=2,sort_keys=True,ensure_ascii=False)+"\n").encode())

def spdx(path,data,stamp):
    zip_sha=digest(path.read_bytes())
    entries=[]
    sha1s=[]
    for i,(name,b) in enumerate(sorted(data.items()),1):
        sha1=hashlib.sha1(b).hexdigest()  # SPDX 2.3 package verification code requires SHA-1.
        sha1s.append(sha1)
        entries.append({"SPDXID":f"SPDXRef-File-{i}","fileName":"./"+name,
            "checksums":[{"algorithm":"SHA1","checksumValue":sha1},{"algorithm":"SHA256","checksumValue":digest(b)}],
            "licenseConcluded":"NOASSERTION","licenseInfoInFiles":["NOASSERTION"],"copyrightText":"NOASSERTION"})
    val={"spdxVersion":"SPDX-2.3","dataLicense":"CC0-1.0","SPDXID":"SPDXRef-DOCUMENT","name":path.name,
         "documentNamespace":f"https://github.com/ShutenOishi/pg_jis/spdx/{zip_sha}",
         "creationInfo":{"created":stamp,"creators":["Tool: pg-jis-release-package"]},
         "packages":[{"name":"pg_jis","SPDXID":"SPDXRef-Package","versionInfo":VERSION,
                      "packageFileName":path.name,"downloadLocation":"NOASSERTION","filesAnalyzed":True,
                      "checksums":[{"algorithm":"SHA256","checksumValue":zip_sha}],
                      "licenseDeclared":"PostgreSQL","licenseConcluded":"NOASSERTION",
                      "copyrightText":"NOASSERTION",
                      "licenseComments":"Project license and separate mapping notices are included in the archive.",
                      "licenseInfoFromFiles":["NOASSERTION"],
                      "packageVerificationCode":{"packageVerificationCodeValue":hashlib.sha1("".join(sorted(sha1s)).encode()).hexdigest()}}],
         "files":entries,
         "relationships":[{"spdxElementId":"SPDXRef-DOCUMENT","relationshipType":"DESCRIBES","relatedSpdxElement":"SPDXRef-Package"},
                          *({"spdxElementId":"SPDXRef-Package","relationshipType":"CONTAINS","relatedSpdxElement":e["SPDXID"]} for e in entries)]}
    write_json(path.with_name(path.name+".spdx.json"),val)

def build(a):
    sha=git("rev-parse","HEAD").decode().strip()
    stamp=datetime.datetime.fromtimestamp(int(git("show","-s","--format=%ct","HEAD")),datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    a.out.mkdir(parents=True,exist_ok=True)
    major=getattr(a,"major",None)
    if major is None:
        data=source_files()
        name=SOURCE
    else:
        d=a.dll.read_bytes()
        require(re.fullmatch(r"[0-9a-f]{64}",a.edb_sha),"missing pinned EDB SHA")
        require(a.pg_version//10000==major and all((a.edb_package,a.msvc,a.toolset,a.sdk)),"missing toolchain/ABI metadata")
        meta={"commit":sha,"tag":f"v{VERSION}","db_version":DB_VERSION,"postgresql_major":major,
              "server_version_num":a.pg_version,"edb_package":a.edb_package,"edb_sha256":a.edb_sha,
              "architecture":"x64","compiler":"MSVC","msvc":a.msvc,"toolset":a.toolset,"windows_sdk":a.sdk,
              "runner_image":os.environ.get("ImageVersion","not recorded"),
              "dll_sha256":digest(d)}
        data={p:blob(p) for p in PROV}
        data.update({DLL:d, f"share/extension/{SQL}":blob(SQL), f"share/extension/{DEF}":blob(DEF),
                     "README-WINDOWS.md":(TOOLS/"README-WINDOWS.md").read_bytes(),
                     "PACKAGE-INFO.json":(json.dumps(meta,indent=2,sort_keys=True)+"\n").encode()})
        name=win_name(major)
    check_payload(data,major)
    path=a.out/name
    zip_exact(path,data)
    result=inspect_zip(path,data,major)
    spdx(path,result,stamp)
    write_json(a.out/"inspection.json",{"file":name,"bytes":path.stat().st_size,"sha256":digest(path.read_bytes()),
                "files":len(result),"notices":6,"license":True,"provenance":True,"db_version":DB_VERSION,
                "frozen_sql_functions":54,"postgresql_major":major,"commit":sha,
                "original_data_absent":True,"pe_amd64":major is not None,
                "input_ref":os.environ.get("GITHUB_REF"), "run_id":os.environ.get("GITHUB_RUN_ID"),
                "run_attempt":os.environ.get("GITHUB_RUN_ATTEMPT"),
                "workflow":os.environ.get("GITHUB_WORKFLOW_REF"),"builder":os.environ.get("RUNNER_OS")})

def main():
    p=argparse.ArgumentParser(description=__doc__)
    subs=p.add_subparsers(dest="mode",required=True)
    for mode in ("source","windows","inspect"):
        q=subs.add_parser(mode)
        if mode=="inspect":
            q.add_argument("zip",type=Path)
            q.add_argument("--major",type=int,choices=MAJORS)
        else:
            q.add_argument("--out",type=Path,required=True)
        if mode=="windows":
            q.add_argument("--major",type=int,choices=MAJORS,required=True)
            q.add_argument("--dll",type=Path,required=True)
            q.add_argument("--pg-version",type=int,required=True)
            for name in ("edb-package","edb-sha","msvc","toolset","sdk"):
                q.add_argument("--"+name,required=True)
    a=p.parse_args()
    if a.mode=="inspect":
        files=inspect_zip(a.zip,source_files() if a.major is None else windows_layout(),a.major)
        print(f"PASS: {a.zip.name}, {len(files)} ZIP members, six notices, frozen DB 1.0 / 54 functions")
    else:
        build(a)
if __name__=="__main__":
    main()
