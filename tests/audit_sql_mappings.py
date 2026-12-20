#!/usr/bin/env python3
"""Check a pg_jis installation through its UTF-8 SQL APIs against three pinned inputs.
Usage: python3 audit_sql_mappings.py INPUT_DIRECTORY PGBIN DATADIR WORKDIR [DATABASE]
INPUT_DIRECTORY: JIS0208.TXT, jisx0213-2004-std.txt, windows-932-2000.ucm
Requires a stopped, disposable UTF-8 cluster with CREATE EXTENSION pg_jis.
DATABASE defaults to postgres. Do not use a production data directory.
No sockets, credentials, network, or writes to external DBs. Run as an unprivileged user.
"""
import collections, hashlib, itertools, pathlib, re, subprocess, sys, time
from tempfile import TemporaryDirectory
if len(sys.argv) not in (5, 6):
    raise SystemExit(__doc__)
inputs, pgbin, datadir, work = [pathlib.Path(v).resolve() for v in sys.argv[1:5]]
database = sys.argv[5] if len(sys.argv) == 6 else "postgres"
if not (datadir / "PG_VERSION").is_file() or (datadir / "postmaster.pid").exists():
    raise SystemExit("Expected a stopped, initialized disposable PostgreSQL cluster")
start = time.monotonic()
def check(cond, msg):
    if not cond: raise SystemExit(msg)
def source(name, sha):
    raw=(inputs/name).read_bytes(); check(hashlib.sha256(raw).hexdigest()==sha, name+' digest mismatch')
    return raw.decode().splitlines()
masks=collections.defaultdict(int)
words={}
for line in source('windows-932-2000.ucm','b7621da11329ad22ed35bf0996568b714d5543597fb04de9f16b3b848898aeea'):
    m=re.match(r'^<U([0-9A-F]+)>\s+((?:\\x[0-9A-F]{2})+)\s+\|[03](?:\s|$)',line,re.I)
    if not m:continue
    b=bytes.fromhex(m[2].replace('\\x','')); u=int(m[1],16)
    if len(b)==1 and not (0<b[0]<128 or 0xa1<=b[0]<=0xdf):continue
    check(b not in words, 'duplicate ICU decode'); words[b]=chr(u); masks[(u,)]|=32
canonical={}
for b,c in sorted(words.items(),key=lambda x:(len(x[0]),x[0])): canonical.setdefault(c,b)
check(len(words)==9794 and len(canonical)==9396,'unexpected profile size (excluding NUL)')
for line in source('JIS0208.TXT','1c571870457f19c97720631fa83ee491549a96ba1436da1296786a67d8632e87'):
    m=re.match(r'^0x\w+\s+0x(\w+)\s+0x(\w+)',line)
    if m:
        k,u=[int(x,16) for x in m.groups()]
        if k==0x2140:check(u==0x5c,'0208 overlay changed');u=0xff3c
        row=(k>>8)-32; masks[(u,)]|=1 if row<=15 else 2 if row<=47 else 16
for line in source('jisx0213-2004-std.txt','41c9b4c9221162a94cfa5a87016256c42321a8a4f81c852034564e67eab46446'):
    m=re.match(r'^([34])-([0-9A-F]{4})\s+U\+([0-9A-F+]+)(?:\s|$)',line)
    if m:
        p,k,u=m.groups(); u=tuple(int(x,16) for x in u.split('+'))
        if p=='3' and k in ('2140','2232'):
            check(u==((0x5c,) if k=='2140' else (0x7e,)), '0213 overlay changed')
            u=(0xff3c,) if k=='2140' else (0xff5e,)
        masks[u]|=4 if p=='3' else 8
def parse(b):
    chars=[]; i=0; units=[]
    while i<len(b):
        key=b[i:i+1]
        if key not in words:key=b[i:i+2]
        if key not in words:return None,i+1,units
        chars.append(words[key]); units.append((i+1,key,words[key]));i+=len(key)
    return ''.join(chars),0,units
def null(x): return r'\N' if x is None else str(x)
def cmd(sql):
    r=subprocess.run([str(pgbin/'postgres'),'--single','-j','-D',str(datadir),'-c','client_encoding=UTF8',database],input='\n\n'.join(sql)+'\n\n',capture_output=True,text=True)
    out=r.stdout+r.stderr
    check(not r.returncode and not any(s in out for s in ('ERROR:', 'FATAL:','PANIC:')),out[-4000:]);return out
