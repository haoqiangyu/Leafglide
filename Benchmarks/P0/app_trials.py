"""Run inside the isolated signed benchmark bundles only. No real user files."""
import ctypes as c
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from foreground import require_foreground
from window import sample_group

root = Path(sys.argv[1])
require_foreground()


def run(v, mode, sample, rounds, tag, **values):
    if v == 'D' and sys.argv[2] != 'live-search' and os.environ.get('LEAF_SHIPPING') == '1':
        v = 'G' if os.environ.get('LEAF_GATE_TRIAL') == '1' else 'R'
    app = root / f'app-{v}/LeafglideBench.app/Contents/MacOS/Leafglide'
    lock = b'"CGSSessionScreenIsLocked"=Yes' in subprocess.check_output(['ioreg', '-n', 'Root', '-d1'])
    env = dict(os.environ, LEAF_FIXTURES=sample, LEAF_ROUNDS=str(rounds), **values)
    stats = {}
    if sys.argv[2] in ('refresh-control', 'append-control'):
        with tempfile.TemporaryFile() as output:
            with subprocess.Popen([app], env=env, stdout=output, stderr=subprocess.STDOUT) as child:
                stats = sample_group(child, usage, 110)
            assert stats['childPolls'] > 0
            output.seek(0)
            proc = subprocess.CompletedProcess(child.args, child.returncode, output.read().decode(), '')
    else:
        proc = subprocess.run([app], env=env, capture_output=True, text=True, timeout=110)
    if proc.returncode:
        raise RuntimeError((v, mode, sample, values, proc.returncode, proc.stdout[-260:], proc.stderr[-260:]))
    data, = [json.loads(line[len(tag)+1:]) for line in proc.stdout.splitlines() if line.startswith(tag+' ')]
    if sys.argv[2].startswith('live-'):
        assert not lock and b'"CGSSessionScreenIsLocked"=Yes' not in subprocess.check_output(['ioreg', '-n', 'Root', '-d1'])
    print(json.dumps(dict(data, version=v, mode=mode, sample=sample, locked=lock, **stats)), flush=True)
    return data


if sys.argv[2] in ('refresh-control', 'append-control'):
    dylib = root / 'group.dylib'
    subprocess.run(['xcrun', 'clang', '-O2', '-dynamiclib', 'Benchmarks/group_usage.c', '-o', dylib], check=True)
    usage = c.CDLL(str(dylib)).read_usage

if sys.argv[2] == 'search':
    fixture = 'C03'
    expected = json.loads(Path('Fixtures/search.json').read_text())[fixture]['counts']
    for mode in ['normal', 'confirm', 'confirm', 'normal']:
        data = run('D', mode, fixture, 4, 'FIND', LEAF_FIND='1', LEAF_SUBMIT=str(int(mode == 'confirm')))
        assert data['released'] and [r['count'] for r in data['rows']] == expected * 4
        assert all(r['textKit2'] and r['sameRevision'] and r['wrapped'] and r['firstVisible']
                   and r['lastVisible'] for r in data['rows'])
elif sys.argv[2] == 'refresh':
    for sample in ['C01', 'C03']:
        for delay in ['200', '80', '120']:
            data = run('D', delay, sample, 12, 'REFRESH', LEAF_REFRESH='1', LEAF_REPLACE_MS=delay)
            assert data['released'] and data['same'] == 4 and data['parses'] == data['commits'] == 13
            assert data['reads'] == 17 and all(r[1] <= 24 for r in data['rows'])
elif sys.argv[2] == 'refresh-control':
    for enabled, delay in [('0', '200'), ('0', '110'), ('1', '110'), ('1', '110'), ('0', '110'), ('0', '200')]:
        data = run('R', enabled+'-'+delay, 'C03', 30, 'REFRESH', LEAF_REFRESH='1',
                   LEAF_REPLACE_MS=delay, LEAF_RUN_REFRESH=enabled, LEAF_REFRESH_JUMP='1')
        assert data['released'] and data['same'] == 4 and data['parses'] == data['commits'] == 31
        assert data['reads'] == 35 and all(r[1] <= 24 for r in data['rows'])
        assert len(data['jumps']) == len(data['rows']) == 30
