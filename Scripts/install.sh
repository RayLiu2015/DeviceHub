#!/bin/zsh -f
set -euo pipefail
cd "${0:A:h:h}"
umask 077
./Scripts/verify.sh --build
/usr/bin/python3 -IB - <<'PY'
"""Install the public build only. Never replace another app or an unrelated command."""
from pathlib import Path
from tempfile import TemporaryDirectory
import os
import plistlib
import subprocess
import sys

home = Path.home()
dst = home / "Applications/栖居.app"
cli = home / ".local/bin/qiju"
tool = dst / "Contents/Resources/qiju"
source = Path(".build/栖居.app").resolve(strict=True)
if not home.is_absolute() or home == Path("/") or not home.is_dir():
    sys.exit("无法确认当前用户目录。")

def run(*args):
    subprocess.run(args, check=True)

def verify(app):
    if not app.is_dir() or app.is_symlink():
        sys.exit("安装位置已占用，现有入口保持不变。")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if (info.get("CFBundleIdentifier"), info.get("CFBundleExecutable")) != ("org.devicehub.qiju", "Qiju"):
        sys.exit("发现不同身份的应用，已停止安装。")
    run("codesign", "--verify", "--deep", "--strict", app)

existing = os.path.lexists(dst)
if existing:
    verify(dst)
    processes = subprocess.check_output(["ps", "-axo", "comm="], text=True).splitlines()
    if str(dst.resolve() / "Contents/MacOS/Qiju") in [row.strip() for row in processes]:
        sys.exit("请退出栖居后再更新。")
if os.path.lexists(cli) and (not cli.is_symlink() or os.readlink(cli) != str(tool)):
    sys.exit("qiju 命令路径已占用，现有入口保持不变。")
dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
cli.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
if existing:
    from tempfile import mkdtemp
    backup = Path(mkdtemp(dir=".build",prefix="previous-")) / "Qiju.zip"
    run("ditto", "-ck", "--keepParent", dst, backup)
    run("unzip", "-tq", backup)
    print("旧版程序备份", backup)
with TemporaryDirectory(prefix=".qiju-", dir=dst.parent) as d:
    stage = Path(d) / "栖居.app"
    previous = Path(d) / "previous.bundle"
    run("ditto", source, stage)
    verify(stage)
    linked = placed = False
    try:
        if existing:
            dst.rename(previous)
        if os.path.lexists(dst):
            sys.exit("安装位置已变化，已停止安装。")
        stage.rename(dst)
        placed = True
        if not os.path.lexists(cli):
            cli.symlink_to(tool)
            linked = True
        run("./Scripts/verify.sh")
    except BaseException:
        if linked and cli.is_symlink() and os.readlink(cli) == str(tool):
            cli.unlink()
        if placed:
            dst.rename(stage)
        if previous.exists() and not os.path.lexists(dst):
            previous.rename(dst)
        raise
print("已安装", dst)
print("命令行", cli)
PY
