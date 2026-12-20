#!/usr/bin/env python3
"""Build the Japanese/English API pages and their shared PDF input from the frozen sources."""
import argparse
from collections import Counter
from dataclasses import dataclass
from html import escape
import json
from pathlib import Path
import re
from xml.sax.saxutils import escape as xml_escape

ROOT = Path(__file__).resolve().parents[2]
BASE = "https://shutenoishi.github.io/pg_jis/"
GIT = "https://github.com/ShutenOishi/pg_jis/blob/main/"
REPO = "https://github.com/ShutenOishi/pg_jis"
SLUG = "pg_jis--1.0.sql"
LOCALES = ("ja", "en")
GROUPS = {
    "判定と位置": "Validation and positions",
    "CP932と固定長": "CP932 and fixed-width records",
    "一括監査・フィルター・置換": "Batch audits, filtering and replacement",
}
GROUP_IDS = {
    "判定と位置": "group-validation",
    "CP932と固定長": "group-cp932",
    "一括監査・フィルター・置換": "group-batch",
}
URLS = {"ja": BASE+"api/", "en": BASE+"en/api/"}
TXT = {
 "ja": {
  "title":"pg_jis SQL APIリファレンス",
  "desc":"PostgreSQLでJIS X 0208・JIS X 0213:2004の文字集合を検証し、CP932の変換や固定長レコードの検査を行う全54関数のAPIリファレンス。引数・戻り値・実行可能なSQL例をまとめています。",
  "lead":"すべてのSQL例はUTF-8データベースで実行します。あらかじめ検証用のデータベースに pg_jis を導入してから試してください。引数定義の OUT は戻り列を表し、呼び出し時の入力引数には渡しません。",
  "scope":"JIS X 0208およびJIS X 0213:2004のプロファイルはUTF-8テキストに対する文字集合の判定を行います。バイト列の符号化・復号はCP932（Windows-31J）であり、標準Shift_JISやShift_JIS-2004とは同一ではありません。",
  "setup":"準備：対象データベースに拡張を導入する",
  "setup_nav":"導入準備",
  "fixture":"表を参照するSQL例の事前準備",
  "fixture_tip":"表を参照する例を実行する前に、同じ接続内で以下の一時表を作成してください。確認後は接続を閉じるか、トランザクションをROLLBACKします。",
  "args":"引数の定義","returns":"戻り値・戻り列","example":"実行例","sources":"関連ドキュメント・正本",
  "sources_nav":"関連文書",
  "routine":"定義SQLを見る","jump":"関数一覧","skip":"本文へ移動","lang":"English","home":"pg_jis",
  "home_nav":"トップ","nav_label":"主な案内","specs_label":"主な仕様",
  "chip_db":"DB版 1.0","chip_count":"全54関数","chip_utf8":"UTF-8データベース","chip_schema":"既定スキーマ",
  "install":"導入ガイド","cookbook":"SQLクックブック","profiles":"判定の仕様（プロファイル）","contract":"SQL契約表","api":"APIの正本（Markdown）","examples":"すべてのSQL例（SQLファイル）",
  "preview":"SQL APIリファレンス・DB版 1.0","back":"関数一覧に戻る",
  "footer_note":"不具合の報告や質問はGitHub Issues、セキュリティ上の問題はGitHubの非公開報告フォームを利用してください。",
  "repo_link":"GitHubリポジトリ","issues_link":"質問・不具合（公開）","security_link":"セキュリティポリシー","advisory_link":"脆弱性を非公開で報告"},
 "en": {
  "title":"pg_jis SQL API reference",
  "desc":"Complete SQL API reference for all 54 pg_jis functions covering JIS X 0208 and JIS X 0213:2004 validation, CP932 conversion, and fixed-width records, with signatures, return types, and runnable SQL examples.",
  "lead":"Run all SQL examples in a disposable UTF-8 database after creating the pg_jis extension. OUT parameters represent result columns and are not passed as call arguments.",
  "scope":"The JIS X 0208 and JIS X 0213:2004 profiles validate character repertoire membership on UTF-8 text. Byte encoding and decoding use CP932 (Windows-31J), which is not identical to standard Shift_JIS or Shift_JIS-2004.",
  "setup":"Setup: install the extension in a UTF-8 database",
  "setup_nav":"Setup",
  "fixture":"Setup for examples that query tables",
  "fixture_tip":"Create these temporary tables in the same session before running table-based examples. Close the session or roll back the transaction when finished.",
  "args":"Declared arguments","returns":"Return type and columns","example":"SQL example","sources":"Related documentation and sources",
  "sources_nav":"Related docs",
  "routine":"View SQL definition","jump":"Function index","skip":"Skip to content","lang":"日本語","home":"pg_jis",
  "home_nav":"Home","nav_label":"Primary","specs_label":"Key specifications",
  "chip_db":"DB version 1.0","chip_count":"54 SQL functions","chip_utf8":"UTF-8 database","chip_schema":"Default schema:",
  "install":"Installation guide (Japanese)","cookbook":"SQL cookbook (Japanese)","profiles":"Repertoires and profiles (Japanese)","contract":"SQL contract table (Japanese)","api":"Canonical API notes (Japanese)","examples":"Complete SQL examples",
  "preview":"SQL API reference · DB version 1.0","back":"Back to function index",
  "footer_note":"Use GitHub Issues for public questions or bug reports, and GitHub's private reporting form for security vulnerabilities.",
  "repo_link":"Source repository","issues_link":"Public questions and issues","security_link":"Security policy","advisory_link":"Report a vulnerability privately"},
}
# Keep browser-only copy separate from the PDF model.
ANALYTICS_FOOTER = {
    "ja": """    <p id="analytics-privacy" class="footer-note">オンにすると、Google Analytics が Cookie を使って閲覧状況を計測します。このサイトは、氏名・メールアドレス・入力内容・URL のクエリを計測データに含めません。 <a href="https://policies.google.com/technologies/partner-sites?hl=ja">Google によるデータの利用</a></p>
    <button type="button" class="button secondary analytics-toggle" id="analytics-toggle" aria-describedby="analytics-privacy" aria-pressed="false" hidden>アクセス解析を許可</button>""",
    "en": """    <p id="analytics-privacy" class="footer-note">If you turn on analytics, Google Analytics uses cookies to measure page visits. This site does not include names, email addresses, form input, or URL query parameters in its analytics events. <a href="https://policies.google.com/technologies/partner-sites?hl=en">How Google uses data</a></p>
    <button type="button" class="button secondary analytics-toggle" id="analytics-toggle" aria-describedby="analytics-privacy" aria-pressed="false" hidden>Allow analytics</button>""",
}
LINKS = (("api","docs/api.md"),("install","docs/install.md"),("cookbook","docs/cookbook.md"),
         ("contract","docs/sql-contract.md"),("profiles","docs/profiles.md"),("examples","docs/api-examples.sql"))
