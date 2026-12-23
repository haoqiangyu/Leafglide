"""Counterbalanced, single-process-at-a-time P0 trials. Requires build.py A B C D."""
import argparse
from pathlib import Path
import hashlib
import json
import os
import subprocess
import tempfile

FIX = Path('Fixtures/generated')
TAGS = [f'C{i:02d}' for i in [*range(1, 12), 14]]
TAGS += [f'{prefix}{i:02d}' for prefix, n in [('S', 23), ('Q', 4), ('W', 5)] for i in range(1, n + 1)]
HOT = ['C01', 'C03', 'C07', 'S03', 'S04', 'S15']
QUERIES = ['LeafZebra', 'LeafReader', 'LeafMarkdown', 'Leafguide', '文档查找', '完整阅读', 'Leaflocal', 'searching']


def invoke(binary, action, *args):
    env = os.environ.copy()
    if action == 'check':
        env['SWIFT_DETERMINISTIC_HASHING'] = '1'
    proc = subprocess.run([binary, action, *map(str, args)], env=env, capture_output=True, timeout=90)
    if proc.returncode:
        raise RuntimeError((action, args, proc.returncode, proc.stderr[:1000]))
    rows = [json.loads(line) for line in proc.stdout.splitlines()]
    assert rows
    return rows


def project_files():
    return sorted([*Path('docs').glob('README*.md'), *Path('Resources').rglob('*.md'), Path('README.md')])


def check(root, project=False):
    inputs = [(f'project-{i}', path) for i, path in enumerate(project_files())] if project else [
        (name, FIX / (name + '.md')) for name in TAGS]
    for name, path in inputs:
        reference = invoke(root / 'A', 'check', path, 2)
        for variant in 'BCD':
            candidate = invoke(root / variant, 'check', path, 2)
            assert len(reference) == 2 and candidate == reference, (name, variant, candidate, reference)
        yield dict(sample=name, source=hashlib.sha256(path.read_bytes()).hexdigest(), modes=reference)


def timing(root, action, rounds, samples):
    for r in range(rounds):
        for name in samples:
            order = {'core': 'ABCD', 'open': 'ACD', 'isolate': 'NARC'}[action]
            for variant in (order if r % 2 == 0 else order[::-1]):
                count = 1 if action == 'open' else 3
                trials = invoke(root / variant, 'open' if action == 'open' else 'core', FIX / (name + '.md'), count)
                assert len(trials) == count
                for trial, row in enumerate(trials):
                    if name == 'C07' and action == 'core':
                        assert bool(row.get('direct')) == (variant in 'BD')
                    yield dict(sample=name, version=variant, round=r, trial=trial, **row)


def fallback(root, rounds):
    # Only the final paragraph has an unsupported code span.
    with tempfile.TemporaryDirectory() as td:
        path = Path(td) / 'late.md'
        path.write_bytes((FIX / 'C07.md').read_bytes() + b'\n\nend `code`')
        reference = invoke(root / 'A', 'check', path, 2)
        for v in 'CD':
            assert invoke(root / v, 'check', path, 2) == reference
        for r in range(rounds):
            for v in ('CD' if r % 2 == 0 else 'DC'):
                for i, row in enumerate(invoke(root / v, 'core', path, 3)):
                    assert not row.get('direct')
                    yield dict(version=v, sample='late', round=r, trial=i, **row)


def folder(root, rounds, stress=False):
    with tempfile.TemporaryDirectory() as td:
        f500, project = Path(td) / 'F500', Path(td) / 'project'
        f500.mkdir()
        project.mkdir()
        raw = (FIX / 'C01.md').read_bytes()
        for i in range(500):
            body = f'# File {i}\n\n'.encode() + raw + (b'\n\n**Leaf**Zebra' if i % 100 == 0 else b'')
            (f500 / f'{i}.md').write_bytes(body)
        if stress:
            for v, lanes in [('A', 1), ('C', 1), ('C', 2), ('C', 4)]:
                rows = invoke(root / v, 'stress', f500, lanes, FIX / 'C01.md')
                assert len(rows) == 100
                for row in rows:
                    yield dict(version=v, lanes=lanes, **row)
            return
        files = project_files()
        for i, path in enumerate(files):
            (project / f'{i}.md').write_bytes(path.read_bytes())
        for dataset, query, n in [(f500, q, rounds if q == QUERIES[0] else 1) for q in QUERIES] + [
                (project, 'Leafglide', max(30, rounds)), (project, 'LeafZebra', max(30, rounds)),
                (f500, 'measurements', 2)]:
            reference = None
            for r in range(n):
                order = [('A', 1), ('C', 1), ('C', 2), ('C', 4)]
                for v, lanes in (order if r % 2 == 0 else order[::-1]):
                    row, = invoke(root / v, 'folder', dataset, lanes, query)
                    output = [row[k] for k in ('hits', 'ordered', 'skipped', 'truncated')]
                    if reference is None:
                        reference = output
                    assert reference == output, (dataset.name, query, v, lanes, reference, output)
                    if dataset == f500 and query == 'LeafZebra':
                        assert row['hits'] == 5
                    yield dict(sample=dataset.name, query=query, files=len(list(dataset.iterdir())),
                               version=v, lanes=lanes, round=r, **row)


if __name__ == '__main__':
    cli = argparse.ArgumentParser()
    cli.add_argument('root', type=Path)
    cli.add_argument('action', choices=['check', 'project', 'core', 'open', 'folder', 'stress', 'fallback', 'isolate'])
    cli.add_argument('--rounds', type=int, default=10)
    cli.add_argument('--samples', nargs='+', default=HOT)
    args = cli.parse_args()
    if args.action in ('check', 'project'):
        rows = check(args.root, args.action == 'project')
    elif args.action == 'fallback':
        rows = fallback(args.root, args.rounds)
    elif args.action in ('folder', 'stress'):
        rows = folder(args.root, args.rounds, args.action == 'stress')
    else:
        rows = timing(args.root, args.action, args.rounds, args.samples)
    for row in rows:
        print(json.dumps(row, ensure_ascii=False), flush=True)
