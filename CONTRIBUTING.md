# Contributing to PhotoPick

中文或英文反馈都欢迎。请用可公开的合成样片复现，移除路径、人物、地点、序列号和客户信息。请勿公开上传实际图库、回写备份或交付清单。

## Local setup

Use an Apple Silicon Mac with a current Xcode installation, Swift and Python 3. Run these commands from the repository root.

```bash
./test.sh -O
./build-app.sh
open "dist/选片.app"
```

The default suite builds its own fixtures in temporary directories. For longer local checks, use `PHOTOPICK_SCALE=1 PHOTOPICK_STRESS=1 ./test.sh -O`. This creates thousands of temporary files. Optional camera tests read `canon.CR2`, `nikon.NEF` and `portrait.jpg` from the directory named by `PHOTOPICK_FIXTURES`. Use disposable, permissioned samples and keep them outside the repository. See [the Chinese guide](docs/guide.zh-CN.md) for fixture details.

To reproduce the hosted macOS test configuration, run `./test.sh -O -j 3 -D PHOTO_PICK_CPU_ONLY`. This runs the same assertions with one analysis worker and CPU-based Vision requests. Regular local tests and the shipping app use the system defaults.

## Before a pull request

1. Describe the failing workflow, expected outcome and minimal reproduction. Include macOS version, chip, file type, and whether a sidecar or paired file exists.
2. Keep the change focused. For anything touching marks, metadata or files, test cancellation, undo, external changes and the scope of modified files. Add a regression check under `Tests/`.
3. Stage only the intended files. Run `git diff --cached --check` and `python3 scripts/check-public.py`. The script checks the Git index and local documentation links. It cannot inspect the meaning of screenshots or detect every secret.
4. Review the diff, including images, by hand. Update both READMEs and the changelog if users will see a change. Contributions are distributed under the [MIT license](LICENSE).

For sensitive reports, use private vulnerability reporting on GitHub if enabled. Otherwise request a private channel without posting sensitive details. See [Privacy](PRIVACY.md).

## Automation

Branch pushes and pull requests run the default suite and verify the app. Version tags and manual packaging runs produce a ZIP and checksum as workflow artifacts. Neither workflow publishes a release. See [release checks](docs/releasing.md).