NAME = r"[a-z_][a-z_0-9]*"

def require(ok, message):
    if not ok:
        raise ValueError(message)

def normalize(text):
    return re.sub(r"\s*([(),])\s*",r"\1"," ".join(text.split())).lower()

def read(path):
    return (ROOT/path).read_text(encoding="utf8")

@dataclass(frozen=True)
class Routine:
    name: str
    params: str
    returns: str
    summary: str
    group: str
    example: str
    line: int

    def sig(self):
        return format_group("jis_ext."+self.name,self.params)

    def result(self):
        m=re.fullmatch(r"TABLE\s*\((.*)\)",self.returns,re.I)
        return format_group("TABLE ",m[1]) if m else self.returns

def format_group(prefix, members):
    result=[]
    line=prefix+"("
    fields=args(members)
    for i,field in enumerate(fields):
        tail=", " if i+1<len(fields) else ")"
        value=field+tail
        if len(line)+len(value)>77 and line.strip():
            result.append(line.rstrip())
            line="  "
        line+=value
    if not fields:
        line+=")"
    result.append(line)
    return "\n".join(result)

def args(text):
    """Split this controlled SQL grammar while retaining quoted text, arrays and nested calls."""
    collect=[]
    buf=""
    depth=0
    q=False
    for c in text:
        if c=="'":
            q=not q
        elif not q and c in "([":
            depth+=1
        elif not q and c in ")]":
            depth-=1
        elif not q and c=="," and depth==0:
            collect.append(buf.strip())
            buf=""
            continue
        buf+=c
    require(not q and depth==0,"invalid SQL example argument balance")
    if buf.strip():
        collect.append(buf.strip())
    return collect

