"""Bounded background trials. Use a fresh probe for each cache budget."""
import json
import os
from pathlib import Path
import sys
import tempfile
from run import FIX, invoke, project_files, QUERIES

root = Path(sys.argv[1])
probe = root / 'extras'


def record(name, row):
    with (root / (name + '.jsonl')).open('a') as f:
        print(json.dumps(row, ensure_ascii=False), file=f)


def parallel():
    for dataset in ('C07', 'C03'):
        path = FIX / (dataset+'.md')
        assert invoke(root/'pipeline', 'check', path, 2) == invoke(root/'swift', 'check', path, 2)
        for i in range(10 if dataset == 'C07' else 2):
            for v in (['new', 'pipeline'] if i % 2 else ['pipeline', 'new']):
                for j, row in enumerate(invoke(root / v, 'core', path, 3)):
                    assert bool(row.get('pipeline')) == (dataset == 'C07' and v == 'pipeline')
                    record('pipe', dict(version=v, sample=dataset, batch=i, index=j, **row))


def folder():
    with tempfile.TemporaryDirectory() as td:
        f500 = Path(td) / 'F500'
        project = Path(td) / 'project'
        counter = Path(td) / 'counter'
        for d in [f500, project, counter]:
            d.mkdir()
        for i, text in enumerate(['**Leaf**glide', '1. a\n1. b', '[^a]\n\n[^a]: Hello', 'Kite', '神', 'Leaf\nZebra',
                                  '[Leaf](' + 'x'*5000 + ')Zebra', 'L&#101;af', 'a\nb']):
            (counter / f'{i}.md').write_text(text)
        for i, p in enumerate(project_files()):
            (project / f'{i}.md').write_bytes(p.read_bytes())
        raw = (FIX / 'C01.md').read_bytes()
        for i in range(500):
            (f500 / f'{i}.md').write_bytes(f'# File {i}\n\n'.encode()+raw+(b'\n\n**Leaf**Zebra' if i % 100 == 0 else b''))
        for d in [f500, project, counter]:
            qs = QUERIES+['Leafglide', 'Le', '中', '2', '1', 'Kite', '神', 'Leaf Zebra', 'a b', '文档', 'leafglide', 'Leaf']
            for row in invoke(probe, 'observe', d, *qs):
                record('observe', dict(sample=d.name, **row))
        for d in (project, f500):
            seq = (['LeafZebra', 'LeafReader', 'LeafMarkdown', 'LeafZebra', 'Leafguide', '完整阅读']
                   if d == f500 else ['LeafZebra', 'Leafglide', 'LeafZebra', 'LeafReader', 'Leafglide', '完整阅读'])
            for batch in range(3):
                expected = None
                for budget in ([0, 8, 16] if batch % 2 == 0 else [16, 8, 0]):
                    rows = invoke(probe, 'cache', d, budget, *seq)
                    signature = [(r['ordered'], r['hits'], r['skipped']) for r in rows]
                    if expected is None:
                        expected = signature
                    assert len(rows) == len(seq) and signature == expected
                    for i, r in enumerate(rows):
                        record('cache', dict(sample=d.name, budget=budget, batch=batch, index=i, **r))


if __name__ == '__main__':
    if 'parallel' in sys.argv:
        parallel()
    if 'costs' in sys.argv:
        for name in ['C01', 'C03', 'C07', 'S03', 'S04', 'S15']:
            for r in invoke(probe, 'costs', FIX/(name+'.md'), 10):
                record('costs', r)
    if 'incremental' in sys.argv:
        for r in invoke(probe, 'incremental', 'unused'):
            record('incremental', r)
    if 'folder' in sys.argv:
        folder()
