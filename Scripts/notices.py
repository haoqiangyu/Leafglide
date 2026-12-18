"""Build and verify the reader's pinned offline resources. No network access."""
import hashlib
import json
from pathlib import Path
import re
import shutil

root = Path(__file__).resolve().parents[1]
inventory = root / "Resources/ThirdParty.json"
bundle = "SwiftMath_SwiftMath.bundle"
fonts = Path(bundle) / "Contents/Resources/mathFonts.bundle"
font_files = {"latinmodern-math.otf", "latinmodern-math.plist", "GUST-FONT-LICENSE.txt", "LICENSE", "OFL.txt"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def catalog():
    data = json.loads(inventory.read_bytes())
    lock = json.loads((root / "package-lock.json").read_bytes())["packages"]["node_modules/mermaid"]
    pins = json.loads((root / "Package.resolved").read_bytes())["pins"]
    required = {(pin["identity"], pin["state"]["version"], pin["state"]["revision"]) for pin in pins}
    native, js, seen, digests = set(), set(), set(), set()
    plain = []
    for entry in data["entries"]:
        name, version, origin = (entry[k] for k in ("name", "version", "origin"))
        key = (name.lower(), version, origin)
        require((name, version) not in seen and entry["files"], name)
        seen.add((name, version))
        if entry["group"] == "javascript":
            require(re.fullmatch(r"sha512-[A-Za-z0-9+/]{86}==", origin), name)
            js.add(key)
        else:
            require(entry["group"] == "native", name)
            if origin:
                native.add(key)
        plain.append(f'{name} · {version}\n' + "=" * 56)
        for filename, digest in entry["files"].items():
            text = data["texts"][digest]
            require(text.strip() and sha(text.encode()) == digest, f"Changed notice for {name}")
            digests.add(digest)
            plain.append(filename + "\n\n" + text)
    require(digests == set(data["texts"]), "Unreferenced notice text")
    require(native == required and ("mermaid", lock["version"], lock["integrity"]) in js,
            "Update the dependency inventory for the new lock files")
    require(("libyaml", "Yams " + next(v for k, v, _ in native if k == "yams")) in seen, "Missing libyaml")
    require(("Latin Modern Math", "1.959") in seen, "Missing font attribution")
    return data, ("\n\n".join(plain) + "\n").encode()


def expected(data, plain):
    files = {Path("Notices/ThirdParty.json"): sha(inventory.read_bytes()),
             Path("Notices/ThirdParty.txt"): sha(plain), Path("mermaid.min.js"): data["assets"]["mermaid.min.js"]}
    for name in font_files:
        if name in data["assets"]:
            files[fonts / name] = data["assets"][name]
        else:
            key = name if name.startswith("GUST") else "mathFonts-" + name
            files[fonts / name], = [e["files"][key] for e in data["entries"] if key in e["files"]]
    return files


def verify(resources):
    data, plain = catalog()
    for path, digest in expected(data, plain).items():
        target = resources / path
        require(target.is_file() and not target.is_symlink() and sha(target.read_bytes()) == digest,
                f"Missing or changed resource: {path}")
    require({p.name for p in (resources / fonts).iterdir()} == font_files, "Unexpected SwiftMath asset")
    require(not (resources / "mermaid.min.js.map").exists(), "Source map in distribution")
    print(f"Verified {len(data['entries'])} components, notices, math font and offline script")


def install(resources, products):
    data, plain = catalog()
    source = root / "node_modules/mermaid/dist"
    for name in ("mermaid.min.js", "mermaid.min.js.map"):
        require(sha((source / name).read_bytes()) == data["assets"][name],
                f"Run npm ci for the locked Mermaid release or review a new inventory: {name}")
    shutil.copyfile(source / "mermaid.min.js", resources / "mermaid.min.js")
    # Only Latin Modern Math is exposed by Leafglide. Keep all of the
    # bundle's original notices. Never change the SwiftPM build directory.
    (resources / fonts).mkdir(parents=True)
    for path in [Path(bundle) / "Contents/Info.plist", *(fonts / f for f in font_files)]:
        shutil.copyfile(products / path, resources / path)
    directory = resources / "Notices"
    directory.mkdir()
    shutil.copyfile(inventory, directory / "ThirdParty.json")
    (directory / "ThirdParty.txt").write_bytes(plain)
    verify(resources)
