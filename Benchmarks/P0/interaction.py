"""Check the synthetic window, rotor and pending-save drag results without desktop input."""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

benchmarks = Path(__file__).resolve().parents[1]
sys.path.insert(1, str(benchmarks))
from foreground import require_foreground

external = 'C03 S16 S02 S03'.split()
documents = 'C03 C04 C06 S01 S02 S03 S06 S07 S08 S11 S13 S16 S20 S23'.split()


def invoke(binary, mode, **flags):
    require_foreground()
    proc = subprocess.run([binary], env=dict(os.environ, LEAF_INTERLEAVE=mode, **flags),
                          capture_output=True, text=True, timeout=90, check=True)
    prefix = 'AX ' if mode == 'accessibility' else 'DRAG '
    row, = [json.loads(line[len(prefix):]) for line in proc.stdout.splitlines() if line.startswith(prefix)]
    return row


def window(app):
    require_foreground()
    results = {}
    with tempfile.TemporaryDirectory() as directory:
        cwd = Path(directory)
        (cwd/'dist').mkdir()
        (cwd/'dist/LeafglideBench.app').symlink_to(app, target_is_directory=True)
        client = cwd/'client'
        subprocess.run(['swiftc', benchmarks/'AXWindow.swift', '-o', client], check=True)
        for name in external:
            proc = subprocess.run([client, name], cwd=cwd, capture_output=True, text=True, timeout=24, check=True)
            lines = proc.stdout.splitlines()
            child, = [json.loads(s[14:]) for s in lines if s.startswith('CLIENT_RESULT ')]
            tree = [json.loads(s[12:]) for s in lines if s.startswith('TREE_RESULT ')]
            results[name] = dict(client=child, window=tree)
    return results


def verify(ax, rotors, drag, reference, variant):
    assert set(ax) == set(external) and set(rotors) == set(documents)
    for r in ax.values():
        assert r['client']['verified'] and r['client']['reached']
        a, b, c, d = r['window']
        for s in [a, b, c, d]:
            assert s['path'][0] == 'ReaderWindow' and s['path'][-1] == 'AccessibleDocument'
            assert s['found'] and s['focused'] and s['selected'] and s['lineCorrect']
            assert s['after'] and s['returned'] and s['visibleFrame'] and not s['denied']
        assert all(s['marker'] and not s['before'] for s in [a, b, c])
        assert [s['source'] for s in [a, b, c, d]] == [False, True, False, False]
        if variant == 'T':
            assert r['client']['pageRotors'] == a['rotors'], r['client']
        assert a['rotors'] == c['rotors'] > 0 and b['rotors'] == 0
        assert a['characters'] == c['characters'] and a['lines'] == c['lines']
        assert not d['marker'] and d['characters'] == 28 and d['lines'] == 2
    for name, r in rotors.items():
        assert r['released'] and min(r['length'], r['lines'], r['views']) > 0
        assert r['rotors'] or name.startswith('C')
        for count, duration, miss, last in r['rotors']:
            assert 0 < count <= 1000 and min(duration, miss) >= 0 and 0 <= last <= r['length']
        if reference is not None:
            prior = reference[name]
            assert all(prior[k] == r[k] for k in ('lines','length'))
            assert [v[::3] for v in prior['rotors']] == [v[::3] for v in r['rotors']]
    assert len(drag) >= 2
    work = []
    for run in drag:
        assert run['latest'] and run['reads'] >= 2 and run['stagedSteps'] > 0
        times = run['saved']
        assert run['writes'] == len(times) == 101 and times == sorted(times)
        f, b = run['rows']
        assert f['from'] == b['to'] < b['from'] == f['to']
        assert f['bytes'] == b['bytes'] > f['utf16'] == b['utf16'] == f['to'] - f['from']
        for visit in [f, b]:
            assert any(visit['interval'][0] <= t <= visit['interval'][1] for t in times)
            assert visit['screens'] > 20 and len(visit['steps']) > 200
            assert math.isclose(visit['steps'][-1][2],visit['screens'])
            work.extend(s[0] for s in visit['steps'])
    assert all(math.isfinite(t) and t >= 0 for t in work)
    print('external', len(ax), 'rotors', len(rotors), 'reference', reference is not None,
          'drag steps', len(work), 'P95', sorted(work)[math.ceil(.95*len(work)) - 1], 'max', max(work))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('root', type=Path)
    parser.add_argument('--variant', choices=['Q', 'T'], default='Q')
    parser.add_argument('--check', action='store_true', help='only verify existing records')
    parser.add_argument('--reference', type=Path, help='earlier AX rotor results')
    args = parser.parse_args()
    root = args.root.resolve()
    app = root/f'app-{args.variant}/LeafglideBench.app'
    binary = app/'Contents/MacOS/Leafglide'
    prefix = 'live-' if args.variant == 'Q' else 'rotor-'
    paths = [root/(prefix+kind+'.json') for kind in ('ax','rotors','drag')]
    if not args.check:
        data = [window(app), {k: invoke(binary, 'accessibility', LEAF_AX_CASE=k) for k in documents},
                [invoke(binary, 'drag', LEAF_DRAG_PENDING='1') for _ in range(2)]]
        for path, rows in zip(paths, data):
            path.write_text(json.dumps(rows)+'\n')
    verify(*(json.loads(p.read_text()) for p in paths),
           json.loads(args.reference.read_text()) if args.reference else None, args.variant)
