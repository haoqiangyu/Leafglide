"""Validate the signed-app display traces. Work and callback cadence are distinct."""
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
from statistics import median
import sys


def summarize(row):
    assert row['display'] and not row['locked'] and not row['paused'] and row['textKit2']
    frames = row['samples']
    timings = row['stages']
    labels = row['stageNames']
    assert row['columns'] == ['targetIntervalMs', 'callbackIntervalMs', 'workMs', 'offsetPt']
    assert len(frames) == len(timings) > 100 and len(set(labels)) == len(labels)
    assert row['wait'] in (0, 220)
    if row['version'] == 'F':
        assert all(t[labels.index('layers')] > 0 for t in timings)
    assert labels[:3] == ['moveMs', 'drawMs', 'commitMs']
    assert all(len(t) == len(labels) and all(math.isfinite(x) and x >= 0 for x in t)
               and math.isclose(sum(t[:3]), f[2], abs_tol=1e-5) for f,t in zip(frames,timings))
    target, callback, work, offset = zip(*frames)
    cadence = 1000 / median(target)
    assert row['maxHz'] >= row['requestedHz'] and abs(cadence-row['requestedHz']) < 2
    assert 7990 < sum(target) < 8050
    assert 9400 <= max(offset) <= 9700 and abs(offset[-1]) <= 1
    assert all(all(math.isfinite(x) and x >= 0 for x in f) for f in frames)
    assert 0 < row['scrollMiB'] <= row['peakMiB']
    budget = 1000 / row['requestedHz']
    if row.get('warmup') == 0:
        assert 0 < offset[0] and row['initialCallbackMs'] > 0
        assert math.isclose(callback[0], row['initialCallbackMs'], abs_tol=1e-5)
        assert row['fontSize'] > 0 and min(row['screenWidth'],row['screenHeight']) > 0
    worst = work.index(max(work))
    return dict(sample=row['sample'], version=row['version'], wait=row['wait'], Hz=round(cadence,2),
                n=len(frames), p99=sorted(work)[math.ceil(.99*len(work))-1], maximum=max(work),
                over=sum(x>budget for x in work), gaps=sum(x>budget*1.5 for x in callback[1:]),
                skipped=sum(max(0,round(x/budget)-1) for x in target),
                peakMiB=row['peakMiB'], worst=dict(zip(labels,timings[worst])),
                totals=dict(zip(labels,map(sum,zip(*timings)))))


def report(path):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    assert rows
    pairs = Counter((r['sample'], r['wait']) for r in rows)
    assert all(pairs[k,0] == pairs[k,220] for k, _ in pairs), pairs
    configs = {(r.get('fontSize'), r.get('screenWidth'), r.get('screenHeight'), r.get('dark'),
                r['version'], r['scale'], r.get('warmup'), r['requestedHz']) for r in rows}
    assert len(configs) == 1, configs
    print('###', path.stem)
    print()
    print('| 样本 | 等待 ms | Hz | 回调 | P99 ms | 最大 ms | 超预算 | 间隔过长 | 跳过目标时隙 | 最慢步移动 / 绘制 / 提交 ms |')
    print('|' + ' --- |'*10)
    groups = defaultdict(list)
    for row in rows:
        r = summarize(row)
        groups[r['sample'], r['wait']].append((row, r))
        phases = ' / '.join(f"{r['worst'][k]:.2f}" for k in ('moveMs','drawMs','commitMs'))
        print('| {sample} | {wait} | {Hz:.1f} | {n} | {p99:.2f} | {maximum:.2f} | {over} | {gaps} | {skipped} |'.format(**r), phases, '|')
    print()
    print('| 样本 | 等待 ms | 轨迹 | 总回调 | 合并 P99 ms | 首步超预算 | 后续超预算 | 峰值 MiB |')
    print('|' + ' --- |'*8)
    for (sample, wait), group in sorted(groups.items()):
        work = sorted(f[2] for row, _ in group for f in row['samples'])
        first = sum(row['samples'][0][2] > 1000 / row['requestedHz'] for row, _ in group)
        later = sum(r['over'] for _, r in group) - first
        peak = max(r['peakMiB'] for _, r in group)
        p99 = work[math.ceil(.99*len(work))-1]
        print(f'| {sample} | {wait} | {len(group)} | {len(work)} | {p99:.2f} | {first} | {later} | {peak:.2f} |')
    print()
    if rows[0]['version'] == 'F':
        print('| 样本 | 等待 ms | 步号 | 工作 ms | 提交 ms | 页面重绘 pt² | 字形重绘 pt² | 图层 | 图层增删数 |')
        print('|' + ' --- |'*9)
        for row in rows:
            for i, (frame, stage) in enumerate(zip(row['samples'], row['stages'])):
                if i > 0 and frame[2] <= 1000 / row['requestedHz']:
                    continue
                t = dict(zip(row['stageNames'], stage))
                print(f"| {row['sample']} | {row['wait']} | {i} | {frame[2]:.2f} | {t['commitMs']:.2f} |"
                      f" {t['pageArea']:.0f} | {t['glyphArea']:.0f} | {t['layers']:.0f} | {t['changedLayers']:.0f} |")
        print()


if __name__ == '__main__':
    if not sys.argv[1:]:
        raise SystemExit('Supply display JSONL files')
    for name in sys.argv[1:]:
        report(Path(name))