def model():
    sql=read(SLUG)
    pat=r"^CREATE FUNCTION ("+NAME+r")\((.*?)\)\s+RETURNS (.*?)\s+(?:AS\s+'MODULE_PATHNAME'|LANGUAGE\s+SQL)\b.*?;"
    # A quote-to-space assertion is not appropriate after MODULE_PATHNAME; match the keyword or quoted symbol.
    pat=pat.replace("SQL)\\b","SQL)")
    sigs={}
    for m in re.finditer(pat,sql,re.M|re.S):
        n=m[1]
        require(n not in sigs,f"ambiguous SQL overload: {n}")
        sigs[n]=(" ".join(m[2].split())," ".join(m[3].split()),sql.count("\n",0,m.start())+1)
    require(len(sigs)==54,"expected all 54 frozen SQL declarations")
    contract={}
    for ln in read("docs/sql-contract.md").splitlines():
        m=re.match(r"\| \[\u0060("+NAME+r")\((.*?)\)\u0060\]\(\.\./pg_jis--1\.0\.sql#L(\d+)\) \| \u0060([^\u0060]+)\u0060 \|",ln)
        if not m:
            continue
        require(m[1] not in contract,"duplicate SQL contract: "+m[1])
        contract[m[1]]=(m[2],m[4],int(m[3]))
    require(set(contract)==set(sigs),"SQL contract document must cover all 54 declarations")
    for n,(p,r,line) in sigs.items():
        q,t,anchor=contract[n]
        require(normalize(p)==normalize(q) and normalize(r)==normalize(t) and line==anchor,
                f"SQL and contract signature/result/anchor mismatch: {n}")
    notes={}
    group=""
    for ln in read("docs/api.md").splitlines():
        if ln.startswith("## "):
            group=ln[3:]
        # Use summaries from the canonical API tables; a few functions are documented in bullets.
        if ln.startswith("| ") and ln.count("|")==3:
            _,spec,about,_=ln.split("|")
            for name in re.findall(r"\u0060("+NAME+r")\(",spec):
                if name in sigs:
                    notes.setdefault(name,(about.strip(),group))
        elif ln.startswith("- "):
            for name in re.findall(r"\u0060("+NAME+r")\(",ln):
                if name in sigs:
                    notes.setdefault(name,(ln[2:],group))
    require(set(notes)==set(sigs),"canonical Japanese API notes do not cover the full SQL roster")
    require(all(g in GROUPS for _,g in notes.values()),"unclassified API heading")
    en=json.loads(read("tools/docs/reference-en.json"))
    example_sql=read("docs/api-examples.sql")
    fixture=re.search(r"^-- fixture:begin\n(.*?)^-- fixture:end",example_sql,re.M|re.S)
    require(fixture is not None,"missing shared fixture")
    examples={}
    for m in re.finditer(r"^-- api:("+NAME+r")\n(.*?)(?=^-- api:)",example_sql,re.M|re.S):
        name,body=m[1],m[2].strip()
        require(name not in examples and body.startswith("SELECT ") and body.endswith(";"),"bad example block")
        require(re.findall(r"\bjis_ext\.("+NAME+r")\(",body)==[name],"example does not call its assigned API")
        # Find the outer API invocation arguments even when encode() wraps it.
        call=body.index("jis_ext."+name+"(")+len("jis_ext."+name+"(")
        quoted=False
        depth=0
        stop=None
        for i,c in enumerate(body[call:],call):
            if c=="'":
                quoted=not quoted
            elif not quoted and c=="(":
                depth+=1
            elif not quoted and c==")":
                if depth==0:
                    stop=i
                    break
                depth-=1
        require(stop is not None and name in sigs,f"unclosed or unknown example: {name}")
        declared=[v for v in args(sigs[name][0]) if not v.startswith("OUT ")]
        required=sum(" DEFAULT " not in v for v in declared)
        require(required<=len(args(body[call:stop]))<=len(declared),f"wrong example arity: {name}")
        if "pg_temp." in body:
            for temp in re.findall(r"'pg_temp\.("+NAME+r")'",body):
                require(f"CREATE TEMP TABLE {temp} " in fixture[1],f"missing example fixture: {temp}")
        examples[name]=body
    require(set(en)==set(sigs)==set(examples), "missing English summary or SQL example")
    require(all(isinstance(v,str) and v.strip() for v in en.values()), "blank English translation")
    return [Routine(n,p,r,notes[n][0],notes[n][1],examples[n],line) for n,(p,r,line) in sigs.items()],en,fixture[1].strip()

