# Project Instructions

## README And GitHub Delivery

- Before every requested GitHub push, review and update the root README to match
  the changes being delivered. Update related desktop, native, upgrade, and change
  notes when their instructions or limitations have changed.
- Verify the application version and build against `native/Info.plist` and
  `AppDataVersion`. Check supported platforms, current features, usage, package
  paths, checksums, upgrade guidance, and known limitations.
- Distinguish local validation, a Git commit, a remote push, and a GitHub Release.
  Do not claim that an upload or Release succeeded based on local files alone.
- When distributing a DMG, include its verified checksum and update download
  links and distribution instructions in the same delivery as the code. Do not
  leave statements that packages are Release-only when using `packages/`.
- Do not upload all of `dist/`, private keys, credentials, personal paths or
  operation records, local databases, logs, caches, or temporary test fixtures.
- Commit and push only when authorized. Tags, PRs, and Releases require their
  own authorization; permission to push does not imply permission to create them.
- Verify the remote branch commit and package files after pushing. If approval,
  quota, authentication, or branch protection blocks delivery, report the actual
  local/remote state and the blocker. Never bypass approval restrictions.

## Safety

- Preserve the supported scan roots, explicit selection, final confirmation,
  identity and policy checks, durable journals, and recoverable Trash behavior.
- Never promise that cache files are always disposable, that logical size equals
  reclaimable space, or that cleanup is absolutely risk-free.
- File-operation tests must use specifically created disposable fixtures, not
  real user scan results. Keep the isolated UI preview free of personal data.
