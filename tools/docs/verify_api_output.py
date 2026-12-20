#!/usr/bin/env python3
"""Independently parse generated HTML to check the displayed SQL signatures and SEO."""
from html.parser import HTMLParser
from pathlib import Path
import json
import xml.etree.ElementTree as ET

from api_reference import BASE, ROOT, URLS, model, require

class Reference(HTMLParser):
    def __init__(self, body):
        super().__init__()
        self.cards={}
        self.current=None
        self.pre=None
        self.ld=None
        self.in_ld=False
        self.links=[]
        self.meta=[]
        self.h1=0
        self.head=False
        self.analytics_scripts=[]
        self.ownership=[]
        self.referrer=[]
        self.analytics_note=None
        self.analytics_toggle=None
        self.forms=0
        self.language=None
        self.feed(body)

    def handle_starttag(self,tag,attrs):
        a=dict(attrs)
        if tag=="head":
            self.head=True
        if tag=="script" and a.get("src","").endswith("analytics.js"):
            self.analytics_scripts.append((self.head,a))
        if tag=="meta" and a.get("name")=="google-site-verification":
            self.ownership.append((self.head,a.get("content")))
        if tag=="meta" and a.get("name")=="referrer":
            self.referrer.append((self.head,a.get("content")))
        if tag=="form":
            self.forms+=1
        if a.get("id")=="analytics-privacy":
            self.analytics_note=tag
        if a.get("id")=="analytics-toggle":
            self.analytics_toggle=(tag,a)
        if tag=="html":
            self.language=a.get("lang")
        elif tag=="h1":
            self.h1+=1
        elif tag=="article" and "data-api" in a:
            self.current=a["data-api"]
            require(a["id"]=="fn-"+self.current and self.current not in self.cards,"unexpected or duplicate article")
            self.cards[self.current]=[]
        elif tag=="pre" and self.current:
            self.pre=[]
        elif tag=="link":
            self.links.append(a)
        elif tag=="meta":
            self.meta.append(a)
        elif tag=="script" and a.get("type")=="application/ld+json":
            self.in_ld=True
            self.ld=[]
    def handle_data(self,s):
        if self.pre is not None:
            self.pre.append(s)
        if self.in_ld:
            self.ld.append(s)
    def handle_endtag(self,tag):
        if tag=="head":
            self.head=False
        if tag=="pre" and self.pre is not None:
            self.cards[self.current].append("".join(self.pre))
            self.pre=None
        elif tag=="article":
            self.current=None
        elif tag=="script":
            self.in_ld=False

def main():
    rows,_,_=model()
    expected={r.name:[r.sig(),r.result(),r.example] for r in rows}
    for lang,path in (("ja","docs/api/index.html"),("en","docs/en/api/index.html")):
        p=Reference((ROOT/path).read_text(encoding="utf8"))
        require(p.language==lang and p.h1==1,"wrong language or heading count")
        require(p.cards==expected,"HTML differs from shared SQL declarations and examples")
        require([x["href"] for x in p.links if x.get("rel")=="canonical"]==[URLS[lang]],"wrong canonical")
        require({x["hreflang"]:x["href"] for x in p.links if x.get("rel")=="alternate"}
               =={**URLS,"x-default":URLS["ja"]},"wrong reciprocal alternates")
        meta={x.get("name",x.get("property")):x.get("content") for x in p.meta}
        require(meta["og:url"]==URLS[lang] and meta["twitter:image"]==meta["og:image"]==BASE+"ogp.png","bad OGP/card")
        require(json.loads("".join(p.ld))["url"]==URLS[lang],"bad JSON-LD")
    for path, prefix, top in [
        ("docs/index.html", "", True), ("docs/en/index.html", "../", True),
        ("docs/api/index.html", "../", False), ("docs/en/api/index.html", "../../", False),
    ]:
        p=Reference((ROOT/path).read_text(encoding="utf8"))
        require(p.analytics_scripts==[(True,{"defer":None,"src":prefix+"analytics.js"})],f"missing or duplicate analytics loader: {path}")
        require(p.ownership==([(True,"eZPCF_4R2pKrYwUGfD8XP5vWSWqRFL5WPrXS_X8x9s0")] if top else []),
                f"wrong Search Console head tag: {path}")
        require(p.referrer==[(True,"no-referrer")] and p.forms==0,f"verify privacy for new form/referrer configuration: {path}")
        require(p.analytics_note=="p" and p.analytics_toggle is not None,f"missing privacy toggle: {path}")
        tag, attrs=p.analytics_toggle
        require(tag=="button" and attrs.get("type")=="button" and attrs.get("aria-pressed")=="false"
                and attrs.get("aria-describedby")=="analytics-privacy" and "hidden" in attrs,
                f"analytics is not initially disabled: {path}")
    ns={"s":"http://www.sitemaps.org/schemas/sitemap/0.9","x":"http://www.w3.org/1999/xhtml"}
    sitemap=ET.parse(ROOT/"docs/sitemap.xml")
    require({e.findtext("s:loc",namespaces=ns) for e in sitemap.findall("s:url",ns)}=={BASE,BASE+"en/",*URLS.values()},"sitemap mismatch")
    for e in sitemap.findall("s:url",ns):
        if e.findtext("s:loc",namespaces=ns) in URLS.values():
            require({link.get("hreflang"):link.get("href") for link in e.findall("x:link",ns)}
                   =={**URLS,"x-default":URLS["ja"]},"missing sitemap alternatives")
    print("PASS: both HTML pages have all 54 exact signatures, result columns and SQL examples; SEO and sitemap links match")
if __name__=="__main__":
    main()
