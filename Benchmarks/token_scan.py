"""Headless ReaderCore comparisons. Do not launch an application or archive private file digests."""
import argparse
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile

from local_files import here, candidates, identity

fixtures = here.parent / "Fixtures"
standard = [f"C{i:02}" for i in range(1, 9)] + list(json.loads((fixtures / "stress.json").read_text()))
examples = {
    "T01": ("行内连续 4,096 个反引号", "$z$ " + "`"*4096 + "a"*12000),
    "T02": ("480 个残缺脚注起点", "[^x"*480 + "a"*60000),
    "T03": ("6 万处美元符转义", r"\$"*60000),
    "T04": ("1 至 180 个混合反引号", "$z$ " + " ".join("`"*i for i in range(1, 181))),
    "T05": ("20 万字符行内公式", "$" + "x"*200000 + "$  ⚡ $b$"),
    "T06": ("行内公式含 50 万处空格", "$" + "x "*500000 + "z$\n\n$x$"),
    "T07": ("公式内含 10 万处转义", "$" + r"\$"*100000 + "z$\n\n$x$"),
    "T08": ("多行块级公式", "$$" + "x\n"*100000 + "z$$\n\n$x$"),
    "T09": ("未闭合脚注与多语种长尾", "[^注"*1000 + "你好🦊"*10000 + "\n\n$y$"),
    "T10": ("连续价格与混合文字", "$5 and $10 中文 $25.50 USD "*18000 + "\n\n$z$"),
}
archive = here / "token-scan.json"


def probe(executable, path, timeout, *, env=None):
    try:
        output = subprocess.run([executable, path], capture_output=True, timeout=timeout,
                                env=dict(os.environ if env is None else env, SWIFT_DETERMINISTIC_HASHING="1"))
    except subprocess.TimeoutExpired:
        return {"timeout": timeout}, None
    if output.returncode:
        raise RuntimeError(f"Probe exited {output.returncode}")
    row = json.loads(output.stdout)
    signatures = (row.pop("modelDigest"), row.pop("copyDigest"))
    return row, signatures


def measure(old, new, directory):
    assert not old.samefile(new)
    paths = candidates(directory)[:9]
    assert len(paths) == 9
    results = {}
    with tempfile.TemporaryDirectory() as temp:
        files = {k: fixtures / "generated" / f"{k}.md" for k in standard}
        for k, (_, text) in examples.items():
            files[k] = Path(temp) / f"{k}.md"
            files[k].write_text(text + "\n\nGLIDE-END\n")
        files.update({f"D{i:02}": p for i, p in enumerate(paths, 1)})
        for k, path in files.items():
            before = identity(path)
            expected = {}
            row = {"old": [], "new": []}
            for i in range(5 if k in examples else (10 if k == "C03" else 2)):
                for label in (("old", "new") if i % 2 == 0 else ("new", "old")):
                    limit = 1 if k in examples and label == "old" else 12
                    metrics, digests = probe(old if label == "old" else new, path, limit)
                    if digests:
                        assert expected.setdefault(label, digests) == digests, (k, label, "inconsistent output")
                    row[label].append(metrics)
                    assert identity(path) == before, k
            row["unchanged"] = True
            for slot, field in enumerate(("sameModel", "sameCopy")):
                row[field] = expected["old"][slot] == expected["new"][slot] if len(expected) == 2 else None
            results[k] = row
            print(k, row["sameModel"], row["sameCopy"], row["new"][0]["ns"]/1e6, flush=True)
    return results


