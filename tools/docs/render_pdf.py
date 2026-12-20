"""Embed Japanese fonts and render the same verified page model to searchable A4 PDFs."""
from io import BytesIO
import os
from pathlib import Path
import re

import fitz
from fontTools import subset
from fontTools.ttLib import TTFont

from api_reference import LINKS, LOCALES, ROOT, TXT, GIT, GROUPS, ordered

PAGE=fitz.paper_size("a4")
M=42
W=PAGE[0]-2*M
BOTTOM=PAGE[1]-46
INK=(.08,.14,.23)
NAVY=(.075,.25,.43)
DIM=(.22,.32,.45)
LINE=(.78,.83,.90)
PALE=(.93,.96,1)
BLUE=(.08,.34,.58)
NAMES={"ja":"日本語", "en":"English"}

def stripped(s):
    return s.replace(chr(96),"").replace("\xa0"," ")

def embedded(chars, bold=False):
    dir=Path(os.getenv("PG_JIS_FONT_DIR","/usr/share/fonts/opentype/noto"))
    path=dir/("NotoSansCJK-Bold.ttc" if bold else "NotoSansCJK-Regular.ttc")
    face=TTFont(path,fontNumber=0)
    assert "JP" in (face["name"].getBestFamilyName() or ""), "wrong CJK face (requires JP as face 0)"
    ensure={ord(c) for c in chars if c not in "\n\r\t"}
    cmap=face.getBestCmap()
    absent=ensure-set(cmap)
    assert not absent, "font glyph coverage is incomplete: "+str(sorted(absent))
    opts=subset.Options(retain_gids=True)
    op=subset.Subsetter(options=opts)
    op.populate(unicodes=ensure)
    op.subset(face)
    out=BytesIO()
    face.save(out)
    return out.getvalue()

def wrap(s,font,size,limit=W):
    result=[]
    # Avoid splitting Latin words when possible; CJK text can wrap between graphemes used here.
    token_re=r"\s+|[\x21-\x7e]+|."
    for line in s.split("\n"):
        cur=""
        for token in re.findall(token_re,line):
            if not cur and token.isspace():
                continue
            if font.text_length(cur+token,fontsize=size)<=limit:
                cur+=token
            else:
                if cur.strip():
                    result.append(cur.rstrip())
                cur=""
                if token.isspace():
                    continue
                if font.text_length(token,fontsize=size)>limit:
                    for c in token:
                        if font.text_length(cur+c,fontsize=size)>limit:
                            result.append(cur)
                            cur=""
                        cur+=c
                else:
                    cur=token
        result.append(cur.rstrip())
    return result

class Writer:
    def __init__(self, lang, fontbytes, boldbytes):
        self.lang=lang
        self.regular=fitz.Font(fontbuffer=fontbytes)
        self.bold=fitz.Font(fontbuffer=boldbytes)
        self.fontbytes=fontbytes
        self.boldbytes=boldbytes
        self.doc=fitz.open()
        self.toc=[]
        self.title=TXT[lang]["title"]
        self.new()
    def new(self):
        self.page=self.doc.new_page(width=PAGE[0],height=PAGE[1])
        self.page.insert_font(fontname="PgRegular",fontbuffer=self.fontbytes)
        self.page.insert_font(fontname="PgBold",fontbuffer=self.boldbytes)
        self.page.draw_line((M,36),(PAGE[0]-M,36),color=LINE,width=.7)
        self.page.draw_line((M,PAGE[1]-34),(PAGE[0]-M,PAGE[1]-34),color=LINE,width=.7)
        self.page.insert_text((M,29),self.title,fontsize=8.5,fontname="PgRegular",color=DIM)
        self.page.insert_text((M,PAGE[1]-21),TXT[self.lang]["preview"],fontsize=8,fontname="PgRegular",color=DIM)
        number=f"{self.doc.page_count:02d}"
        self.page.insert_text((PAGE[0]-M-14,PAGE[1]-21),number,fontsize=8,fontname="PgRegular",color=DIM)
        self.y=58
    def ensure(self,h):
        if self.y+h>BOTTOM:
            self.new()
        assert self.y+h<=BOTTOM, "block too tall for one page"
    def text(self,s,size=10.8,bold=False,color=INK,gap=8):
        font=self.bold if bold else self.regular
        lines=wrap(stripped(s),font,size)
        self.ensure((size+4)*len(lines)+gap)
        for line in lines:
            self.page.insert_text((M,self.y+size),line,fontname="PgBold" if bold else "PgRegular",
                                  fontsize=size,color=color)
            self.y+=size+4
        self.y+=gap
    def link(self,label,url):
        point=(M,self.y+10)
        self.text(label,10,color=BLUE,gap=4)
        self.page.insert_link({"kind":fitz.LINK_URI,"uri":url,
                               "from":fitz.Rect(point[0],point[1]-10,point[0]+self.regular.text_length(label,fontsize=10),point[1]+3)})
    def code(self,lines):
        s=9.4
        h=(s+3.0)*len(lines)+15
        self.ensure(h+7)
        self.page.draw_rect(fitz.Rect(M,self.y,PAGE[0]-M,self.y+h),color=LINE,fill=PALE,width=.6)
        for i,line in enumerate(lines):
            self.page.insert_text((M+8,self.y+s+6+i*(s+3.0)),line,fontname="PgRegular",fontsize=s,color=NAVY)
        self.y+=h+7
    def card(self,r,summary,group=None):
        t=TXT[self.lang]
        sig,out,ex=[wrap(s,self.regular,9.4,W-16) for s in (r.sig(),r.result(),r.example)]
        about=wrap(stripped(summary),self.regular,10.8)
        estimate=39+14.8*len(about)+3*22+sum(29+12.4*len(a) for a in (sig,out,ex))
        self.ensure(estimate+(38 if group else 0))
        if group:
            self.toc.append([1,group,self.doc.page_count])
            self.text(group,19,True,NAVY)
        self.toc.append([2,r.name,self.doc.page_count])
        self.text(r.name,16,True,NAVY,gap=6)
        self.text(summary)
        for k,lines in (("args",sig),("returns",out),("example",ex)):
            self.text(t[k],9.5,True,DIM,gap=3)
            self.code(lines)
        self.page.draw_line((M,self.y+1),(PAGE[0]-M,self.y+1),color=LINE,width=.45)
        self.y+=11

