"""Rebuild deterministic corpora, with independent size, marker and copy oracles."""
from pathlib import Path
import hashlib, json, struct, zlib

root = Path(__file__).parent/'generated'
root.mkdir(exist_ok=True)
manifest = {}
def put(name, data, features, headings=None, copy=None, mode='reader', resources=()):
    if isinstance(data,str): data = data.encode()
    (root/(name+'.md')).write_bytes(data)
    manifest[name] = dict(bytes=len(data), sha256=hashlib.sha256(data).hexdigest(), features=features,
        marker='GLIDE-END', hits=data.count(b'GLIDE-END') if mode=='reader' else 0, headings=headings,
        anchor='end' if b'## End' in data else None, resources=resources, mode=mode,
        copySHA256=hashlib.sha256(copy.encode()).hexdigest() if copy is not None else None)

section = '''## 文档目录 {0}

Leafglide is a local Markdown reader. 通过目录跳转后，可用返回按钮继续阅读之前的段落。
打开文件夹后，可以按文件名筛选 Markdown 文档。图片按需载入，文档保留在原目录中。

- [x] 选择 **完整文档**
- [ ] Open [another guide](guide.md)

| Command | 操作 |
|:---|---:|
| ⌘F | 查找 |
| ⌘G | 下一项 |

```swift
func read(_ file: URL) throws -> Data {{
    try Data(contentsOf: file)
}}
```

''' + ('Performance measurements include search, copy and rendering. 长文阅读时，文件可能持续更新。请核对当前章节是否仍在视口内。\n\n'*15)
# Independent copy oracle. Construct the text a reader expects to paste,
# without asking the Markdown adapter to generate the answer.
reading_section = '''文档目录 {0}
Leafglide is a local Markdown reader. 通过目录跳转后，可用返回按钮继续阅读之前的段落。打开文件夹后，可以按文件名筛选 Markdown 文档。图片按需载入，文档保留在原目录中。
☑ 选择 完整文档
☐ Open another guide
Command\t操作
⌘F\t查找
⌘G\t下一项
func read(_ file: URL) throws -> Data {{
    try Data(contentsOf: file)
}}
''' + ('Performance measurements include search, copy and rendering. 长文阅读时，文件可能持续更新。请核对当前章节是否仍在视口内。\n'*15)
for i,n in enumerate([100*1024,1<<20,10<<20],1):
    a = ['# Leafglide\n\n']
    size = len(a[0].encode())
    while size + len(section.encode()) + 128 < n:
        s = section.format(len(a))
        a.append(s)
        size += len(s.encode())
    expected = 'Leafglide\n'+''.join(reading_section.format(k) for k in range(1,len(a)))+'End\nGLIDE-END'
    put('C0'+str(i),''.join(a)+'## End\n\nGLIDE-END','mixed GFM, links, Swift, CJK',len(a)+1,expected,resources=['guide.md'])
put('guide','# Guide\n\n[Back](C01.md)','relative link target',1,'Guide\nBack')
code = ''.join(f'    line({i})\n' for i in range(99999))+'\tGLIDE-END\n'
put('C04','```python\n'+code+'```','100000 lines',0,code)
put('C05','a'*(2<<20)+'\n\n'+'连续中文'*120000+'GLIDE-END','huge paragraphs',0)
rows = [[f'col{i}' for i in range(10)]]+[[f'{i}-{j}' for j in range(10)] for i in range(10000)]
rows[-1][-1] = 'GLIDE-END'
put('C06','\n'.join('|'.join(r) for r in [rows[0], ['---']*10]+rows[1:]),'10000 x 10 GFM',0,'\n'.join('\t'.join(r) for r in rows))
put('C07',('**Note** with [a link](guide.md)\n\n'*30000)+'GLIDE-END','short blocks',0)
put('C08','# 你好\r\n\r\n👩🏽‍💻 e\u0301 日本語 שלום مرحبا &amp; \\*','Unicode CRLF',1,'你好\n👩🏽‍💻 e\u0301 日本語 שלום مرحبا & *')
put('C09','''---
title: Leafglide
---
# Guide

See [reference][ref] and a footnote[^1].

- one
  - two

> [!TIP]
> Read `code`.

<details><summary>Expand</summary>

## End

GLIDE-END

</details>

[^1]: Footnote text

[ref]: https://example.org/
''','references, HTML, footnotes, lists',2)
put('中文 100%','# 目标\n\nHello','relative URL',1)
put('C10','# 中文\n\n# 中文\n\n[Next](中文%20100%25.md#目标)','duplicate slug',2,resources=['中文 100%.md'])
link = root/'symbolic.md'
if not link.exists(): link.symlink_to('C10.md')
def chunk(t,b): return struct.pack('>I',len(b))+t+b+struct.pack('>I',zlib.crc32(t+b))
(root/'good.png').write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',500,90,8,2,0,0,0))+chunk(b'IDAT',zlib.compress((b'\0'+b'\x17\x80\x68'*500)*90))+chunk(b'IEND',b''))
(root/'bad.png').write_bytes(b'corrupt')
put('C11','![Local](good.png)\n\n![Broken](bad.png)\n\n![Slow](https://example.invalid/photo.png)','local, broken, HTTPS',0,resources=['good.png','bad.png','https://example.invalid/photo.png'])
graphs = ['flowchart LR\nA[Read] --> B[Copy]','sequenceDiagram\nAlice->>Bob: Read','classDiagram\nReader --> Document','stateDiagram-v2\n[*] --> Active','erDiagram\nUSER ||--o{ BOOK : reads','gantt\ndateFormat YYYY-MM-DD\nRead :2026-01-01, 1d','pie\n"Read" : 4\n"Copy" : 2','mindmap\n  root((Read))\n    Search\n    Copy']
math = [r'E=mc^2',r'\frac{a}{b}',r'\sqrt{x}',r'\sum_{i=0}^n i',r'\int_0^1 x dx',r'\alpha + \sin(\beta)',r'\begin{matrix}1&2\\3&4\end{matrix}',r'\begin{cases}x&x>0\\0&x=0\end{cases}',r'\begin{aligned}a&=b\\c&=d\end{aligned}']
put('C12-N','\n\n'.join('```mermaid\n'+g+'\n```' for g in graphs)+'\n\n'+'\n\n'.join('$$'+f+'$$' for f in math),'8 diagrams, 9 formulas',0)
put('C12-E','```mermaid\nflowchart\nA [ [\n```\n\n```mermaid\nflowchart LR\n'+'A-->B\n'*11000+'```\n\n$\\unknown{}$','invalid, oversized',0)
put('C13-empty','','empty',0,'')
put('C13-invalid',b'\xff\xfe\xfa','encoding',mode='reject')
put('C14','# Original\n\nGLIDE-END','refresh seed',1)
put('C15-A',b'x'*(100<<20),'100 MiB',mode='reject')
put('C15-B','> '*20000+'nested','deep nesting',mode='reject')
(root/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
