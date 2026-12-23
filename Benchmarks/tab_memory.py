"""Profile the same two or three large files, including a low memory warning."""
from foreground import foreground_options, require_foreground
import argparse
import ctypes as c
import json
import math
import time
from pathlib import Path
from statistics import median
import subprocess
import tempfile
from local_files import candidates, identity

HERE = Path(__file__).resolve().parent
APP = HERE.parent/'dist/LeafglideBench.app'


def observe(args, binary, library, *, output=subprocess.DEVNULL, require_helper=True):
    require_foreground()
    proc = c.CDLL('/usr/lib/libproc.dylib')
    usage = library.read_usage
    path = c.create_string_buffer(4096)
    stats = (c.c_double*5)()

    def matches():
        pids = subprocess.run(['pgrep', '-x', 'Leafglide'],capture_output=True,text=True)
        return {pid for pid in map(int,pids.stdout.split()) if
                proc.proc_pidpath(pid,path,len(path))>0 and Path(path.value.decode()).resolve()==binary}

    existing=matches()
    start=time.monotonic()
    pid=None
    samples=seen=0
    largest=parent=parser=cpu=0.0
    with subprocess.Popen(args,stdout=output,stderr=subprocess.DEVNULL) as task:
        while task.poll() is None:
            if time.monotonic()-start > 65:
                task.terminate()
                raise RuntimeError('Launch timeout')
            if not pid:
                ids=matches()-existing
                if not ids:
                    time.sleep(.01)
                    continue
                pid,=ids
            if usage(pid,stats) and stats[0]>0:
                parent=max(parent,stats[0])
                cpu=max(cpu,stats[2]+stats[3])
                total=stats[0]
                children = (c.c_int*64)()
                n=proc.proc_listchildpids(pid,children,c.sizeof(children))
                if n>0:
                    # Only sum directly attributed LeafglideParser children.
                    for child in children[:min(n,len(children))]:
                        if child>0 and proc.proc_pidpath(child,path,len(path))>0 and path.value.endswith(b'/LeafglideParser') and usage(child,stats):
                            total+=stats[0]
                            parser=max(parser,stats[0])
                            seen+=1
                samples+=1
                largest=max(largest,total)
            time.sleep(.002)
        assert task.returncode==0 and samples>50 and (not require_helper or seen>10)
    return dict(peak=largest,parent=parent,parser=parser,samples=samples,
                helperSamples=seen,cpu=cpu,seconds=time.monotonic()-start)


def run(app, files, library):
    assert len(files) in (2, 3)
    before = [identity(f) for f in files]
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp)/'result'
        target.touch()
        group = observe(['open','-n','-W','-a',str(app.resolve()),'--stdout',str(target), *foreground_options(),
                            '--env','LEAF_OPEN_TEST=cycle','--env',f'LEAF_OPEN_COUNT={len(files)}',
                            *map(str,files)],(app/'Contents/MacOS/Leafglide').resolve(),library)
        assert before == [identity(f) for f in files]
        lines = [s for s in target.read_text().splitlines() if s.startswith('OPEN_')]
        assert len(lines)==1 and lines[0].startswith('OPEN_RESULT '), 'No measurement'
        value=json.loads(lines[0][12:])
        assert set(value)=={'cycles','remaining','closed','initial'}
        assert len(value['cycles'])==len(files)*6
        for row in value['cycles']:
            assert all(isinstance(v,(float,int)) and math.isfinite(v) for v in row.values())
        value['unchanged']=len(files)
        value['group']=group
        return value


def summary(results):
    for trial in results:
        for r in trial['cycles']:
            print(int(r['bytes']),int(r['round']),int(r['parses']),
                  *(round(r.get(k,0),1) for k in ('action','validated','inputSent','workerReady','workerEncoded',
                      'received','model','commit','outline','layout','ready','gap','live','peak','worker')),
                  round(r['cost']/1048576,2),flush=True)


def compare_workers(files, before, after):
    """Compare encoded content in memory. Emit no paths, input or digests."""
    from ingest import FIXTURES, worker
    reports = {}
    generated = ('C06','S13','S16','S17','W01','W05','C03')
    samples = [(f'D{i+1:02d}', p) for i,p in enumerate(files[:9])]
    samples += [(tag, FIXTURES/(tag+'.md')) for tag in generated]
    tools = {'prior': before.resolve(), 'utf8': after.resolve()}
    for tag, path in samples:
        original = identity(path)
        raw = path.read_bytes()
        rows = []
        for k in range(4):
            names = list(tools)
            if k in (1,2):
                names.reverse()
            pair = {name:worker(tools[name], raw, k%2) for name in names}
            assert pair['prior'].pop('digest') == pair['utf8'].pop('digest'), tag
            rows.append(pair)
        assert identity(path) == original
        reports[tag] = dict(same=len(rows), size=len(raw), rows=rows)
    return reports


