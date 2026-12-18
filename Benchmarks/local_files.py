"""Read local documents in a background parser by default. Window tests require two opt-ins.
Only numeric measurements leave the benchmark. Never open a URL from Markdown.
Example: python3 -B Benchmarks/local_files.py --directory ~/Downloads --limit 9
"""
from foreground import foreground_options
from pathlib import Path
import argparse, hashlib, json, subprocess, tempfile

here = Path(__file__).resolve().parent
app = here.parent / 'dist/LeafglideBench.app'
def identity(path):
    return path.stat().st_mtime_ns, hashlib.sha256(path.read_bytes()).digest()

def run(path, hold, repeat, profile=False, hz=0, *, application=app, replay=0):
    options = foreground_options()
    before = identity(path)
    with tempfile.TemporaryDirectory() as tmp:
        result = Path(tmp) / 'out'
        result.touch()
        proc = subprocess.run(['open', '-n', '-W', '-a', str(application), '--stdout', str(result), *options,
                              '--env', 'LEAF_LOCAL=1', '--env', 'LEAF_SCROLL_REPLAY='+str(replay),
                              '--env', 'LEAF_LOCAL_HZ='+str(hz), '--env', 'LEAF_PROFILE='+str(int(profile)), '--env', 'LEAF_REPEAT='+str(repeat), '--env', 'LEAF_HOLD='+str(int(hold)), str(path)],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,timeout=125 if hold else 38+8*repeat)
        if hz:
            import scroll
            if proc.returncode or before != identity(path):
                raise RuntimeError('Display measurement failed or the file changed')
            trace = result.read_text()
            if not any(line.startswith('TRACE ') for line in trace.splitlines()):
                raise RuntimeError("No active display trace" + (" (display paused)" if "DISPLAY paused" in trace else ""))
            row = scroll.parse(trace, verbose=False)
            row['unchanged'] = True
            yield row
            return
        lines = [line[6:] for line in result.read_text().splitlines() if line.startswith('LOCAL ')]
        if proc.returncode or len(lines) != repeat:
            raise RuntimeError('Benchmark did not return a measurement')
        if before != identity(path): raise RuntimeError('Source changed during observation')
        for n,line in enumerate(lines):
            row = json.loads(line)
            row['unchanged'] = True
            row['iteration'] = n+1
            if row['ok'] != 1: raise RuntimeError('Measurement timed out')
            yield row

def candidates(directory):
    return sorted((f for f in directory.resolve().iterdir() if not f.is_symlink() and f.is_file()
                    and f.suffix.lower() in ['.markdown','.md','.mkd','.mdown'] and 1<<20 <= f.stat().st_size <= 32<<20),
                    key=lambda f: -f.stat().st_size)

def background(files, repeat):
    """Read sequentially with a CLI worker. Never fall back to an app launch."""
    import os
    import shutil
    from token_scan import probe
    if not files:
        return
    os.nice(15)
    env = os.environ.copy()
    env.pop("LEAF_ALLOW_FOREGROUND", None)
    env["LEAF_PROBE_QUEUE"] = "forced"
    env.pop("LEAF_PROBE_CYCLES", None)
    with tempfile.TemporaryDirectory() as tmp:
        driver = Path(tmp) / "reader"
        worker = Path(tmp) / "reader-worker"
        subprocess.run(["bash", here / "build_token_probe.sh", driver], env=env, check=True)
        shutil.copy(driver, worker)
        env["LEAF_CORE_WORKER"] = str(worker)
        for sample, path in files:
            before = identity(path)
            expected = None
            for n in range(repeat):
                row, digests = probe(driver, path, 20, env=env)
                if not digests or identity(path) != before:
                    raise SystemExit(f"{sample} timed out or changed during processing")
                if expected is not None and expected != digests:
                    raise SystemExit(f"{sample} model or copy changed between runs")
                expected = digests
                yield dict(sample=sample, trial=n+1, mode="background",
                           sizeBytes=row["bytes"], blocks=row["blocks"], parseMs=row["ns"]/1e6,
                           receiverMiB=row["parsePeak"]/2**20, workerMiB=row["workerMiB"],
                           copyMiB=row["copyPeak"]/2**20, unchanged=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--directory', type=Path, required=True)
    parser.add_argument('--window', action='store_true', help='Attended UI test, can take keyboard focus')
    parser.add_argument('--limit', type=int, default=9)
    parser.add_argument('--profile', action='store_true', help='Record per-step scroll work and view counts')
    parser.add_argument('--hold', action='store_true')
    parser.add_argument('--repeat', type=int, default=1)
    parser.add_argument('--hz', type=int, choices=[60, 120], help='Use the 8 second display-link trajectory')
    parser.add_argument('--samples', nargs='+', type=int, help='Choose documents by size rank, starting with 1')
    args = parser.parse_args()
    if args.hz and (args.profile or args.hold or args.repeat != 1):
        parser.error('The display-link trajectory runs separately')
    if not 1 <= args.repeat <= 20 or args.hold and args.repeat > 1:
        parser.error('Choose 1–20 repeats or one extended measurement')
    if args.limit < 1:
        parser.error('Choose a positive limit')
    if args.window:
        foreground_options()
    elif args.profile or args.hold or args.hz:
        parser.error('Display, scrolling and idle tests require --window and an available desktop')
    files = [(f'D{i:02d}', path) for i, path in enumerate(candidates(args.directory)[:args.limit], 1)
             if not args.samples or i in args.samples]
    if not args.window:
        for row in background(files, args.repeat):
            print(json.dumps(row, sort_keys=True), flush=True)
        return
    for sample, path in files:
        for row in run(path, args.hold, args.repeat, args.profile, args.hz):
            row['sample'] = sample
            print(json.dumps(row,sort_keys=True),flush=True)


if __name__ == '__main__':
    main()
