"""Additional deterministic stress cases, kept separate from the original corpus."""
from pathlib import Path
import hashlib,json,struct,zlib
out = Path(__file__).parent/'generated'
out.mkdir(exist_ok=True)
manifest={}
def put(tag, value):
    data=(value+'\n\n## End\n\nGLIDE-END').encode()
    (out/(tag+'.md')).write_bytes(data)
    manifest[tag]=dict(bytes=len(data),sha256=hashlib.sha256(data).hexdigest())
put('S01', ''.join(f'## 项目 {i}\n\nParagraph {i}. 目录导航测试。\n\n' for i in range(16000)))
put('S02', ('中日文かな 한글 café e\u0301 👩🏽‍💻 שלום العربية 0 '*900+'\n\n')*35)
put('S03', '正文 **加粗** [链接](guide.md) ~~删除~~ `value` 0 '*18000)
put('S04', ''.join(f'- [ ] 待办 {i} **重点**\n' for i in range(38000)))
put('S05', '```json\n'+('{"key":"'+('0XYZ'*262144)+'"}\n')+'```\n')
put('S06', ''.join(f'公式 {i}  $x_{{{i}}}+y^2$ 与 $a+b$ 的示例。\n\n' for i in range(15000)))
put('S07', ''.join(f'```mermaid\nflowchart LR\nA[Read {i}] --> B[Review] --> C[Finish]\n```\n\n' for i in range(3500)))
def chunk(t,b):
    return struct.pack('>I',len(b))+t+b+struct.pack('>I',zlib.crc32(t+b))
for n in range(6):
    raw=(b'\0'+bytes((14,n*39,72))*4096)*3072
    (out/f'stress{n}.png').write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',4096,3072,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw))+chunk(b'IEND',b''))
put('S08',''.join(f'![Photo {i}](stress{i%6}.png)\n\n' for i in range(12000)))
put('S09', ''.join(f'> 引用 {i}\n>\n> [Example](https://example.org/{i})\n\n' for i in range(18000)))
put('S10', '0123456789 '*145000)
put('S11', ''.join(f'```swift\nfunc read{i}() -> Int {{ return {i} }}\n```\n\n' for i in range(15500)))
put('S12', 'https://example.org/'+('a'*300000)+'\n\n'+'普通段落。\n\n'*15000)
put('S13', '|'+(' field |'*80)+'\n|'+('---:|'*80)+'\n'+('|'+' data0 |'*80+'\n')*1300)
put('S14', '很短的行。\n'*100000)
put('S15', ''.join(f'重复[^t{i}] 和 [文档][link{i}]。\n\n' for i in range(9000))+'\n'+
    ''.join(f'[^t{i}]: 注释 {i}\n\n[link{i}]: https://example.org/{i}\n\n' for i in range(9000)))
header = "| 版本 | 标题 | 内容 | 数量 |\n|---|:---:|---|---:|\n"
def line(i):
    return f"| {i} | 中文标题 | 说明文字和数据记录 | 1000 |\n"
put('S16', '---\ntitle: Example\n---\n\n# 记录\n\n$x+y$ 与脚注[^1]\n\n'+header+
    ''.join(line(i) for i in range(35000))+'\n[^1]: 说明\n')
put('S17', header+''.join(line(i) if i%500 else f'| {i} | **重点** | [链接](guide.md) | 1000 |\n'
    for i in range(35000)))
put('S18', '未闭合数学标记 '+('\\('+'a'*80)*1800+'\n\n'+'plain text 0\n\n'*55000)
put('S19', '![内嵌资源](data:image/png;base64,'+'A'*2097152+')\n\n正常正文 0')
put('S20', '## 重复标题\n\n段落 0\n\n'*18000)
# Oversized semantic units with ordinary surrounding content.
put('S21', '# '+'Title 中 0 '*1000+'HEADINGTAIL\n\n'+'普通段落。\n\n'*70000)
put('S22', '| A | B | C |\n|---|---|---|\n| one | '+'Cell 中 0 '*1000+'CELLTAIL | last |\n\n'+'普通段落。\n\n'*70000)
put('S23', ('a'+'\u0301'*48+' 0 👩🏽‍💻\n\n')*11000)
(out/'stress.json').write_text(json.dumps(manifest,indent=2)+'\n')
