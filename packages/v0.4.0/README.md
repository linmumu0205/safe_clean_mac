# 0.4.0 Testing Package

Version: 0.4.0, build 5. Apple Silicon, macOS 13 or later.

This is the same DMG validated locally, distributed through the repository after
explicit user approval. It is ad hoc signed, not Developer ID signed or notarized,
and is not a stable release. The subsequently authorized GitHub pre-release and
tag are `v0.4.0-preview.1`; Release assets use these same verified bytes.

Verify before opening:

```bash
shasum -a 256 -c SafeCleanMac-0.4.0-preview-arm64.dmg.sha256
```

Expected SHA-256:

```text
a733934acede04d97c08a20d0cf96181fcd5cd00d2706138082c073319ad6149
```

See [validation](../../VALIDATION_V0.4.0.md) and [upgrade guidance](../../UPGRADE.md).
The package contains the application and an Applications shortcut, not user data,
operation journals, logs, or build caches. Never disable system protections to run it.
