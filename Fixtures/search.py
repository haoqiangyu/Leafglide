"""Frozen search corpus. Count non-overlapping matches from the independent source templates."""
import hashlib
import json
import unicodedata
from pathlib import Path

out = Path(__file__).resolve().parent/'generated'
out.mkdir(exist_ok=True)
manifest = {}
def fixture(name, terms, pattern=None, times=None):
    file = out/(name+'.md')
    if pattern is not None:
        file.write_text(pattern*times + '\n\nGLIDE-END')
    raw = file.read_bytes()
    # Queries for C and S avoid all hidden syntax and transformed delimiters.
    normal = unicodedata.normalize('NFC',raw.decode()).casefold()
    counts = [normal.count(unicodedata.normalize('NFC',t).casefold()) for t in terms]
    assert all(counts)
    manifest[name] = dict(bytes=len(raw), sha256=hashlib.sha256(raw).hexdigest(),
        terms=terms, counts=counts, mode='body')

fixture('C02',['GLIDE-END','measurements','长文','文档'])
fixture('C03',['GLIDE-END','measurements','长文','文档'])
fixture('C04',['GLIDE-END','line('])
fixture('S02',['É','👩','שלום'])
fixture('S20',['重复标题','GLIDE-END'])
fixture('Q01',['A','aa','aaa','cx','GLIDE-END'],'aAaaBaaaCX',1048575)
fixture('Q02',['A','aa','É','👩','GLIDE-END'],'a'*119+'e\u0301👩🏽‍💻',8192)
fixture('Q03',['中文','文中','中','GLIDE-END'],'中文中文文中',262144)
fixture('Q04',['strasse','É','GLIDE-END'],'Straße STRASSE e\u0301 É ',32768)
(out/'search.json').write_text(json.dumps(manifest,indent=2,ensure_ascii=False)+'\n')