def validate(rows):
    assert set(rows) == set(standard) | set(examples) | {f"D{i:02}" for i in range(1, 10)}
    keys = {"ns", "parsePeak", "copyPeak", "bytes", "blocks", "objects", "copyBytes", "bodyUnits", "marker"}
    attempts = 0
    for k, group in rows.items():
        assert set(group) == {"old", "new", "sameModel", "sameCopy", "unchanged"}
        assert group["unchanged"]
        for version in ("old", "new"):
            parts = group[version]
            assert len(parts) == (5 if k in examples else (10 if k == "C03" else 2))
            attempts += len(parts)
            for r in parts:
                if r.get("timeout"):
                    assert k == "T01" and version == "old" and r == {"timeout": 1}
                    continue
                assert set(r) == keys and all(isinstance(x, int) and x >= 0 for x in r.values())
                assert r["copyPeak"] >= r["parsePeak"] > 0 and r["ns"] > 0
                assert all(r[key] == parts[0][key] for key in keys - {"ns", "parsePeak", "copyPeak"})
                assert 0 < r["bytes"] == group["new"][0]["bytes"] and r["copyBytes"] > 0
                if k in examples:
                    assert r["bytes"] == len((examples[k][1] + "\n\nGLIDE-END\n").encode())
                    assert r["marker"] == 1
                if k in ("T05", "T06", "T07"):
                    assert r["objects"] == (2 if version == "new" else 0)
                    if version == "new":
                        expected = {"T05": 200017, "T06": 1000013, "T07": 200013}
                        assert r["copyBytes"] == expected[k]
        expected = (None if all("timeout" in p for p in group["old"])
                    else k not in ("T05", "T06", "T07"))
        assert group["sameModel"] is expected and group["sameCopy"] is expected, k
    return attempts


def table(rows, keys):
    def pair(k, extract):
        parts = []
        for version in ("old", "new"):
            sample = [r for r in rows[k][version] if "timeout" not in r]
            parts.append(f"{extract(sample):.2f}" if sample else "超时")
        return " → ".join(parts)
    lines = ["| 样本 | 内容 | 每版轮次 | 解析中位 ms | 解析峰值 MiB | 含复制峰值 MiB | 模型与复制 |",
             "| --- | --- | ---: | ---: | ---: | ---: | --- |"]
    for k in keys:
        r = rows[k]
        title = examples[k][0] if k in examples else f"{r['new'][0]['bytes']/2**20:.2f} MiB"
        status = {None: "旧版超时", False: "修正公式", True: "一致"}[r["sameModel"]]
        parts = [pair(k, lambda items: median(x["ns"] for x in items)/1e6)]
        for field in ("parsePeak", "copyPeak"):
            parts.append(pair(k, lambda items: max(x[field] for x in items)/2**20))
        lines.append(f"| {k} | {title} | {len(r['new'])} | " + " | ".join(parts) + f" | {status} |")
    return "\n".join(lines)


