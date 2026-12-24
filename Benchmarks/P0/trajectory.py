"""Timer replay and actual display link are separate measurements. Use only on an attended desktop."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(1, str(Path(__file__).resolve().parents[1]))
from foreground import require_foreground
from local_files import candidates, identity
from run import invoke


def locked():
    return b'"CGSSessionScreenIsLocked"=Yes' in subprocess.check_output(['ioreg', '-n', 'Root', '-d1'])


def trial(sample, file, wait, display):
    require_foreground()
    app = args.root.resolve() / ('app-' + variant) / 'LeafglideBench.app'
    env = dict(LEAF_ALLOW_FOREGROUND='1', LEAF_LOCAL='1', LEAF_PROFILE='1', LEAF_SCROLL_WAIT=str(wait))
    if display:
        env['LEAF_LOCAL_HZ'] = '120'
    else:
        env['LEAF_SCROLL_REPLAY'] = '120'
    before = locked()
    if file:
        original = identity(file)
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory) / 'output'
            out.touch()
            flags = [value for k, v in env.items() for value in ('--env', f'{k}={v}')]
            proc = subprocess.run(['open', '-n', '-W', '-a', app, '--stdout', out, *flags, file],
                                  capture_output=True, timeout=42)
            assert original == identity(file)
            log = out.read_text()
    else:
        proc = subprocess.run([app/'Contents/MacOS/Leafglide'], capture_output=True, text=True,
                              env=dict(os.environ, LEAF_STRESS=sample, **env), timeout=42)
        log = proc.stdout
    paused = 'DISPLAY paused' in log
    record = dict(version=variant, sample=sample, wait=wait, display=display, locked=before or locked(), paused=paused)
    if not paused:
        tag = 'TRACE ' if display else 'LOCAL '
        row, = [json.loads(line[len(tag):]) for line in log.splitlines() if line.startswith(tag)]
        assert proc.returncode == 0
        if display:
            assert row['textKit2'] and len(row['samples']) > 100
        else:
            assert row['ok'] == 1 and len(row['frames']) == 960
        record.update(row)
    print(json.dumps(record), flush=True)
    return not paused and not (display and record['locked'])


parser = argparse.ArgumentParser()
parser.add_argument('root', type=Path)
parser.add_argument('mode', choices=['check', 'display', 'replay'])
parser.add_argument('--directory', type=Path, help='optional read-only real corpus sorted by size')
parser.add_argument('--fixtures', nargs='*', default=['C03', 'C06', 'S05', 'S02'])
parser.add_argument('--repeat', type=int, default=1)
parser.add_argument('--variant', choices=['P', 'Q', 'R', 'D', 'L', 'F', 'T'], help='signed app label for display or replay')
args = parser.parse_args()
shipping = os.environ.get('LEAF_SHIPPING') == '1'
variant = args.variant or ('R' if shipping else 'D')
if args.variant and args.mode == 'check':
    parser.error('--variant only selects a signed application')
docs = [(name, None) for name in args.fixtures]
if args.directory:
    for i, file in enumerate(candidates(args.directory), 1):
        if args.mode == 'check':
            original = identity(file)
            expected = invoke(args.root/'swift', 'check', file, 2)
            assert expected == invoke(args.root/('shipping' if shipping else 'new'), 'check', file, 2)
            assert original == identity(file)
            print(json.dumps(dict(sample=f'D{i:02}', modes=len(expected), equal=True)), flush=True)
        elif i in [1, 2, 7]:
            docs.append((f'D{i:02}', file))
if args.mode != 'check':
    for r in range(args.repeat):
        for i, (name, file) in enumerate(docs):
            for wait in ([0, 220] if (r+i)%2 == 0 else [220, 0]):
                if not trial(name, file, wait, args.mode == 'display'):
                    sys.exit(4)
