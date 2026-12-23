"""Output differentials and interleaved old/new core timings, run after direct.py."""
import json
import os
from pathlib import Path
import sys
import random
from run import FIX, TAGS, invoke, project_files

root = Path(sys.argv[1])
variant = 'shipping' if os.environ.get('LEAF_SHIPPING') == '1' else 'new'
inputs = root / 'inputs'
inputs.mkdir(exist_ok=True)
for name, tail in [('code', 'end `code`'), ('nested', '- outer\n  - nested'), ('alert', '> [!TIP]\n> read'),
                   ('html', '<b>html</b>'), ('image', '![*nested*](abc.png)')]:
    (inputs / (name + '.md')).write_bytes((FIX / 'C07.md').read_bytes() + b'\n\n' + tail.encode())


def check():
    paths = [(k, FIX / (k+'.md')) for k in TAGS]
    paths += [(f'project-{i}', path) for i, path in enumerate(project_files())]
    paths += [(path.stem, path) for path in sorted(inputs.glob('*.md'))]
    rng = random.Random(203)
    chunks = ['# 重复标题', '**太**长\n中文  \nEnglish', '~~删除~~', '1. a\n1. b', '- [X] checked',
              'A|B\n:-|-:\nfoo|bar', '~~[**x**](a&b)~~', '`` x`猫 ``', '`multi\nline`', '&amp; \tword', '![👩🏽‍💻](photo.png)',
              '![](p.png)', '---', '> sentence\n>\n> [read](where)', '$a+b$ &amp; text', '## 😀 Cafe\\*', '中文\n文本',
              '    code\n    block', '```swift\nlet a = 1\n```', '[text](a%20b)', '[^a]', '[^a]: Hello', '[read][x]',
              '[x]: a.md', 'snake_case **b**', '👨‍👨‍👦‍👦 e\u0301 &lt;3', 'www.sample.com https://example.org/p', 'x\\\ny']
    for i in range(24):
        path = root / f'mixed-{i}.md'
        block = '\n\n'.join(rng.choices(chunks, k=100))
        s = (block+'\n\n') * (22 if i < 16 else 190)
        if i % 2: s = s.replace('\n', '\r\n')
        path.write_bytes((b'\xef\xbb\xbf' if i % 3 == 0 else b'') + s.encode())
        paths.append((f'mixed-{i}', path))
    for name, path in paths:
        expected = invoke(root / 'swift', 'check', path, 2)
        actual = invoke(root / variant, 'check', path, 2)
        assert len(expected) == 2 and actual == expected, (name, expected, actual)
        print(json.dumps(dict(sample=name, modes=actual)), flush=True)


def timing():
    order = ["swift" if variant == "shipping" else "old", variant]
    samples = sys.argv[3:] or ['C01', 'C03', 'C07', 'S01', 'S03', 'S04', 'S06', 'S08', 'S09', 'S11', 'S15', 'S17',
                               'code', 'nested', 'html', 'alert', 'image']
    for r in range(int(os.environ.get("LEAF_CORE_BATCHES", "10"))):
        for name in samples:
            path = (FIX if name[0].isupper() else inputs) / (name + '.md')
            for v in (order if r % 2 == 0 else reversed(order)):
                rows = invoke(root / v, 'core', path, 3)
                assert len(rows) == 3
                for i, row in enumerate(rows):
                    print(json.dumps(dict(sample=name, version=v, batch=r, index=i, **row)), flush=True)


if sys.argv[2] == 'check':
    check()
else:
    timing()