def report(rows):
    count = validate(rows)
    first = json.loads((here / "token-initial.json").read_text())
    assert first["unchanged"] and first["sameCopy"] and first["sameModel"]
    assert all(len(first[k]) == 2 for k in ("old", "new"))
    assert all(x["bytes"] == rows["C03"]["new"][0]["bytes"] for k in ("old", "new") for x in first[k])
    initial = " → ".join(f"{median(x['ns'] for x in first[k])/1e6:.2f}" for k in ("old", "new"))
    return f"""# 反引号、脚注和超长公式

2026-12-17 · M5 Pro · 24 GiB · macOS 27.2.1 · arm64。全部测量在独立命令行进程完成，不启动主应用、显示窗口、切换焦点或写入剪贴板。

## 问题和处理

反引号的开闭长度不一致时，旧表达式反复尝试较短分隔符。大量没有右括号的脚注起点也会反复搜索相同的后缀。旧扫描器遇到特别长的行内公式时还会漏掉后面的有效公式，复制结果可能丢掉 TeX 转义符。

[新扫描器](../Sources/ReaderCore/ExtensionTokens.swift)在非围栏区间按 UTF-8 字节前进，记录已确认没有相应结束符的区间。代码使用与当前 swift-cmark 一致的完整行内分隔符长度，最多 80 个反引号。块级公式可跨行。只对命中的片段换算 UTF-16 范围，再用[原文映射](../Sources/ReaderCore/Protection.swift)还原坐标。保留货币、转义、缩进、显式链接、脚注定义与引用的区别。

达到 4,096 UTF-8 字节的公式沿用原生排版上限。段落与块级公式用有上限的源码预览，提供查看完整源码、复制 TeX 和辅助功能操作。单条公式超过 256 KiB 时复制走后台。文档和复制结果保留完整内容。表格内仍可通过上下文菜单复制公式。[离屏验证](../Tests/ReaderTests/FormulaDensityTests.swift)用 48 万字符检查预览、操作、失效状态和原文位置。[解析测试](../Tests/ReaderTests/ExtensionTokenTests.swift)逐字节核对复制结果及文末命中。

## 异常和密集语法

{table(rows, examples)}

T01 旧版五次进程都在 1 秒上限被终止，没有可用的解析时长或峰值。T05–T07 各包含一个超长公式和一个正常短公式。旧版识别为零个，新版均为两个。T07 保留 10 万个原本丢失的反斜杠。T09 时间下降，峰值没有下降。

## 下载目录原件

{table(rows, (k for k in rows if k.startswith("D")))}

每次运行前后核对修改时间和内容摘要。每版 2 轮，9 份文件的解析模型、源码映射和全文复制摘要在两个版本之间一致。结果只留匿名编号、计数、耗时、内存和比对是否通过。[Release 测试记录](tests.txt)中的 9 次 WORKER_PARITY 另行核对了进程间传输。

## 固定文档与复杂语料

{table(rows, standard)}

[首次抽测](token-initial.json)中，C03 两轮中位数为 {initial} ms。调整转义反引号的识别后重新采样，C03 每版增至 10 轮，保留首批记录。复测中位数略增，内存接近，未证实该类长文有提速。S06 含 3 万个公式，S15 含九千组脚注和引用。更多样本说明见[大文件排查清单](LARGE_FILES.md)。

## 测量范围和复核

[主对照记录](token-scan.json)共 {count} 次独立进程尝试，旧版与新版交替先后运行。表中箭头左边为旧版，右边为新版。[探针](TokenProbe.swift)从读取文件到完成模型和索引计时。峰值为每组最大的 `ledger_phys_footprint_peak`，分别在解析后、内存中生成复制文本后取样。随后才生成传输数据和摘要。开启确定性哈希以稳定字典序列化顺序，比对完整模型包及复制文本的 SHA-256，不把摘要写入报告。计时不含应用启动、窗口布局、图形资源、写入系统剪贴板或其他进程，不能据此判断首屏和滚动门槛。

离线复核用 `python3 -B Benchmarks/token_scan.py --check`。重测需要旧、新两套 ReaderCore 源文件及相同依赖、生成语料和本地样本排序。运行 `swift build -c release --disable-automatic-resolution` 后，用 `bash Benchmarks/build_token_probe.sh 输出路径 ReaderCore目录` 分别生成探针，再运行 `python3 -B Benchmarks/token_scan.py --old 旧探针 --new 新探针 --directory ~/Downloads --out 结果路径`。独立输出保留原归档。1 秒上限只适用于旧版 T 系列进程。
"""


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("--old", type=Path)
    cli.add_argument("--new", type=Path)
    cli.add_argument("--directory", type=Path)
    cli.add_argument("--out", type=Path)
    action = cli.add_mutually_exclusive_group()
    action.add_argument("--check", action="store_true")
    action.add_argument("--report", action="store_true")
    args = cli.parse_args()
    if args.check or args.report:
        path = here / "TOKEN_SCAN.md"
        output = report(json.loads(archive.read_text()))
        if args.check:
            assert path.read_text() == output
            print("Verified headless token scans, comparison outcomes, timeouts and memory samples.")
        else:
            path.write_text(output)
    elif args.old and args.new and args.directory and args.out:
        if args.out.exists():
            cli.error("Choose a new output path")
        results = measure(args.old.resolve(), args.new.resolve(), args.directory)
        with args.out.open("x") as target:
            json.dump(results, target, separators=(",", ":"))
    else:
        cli.error("Choose --check, --report or provide both probes, directory and output")