elif sys.argv[2] == 'append-control':
    # 30 saves at 10 Hz cross the 2 s continuous writer deadline once.
    # Use a fresh copy and measure the trailing delivery once per process.
    for enabled in '0110' * 15:
        data = run('R', 'direct' if enabled == '1' else 'reference', 'C03', 30, 'STREAM_OK',
                   LEAF_STREAM='append', LEAF_RUN_REFRESH=enabled)
        versions = [r[0] for r in data['events']]
        assert versions == sorted(set(versions)) and versions[-1] == len(data['saves']) == 30
        assert len(versions) == data['parses'] == 2
        assert all(elapsed >= data['saves'][version-1] for version, elapsed, _ in data['events'])
elif sys.argv[2] == 'tail':
    for delay in ['200', '110', '110', '200']:
        data = run('D', delay, 'C03', 30, 'REFRESH', LEAF_REFRESH='1', LEAF_REPLACE_MS=delay)
        assert data['released'] and data['same'] == 4 and data['parses'] == data['commits'] == 31
        assert data['reads'] == 35 and all(r[1] <= 24 for r in data['rows'])
elif sys.argv[2] == 'stream':
    for case in sys.argv[3:] or ['C01-append', 'C01-rewrite', 'C03-atomic', 'C03-append', 'C03-selection']:
        sample, mode = case.split('-')
        data = run('D', mode, sample, 100, 'STREAM_OK', LEAF_STREAM=mode)
        versions = [r[0] for r in data['events']]
        assert versions == sorted(set(versions)) and versions[-1] == len(data['saves']) == 100
elif sys.argv[2] == 'ime':
    data = run('D', 'ime', 'C03', 1, 'FIND', LEAF_FIND='1', LEAF_FIND_INPUT='1', LEAF_SUBMIT='1')
    assert data['flow'] and data['released']
elif sys.argv[2] in ('live-navigation', 'live-navigation-repeat'):
    order = 'PQQP' if sys.argv[2] == 'live-navigation' else 'QPPQPQQPQPPQPQQPQPPQ'
    for v in order:
        data = run(v, 'navigation', 'C03', 15, 'NAV', LEAF_NAV='1')
        assert all(r['textKit2'] and r['visible'] and r['stable'] and r['outlined'] and r['anchor'] for r in data['rows'])
elif sys.argv[2] == 'navigation':
    for version in 'ADDA':
        data = run(version, 'navigation', 'C03', 15, 'NAV', LEAF_NAV='1')
        assert all(r['textKit2'] and r['visible'] and r['stable'] and r['outlined'] for r in data['rows'])
elif sys.argv[2] == 'nav-control':
    for v in 'ADDAADDA':
        data = run('jump', v, 'C03', 25, 'NAV', LEAF_NAV='1', PROBE_SWIFT=str(int(v=='A')))
        assert all(r['textKit2'] and r['visible'] and r['stable'] and r['outlined'] and r['anchor'] for r in data['rows'])
elif sys.argv[2] == 'dark-search':
    expected = json.loads(Path('Fixtures/search.json').read_text())['C03']['counts']
    data = run('Q', 'dark', 'C03', 1, 'FIND', LEAF_FIND='1', LEAF_SCREEN='dark', LEAF_SUBMIT='1')
    assert data['released'] and [r['count'] for r in data['rows']] == expected
    assert all(r['textKit2'] and r['sameRevision'] and r['wrapped'] and r['firstVisible']
               and r['lastVisible'] for r in data['rows'])
elif sys.argv[2] in ('search-control', 'live-search'):
    expected = json.loads(Path('Fixtures/search.json').read_text())['C03']['counts']
    for v in ('QDDQ' if sys.argv[2] == 'live-search' else 'ADDA'):
        data = run(v, v, 'C03', 13, 'FIND', LEAF_FIND='1')
        assert data['released'] and [r['count'] for r in data['rows']] == expected * 13
        assert all(r['textKit2'] and r['sameRevision'] and r['wrapped'] and r['firstVisible']
                   and r['lastVisible'] for r in data['rows'])
