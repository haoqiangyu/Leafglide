"""Summarize all trials, keeping process starts, failures and alternate paths distinct."""
import json
from collections import defaultdict
from math import ceil
from pathlib import Path
from statistics import median
import sys

root = Path(sys.argv[1])


def dist(values):
    a = sorted(values)
    if not a:
        return '—'
    return ' / '.join(f'{x:.2f}' for x in [median(a), a[ceil(.95 * len(a))-1], a[-1]])


def table(source, rows, keys, metrics, peaks=()):
    print(f'\n### {source}\n')
    groups = defaultdict(list)
    for row in rows:
        groups[tuple(str(row[k]) for k in keys)].append(row)
    header = [*keys, 'n', *metrics, *peaks]
    print('| ' + ' | '.join(header) + ' |')
    print('|' + ' --- |'*len(header))
    for fields, rs in groups.items():
        values = [dist(r[k] for r in rs if k in r) for k in metrics]
        high = [f'{max(r[k] for r in rs):.2f}' for k in peaks]
        print('| ' + ' | '.join([*fields, str(len(rs)), *values, *high]) + ' |')


def summarize(name):
    data = [json.loads(line) for line in (root/(name+'.jsonl')).read_text().splitlines()]
    if name.startswith('window'):
        table(name, data, ['version'], ['cpuSeconds'], ['groupMiB'])
        rows = []
        for batch in data:
            for r in batch['rows']:
                times = r['stages']
                stages = {}
                for label, start, stop in [('input', 'validated', 'inputSent'), ('receive', 'workerEncoded', 'received'),
                                           ('beforeParse', 'inputSent', 'workerReady'), ('decodeAndExit', 'received', 'model')]:
                    if start in times and stop in times:
                        stages[label] = times[stop] - times[start]
                if name.startswith(('window-refresh', 'window-quotes', 'window-bright')):
                    stages.update(parseToModel=times['model'] - times['validated'],
                                  afterLayout=times['window'] - times['layout'],
                                  throughJump=r['coreWindowMs'] + r['searchMs'] + r['jumpMs'])
                if name.startswith('window-quotes') and 'workerEncoded' in times:
                    stages['treeToPacket'] = times['workerEncoded'] - times['workerReady']
                rows.append(dict(version=batch['version'], start=int(r['iteration']==0), **r, **stages))
        table(name+' 窗口', rows, ['fixture', 'version', 'start'], ['coreWindowMs', 'jumpMs', 'input', 'receive',
                                                    'beforeParse', 'decodeAndExit'], ['parserPeakMiB'])
        if name.startswith(('window-refresh', 'window-quotes', 'window-bright')):
            table(name+' 窗口分段', rows, ['fixture', 'version', 'start'],
                  ['parseToModel', 'afterLayout', 'throughJump'] + (['treeToPacket'] if name.startswith('window-quotes') else []))
    elif name in ('navigation','nav-control','bright-navigation','bright-navigation-repeat'):
        rows = [dict(version=b['mode' if name=='nav-control' else 'version'], **r) for b in data for r in b['rows']]
        table(name, rows, ['version','op'], ['ms','readyMs'])
    elif name in ('jump','jump-mixed'):
        table(name, data, ['version','wait'], ['coreWindowMs','jumpMs','work','draw','build','detach','tiles','runs','endToEnd'])
    elif name == 'reopen':
        rows = [dict(version=b['version'], **r) for b in data for r in b['cycles']]
        table(name, rows, ['version', 'parses'], ['ready', 'gap'], ['live'])
    elif name == 'append-control':
        rows = [dict(b, finalMs=1000*(b['events'][-1][1] - b['saves'][-1]),
                     firstMs=1000*(b['events'][0][1] - b['saves'][b['events'][0][0]-1])) for b in data]
        table(name, rows, ['mode'], ['finalMs', 'firstMs', 'cpuSeconds'], ['parses', 'groupMiB'])
    elif name.startswith('refresh'):
        rows = [dict(sample=b['sample'], delay=b['mode'], write=('replace','inplace')[i%2], ms=r[0], drift=r[1])
                for b in data for i, r in enumerate(b['rows'])]
        table(name, rows, ['sample', 'delay', 'write'], ['ms'], ['drift'])
        if data[0].get('jumps'):
            jumps = [dict(mode=b['mode'], move=r[0], draw=r[1]-r[0], jump=r[1])
                     for b in data for r in b['jumps']]
            table(name+' 刷新后立即跳转', jumps, ['mode'], ['move','draw','jump'])
            table(name+' 进程组', data, ['mode'], ['cpuSeconds'], ['groupMiB'])
    elif name in ('search', 'search-control', 'search-gate', 'search-bright'):
        table(name, [dict(mode=b['mode'], **r) for b in data for r in b['rows']], ['mode'], ['firstMs', 'countMs', 'previousMs'], ['peakMiB'])
    elif name == 'folder':
        table(name, data, ['sample', 'query', 'version', 'lanes'], ['total', 'first', 'cpuMs'], ['peakMiB'])
    elif name == 'stress':
        table(name, data, ['version', 'lanes'], ['opening','cancel'], ['peakMiB'])
    elif name == 'costs':
        table(name, data, ['sample'], ['source','reindex','model','anchorIndex','capture','restore','encode','decode',
                                        'pack','unpack','unchanged','peer'])
    elif name == 'cache':
        rows = [dict(first=int(r['index']==0), **r) for r in data]
        table(name, rows, ['sample','budget','first'], ['total','reused'], ['peakMiB','cost'])
    elif name == 'replay':
        rows = []
        for b in data:
            times = sorted(r[0] for r in b['frames'])
            for r in b['frames']:
                rows.append(dict(sample=b['sample'], wait=b['wait'], total=r[0], move=r[1], draw=r[2], flush=r[3],
                                 tiles=r[4], detached=r[5], p99=times[ceil(.99*len(times))-1],
                                 over=sum(t>1000/120 for t in times)))
        table(name, rows, ['sample','wait'], ['total','move','draw','flush','tiles','detached'], ['p99','over'])
    else:
        table(name, data, ['sample','version'], ['total'], ['peakMiB'] if 'peakMiB' in data[0] else [])


print('# v3 原始计时分布\n\n三联数依次为 P50、P95、最大值，时间单位为 ms，cpuSeconds 单位为秒。'
      '峰值、漂移、超时步数取组内最高。start=1 为每次进程首次打开。少于 30 次的尾部仅作观察。')
for name in sys.argv[2:]:
    summarize(name)
