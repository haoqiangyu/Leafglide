"""Freeze the standard C12 graph complexity and a larger technical-document tier."""
import hashlib
import json
from pathlib import Path
import re

root = Path(__file__).resolve().parent / "generated"
standard = (root/"C12-N.md").read_text()
diagrams = re.findall(r"```mermaid\n(.*?)\n```", standard, re.S)
kinds = [code.split()[0] for code in diagrams]
assert len(kinds) == 8
formulas = standard[standard.index("$$"):]
normal_counts = [
    dict(nodes=2,edges=1), dict(participants=2,messages=1), dict(classes=2,relations=1),
    dict(states=1,transitions=1), dict(entities=2,relations=1), dict(tasks=1), dict(slices=2),dict(nodes=3)
]

larger = [
    ("flowchart TD", [f"N{(i-1)//3}[模块 {(i-1)//3}] --> N{i}[模块 {i}]" for i in range(1,40)],
     dict(nodes=40,edges=39)),
    ("sequenceDiagram", [f"participant P{i}" for i in range(6)]+
     [f"P{i%6}->>P{(i+1)%6}: 请求 {i}" for i in range(32)], dict(participants=6,messages=32)),
    ("classDiagram", [f"Service{i} : +read()" for i in range(16)] +
     [f"Service{(i-1)//3} --> Service{i}" for i in range(1,16)],dict(classes=16,relations=15)),
    ("stateDiagram-v2", ["[*] --> S0"]+[f"S{(i-1)//3} --> S{i}: step {i}" for i in range(1,22)],
     dict(states=22,transitions=22)),
    ("erDiagram", [f"ENTITY{(i-1)//3} ||--o{{ ENTITY{i} : owns" for i in range(1,16)],
     dict(entities=16,relations=15)),
    ("gantt", ["dateFormat YYYY-MM-DD"]+[
        f"Milestone {i} :task{i}, 2026-01-{i+1:02d}, 3d" for i in range(24)],dict(tasks=24)),
    ("pie", [f'"Phase {i}" : {i+1}' for i in range(10)],dict(slices=10)),
    ("mindmap", ["  root((Notes))"]+
     [item for i in range(6) for item in [f"    Topic {i}"]+[f"      文档 {i}-{j}" for j in range(5)]],
     dict(nodes=37)),
]
assert [h.split()[0] for h,_,_ in larger] == kinds
graphs = ["\n".join([title]+lines) for title,lines,_ in larger]
large = "\n\n".join(f"```mermaid\n{g}\n```" for g in graphs)+"\n\n"+formulas
(root/"C12-L.md").write_text(large)


def manifest(document, samples, counts):
    entries = {}
    for name, text, count in zip(kinds,samples,counts):
        code = (text+"\n").encode()
        assert len(code) <= 8192
        entries[name] = dict(bytes=len(code),sha256=hashlib.sha256(code).hexdigest(),**count)
    return dict(sha256=hashlib.sha256(document.encode()).hexdigest(),graphs=entries,
                formulas=len(re.findall(r"\$\$(.*?)\$\$",formulas)))


data = {"C12-N":manifest(standard,diagrams,normal_counts),"C12-L":manifest(large,graphs,[v for _,_,v in larger])}
(root/"diagrams.json").write_text(json.dumps(data,indent=2)+"\n")
