"""Fail closed on unexpected Git files or metadata. No network or runtime data access."""
from pathlib import Path
from hashlib import sha256
import ipaddress
import re
import subprocess
import sys
import zlib

ROOT = Path(__file__).resolve().parents[1]
ALLOW = {
    "": ".gitignore LICENSE README.md SECURITY.md THIRD_PARTY_NOTICES.md",
    "CLI": "qiju hub.py qiju_mcp.py",
    "Docs": "overview.png overview-dark.png",
    "Scripts": "Info.plist Icon.swift build.sh check-public.py core.sh demo.sh install.sh preview.sh test.sh verify.sh verify_mcp.py",
    "Sources": "Application.swift Artwork.swift Dashboard.swift Details.swift FleetReader.swift FleetSettings.swift MiBridge.swift MiLogin.swift MiVault.swift Models.swift VehicleView.swift",
    "Tests": "FleetTests.swift MiCoreTests.swift SpecIndexTests.swift Preview.swift demo_cli.py test_hub.py test_mcp.py",
    "Vendor/MijiaCore": "LICENSE UPSTREAM.md Controller.swift MiIO.swift Models.swift Paths.swift ReadRoute.swift Spec.swift SpecIndexCache.swift Util.swift XiaomiCloud.swift",
}
EXPECTED = {str(Path(folder) / name) for folder, group in ALLOW.items() for name in group.split()}
UPSTREAM_LICENSE = "93c697871c172b6c62e34709157e4a986f6ac4817ea596e63c0569dbf63c7358"
UPSTREAM_COMMIT = "2da97ecdf505d4f3a9970872305ddc058054eef9"
PATTERNS = {
    "absolute home or volume": r"/(?:(?:Users|Volumes|private/var/folders)/|home/(?!rpc/))[A-Za-z0-9_.-]+/",
    "private key": r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----",
    "access token": r"(?i)(?:github_pat_|gh[porsu]_|xox[baprs]-|sk-(?:proj-)?)[a-z0-9_-]{20,}",
    "authorization": r"(?i)\bbearer\s+[A-Za-z0-9._~+/=-]{16,}",
    "email": r"[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}",
    "vehicle identifier": r"(?<![\w-])[A-HJ-NPR-Z0-9]{17}(?![\w-])",
    "hardware address": r"(?i)\b(?:[a-f0-9]{2}:){5}[a-f0-9]{2}\b",
    "personal phone": r"(?<!\w)1[3-9][0-9]{9}(?!\w)",
    "UUID": r"(?i)\b[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\b",
}


def check(ok, message):
    if not ok:
        raise SystemExit(message)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def read_files():
    if (ROOT / ".git").exists():
        records = git("ls-files", "--stage", "-z").split(b"\0")
        for record in records:
            if not record:
                continue
            fields, name = record.decode().split("\t", 1)
            mode, blob, stage = fields.split()
            check(mode in ("100644", "100755") and stage == "0", "Unexpected entry type in index")
            check(name in EXPECTED, "Unexpected path in index. Check git status locally.")
            expected = "100755" if name.endswith(".sh") or name == "CLI/qiju" else "100644"
            check(mode == expected, f"{name}: incorrect executable bit")
            data = git("cat-file", "blob", blob)
            path = ROOT / name
            check(path.resolve() == path and path.is_file() and path.read_bytes() == data,
                  f"{name}: working tree and index differ")
            yield name, data
    else:
        for path in ROOT.rglob("*"):
            relative = path.relative_to(ROOT)
            if relative.parts[0] == ".build":
                continue
            check(not path.is_symlink(), "Unexpected symbolic link")
            if not path.is_file():
                continue
            name = str(relative)
            check(name in EXPECTED, "Unexpected file in source archive")
            yield name, path.read_bytes()


def check_png(data):
    check(data.startswith(b"\x89PNG\r\n\x1a\n"), "Invalid PNG")
    position = 8
    kinds = []
    while position < len(data):
        size = int.from_bytes(data[position:position + 4], "big")
        end = position + 12 + size
        kind = data[position + 4:position + 8]
        check(end <= len(data) and kind in (b"IHDR", b"PLTE", b"tRNS", b"sRGB", b"gAMA", b"cHRM", b"IDAT", b"IEND"),
              "Unapproved PNG chunk, metadata or trailing data")
        check(zlib.crc32(data[position + 4:end - 4]) == int.from_bytes(data[end - 4:end], "big"), "PNG CRC mismatch")
        kinds.append(kind)
        position = end
    check(kinds and kinds[0] == b"IHDR" and kinds[-1] == b"IEND" and kinds.count(b"IEND") == 1 and b"IDAT" in kinds,
          "Incomplete PNG")


def check_text(name, data):
    text = data.decode("utf-8")
    check("\0" not in text, f"{name}: unexpected binary")
    for title, pattern in PATTERNS.items():
        match = re.search(pattern, text)
        if match:
            line = text.count("\n", 0, match.start()) + 1
            sys.exit(f"{name}:{line}: review possible {title} locally")
    for address in re.findall(r"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])", text):
        ip = ipaddress.ip_address(address)
        check((name.startswith("Tests/") or name == "Scripts/check-public.py") and ip in ipaddress.ip_network("192.0.2.0/24"),
              f"{name}: review literal network address")


def main():
    files = dict(read_files())
    check(set(files) == EXPECTED, "Missing reviewed source or license. Check the file list.")
    for name, data in files.items():
        check(0 < len(data) < 1_000_000, f"{name}: unexpected size")
        if name.endswith(".png"):
            check_png(data)
        else:
            check_text(name, data)
    check(sha256(files["Vendor/MijiaCore/LICENSE"]).hexdigest() == UPSTREAM_LICENSE, "Upstream MIT text changed")
    check(UPSTREAM_COMMIT.encode() in files["Vendor/MijiaCore/UPSTREAM.md"], "Missing upstream pin")
    check(b"MIT License" in files["LICENSE"] and b"DeviceHub contributors" in files["LICENSE"], "Missing project license")
    print(f"Reviewed {len(files)} paths, {len([s for s in files if s.endswith('.png')])} demo images and both MIT licenses.")


if __name__ == "__main__":
    main()
