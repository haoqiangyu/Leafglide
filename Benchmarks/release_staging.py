"""Exercise the distribution shell script with a private PATH and inert services."""
import argparse
import importlib.util
import os
from unittest.mock import patch
from pathlib import Path
import shutil
import subprocess
import tempfile

# Only filesystem operations and checksum calculations use real utilities.
# The isolated tree contains no app, credentials or upload-capable tools.
mock = r'''#!/bin/bash
set -eu
tool="$(basename "$0")"
printf '%s %s\n' "$tool" "$*" >>calls
case "$tool" in
    test.sh) test -z "${LEAF_ALLOW_FOREGROUND:-}" && test -z "${LEAF_BENCH:-}" ;;
    build.sh)
        [[ "$LEAF_OUTPUT_DIR" == "$PWD/dist/.release."*/disk ]]
        mkdir -p "$LEAF_OUTPUT_DIR/Leafglide.app"
        echo built > "$LEAF_OUTPUT_DIR/Leafglide.app/payload" ;;
    codesign)
        if [[ "$1" == -dvv ]]; then
            if [[ "$2" == *"$FAILURE" ]]; then
                echo "Authority=$SIGN_IDENTITY (wrong)" >&2
            else
                echo "Authority=$SIGN_IDENTITY" >&2
            fi
        fi ;;
    plutil)
        case "$2" in
            id) echo mock-id ;;
            status) if [[ "$FAILURE" == rejected ]]; then echo Invalid; else echo Accepted; fi ;;
            *) echo 1.0.1 ;;
        esac ;;
    lipo) [[ "$2" == "-verify_arch" ]] ;;
    hdiutil)
        if [[ "$1" == create ]]; then
            test "$7" == "$LEAF_OUTPUT_DIR"
            test -L "$7/Applications"
            test -f "$7/Leafglide.app/payload"
            echo image > "$8"
        elif [[ "$FAILURE" == verify ]]; then exit 3
        fi ;;
    xcrun)
        [[ "$2" != "$FAILURE" ]] || exit 4
        if [[ "$2" == submit && "$FAILURE" != missing ]]; then echo '{}'; fi
        if [[ "$2" == staple ]]; then echo ticket >> "$3"; fi ;;
    spctl) [[ "$FAILURE" != assessment ]] ;;
    python3)
        if [[ "$*" == *--disk-image* && "$FAILURE" == install ]]; then exit 6; fi ;;
    npm) : ;;
    *) exit 5 ;;
esac
'''


def check_signing_setup():
    path = Path(__file__).resolve().parents[1] / "Scripts/signing.py"
    spec = importlib.util.spec_from_file_location("signing", path)
    signing = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(signing)
    demo = "Developer ID Application: Example (ABCDEFGHIJ)"
    other = "Developer ID Application: Other (0123456789)"
    output = "\n".join(f'  {i}) {"A"*40} "{n}"' for i, n in enumerate(
        ["Apple Distribution: Example (ABCDEFGHIJ)", "Apple Development: Example", demo, other], 1))
    pairs = signing.identities(output)
    assert pairs == [(demo, "ABCDEFGHIJ"), (other, "0123456789")]
    assert signing.choose(pairs, demo) == pairs[0]
    for matches, chosen in [([], None), (pairs, None), (pairs, "Unknown"), (pairs[:1]*2, demo)]:
        try:
            signing.choose(matches, chosen)
        except SystemExit:
            pass
        else:
            raise AssertionError("Ambiguous or missing identity accepted")
    with patch.dict(os.environ, {"SIGN_IDENTITY": demo}, clear=True), \
            patch.object(signing.subprocess, "check_output", return_value=output), \
            patch.object(signing.subprocess, "run") as call, patch.object(signing.sys.stdin, "isatty", return_value=True), \
            patch("builtins.input", return_value="test@example.invalid"), patch("builtins.print"):
        signing.run("check")
        assert call.call_count == 1 and "--find" in call.call_args.args[0]
        signing.run("configure")
        args = call.call_args.args[0]
        assert args[2:4] == ["store-credentials", "Leafglide-ABCDEFGHIJ"]
        assert "--password" not in args and args[-1] == "ABCDEFGHIJ"
        signing.run("release")
        env = call.call_args.kwargs["env"]
        assert env["NOTARY_PROFILE"] == "Leafglide-ABCDEFGHIJ" and env["SIGN_IDENTITY"] == demo
        assert "LEAF_ALLOW_FOREGROUND" not in env


