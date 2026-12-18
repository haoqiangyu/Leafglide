"""Recreate the offline notice inventory from local Swift packages and pinned npm artifacts.

Only used when reviewing/updating dependencies. Do not run npm lifecycle
scripts or extract archives. Normal builds need no registry access for notices.
"""
import argparse
import base64
import hashlib
import io
import json
from pathlib import Path
import re
import struct
import subprocess
import tarfile

root = Path(__file__).resolve().parents[1]
source = root / "node_modules/mermaid"
registry = "https://registry.npmjs.org/"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def fetch(url, target):
    require(url.startswith(registry), "Unexpected registry")
    if not target.exists():
        result = subprocess.run(["/usr/bin/curl", "-qfsS", "--retry", "2", "--max-time", "60",
                                 "--max-filesize", str(64 << 20), url], check=True, stdout=subprocess.PIPE)
        target.write_bytes(result.stdout)
    return target.read_bytes()


def upstream(cache, component, expected=None):
    name, version = component.rsplit("@", 1)
    require(re.fullmatch(r"(?:@[a-z0-9.-]+/)?[a-z0-9.-]+", name)
            and re.fullmatch(r"\d+\.\d+\.\d+", version), component)
    stem = component.replace("/", "+")
    if expected is None:
        meta = json.loads(fetch(f"{registry}{name}/{version}", cache / (stem + ".json")))
        require(meta["name"] == name and meta["version"] == version, component)
        expected = meta["dist"]["integrity"]
    url = f"{registry}{name}/-/{name.split('/')[-1]}-{version}.tgz"
    raw = fetch(url, cache / (stem + ".tgz"))
    integrity = "sha512-" + base64.b64encode(hashlib.sha512(raw).digest()).decode()
    require(integrity == expected, f"Integrity mismatch for {component}")
    return tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz"), integrity


def read(archive, path):
    member = archive.getmember("package/" + path)
    require(member.isfile() and member.size < 24 << 20, path)
    return archive.extractfile(member).read()


def packages(mapping):
    found = set()
    for path in mapping["sources"]:
        if ".pnpm/" in path:
            entry = path.split(".pnpm/")[1].split("/")[0].split("_")[0]
            found.add(entry.replace("+", "/"))
        else:
            require(path.startswith(("../src/", "../../parser/", "../../../src/", "webpack://LIB/")), path)
    return found


def contents(mapping):
    require(len(mapping["sources"]) == len(mapping["sourcesContent"]), "Incomplete source map")
    return zip(mapping["sources"], mapping["sourcesContent"])


def inputs(cache):
    lock = json.loads((root / "package-lock.json").read_bytes())["packages"]["node_modules/mermaid"]
    mermaid = "mermaid@" + lock["version"]
    bundle, _ = upstream(cache, mermaid, lock["integrity"])
    for suffix in ("", ".map"):
        path = "dist/mermaid.min.js" + suffix
        require(read(bundle, path) == (source / path).read_bytes(), "Local Mermaid differs from lock")
    mapping = json.loads(read(bundle, "dist/mermaid.min.js.map"))
    parser = "@mermaid-js/parser@1.1.1"
    nested, _ = upstream(cache, parser)
    result = {mermaid, parser} | packages(mapping)
    unknown = {}
    for path, body in contents(mapping):
        if path.startswith("../../parser/"):
            file = path.removeprefix("../../parser/")
            require(read(nested, file).decode() == body, file)
            child = json.loads(read(nested, file + ".map"))
            result.update(packages(child))
            for key, text in contents(child):
                if key.startswith("webpack://LIB/"):
                    unknown[key] = text
    return result, unknown


