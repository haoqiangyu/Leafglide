"""A wide grid with a small number of formatted cells on every row."""
from pathlib import Path


def table():
    def row(cells):
        return "| " + " | ".join(cells) + " |\n"
    lines = [row(["field"]*80), row(["---", ":---:", "---:", "---"]*20)]
    for i in range(1300):
        cells = [f"{i:04d}:{j:02d}" for j in range(80)]
        cells[3] = f"**{cells[3]}**"
        cells[12] = f"*{cells[12]}*"
        cells[37] = f"~~{cells[37]}~~"
        cells[40] = f"[{cells[40]}](#local)"
        cells[79] = f"`{cells[79]}`"
        lines.append(row(cells))
    return "".join(lines) + "\nGLIDE-END\n"


def wrapped(kind):
    def row(values):
        return "| " + " | ".join(values) + " |\n"
    lines = [row(["field"]*80), row(["---", ":---:", "---:", "---"]*20)]
    for i in range(64 if kind == 'W04' else 900):
        cells = [f"{i:04d}:{j:02d}" for j in range(80)]
        if kind == 'W02':
            cells[40] = "这是一段需要在表格中自动换行的中文说明。" * 4 + f"尾部{i:04d}"
        elif kind == 'W03':
            cells[16] = "**状态**"
            cells[40] = r"$\frac{x^2+1}{y}$"
        elif kind == 'W04':
            cells = [v + " 这是较长的单元格内容。" * 7 for v in cells]
        elif kind == 'W05':
            cells[0] = "[帮助](#help)"
            cells[10] = "长段落 **重点** " + "a reasonably long note " * 4
            cells[20] = ""
            cells[38] = "$x^2$"
            cells[40] = "示例 👩🏽‍💻"
            cells[65] = "换行内容、" * 12
            cells[79] = "[末列](#last)"
        else:
            raise ValueError(kind)
        lines.append(row(cells))
    return "".join(lines) + "\nGLIDE-END\n"


if __name__ == "__main__":
    out = Path(__file__).parent / "generated"
    out.mkdir(exist_ok=True)
    (out / "W01.md").write_text(table())

    for kind in ("W02", "W03", "W04", "W05"):
        (out / (kind + ".md")).write_text(wrapped(kind))