def check():
    from continuity import verify
    from open_files import check_walk

    def data(name):
        return json.loads((HERE/f'tabs-{name}.json').read_text())

    for phase in ('before', 'after', 'repeat'):
        trials = data(phase)
        repetitions = 1 if phase=='repeat' else 3
        assert len(trials)==2*repetitions
        for n in (2, 3):
            group = [t for t in trials if t['unchanged']==n]
            assert len(group)==repetitions
            for t in group:
                assert not t['remaining'] and t['closed']>0
                g=t['group']
                assert g['peak']>=max(g['parent'], g['parser'])>0 and g['samples']>g['helperSamples']>10
                assert g['cpu']>0 and g['seconds']>0
                assert len(t['cycles'])==6*n
                files=[6621387,6601603,4593948][:n]
                for i,r in enumerate(t['cycles']):
                    assert (r['round'],r['index'])==divmod(i,n)
                    assert r['bytes'] in files and r['bytes']==t['cycles'][i%n]['bytes']
                    assert r['cache']<=3 and r['cost']<=48<<20
                    assert 0<r['reading']<r['validated']<r['model']<=r['commit']<=r['outline']<=r['layout']<=r['ready']
                    assert 0<r['action']<=r['ready'] and 0<r['live']<=r['peak']
                    hit = phase!='before' and (r['round'] in (1,2,3) or
                          (r['round'] in (0,5) and r['index']==n-1))
                    assert r['parses']==int(not hit) and ('restored' in r)==hit
                    if hit:
                        assert r['validated']<r['restored']<=r['model']
                        assert not r['worker'] and 'received' not in r and 0<r['cost']<=n*(11<<20)
                    else:
                        assert r['worker']>0
                        assert r['validated']<=r['inputSent']<=r['workerReady']<=r['workerEncoded']<=r['received']<=r['model']
                    if r['round']==4 or phase=='before':
                        assert not r['cost'] and not r['cache']
                assert set(v['bytes'] for v in t['cycles'])==set(files)
            events=[r for t in group for r in t['cycles']]
            warm=[r for r in events if r['round'] in (1,2,3)]
            print(phase,n,'samples',len(events),'parses',sum(r['parses'] for r in events),
                  'main/group peaks,CPU,closed',*[round(median(t['group'][k] for t in group),2)
                  for k in ('parent','peak','cpu')],round(median(t['closed'] for t in group),2),
                  'max cache MiB',round(max(r['cost'] for r in events)/1048576,2))
            for size in sorted(files, reverse=True):
                rows=[r for r in warm if r['bytes']==size]
                assert len(rows)==3*repetitions
                print(size, 'ready, gap, read, transform, presentation ms',
                      round(median(r['ready'] for r in rows),2),
                      round(median(r['gap'] for r in rows),2),
                      *[round(median(r[b]-r[a] for r in rows),2) for a,b in
                        [('reading','validated'),('validated','model'),('commit','ready')]])
    tables=data('tables')
    assert set(tables)=={f'D0{i}' for i in range(1,10)}|{'C06','S13','S16','S17','W01','W05','C03'}
    repeated=data('tables-repeat')
    assert repeated.keys()==tables.keys()
    for tag, case in tables.items():
        other=repeated[tag]
        assert other['size']==case['size'] and other['same']==len(other['rows'])==4
        assert [r['utf8']['size'] for r in case['rows']]==[r['utf8']['size'] for r in other['rows']]
    for case in [*tables.values(),*repeated.values()]:
        assert case['same']==len(case['rows'])==4
        for pair in case['rows']:
            assert pair['prior']['size']==pair['utf8']['size']>0
            assert all(row['ms']>0 and row['peak']>0 and 'digest' not in row for row in pair.values())
    walk=data('downloads')
    check_walk('prior to adaptive admission',walk,9)
    assert sorted(walk['fileBytes'])==sorted(walk['bytes'])==sorted(tables[f'D0{i}']['size'] for i in range(1,10))
    scans=data('adaptive')
    assert len(scans)==3
    for r in scans:
        check_walk('adaptive',r,9)
        assert sorted(r['fileBytes'])==sorted(r['bytes'])==sorted(walk['bytes'])
        assert r['maxCached']<=2 and r['visitPeak'] < walk['visitPeak']
        assert [r['fileBytes'][i] for i in r['pairVisited']]==[6621387,6601603]*3
        assert r['pairParses']==[1,1,0,0,0,0]
        assert len(r['pairCost'])==len(r['pairMs'])==6
        assert all(0<c<=48<<20 for c in r['pairCost']) and all(t>0 for t in r['pairMs'])
        assert r['pairPeak']>=r['visitPeak'] and max(r['pairMs'][2:])<min(r['pairMs'][:2])
    verify(data('continuity'))
    verify(data('pressure'),pressure='next')


if __name__=='__main__':
    if not __debug__:
        raise RuntimeError('Run with assertions enabled')
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--check',action='store_true')
    cli.add_argument('--downloads', type=Path)
    cli.add_argument('--app',type=Path,default=APP)
    cli.add_argument('--output',type=Path)
    cli.add_argument('--rounds',type=int,default=1)
    cli.add_argument('--compare-workers', type=Path, nargs=2, metavar=('BEFORE','AFTER'),
                     help='Use two standalone benchmark helper executables, instead of the UI')
    args=cli.parse_args()
    if args.check:
        check()
        raise SystemExit(0)
    if not args.downloads or not args.output or args.rounds<1:
        cli.error('Pass --downloads and --output to measure, or --check to verify')
    files=candidates(args.downloads)
    if args.compare_workers:
        result = compare_workers(files, *args.compare_workers)
        args.output.write_text(json.dumps(result,separators=(',',':'))+'\n')
        raise SystemExit(0)
    if len(files)<3 or files[2].stat().st_size < 3<<20:
        cli.error('Requires three distinct documents of at least 3 MiB')
    out=[]
    with tempfile.TemporaryDirectory() as tmp:
        lib=Path(tmp)/'measure.dylib'
        subprocess.run(['xcrun','clang','-O2','-dynamiclib',HERE/'group_usage.c','-o',lib],check=True)
        library=c.CDLL(str(lib))
    for _ in range(args.rounds):
        for n in (2,3):
            value=run(args.app,files[:n],library)
            out.append(value)
            summary([value])
            args.output.write_text(json.dumps(out,separators=(',',':'))+'\n')
