"""Local Developer ID setup. No passwords in shell arguments or project files."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]


def identities(output):
    pattern = r'^\s*\d+\)\s+[A-Fa-f0-9]{40}\s+"(Developer ID Application: .+ \(([A-Z0-9]{10})\))"\s*$'
    return re.findall(pattern, output, re.MULTILINE)


def choose(found, requested):
    if not found:
        raise SystemExit("未找到有效的 Developer ID Application 证书及配套私钥。请查看 Scripts/SIGNING.md。")
    matches = [pair for pair in found if not requested or pair[0] == requested]
    if len(matches) != 1:
        raise SystemExit("签名身份未唯一匹配。请在本机核对证书后用 SIGN_IDENTITY 指定完整名称，重名时需先排查。")
    return matches[0]


def run(mode):
    output = subprocess.check_output(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"], text=True)
    name, team = choose(identities(output), os.environ.get("SIGN_IDENTITY"))
    profile = os.environ.get("NOTARY_PROFILE") or "Leafglide-" + team
    subprocess.run(["/usr/bin/xcrun", "--find", "notarytool"], stdout=subprocess.DEVNULL, check=True)
    if mode == "check":
        print("已找到匹配的签名身份和公证工具。未读取密码或验证公证凭据。")
    elif mode == "configure":
        if not sys.stdin.isatty():
            raise SystemExit("请在自己的交互式终端运行凭据配置。")
        account = input("输入本机用于 Apple 公证的 Apple 账号邮箱（不要输入密码）\n").strip()
        if not re.fullmatch(r"[^@\s-][^@\s]*@[^@\s]+", account):
            raise SystemExit("无效的账号邮箱。")
        # Omit --password so Apple's tool asks for the app-specific password securely.
        subprocess.run(["/usr/bin/xcrun", "notarytool", "store-credentials", profile,
                        "--apple-id", account, "--team-id", team], check=True)
        print("公证凭据已由 Apple 工具验证并保存在本机钥匙串。")
    elif mode == "release":
        env = dict(os.environ, SIGN_IDENTITY=name, NOTARY_PROFILE=profile)
        env.pop("LEAF_ALLOW_FOREGROUND", None)
        subprocess.run([root / "Scripts/release.sh"], cwd=root, env=env, check=True)
    else:
        raise ValueError("Unknown signing operation")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["check", "configure", "release"], nargs="?", default="check",
                        help="check 检查本机身份，configure 在终端配置公证凭据，release 签名并上传 DMG 到 Apple")
    try:
        run(parser.parse_args().mode)
    except subprocess.CalledProcessError as error:
        raise SystemExit(f"操作失败，退出码 {error.returncode}。请检查上方工具输出。") from None
