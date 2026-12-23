"""Attended packaged AppKit trials. Requires the repository foreground opt-in."""
import argparse
import ctypes as c
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from foreground import require_foreground


def sample_group(app, read_usage, timeout):
    start = time.monotonic()
    proc = c.CDLL('/usr/lib/libproc.dylib')
    stats = (c.c_double * 5)()
    children = (c.c_int * 32)()
    path = c.create_string_buffer(4096)
    peak = cpu = count = child_samples = 0
    while app.poll() is None:
        if time.monotonic() - start > timeout:
            app.kill()
            raise TimeoutError(app.args)
        if read_usage(app.pid, stats):
            total = stats[0]
            cpu = max(cpu, stats[2] + stats[3])
            n = proc.proc_listchildpids(app.pid, children, c.sizeof(children))
            for child in children[:max(0, n)]:
                if (child > 0 and proc.proc_pidpath(child, path, len(path)) > 0
                        and path.value.endswith(b'/LeafglideParser') and read_usage(child, stats)):
                    total += stats[0]
                    child_samples += 1
            count += 1
            peak = max(peak, total)
        time.sleep(.002)
    return dict(groupMiB=peak, cpuSeconds=cpu, polls=count, childPolls=child_samples)


def measure(root, variant, rounds, samples, read_usage):
    binary = root / f'app-{variant}/LeafglideBench.app/Contents/MacOS/Leafglide'
    require_foreground()
    with tempfile.TemporaryFile() as output:
        env = dict(os.environ, LEAF_FIXTURES=','.join(samples), LEAF_ROUNDS=str(rounds),
                   LEAF_START=str(time.time() - 978307200))
        with subprocess.Popen([binary], env=env, stdout=output) as app:
            stats = sample_group(app, read_usage, 20 + len(samples) * rounds * 4)
        output.seek(0)
        rows = [json.loads(line[6:]) for line in output if line.startswith(b'BENCH ')]
        assert app.returncode == 0 and stats['polls'] > 0, (app.returncode, len(rows))
        assert [r['fixture'] for r in rows] == samples * rounds
        for r in rows:
            assert r['textKit2'] and 'window' in r['stages'] and 'model' in r['stages'], r
            if r['fixture'] != 'C01':
                assert r['parserPeakMiB'] > 0 and 'workerEncoded' in r['stages'], r
        return dict(version=variant, rows=rows, **stats)


if __name__ == '__main__':
    cli = argparse.ArgumentParser()
    cli.add_argument('root', type=Path)
    cli.add_argument('--order', default='ACDDCA' * 3)
    cli.add_argument('--rounds', type=int, default=5)
    cli.add_argument('--samples', nargs='+', default=['C01', 'C07', 'C03', 'S03', 'S04', 'S15'])
    args = cli.parse_args()
    require_foreground()
    dylib = args.root / 'group.dylib'
    subprocess.run(['xcrun', 'clang', '-O2', '-dynamiclib', 'Benchmarks/group_usage.c', '-o', dylib], check=True)
    usage = c.CDLL(str(dylib)).read_usage
    for index, v in enumerate(args.order):
        print(json.dumps(dict(batch=index, **measure(args.root, v, args.rounds, args.samples, usage))), flush=True)