def check():
    check_signing_setup()
    with tempfile.TemporaryDirectory(prefix="release test ") as tmp:
        root = Path(tmp)
        scripts = root / "Scripts"
        dist = root / "dist"
        tools = root / "tools"
        scripts.mkdir()
        dist.mkdir()
        tools.mkdir()
        script = scripts / "release.sh"
        shutil.copyfile(Path(__file__).resolve().parents[1] / "Scripts/release.sh", script)
        for name in ["dirname", "basename", "mkdir", "mktemp", "rm", "mv", "tr", "ln", "grep", "shasum"]:
            (tools / name).symlink_to(shutil.which(name, path="/bin:/usr/bin"))
        for path in [scripts / "test.sh", scripts / "build.sh",
                     *[tools / k for k in ["npm", "codesign", "python3", "plutil", "lipo", "hdiutil", "xcrun", "spctl"]]]:
            path.write_text(mock)
            path.chmod(0o700)
        active = dist / "Leafglide.app"
        active.write_text("existing")
        dmg = dist / "Leafglide-1.0.1-universal.dmg"
        digest = dmg.with_suffix(".dmg.sha256")
        dmg.write_text("old")
        digest.write_text("old digest")
        calls = root / "calls"
        for failure in ["profile", "unsigned", "Leafglide.app", "LeafglideParser", "ReaderPreview.appex",
                        ".dmg", "submit", "missing", "rejected", "staple", "validate", "assessment", "verify", "install", "success"]:
            env = dict(PATH=str(tools), FAILURE=failure, LEAF_OUTPUT_DIR=str(root / "inherited"),
                       LEAF_ALLOW_FOREGROUND="unexpected", LEAF_BENCH="unexpected",
                       SIGN_IDENTITY="-" if failure == "unsigned" else "Developer ID Application: Test (DEMO)",
                       NOTARY_PROFILE="" if failure == "profile" else "mock")
            calls.write_text("")
            run = subprocess.run(["/bin/bash", script], env=env, cwd=root, capture_output=True, timeout=10)
            trace = calls.read_text()
            assert active.read_text() == "existing" and not (root / "inherited").exists()
            assert set(dist.iterdir()) == {active, dmg, digest}
            if failure == "success":
                assert run.returncode == 0, (trace, run.stderr)
                assert "verify_bundle.py --disk-image" in trace
                assert dmg.read_text() == "image\nticket\n"
                assert digest.read_text().strip().endswith("  " + dmg.name)
                subprocess.run([tools / "shasum", "-a", "256", "-c", digest.name], cwd=dist, check=True)
            else:
                assert run.returncode != 0 and dmg.read_text() == "old" and digest.read_text() == "old digest"
                if failure in ("profile", "unsigned"):
                    assert not trace
                elif failure in ("Leafglide.app", "LeafglideParser", "ReaderPreview.appex", ".dmg"):
                    assert failure in trace and "xcrun" not in trace
                elif failure in ("missing", "rejected"):
                    assert "notarytool submit" in trace and "stapler" not in trace
                else:
                    phase = {"assessment": "spctl --assess", "verify": "hdiutil verify",
                             "install": "verify_bundle.py --disk-image",
                             "submit": "xcrun notarytool submit"}.get(failure, "xcrun stapler " + failure)
                    assert phase in trace
    print("Verified 15 isolated release paths with mocked signing, build and submission.")


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("--check", required=True, action="store_true")
    cli.parse_args()
    check()
