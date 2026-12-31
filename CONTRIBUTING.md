# Contributing to Safe Clean Mac

## Before submitting a change

Read [the project instructions](AGENTS.md), [native development guide](native/README.md) and [upgrade restrictions](UPGRADE.md). The application handles local files: changes to scanning, selection, preflight, moving to Trash, recovery and data migrations must preserve the safety boundaries described in the [README](README.md).

## Reporting a problem

Please include:
- Safe Clean Mac version and build, macOS version, and Apple Silicon or Intel.
- Steps to reproduce, expected behavior, and actual behavior.
- Whether the operation was a scan, review, cleanup, recovery or upgrade.
- A minimal reproduction with disposable test files, if appropriate.

Do not upload real scan plans, operation databases, personal file paths, credentials, logs containing private data, or sensitive screenshots. Redact identifying information in error messages. If a problem may compromise file safety or expose sensitive information, avoid publishing exploitable details; contact the maintainer through a private channel if available.

## Developing and testing

Use a full clone on a supported Apple Silicon Mac with the Apple Command Line Tools. Upgrade tests need historical commits and will not run correctly from a shallow clone or source archive. Do not use real user scan results as test fixtures.

```bash
bash scripts/test-native.sh
bash scripts/test-model.sh
bash scripts/build-ui-preview.sh
```

The UI preview uses synthetic data and does not take over existing app data. The graphical window tests require a graphical macOS session:

```bash
bash scripts/test-model.sh --windows
```

The existing [macOS workflow](.github/workflows/macos.yml) checks native and model tests, builds a testing DMG, and verifies icon, package and checksum information. For any skipped check, explain why; do not report a test as passed unless it ran successfully. Changes to release packages need the corresponding version/build, documented download paths and matching checksum, as described in the project instructions.

## Pull request checklist

- Explain the user-visible problem and the proposed resolution; keep the scope focused.
- Document how the change was tested and list remaining verification limits.
- Update relevant usage instructions, version references and limitations if they change.
- Keep generated build output, local data, caches and temporary fixtures out of the commit.
- Preserve explicit user confirmation and recoverability; do not claim caches are always disposable.

Do not publish a release, change tags or bypass repository checks as part of an unrelated contribution.
++ b/README.md
欢迎提交真实问题及改进，参见 [贡献与问题反馈指南](CONTRIBUTING.md)。