def render(out,rows,en,fixture):
    out.mkdir(parents=True,exist_ok=True)
    for lang in LOCALES:
        t=TXT[lang]
        groups=[g if lang=="ja" else GROUPS[g] for g in GROUPS]
        text="".join(stripped(x) for x in (*t.values(),*groups,fixture,"CREATE EXTENSION pg_jis;",
                      "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _(),./:;[]'&+-!\"↓"))
        for r in rows:
            text+="".join(map(stripped,(r.name,r.sig(),r.result(),r.example,r.summary if lang=="ja" else en[r.name])))
        w=Writer(lang,embedded(text),embedded(text,True))
        w.toc.append([1,t["title"],1])
        w.text(t["title"],26,True,NAVY)
        w.text(t["desc"],12)
        w.text(t["lead"])
        w.text(t["scope"])
        w.text(t["setup"],12,True,NAVY)
        w.code(["CREATE EXTENSION pg_jis;"])
        w.text(t["fixture"],12,True,NAVY)
        w.text(t["fixture_tip"])
        w.code(wrap(fixture,w.regular,9.4,W-16))
        w.text(t["sources"],12,True,NAVY)
        for key,path in LINKS:
            w.link(t[key],GIT+path)
        w.new()
        for g,subset_rows in ordered(rows):
            for i,r in enumerate(subset_rows):
                w.card(r,r.summary if lang=="ja" else en[r.name],(g if lang=="ja" else GROUPS[g]) if i==0 else None)
        w.doc.set_toc(w.toc)
        w.doc.set_metadata({"title":t["title"],"author":"pg_jis","subject":t["desc"],"creator":"pg_jis API reference generator"})
        save=out/f"pg_jis-api-{lang}.pdf"
        w.doc.save(save,garbage=4,deflate=True,no_new_id=True)
        with fitz.open(save) as final:
            actual_toc=final.get_toc()
            assert [x[1] for x in actual_toc if x[0]==2]==[r.name for _,sub in ordered(rows) for r in sub]
            for page in final:
                for word in page.get_text("words"):
                    assert word[0]>=M-1 and word[2]<=PAGE[0]-M+1 and word[1]>=12 and word[3]<=PAGE[1]-12,(page.number,word)
            for r,(_,_,n) in zip([r for _,sub in ordered(rows) for r in sub],[x for x in actual_toc if x[0]==2],strict=True):
                text=final[n-1].get_text()
                flat=lambda x: re.sub(r"\s+","",x)
                assert all(flat(piece) in flat(text) for piece in (r.sig(), r.result(), r.example)),(r.name,n)
        print(f"PASS: {save.name}, {w.doc.page_count} pages, 54 searchable entries and PDF bookmarks, text bounds")
        w.doc.close()