def term(s):
    return "".join("<code>"+escape(x)+"</code>" if i%2 else escape(x)
                   for i,x in enumerate(s.split(chr(96))))

def ordered(rows):
    return [(g,[r for r in rows if r.group==g]) for g in GROUPS]

def html(lang, rows, en, fixture):
    t=TXT[lang]
    other="en" if lang=="ja" else "ja"
    asset_prefix="../" if lang=="ja" else "../../"
    home_url="../"
    other_url="../en/api/" if lang=="ja" else "../../api/"
    d={"@context":"https://schema.org","@type":"TechArticle","headline":t["title"],"description":t["desc"],
       "url":URLS[lang],"inLanguage":lang,"about":{"@type":"SoftwareSourceCode","name":"pg_jis","codeRepository":REPO}}
    alternates="".join(f'  <link rel="alternate" hreflang="{code}" href="{u}">\n'
                       for code,u in {**URLS,"x-default":URLS["ja"]}.items())
    tags={"og:type":"article","og:title":t["title"],"og:description":t["desc"],"og:url":URLS[lang],
          "og:locale":"ja_JP" if lang=="ja" else "en_US","og:locale:alternate":"en_US" if lang=="ja" else "ja_JP",
          "og:image":BASE+"ogp.png","og:image:width":"1200","og:image:height":"630","og:image:alt":t["title"],
          "twitter:card":"summary_large_image","twitter:title":t["title"],"twitter:description":t["desc"],
          "twitter:image":BASE+"ogp.png","twitter:image:alt":t["title"]}
    meta="".join(f'  <meta {"property" if k.startswith("og:") else "name"}="{k}" content="{escape(v,quote=True)}">\n'
                 for k,v in tags.items())
    groups=lambda g: g if lang=="ja" else GROUPS[g]
    index_groups=[]
    parts=[]
    for g,subset in ordered(rows):
        gid=GROUP_IDS[g]
        gtitle=groups(g)
        items="".join(f'<li><a href="#fn-{r.name}"><code>{r.name}</code></a></li>' for r in subset)
        index_groups.append(
            f'<div class="api-index-group">\n'
            f'<h3><a href="#{gid}">{escape(gtitle)} <span class="group-count">({len(subset)})</span></a></h3>\n'
            f'<ol class="api-index-list">{items}</ol>\n'
            f'</div>'
        )
        cards=[]
        for r in subset:
            cards.append(f'''<article id="fn-{r.name}" class="api-entry" data-api="{r.name}">
<h3><code>{r.name}</code></h3>
<p class="api-summary">{term(r.summary if lang=="ja" else en[r.name])}</p>
<h4>{t["args"]}</h4>
<pre tabindex="0"><code>{escape(r.sig())}</code></pre>
<h4>{t["returns"]}</h4>
<pre tabindex="0"><code>{escape(r.result())}</code></pre>
<h4>{t["example"]}</h4>
<pre tabindex="0"><code class="api-example">{escape(r.example)}</code></pre>
<p class="api-utils"><a href="{GIT}{SLUG}#L{r.line}">{t["routine"]}</a><span class="sep" aria-hidden="true">·</span><a href="#function-index">{t["back"]}</a></p>
</article>''')
        parts.append(
            f'<section id="{gid}" aria-labelledby="{gid}-heading">\n'
            f'<h2 id="{gid}-heading">{escape(gtitle)} <span class="group-count">({len(subset)})</span></h2>\n'
            + "\n".join(cards)
            + "\n</section>"
        )
    index='<div class="api-index-grid">\n'+"\n".join(index_groups)+"\n</div>"
    links="".join(f'<li class="api-source-item"><a href="{GIT}{p}">{t[k]}</a></li>' for k,p in LINKS)
    return f'''<!doctype html>
<html lang="{lang}">
<head>
  <meta charset="utf-8">
  <meta name="referrer" content="no-referrer">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{t["title"]}</title>
  <meta name="description" content="{escape(t["desc"],quote=True)}">
  <link rel="canonical" href="{URLS[lang]}">
{alternates}{meta}  <script type="application/ld+json">{json.dumps(d,ensure_ascii=False)}</script>
  <link rel="stylesheet" href="{asset_prefix}pages.css">
  <link rel="stylesheet" href="{asset_prefix}api-reference.css">
  <script defer src="{asset_prefix}analytics.js"></script>
</head>
<body>
<!-- Generated by tools/docs/api_reference.py. Edit canonical sources, not this HTML. -->
<a class="skip" href="#main">{t["skip"]}</a>
<header class="site-header">
  <div class="wrap">
    <nav aria-label="{t["nav_label"]}">
      <a class="brand" href="{home_url}">{t["home"]}</a>
      <a href="{home_url}">{t["home_nav"]}</a>
      <a href="#setup">{t["setup_nav"]}</a>
      <a href="#function-index">{t["jump"]}</a>
      <a href="#sources">{t["sources_nav"]}</a>
      <a class="lang" href="{other_url}" lang="{other}" hreflang="{other}">{t["lang"]}</a>
    </nav>
  </div>
</header>
<main id="main" tabindex="-1" class="api-main">
  <section class="hero api-hero" id="top">
    <div class="wrap">
      <p class="eyebrow">{t["preview"]}</p>
      <h1>{t["title"]}</h1>
      <p class="lede">{t["desc"]}</p>
      <ul class="chips" aria-label="{t["specs_label"]}">
        <li>{t["chip_db"]}</li>
        <li>{t["chip_count"]}</li>
        <li>{t["chip_utf8"]}</li>
        <li>{t["chip_schema"]} <code>jis_ext</code></li>
      </ul>
      <div class="api-notes">
        <p>{t["lead"]}</p>
        <p>{t["scope"]}</p>
      </div>
    </div>
  </section>
  <div class="wrap">
    <section id="setup" aria-labelledby="setup-heading">
      <h2 id="setup-heading">{t["setup"]}</h2>
      <pre tabindex="0"><code>CREATE EXTENSION pg_jis;</code></pre>
      <details class="faq api-fixture">
        <summary>{t["fixture"]}</summary>
        <p>{t["fixture_tip"]}</p>
        <pre tabindex="0"><code>{escape(fixture)}</code></pre>
      </details>
    </section>
    <section id="function-index" aria-labelledby="function-index-heading">
      <h2 id="function-index-heading">{t["jump"]} <span class="group-count">({len(rows)})</span></h2>
      {index}
    </section>
    {"".join(parts)}
    <section id="sources" aria-labelledby="sources-heading">
      <h2 id="sources-heading">{t["sources"]}</h2>
      <ul class="api-source-list">{links}</ul>
    </section>
  </div>
</main>
<footer class="site-footer">
  <div class="wrap">
    <p class="footer-note">{t["footer_note"]}</p>
{ANALYTICS_FOOTER[lang]}
    <ul class="footer-links">
      <li><a href="{REPO}">{t["repo_link"]}</a></li>
      <li><a href="{REPO}/issues">{t["issues_link"]}</a></li>
      <li><a href="{REPO}/security/policy">{t["security_link"]}</a></li>
      <li><a href="{REPO}/security/advisories/new">{t["advisory_link"]}</a></li>
    </ul>
  </div>
</footer>
</body>
</html>
'''

