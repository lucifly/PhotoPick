#!/usr/bin/env python3
"""Inspect the Git index, including binary strings. Never print matched data."""
from pathlib import PurePosixPath, Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parent.parent


def git(*args):
    return subprocess.check_output(["git", *args], cwd=root)


rules = {
    "local path": rb"/(?:Users|Volumes)/[^/\s\[]+/|/private/var/folders/[a-z0-9_]{2}/|[A-Za-z]:\\Users\\",
    "private key": rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----",
    "access token": rb"(?:github_pat_|gh[pousr]_|sk-[a-zA-Z0-9_-]+-|xox[baprs]-)[a-zA-Z0-9_-]{20,}",
    "cloud key": rb"(?:AKIA|ASIA)[0-9A-Z]{16}",
    "email": rb"[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}",
    "embedded credentials": rb"https?://[^/\s:@]+:[^/\s@]+@",
}
patterns = {name: re.compile(expr) for name, expr in rules.items()}
blocked = {".build", "reports", "dist", "offline", "backups", "transfers", ".env", ".ds_store", ".idea", ".vscode"}
private_types = set("xmp raw dng cr2 cr3 nef arw raf orf rw2 pef srw nrw jpg jpeg heic heif tif tiff avif thumb mobileprovision cer p12 pem p8 key keychain db sqlite jsonl log zip dmg pkg".split())
files = {}
errors = []


def fail(path, reason):
    errors.append(f"{path} — {reason}")


for entry in git("ls-files", "-s", "-z").split(b"\0"):
    if not entry:
        continue
    header, filename = entry.split(b"\t", 1)
    mode, oid, stage = header.decode().split()
    name = filename.decode()
    path = PurePosixPath(name)
    if mode not in {"100644", "100755"} or stage != "0":
        fail(name, "unexpected file mode or unmerged entry")
        continue
    if (any(part.lower() in blocked or part.lower().endswith((".app", ".cany"))
            or part.lower().startswith(".env.") for part in path.parts)
            or path.suffix[1:].lower() in private_types
            or path.name in {"Library.json", "交付清单.json"}):
        fail(name, "local data or build output")
    data = git("cat-file", "blob", oid)
    files[name] = data
    for reason, pattern in patterns.items():
        if pattern.search(data):
            fail(name, reason)
    if b"\0" in data and not (name in {"Assets/PhotoPickIcon.png", "Assets/PhotoPickIcon.icns"} or
                              (path.parent == PurePosixPath("docs/images") and path.suffix in {".gif", ".png"})):
        fail(name, "unexpected binary file")

# build-app.sh and test.sh compile every Swift file in these directories.
# A local build can pass even if a new source is absent from the index.
for directory in ("Sources/PhotoPick", "Tests"):
    for path in (root / directory).glob("*.swift"):
        name = path.relative_to(root).as_posix()
        if name not in files:
            fail(name, "Swift file used by the build is missing from the Git index")

for name, data in files.items():
    if not name.endswith(".md"):
        continue
    for ref in re.findall(r'(?:\]\(|(?:href|src)=")([^")\s]+)', data.decode()):
        ref = ref.split("#", 1)[0]
        if not ref or ref.startswith("https://"):
            continue
        resolved = (root / name).parent.joinpath(ref).resolve()
        if root not in resolved.parents or resolved.relative_to(root).as_posix() not in files:
            fail(name, f"untracked link target {ref}")

for required in ["README.md", "README.en.md", "LICENSE", "PRIVACY.md", "CHANGELOG.md",
                 "Assets/PhotoPickIcon.icns", "build-app.sh", "test.sh", "scripts/package.sh", "scripts/verify-distribution.sh"]:
    if required not in files:
        fail(required, "missing file")
if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print(f"Checked {len(files)} indexed files and local Markdown links.")
