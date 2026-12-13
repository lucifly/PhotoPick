"""Exercise release control flow in a disposable directory without Apple credentials or uploads."""
import os
import plistlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]


VERSION = plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleShortVersionString"]
TAG = "v" + VERSION


class PackageTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for name in ("scripts/package.sh", "scripts/verify-distribution.sh", "Info.plist", "PRIVACY.md", "LICENSE"):
            target = self.root / name
            target.parent.mkdir(exist_ok=True)
            shutil.copy2(ROOT / name, target)
        self.bin = self.root / "tools"
        self.bin.mkdir()
        self.stub(self.root / "test.sh", 'exit 0')
        self.stub(self.root / "build-app.sh", '''
app="$PHOTOPICK_BUILD_OUTPUT/选片.app/Contents"
mkdir -p "$app/MacOS"
cp Info.plist "$app/"
echo fixture > "$app/MacOS/PhotoPick"
chmod +x "$app/MacOS/PhotoPick"''')
        self.stub(self.bin / "security", '''
if [[ "$CASE" != missing ]]; then
    echo '1) 0123456789ABCDEF0123456789ABCDEF01234567 "Developer ID Application: Fixture"'
fi''')
        self.stub(self.bin / "codesign", '''
if [[ "$1" == --force ]]; then
    [[ "$*" == *"--options runtime --timestamp --sign"* && "$CASE" != signing ]] || exit 1
elif [[ "$1" == -dvvv ]]; then
    echo "Authority=Developer ID Application: Fixture"
    echo "TeamIdentifier=ABCDEFGHIJ"
    echo "flags=0x10000(runtime)"
    if [[ "$CASE" != timestamp ]]; then echo "Timestamp=fixture"; fi
fi''')
        self.stub(self.bin / "xcrun", '''
case "$1 $2" in
  "--find notarytool"|"--find stapler") exit 0 ;;
  "notarytool history") [[ "$CASE" != credentials ]] ;;
  "notarytool submit")
    test -f "$3"
    if [[ "$CASE" == rejected ]]; then echo '{"status":"Invalid"}'; else echo '{"status":"Accepted"}'; fi ;;
  "stapler staple") echo fixture > "$3/Contents/CodeResources" ;;
  "stapler validate") test -f "$3/Contents/CodeResources" && [[ "$CASE" != ticket ]] ;;
  *) exit 1 ;;
esac''')
        for tool in ("lipo", "syspolicy_check", "spctl"):
            self.stub(self.bin / tool, '[[ "$CASE" != "$(basename "$0")" ]]')

    @staticmethod
    def stub(path, body):
        path.write_text("#!/bin/bash\nset -eu\n" + body + "\n")
        path.chmod(0o755)

    def invoke(self, case, *args):
        env = dict(PATH=str(self.bin) + ":/usr/bin:/bin:/usr/sbin:/sbin", CASE=case, HOME=str(self.root))
        return subprocess.run(["./scripts/package.sh", *args], cwd=self.root, env=env,
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def test_fail_closed(self):
        for case in ("missing", "credentials", "signing", "rejected", "timestamp", "ticket", "syspolicy_check", "spctl"):
            with self.subTest(case=case):
                run = self.invoke(case, "--release", TAG)
                self.assertNotEqual(run.returncode, 0, run.stdout)
                self.assertFalse((self.root / "dist").exists())
        for args in [(TAG,), ("--release",), ("--release", TAG + ".1"), ("--release", TAG + "-../a")]:
            self.assertNotEqual(self.invoke("ok", *args).returncode, 0)
        self.assertFalse((self.root / "dist").exists())

    def test_simulated_ticket_survives_archive(self):
        run = self.invoke("ok", "--release", TAG)
        self.assertEqual(run.returncode, 0, run.stdout)
        archive = self.root / f"dist/releases/PhotoPick-{VERSION}-macOS-arm64.zip"
        with zipfile.ZipFile(archive) as z:
            self.assertEqual(z.read("选片.app/Contents/CodeResources"), b"fixture\n")
        self.assertTrue(archive.with_suffix(".zip.sha256").is_file())


if __name__ == "__main__":
    unittest.main()