def sitemap():
    pairs=({"ja":BASE,"en":BASE+"en/"},URLS)
    ret='<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n'
    for pair in pairs:
        for url in pair.values():
            ret+="<url><loc>"+xml_escape(url)+"</loc>"
            ret+="".join(f'<xhtml:link rel="alternate" hreflang="{k}" href="{u}" />'
                         for k,u in {**pair,"x-default":pair["ja"]}.items())
            ret+="</url>\n"
    return ret+"</urlset>\n"

def runtime_sql(rows):
    tup=[]
    for r in rows:
        declared=[x for x in args(r.params) if not x.startswith("OUT ")]
        table=re.fullmatch(r"TABLE\s*\((.*)\)",r.returns,re.I)
        outs=args(table[1]) if table else []
        ret=outs[0].split(" ",1)[1] if len(outs)==1 else ("record" if table else r.returns)
        tup.append(f"('{r.name}',{len(declared)},{sum(' DEFAULT ' in a for a in declared)},'{ret}',"
                   f"{str(r.returns.upper().startswith('TABLE')).lower()})")
    return """DO $test$
BEGIN
  IF EXISTS (
    WITH expected(name,nargs,defaults,result,sets) AS (VALUES
    """+",\n    ".join(tup)+"""
    ), actual AS (
      SELECT p.proname::text,p.pronargs::integer,p.pronargdefaults::integer,
             pg_catalog.format_type(p.prorettype,NULL),p.proretset
      FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_depend d
        ON d.classid='pg_proc'::regclass AND d.objid=p.oid AND d.deptype='e'
      JOIN pg_catalog.pg_extension e
        ON d.refclassid='pg_extension'::regclass AND d.refobjid=e.oid
      WHERE e.extname='pg_jis'
    ), diff AS (
      (SELECT * FROM expected EXCEPT SELECT * FROM actual)
      UNION ALL (SELECT * FROM actual EXCEPT SELECT * FROM expected)
    ) SELECT 1 FROM diff
  ) THEN RAISE EXCEPTION 'installed pg_proc roster differs from frozen API'; END IF;
END
$test$;
SELECT 'PASS: installed pg_proc: 54 functions, argument/default counts, return types and set-return flags';
"""

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--write",action="store_true",help="write tracked API HTML and sitemap")
    p.add_argument("--pdf",type=Path,help="write both PDF files to an output directory")
    p.add_argument("--catalog-sql",type=Path,help="emit a SQL assertion for the installed catalog")
    a=p.parse_args()
    rows,en,fixture=model()
    docs={Path("docs/api/index.html"):html("ja",rows,en,fixture),
          Path("docs/en/api/index.html"):html("en",rows,en,fixture),Path("docs/sitemap.xml"):sitemap()}
    for rel,out in docs.items():
        if a.write:
            p=ROOT/rel
            p.parent.mkdir(parents=True,exist_ok=True)
            p.write_text(out,encoding="utf8",newline="\n")
        else:
            require(read(rel)==out,f"stale generated file: {rel}")
    for src,href in [("docs/index.html","api/"),("docs/en/index.html","api/")]:
        require(f'href="{href}"' in read(src),f"missing native-language API navigation: {src}")
    if a.catalog_sql:
        a.catalog_sql.write_text(runtime_sql(rows),encoding="utf8")
    if a.pdf:
        from render_pdf import render
        render(a.pdf,rows,en,fixture)
    counts={GROUPS[g]:len(items) for g,items in ordered(rows)}
    print(f"PASS: SQL / contract / API notes / English / SQL examples / JA HTML / EN HTML = {len(rows)} signatures, missing=0; {counts}")

if __name__=="__main__":
    main()
