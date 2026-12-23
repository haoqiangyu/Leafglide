"""Render measured distributions from run.py and window.py, without dropping outliers."""
import json
from math import ceil
from pathlib import Path
from statistics import median
import sys

root = Path(sys.argv[1])


def read(name):
    return [json.loads(r) for r in (root / (name + '.jsonl')).read_text().splitlines()]


def table(header):
    print('| ' + ' | '.join(header) + ' |')
    print('| ' + ' | '.join(['---'] * len(header)) + ' |')


def row(*values):
    print('| ' + ' | '.join(f'{x:.2f}' if isinstance(x, float) else str(x) for x in values) + ' |')


def dist(rows, key):
    values = sorted(r[key] for r in rows if key in r)
    if not values:
        return '—'
    return ' / '.join(f'{x:.2f}' for x in [median(values), values[ceil(.95 * len(values)) - 1], values[-1]])


def med(rows, key):
    return median(r[key] for r in rows)


def change(rows, base, key):
    return f'{(1 - med(rows, key) / med(base, key)) * 100:.1f}%'


def groups(rows, key):
    for value in dict.fromkeys(r[key] for r in rows):
        yield value, [r for r in rows if r[key] == value]


def samples(rows, key):
    for name, rs in groups(rows, key):
        base = [r for r in rs if r['version'] == 'A']
        for v, subset in sorted(groups(rs, 'version')):
            yield name, v, subset, base


print('''# P0 原始计时汇总

耗时单位为 ms，内存单位为 MiB。三联数依次为 P50、P95、最大值，P95 取升序第 ⌈0.95n⌉ 项。降幅按未舍入的中位数计算，负数表示变慢。样本量不足 30 的尾部数据仅供观察。

## 核心解析

A 为冻结基线，B 开直连，C 改 Builder，D 同时开启。Builder 列为树遍历和写出，直连命中时包含 C 节点访问。内存为进程生命周期峰值的最大值，同一进程连续解析三次。
''')
table(['样本', '版', 'n', '完整核心', '降幅', '建树 P50', 'Builder P50', 'Builder 降幅', '直连次数', '内存'])
for name, v, rs, base in samples(read('core'), 'sample'):
    row(name, v, len(rs), dist(rs, 'total'), change(rs, base, 'total'), med(rs, 'tree'), med(rs, 'walk'),
        change(rs, base, 'walk'), sum(int(r.get('direct', 0)) for r in rs), max(r['peakMiB'] for r in rs))

print('\n## 独立进程读取到模型就绪\n\n主进程和解析子进程峰值分列，时间点可能不同。\n')
table(['样本', '版', 'n', '完整耗时', '降幅', '主进程峰值', '子进程峰值'])
for name, v, rs, base in samples(read('open'), 'sample'):
    row(name, v, len(rs), dist(rs, 'total'), change(rs, base, 'total'),
        max(r['peakMiB'] for r in rs), max(r['childMiB'] for r in rs))

print('\n## 签名基准应用\n\n计时结束于正确文档显示回调内的窗口绘制和事务提交。每次进程内首个 C01 包含初始窗口工作，单列并从后续 C01 中分离。\n')
batches = read('window')
app = [dict(r, version=b['version'], sample=r['fixture'] if r['iteration'] else r['fixture'] + ' 首次')
       for b in batches for r in b['rows']]
table(['样本', '版', 'n', '窗口提交', '降幅', '模型 P50', '文末查找 P50', '跳转 P50'])
for name, v, rs, base in samples(app, 'sample'):
    row(name, v, len(rs), dist(rs, 'coreWindowMs'), change(rs, base, 'coreWindowMs'),
        median(r['stages']['model'] for r in rs), med(rs, 'searchMs'), med(rs, 'jumpMs'))

print('\n按完整进程统计主进程及解析子进程的合计采样峰值和 CPU 时间。每个进程依次打开六个样本，重复五轮。\n')
table(['版', '进程数', '合计峰值', 'CPU 秒', '采样次数', '子进程采样次数'])
for v, rs in groups(batches, 'version'):
    row(v, len(rs), dist(rs, 'groupMiB'), dist(rs, 'cpuSeconds'), sum(r['polls'] for r in rs),
        sum(r['childPolls'] for r in rs))

print('\n## 文件夹扫描\n\nA1 为原始单路，C1、C2、C4 均使用新 Builder。完成列包括确认截断的时间，首项列为有效批次回调。\n')
table(['语料及查询', '版及路数', 'n', '命中', '首项', '完成', '较 A1 降幅', 'CPU P50', '峰值'])
folder = [dict(r, scenario=r['sample'] + ' ' + r['query'], lane=r['version'] + str(r['lanes'])) for r in read('folder')]
for name, subset in groups(folder, 'scenario'):
    base = [r for r in subset if r['lane'] == 'A1']
    for lane, rs in groups(subset, 'lane'):
        row(name, lane, len(rs), str(rs[0]['hits']) + ('+' if rs[0]['truncated'] else ''), dist(rs, 'first'),
            dist(rs, 'total'), change(rs, base, 'total'), med(rs, 'cpuMs'), max(r['peakMiB'] for r in rs))

print('\n## 目录扫描与打开请求竞争\n\n每次后台开始无命中扫描后等待 8 ms，主线程执行 C01 协调读取和建模，再发取消并等待扫描退出。没有窗口渲染和输入防抖。\n')
table(['版本及路数', 'n', 'C01 打开', '取消至返回', '进程峰值'])
for lane, rs in groups([dict(r, lane=r['version'] + str(r['lanes'])) for r in read('stress')], 'lane'):
    row(lane, len(rs), dist(rs, 'opening'), dist(rs, 'cancel'), max(r['peakMiB'] for r in rs))

print('\n## 最后一段触发回退\n\n在 C07 末尾加一个行内代码节点，C 直接走常规解析，D 先尝试直连，再丢弃临时输出并执行常规解析。两种换行模式均对照冻结版快照包和复制结果。\n')
table(['版', 'n', '完整核心', '建树 P50', '遍历 P50', '峰值'])
for v, rs in groups(read('fallback'), 'version'):
    row(v, len(rs), dist(rs, 'total'), med(rs, 'tree'), med(rs, 'walk'), max(r['peakMiB'] for r in rs))

print('\n## 单项归因复测\n\nN 是无内部阶段计时的冻结版，A 仅增加阶段计时。R 保留原行内分派，采用新适配器和范围复用。C 再采用访问者分派。此表来自独立轮次，避免跨表相减。\n')
table(['样本', '版', 'n', '完整核心', '较本轮 A 降幅', '遍历 P50'])
for name, v, rs, base in samples(read('isolate'), 'sample'):
    row(name, v, len(rs), dist(rs, 'total'), change(rs, base, 'total'), med(rs, 'walk') if v != 'N' else '—')

print('\n## 同版对照\n\n两个独立启动的 A 进程，各按相同顺序打开六份文档两次。以下记录窗口提交时间，供判断波动。\n')
table(['进程', '轮次', 'C01', 'C07', 'C03', 'S03', 'S04', 'S15'])
for run in read('aa'):
    for i in range(2):
        row(run['batch'] + 1, i + 1, *[r['coreWindowMs'] for r in run['rows'][i*6:(i+1)*6]])