with TemporaryDirectory(dir=work) as td:
    root=pathlib.Path(td)
    def cp(name):return "COPY "+name+" FROM '"+str(root/name).replace("'","''")+"';"
    n=good=splitgood=positions=noncanonical=0
    with (root/'byte_streams').open('w') as fh:
        for size in (0,1,2):
            for tup in itertools.product(range(256),repeat=size):
                b=bytes(tup); s,bad,units=parse(b); split=next((i+1 for i,x in enumerate(b) if bytes([x]) not in words),0)
                canon=None if bad else b''.join(canonical[c] for c in s)
                positions+=len(units)+bool(bad); good+=not bad; splitgood+=not split; n+=1; noncanonical+=canon is not None and b!=canon
                sig=['%d:%s:%d:%d:%s'%(i,w.hex(),ord(c),int.from_bytes(canonical[c],'big'),'ok' if w==canonical[c] else 'noncanonical') for i,w,c in units]
                if bad:sig.append('%d:%02x:-:-:invalid_codeword'%(bad,b[bad-1]))
                fh.write('\t'.join(map(null,(b.hex(),bad,split,None if bad else s.encode().hex(),None if bad else canon.hex(),','.join(sig))))+'\n')
    with (root/'jis_masks').open('w') as f:
        for seq,mask in masks.items():
            word=''.join(map(chr,seq))
            b=b''.join(canonical[c] for c in word) if all(c in canonical for c in word) else None
            f.write('\t'.join(map(null,(word.encode().hex(),mask,None if b is None else b.hex())))+'\n')
    sql=["SELECT version(),current_setting('server_version_num');", "SET search_path=jis_ext,pg_catalog;",
         "CREATE TEMP TABLE byte_streams(h text,bad int,splitbad int,u text,canon text,wantscan text);",cp('byte_streams'),
         "CREATE TEMP TABLE jis_masks(h text, mask int, canonical_hex text);", cp('jis_masks'),
         "CREATE INDEX ON jis_masks(h);","ANALYZE jis_masks;"]
    candidate='record_candidate_present' in cmd(["SELECT 'record_candidate_present' WHERE to_regprocedure('jis_ext.is_valid_cp932_record(bytea,integer[])') IS NOT NULL;"])
    where=["first_invalid_cp932(b) IS DISTINCT FROM bad", "is_canonical_cp932(b) IS DISTINCT FROM coalesce(h=canon,false)",
      "(rec.status,rec.field_index,rec.field_byte_position,rec.record_byte_position) IS DISTINCT FROM (CASE WHEN bad=0 THEN 'ok' ELSE 'invalid_codeword' END,CASE WHEN bad=0 THEN NULL::int ELSE 1 END,NULLIF(bad,0),NULLIF(bad,0))",
      "(spl.status,spl.field_index,spl.field_byte_position,spl.record_byte_position) IS DISTINCT FROM (CASE WHEN splitbad=0 THEN 'ok' ELSE 'invalid_codeword' END,NULLIF(splitbad,0),CASE WHEN splitbad=0 THEN NULL::int ELSE 1 END,NULLIF(splitbad,0))",
      "CASE WHEN bad=0 THEN encode(convert_to(decode_cp932(b),'UTF8'),'hex') IS DISTINCT FROM u OR encode(encode_cp932(decode_cp932(b)),'hex') IS DISTINCT FROM canon OR encode(canonicalize_cp932(b),'hex') IS DISTINCT FROM canon OR decode_cp932_record(b,ARRAY[sz]) IS DISTINCT FROM ARRAY[convert_from(decode(u,'hex'),'UTF8')] ELSE false END",
      """(SELECT coalesce(string_agg(format('%s:%s:%s:%s:%s',byte_position,encode(raw,'hex'),coalesce(unicode_scalar::text,'-'),coalesce(canonical_code::text,'-'),status),',' ORDER BY byte_position),'') FROM scan_cp932(b,false,3)) IS DISTINCT FROM wantscan"""]
    if candidate:where+=["is_valid_cp932_record(b,ARRAY[sz]) IS DISTINCT FROM (bad=0)", "is_valid_cp932_record(b,layout) IS DISTINCT FROM (splitbad=0)"]
    sql+=["SELECT count(*) AS byte_mismatches FROM byte_streams CROSS JOIN LATERAL (SELECT decode(h,'hex') AS b,length(h)/2 AS sz) x CROSS JOIN LATERAL (SELECT array_fill(1,ARRAY[sz]) AS layout) l CROSS JOIN LATERAL diagnose_cp932_record(b, ARRAY[sz]) rec CROSS JOIN LATERAL diagnose_cp932_record(b,layout) spl WHERE "+" OR ".join(where)+";"]
    sql+=["""WITH cases AS (
SELECT chr(codepoint) s,coalesce(m.mask,0) mask FROM generate_series(1,1114111) g(codepoint)
LEFT JOIN jis_masks m ON m.h=encode(convert_to(chr(CASE WHEN codepoint BETWEEN 55296 AND 57343 THEN 1 ELSE codepoint END),'UTF8'),'hex')
WHERE codepoint NOT BETWEEN 55296 AND 57343
UNION ALL
SELECT convert_from(decode(h,'hex'),'UTF8'),mask FROM jis_masks WHERE length(convert_from(decode(h,'hex'),'UTF8'))=2)
SELECT count(*) tested_units,count(*) FILTER (WHERE unit_mask(s) IS DISTINCT FROM mask OR is_0208(s) IS DISTINCT FROM ((mask&19)<>0) OR is_0213(s) IS DISTINCT FROM ((mask&12)<>0)
OR is_cp932(s) IS DISTINCT FROM ((mask&32)<>0) OR is_valid(s,'0208_nonkanji') IS DISTINCT FROM ((mask&1)<>0) OR is_valid(s,'0208_level1') IS DISTINCT FROM ((mask&2)<>0)
OR is_valid(s,'0208_level2') IS DISTINCT FROM ((mask&16)<>0) OR is_valid(s,'0213_plane1') IS DISTINCT FROM ((mask&4)<>0) OR is_valid(s,'0213_plane2') IS DISTINCT FROM ((mask&8)<>0)) AS jis_mismatches FROM cases;"""]

    sql+=['''WITH cp AS (
        SELECT convert_from(decode(h,'hex'),'UTF8') s,decode(canonical_hex,'hex') b FROM jis_masks WHERE canonical_hex IS NOT NULL AND (mask&32)<>0),
      cases AS (SELECT *,length(b) w FROM cp),
      q AS (SELECT *, '日'||s AS input, w+2 AS needed FROM cases),
      widths AS (SELECT *, generate_series(needed-1,needed+1) AS allowed FROM q)
      SELECT count(*) AS tested_widths,count(*) FILTER(WHERE
          fits_cp932(input,allowed) IS DISTINCT FROM (needed<=allowed) OR fits_cp932_record(ARRAY['',input],ARRAY[0,allowed]) IS DISTINCT FROM (needed<=allowed)
          OR octet_length_cp932(input) IS DISTINCT FROM needed::bigint
          OR (d.status,d.bytes_before,d.scalar_position,d.utf8_byte_position) IS DISTINCT FROM
            (CASE WHEN needed<=allowed THEN 'ok' ELSE 'byte_limit' END, CASE WHEN needed<=allowed THEN needed ELSE 2 END::bigint,
             CASE WHEN needed>allowed THEN 2 END,CASE WHEN needed>allowed THEN 4 END)
          OR clip_cp932(input,allowed) IS DISTINCT FROM CASE WHEN needed<=allowed THEN input ELSE '日' END
          OR CASE WHEN needed<=allowed THEN encode_cp932_fixed(input,allowed) IS DISTINCT FROM
            (decode('93fa','hex')||b||convert_to(repeat(' ',allowed-needed),'UTF8'))
            OR encode_cp932_record(ARRAY['',input],ARRAY[0,allowed]) IS DISTINCT FROM
            (decode('93fa','hex')||b||convert_to(repeat(' ',allowed-needed),'UTF8')) ELSE false END)
            AS width_mismatches FROM widths CROSS JOIN LATERAL diagnose_cp932(input,allowed) d;''']
    sql+=['''WITH bad AS (SELECT '日'||chr(codepoint) s FROM generate_series(1,1114111) g(codepoint)
        LEFT JOIN jis_masks m ON m.h=encode(convert_to(chr(CASE WHEN codepoint BETWEEN 55296 AND 57343 THEN 1 ELSE codepoint END),'UTF8'),'hex')
        WHERE codepoint NOT BETWEEN 55296 AND 57343 AND (COALESCE(m.mask,0)&32)=0)
      SELECT count(*) AS tested_unrepresentable, count(*) FILTER(WHERE fits_cp932(s,5) OR
        (d.status,d.bytes_before,d.scalar_position,d.utf8_byte_position) IS DISTINCT FROM ('unrepresentable'::text,2::bigint,2,4)
        OR first_invalid(s,'cp932') IS DISTINCT FROM 2 OR invalid_count(s,'cp932') IS DISTINCT FROM 1
        OR (diagnose(s,'cp932')).first_invalid_utf8_byte_position IS DISTINCT FROM 4
        OR keep_chars(s,'cp932') IS DISTINCT FROM '日'
        OR drop_chars(s,'cp932') IS DISTINCT FROM substr(s,2)
        ) AS diagnostic_mismatches FROM bad CROSS JOIN LATERAL diagnose_cp932(s,5) d;''']
    result=cmd(sql)
    print(result)
    for col,want in [('tested_units',1112088),('byte_mismatches',0),('jis_mismatches',0),('tested_widths',28188),('width_mismatches',0),('tested_unrepresentable',1102667),('diagnostic_mismatches',0)]:
        check(re.search(r'\b'+col+r'\s*=\s*"'+str(want)+r'"',result) is not None, col+' expected '+str(want))
    print(f'PASS raw streams={n} (length 0,1,2), valid={good}, valid one-byte fields={splitgood}, valid noncanonical={noncanonical}, scan records={positions}, total expected masks incl pairs={len(masks)}, tested scalar+pair units=1112088, candidate bool active={candidate}, elapsed={time.monotonic()-start:.2f}s')
