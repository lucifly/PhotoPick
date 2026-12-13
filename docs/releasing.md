# Local release checklist

PhotoPick 2.4.0 is a local preview, build 27. These steps create a reviewable package. Publishing is a separate decision.

## Before pushing

1. Check `git status --short`, `git ls-files` and the author identity in `git log -1 --format=fuller`. Use a GitHub-provided private email or an appropriate project identity for future commits.
2. Stage specific files. Run `git diff --cached --check` and `python3 scripts/check-public.py`. Inspect images and GIF frames, binary metadata, examples and logs manually. Never upload the entire working directory.
3. Confirm the license and attribution. Use only files you can distribute. The public screenshots use generated sailboat scenes and app-only captures. The application icon was generated for PhotoPick.
4. In a clean checkout, run `./test.sh -O`. Test your target macOS version on a Mac. Review [remaining validation](../ROADMAP.md).

## Build a candidate

```bash
./scripts/package.sh v2.4.0-beta.1
cd dist/artifacts
shasum -a 256 -c PhotoPick-2.4.0-beta.1-macOS-arm64.zip.sha256
```

The script validates the base version against `Info.plist`, builds for Apple Silicon, checks the ad hoc signature, packages the application with the license and privacy note, unpacks it, compares the executable, and writes a SHA-256 checksum. The beta suffix identifies the package. The app still reports version 2.4.0, build 27.

## GitHub Actions

- [Build and test](../.github/workflows/build.yml) runs on branch pushes, pull requests and manual runs.
- [Package macOS preview](../.github/workflows/release.yml) runs on version tags and manual runs. A non-tag run uses the version from the plist. The outer workflow artifact contains a ZIP and checksum. Select the two inner files if preparing a release.
- Both jobs use read-only repository permissions and require no signing secrets. A local Action configuration check cannot guarantee a hosted runner will behave identically. Inspect the first hosted run before distributing anything.

## Before public distribution

Check the proposed tag, target commit, changelog, OS requirements, known limitations, app signature, archive contents and checksum. An ad hoc build may be blocked by macOS. Complete Developer ID signing, notarization and clean-Mac checks for normal public distribution. If distributing an early build, identify it as a prerelease and disclose its signing status. Do not advise people to disable platform protections.