def javascript(cache, previous):
    packages, webpack = inputs(cache)
    # The parser embeds vscode-uri's ESM bundle. Its inner source map
    # retains the webpack module names but omits the two package versions.
    uri = "vscode-uri@3.1.0"
    browser = "path-browserify@1.0.1"
    files, _ = upstream(cache, uri)
    mapping = json.loads(read(files, "lib/esm/index.mjs.map"))
    require(webpack == {k.replace("/./", "/").replace(" ", "%20"): v for k, v in contents(mapping)},
            "Unexpected URI source mapping")
    files, _ = upstream(cache, browser)
    require(read(files, "index.js").decode() == webpack["webpack://LIB/node_modules/path-browserify/index.js"],
            "Unexpected path-browserify module")
    for component in sorted(packages | {uri, browser}):
        files, integrity = upstream(cache, component, previous.get(component))
        info = json.loads(read(files, "package.json"))
        require(component == info["name"] + "@" + info["version"], component)
        notices = {path[8:]: read(files, path[8:]) for path in sorted(files.getnames())
                   if re.fullmatch(r"package/(?:license|copying|notice)(?:\.(?:md|txt))?", path, re.I)
                   and files.getmember(path).isfile()}
        require(notices, "No notice for " + component)
        yield info["name"], info["version"], integrity, notices


def font_metadata(raw):
    # OpenType name table, English Windows Unicode records.
    records = {}
    for i in range(struct.unpack_from(">H", raw, 4)[0]):
        tag, _, offset, size = struct.unpack_from(">4sIII", raw, 12 + i * 16)
        if tag != b"name":
            continue
        table = raw[offset:offset + size]
        _, count, start = struct.unpack_from(">HHH", table)
        for j in range(count):
            platform, encoding, language, key, length, pos = struct.unpack_from(">6H", table, 6 + 12 * j)
            if platform == 3 and encoding == 1 and language == 1033:
                records[key] = table[start + pos:start + pos + length].decode("utf-16-be")
    return records


def swift():
    checkouts = root / ".build/checkouts"
    for pin in json.loads((root / "Package.resolved").read_bytes())["pins"]:
        path, = (p for p in checkouts.iterdir() if p.name.lower() == pin["identity"])
        revision = subprocess.check_output(["git", "-C", path, "rev-parse", "HEAD"], text=True).strip()
        require(pin["state"]["revision"] == revision, "Wrong revision " + path.name)
        notices = {p.name: p.read_bytes() for p in sorted(path.iterdir())
                   if p.is_file() and p.name.lower().startswith(("license", "copying", "notice"))}
        require(notices, path.name)
        if path.name == "SwiftMath":
            directory = path / "Sources/SwiftMath/mathFonts.bundle"
            for name in ("LICENSE", "OFL.txt"):
                notices["mathFonts-" + name] = (directory / name).read_bytes()
        if path.name == "Yams":
            yams = pin["state"]["version"]
        yield path.name, pin["state"]["version"], revision, notices
    yield "libyaml", "Yams " + yams, "", {"LICENSE": (root / "Resources/libyaml-LICENSE.txt").read_bytes()}
    directory = checkouts / "SwiftMath/Sources/SwiftMath/mathFonts.bundle"
    font = font_metadata((directory / "latinmodern-math.otf").read_bytes())
    license_file = "GUST-FONT-LICENSE.txt"
    yield font[1], font[5].removeprefix("Version "), "", {
        "Copyright.txt": font[0].encode(), license_file: (directory / license_file).read_bytes()}


def build(cache, previous):
    data = {"entries": [], "texts": {}, "assets": {}}
    for kind, items in (("native", swift()), ("javascript", javascript(cache, previous))):
        for name, version, origin, notices in items:
            files = {}
            for key, raw in notices.items():
                digest = hashlib.sha256(raw).hexdigest()
                files[key] = digest
                data["texts"][digest] = raw.decode("utf-8")
            data["entries"].append(dict(name=name, version=version, origin=origin, group=kind, files=files))
    for p in (source / "dist/mermaid.min.js", source / "dist/mermaid.min.js.map",
              *(root / ".build/checkouts/SwiftMath/Sources/SwiftMath/mathFonts.bundle").glob("latinmodern-math.*")):
        data["assets"][p.name] = hashlib.sha256(p.read_bytes()).hexdigest()
    return json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--cache", type=Path, required=True)
    cli.add_argument("--out", type=Path, required=True)
    args = cli.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    path = root / "Resources/ThirdParty.json"
    previous = {}
    if path.exists():
        previous = {e["name"] + "@" + e["version"]: e["origin"]
                    for e in json.loads(path.read_bytes())["entries"] if e["group"] == "javascript"}
    result = build(args.cache, previous)
    with args.out.open("x") as stream:
        stream.write(result)
