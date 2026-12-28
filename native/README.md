# macOS desktop preview

Current build: [0.7.0 Preview 1, build 9](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.7.0-preview.1), Apple Silicon, macOS 13+.
[Download instructions](../README.md#下载与安装) · [Repository DMG and SHA-256 file](../packages/v0.7.0/).
See [validation](../VALIDATION_V0.7.0.md) and [upgrade limits](../UPGRADE.md).
Starting the full app can adopt the existing store and set minimum writer build 9.
Use the separate UI preview to try the interface without adopting real data.

Previous release: **0.6.0 Preview 1, build 8**.
[GitHub pre-release](https://github.com/linmumu0205/safe_clean_mac/releases/tag/v0.6.0-preview.1) and
[repository copy](../packages/v0.6.0/) include the Apple Silicon DMG and SHA-256 file.
GitHub pre-releases `v0.4.0-preview.1` and `v0.4.1-preview.1` now provide the
original verified DMGs and checksums. This remains an unsigned-by-Developer-ID preview.

0.7.0 adds a native, resizable browsing window per main scan.
Only browsing moved out of sheets. Cleanup and restoration still require
explicit review. A sidebar reveal requests activation before deminiaturizing;
key focus is restored after AppKit finishes the transition. Window shortcuts
are local to the event's key window and suppressed for attached reviews.
On a Mac with a graphical session, run `bash scripts/test-model.sh --windows`
to check the window lifecycle and render synthetic light/dark layouts under
`dist/workspace-*.png`. This test is separate from headless model tests.

0.6.0 separates selection from execution. Page and match selection include all
current candidates; Shift extends over displayed rows only. ReviewPlan freezes
the full selection, groups by owner, absolute parent and risk, and omits personal
groups unless explicitly included for this review. Unknown items are included.
ReviewSession restarts preflight on opt-in changes, discards late results and
only submits a CheckedReview. The execution lease revalidates the same subset.
Settings persist appearance, grouping, sorting and page size, never consent.
See [local checks](../VALIDATION_V0.6.0.md).

0.5.0 introduced per-file risk rules, manual review for unknown and sensitive-looking files,
cancellable preflight and checked batch restore. ReviewSafety.swift separates policy,
evidence and restoration eligibility from the views. History refresh is read-only.
The app requests accessibility announcements for state changes; spoken output
depends on macOS settings. See [validation](../VALIDATION_V0.5.0.md).

0.4.1 added scoped bulk selection, 50/100/200-row presentation pages, page jumps,
and bottom-aligned statistics. This is not database pagination. Historical 0.4.1 package
and regression evidence: `../VALIDATION_V0.4.1.md`; historical 0.4 measurements
below remain historical, not new performance claims.

## Desktop architecture

| Module | Responsibility |
| --- | --- |
| `WorkspaceWindow.swift` | Native browsing window, session-local frame reuse, search, modal navigation guard and batch handoff |
| `WindowCommands.swift` | Local key dispatch, text editing and IME isolation, key-window and transition guards, menu validation |
| `ScanCore.swift`, `CoverageViews.swift` | Explicit discovery/scan coverage, bounded error detail, no extrapolation |
| `FileQuery.swift` | Revision-owned sort indexes, cooperative cancellation inside sorting/filtering |
| `FileQueryModel.swift`, `FileReviewView.swift` | Debounce, generation guards, directory summaries, page and match selection, single-step undo |
| `SelectedFilesView.swift`, `ReviewSafety.swift` | Grouped global review, explicit per-group opt-in, automatic preflight and safe Return default |
| `CleanupBatch.swift` | Immutable selection, per-item durable outcomes, counters, stop boundaries, interrupted record reconciliation |
| `BatchViews.swift` | Actual event progress, disjoint counters, item results and associated operation IDs |
| `BatchLifetime.swift` | All-window termination registry, stop-then-close/quit, wait for current file completion |

Batch records live in `Operations/Batches/<UUID>/`: `Selection.json` is immutable,
`Summary.json` is the batch state, and `<operation UUID>.json` is each item outcome.
An absent item record means pending, not success. A persisted in-flight item with
missing file intent means attention, not an inferred successful move. Reopening
never resumes pending work. File journals remain authoritative. SQLite and file
operation payloads remain at schema 1; compatibility reader generation is now 3.
Selection format 1 still means cleanup. Format 2 means a separate restoration
attempt with original operation IDs, Trash snapshots and destination directory
identities. Counters refer to that attempt only. A missing adopted database blocks
startup; a fresh installation provisions the empty operation store at adoption.
All new writes use the existing compatibility gate and durable private-file helper.

Cancellation is cooperative: workers cannot forcibly interrupt an OS filesystem
call. A cleanup stop never cancels a native move or journal commit mid-file.
The UI query model retains the last result read-only during updates. List chunks
are presentation chunks, not storage pagination; candidates remain in memory.
Path sets and snapshot maps are constructed with the candidate revision on the
worker, not re-hashed by the file review view for every keystroke. Modal Escape
maps to a normal safe response, not an aborted nested termination loop. Once a
quit is confirmed, other windows cannot start new cleanup batches while waiting.

Additional validation:

```bash
bash scripts/benchmark-v050.sh
bash scripts/build-ui-preview.sh
```

The benchmark pins the published 0.4.1 writer at `57a451e`, creates dedicated
10k/100k empty-file fixtures under dist and separately times synthetic metadata.
See `../VALIDATION_V0.5.0.md` for comparisons and limitations.

The isolated UI preview includes actual review controls and cleanup and restore states;
it never invokes real cleanup or production migration. Its display preferences use a separate bundle ID.
It opens the real application grouping controls with synthetic candidates.

This native SwiftUI application is a desktop testing milestone.
It scans, reviews selected files, moves confirmed selections to Trash, and offers
single or batch restoration from operation history. The Python and shell tools remain
separate legacy implementations and are not invoked by this application.

## Build

The project icon is generated artwork stored in `Assets/AppIcon-source.png`.
`scripts/build-icons.sh` creates the full `.icns` representation set and packaging
embeds it in the app resources. Design prompts and provenance are documented in
`Assets/README.md`. A 64-pixel rendering and the live sidebar icon were inspected.

On an Apple Silicon Mac with Apple Command Line Tools installed:

```bash
bash scripts/build-macos.sh
```

Outputs in `dist/`:

- `Safe Clean Mac.app`
- `SafeCleanMac-0.7.0-preview-arm64.dmg` and its `.sha256` file (local build output)

The previous verified repository copy and checksum live in `../packages/v0.6.0/`.

The DMG contains the app and a shortcut to Applications. The application
requires macOS 13 or later and does not require Python or a local web server.
The default build targets Apple Silicon.

Set `SAFE_CLEAN_ARCH=x86_64` to cross-build a separate Intel package. An Intel
package build does not prove Intel runtime compatibility; that still needs a
real Intel test machine.

## Distribution status

Build 4 introduces `UpgradeSupport.swift`: application/build/data versions are
separate; startup validates existing JSON, preferences and SQLite payloads under
the operation lease, backs up known data before adoption, then registers database
`user_version=1` transactionally. Existing payload/plan schema v1 is unchanged.
SQLite online backup captures committed WAL records; the backup is converted to
a standalone DELETE-journal database. Private backup manifests carry SHA-256.
An atomic pending marker blocks ordinary store access until migration completes.
Interrupted preparation verifies and reuses its backup. Unknown reader/writer or
database versions are refused, never reset. UI gating supplements store/executor
guards; it does not replace them.

The released 0.2 binary and earlier build 3 have no compatibility protocol.
The new code cannot stop those binaries from writing after a shared lock is
released. Users must quit old versions before upgrading; downgrade is unsupported.
Backups contain metadata/records, not trashed file bytes, and are never restored
over live history automatically. See [upgrade guide](../UPGRADE.md).

Core tests compile writers against pinned commits `0c6f5a4`, `499cece`, `57a451e`, `8e95335` and `4e1b0be`,
then validate old plans, mixed SQLite/JSON history, restoration, live WAL backup,
three subprocess abrupt-exit stages, write/space failure injection, tampered
backups and future-version refusal. Preferences are exported from the old writer
and imported into an isolated suite, not assumed shared across CLI processes.

The build uses an ad hoc signature for local testing. It is not a Developer ID
signed or Apple-notarized public release. Gatekeeper behavior on a downloaded
copy is not equivalent to launching a locally built app.

## Release tooling

The default `--preview` build uses an ad hoc signature. To prepare a signed,
notarized package after configuring a Developer ID Application certificate and
a `notarytool` Keychain profile:

```bash
SAFE_CLEAN_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
SAFE_CLEAN_NOTARY_PROFILE='safe-clean-notary' \
bash scripts/build-macos.sh --release
```

The release path signs with hardened runtime, submits the signed DMG, requires
an Accepted result, staples and validates the ticket, then emits a SHA-256 file.
Credentials stay in Keychain. A timeout is not a rejection: inspect the recorded
submission in Apple's service before submitting again. This release path has
not been exercised with real credentials on this machine.

Verify package layout and embedded app integrity without installing it:

```bash
SAFE_CLEAN_EXPECTED_VERSION=0.7.0 SAFE_CLEAN_EXPECTED_BUILD=9 \
  bash scripts/verify-dmg.sh dist/SafeCleanMac-0.7.0-preview-arm64.dmg
(cd dist && shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256)
```

The verifier mounts read-only and checks the app executable, plist, signature
integrity, and Applications shortcut, then unmounts. It does not launch the app
or establish Gatekeeper acceptance. `.github/workflows/macos.yml` runs core
tests, preview packaging, and this verifier; it uploads a testing artifact, not
a GitHub Release. Check the Actions runs for the exact branch and tag commit.

An optional second argument copies the app to a separate installation directory,
refuses to overwrite an existing app, and verifies the copied bundle against the
mounted original:

```bash
SAFE_CLEAN_EXPECTED_VERSION=0.7.0 SAFE_CLEAN_EXPECTED_BUILD=9 \
  bash scripts/verify-dmg.sh dist/SafeCleanMac-0.7.0-preview-arm64.dmg "$(mktemp -d "$PWD/dist/install-test.XXXXXX")"
```

For 0.7.0 the mounted copy was compared with the local app and verified without
launching it. GUI validation used only the isolated synthetic preview. This is
not a clean-machine or downloaded Gatekeeper acceptance test. CI checks copying
but does not run GUI automation.

## Scan semantics

### 0.3.0 explainable review

`CandidateRules.swift` contains versioned local explanations and conservative
ownership matching. `ApplicationCatalog.swift` discovers app metadata on a worker;
SwiftUI rendering does not enumerate apps. `CandidateIndex` caches explanations
by exact root/directory and precomputes application/category groups. Unknown owners
remain explicitly unknown; a missing installed app is not orphan evidence.

`IgnorePolicy.swift` owns versioned `IgnoreRules.json`, component-boundary matching,
private persistence and corruption refusal. Policy updates share the operations
lease with cleanup. Existing UserDefaults area exclusions are retained and
validated. Scan and saved-plan review use current policy; cleanup reloads it
inside the operation lease, including immediately before moving. Restoration
does not consult cleanup ignores. Removing an ignore never selects files.

`CandidateModel.swift` prepares filtered results and cached grouping off-main,
and prunes protected selections. `CandidateViews.swift` provides application
grouping, explanation/action sheets and ignore management. A uniform app glyph
is intentional, not an unimplemented icon lookup. The plan schema remains v1:
ownership is derived on load, not trusted as stored authorization.

```bash
bash scripts/test-model.sh
bash scripts/benchmark-native.sh
```

Model tests compile with `SAFE_CLEAN_UI_PREVIEW`, use in-memory fixtures and never
enable filesystem actions. The visual checker uses the same flag and a separate
bundle ID; ignore changes affect its in-memory fixtures only. Developer preview
sources are not part of the production app build.

Benchmark logs are written under `dist/validation/`; real user paths are not
included. It compares 10,000 temporary files with published commit `0c6f5a4`.
Application metadata is injected, so this does not measure discovery of installed
apps, real-world permission failures or cold-disk performance. See
`../VALIDATION_V0.3.0.md` for measured results and remaining limitations.

The desktop UI uses a persistent sidebar, summary counters, searchable category
filters, and per-area file review. Scope and operation-history windows share the
same typography, spacing and adaptive accent color. Management UI is separated
into `ManagementViews.swift`; formatting and shared states live in
`Presentation.swift`. The synthetic preview exposes a refresh counter for scope,
history and plans so shortcut routing can be checked without reading user data.

To build the isolated history UI checker:

```bash
bash scripts/build-ui-preview.sh
```

Open `dist/Safe Clean UI Preview.app`. This executable has a separate bundle ID,
labels its data as fixtures, and disables all model file operations at compile
time. Its source and fixture entry point are excluded from production packaging.
The appearance toggle affects only that checker, not system preferences.

- Automatically discover known cache/log roots and container cache roots.
- Keep the age threshold conservative: 30, 60, or 90 days.
- Report file counts and logical bytes, sorted by candidate bytes per area.
- Reject roots redirected by symbolic links; skip symbolic links during scans.
- Show partial results on access errors or cancellation.
- Save excluded scan areas in application preferences. Exclusions also prevent
  cleanup from an older scan result; they do not block restoration of files
  already moved to Trash. Use the Scan Scope window to change included areas.
- Age eligibility does not establish that a file is safe to remove.
- Logical file sizes do not predict actual APFS space recovery.
- Candidates carry device/inode, size, and nanosecond modification/change time
  snapshots. Revalidation rejects changed or redirected files. These checks
  alone do not make a later path-based move race-free.

## Saved scan plans

The desktop window can save a scan plan and revalidate the most recent saved
plan, including after restarting the app. Plans live in
`~/Library/Application Support/Safe Clean Mac/Plans/`. They contain local paths
and metadata; plan files have owner-only read/write permissions. Saving a plan
does not clean anything or authorize later deletion.

Plans currently use versioned JSON files. Publishing is atomic and refuses to
overwrite an existing ID. A corrupt history file is reported as a read failure.
The candidate window shows 50/100/200 matching files per page with path
search and explicit checkboxes. Selections start empty. Cleanup requires a frozen
review, preflight and confirmation. History supports single and batch restoration. New operation records use
SQLite transactions in `Operations/operations.sqlite3`, with WAL, FULL
synchronization, and macOS fullfsync enabled. The database is owner-readable and
owner-writable only. Legacy JSON records remain readable and are not deleted;
SQLite updates take precedence by operation ID. Scan plans themselves still use
JSON. The saved-plan browser lists metadata without retaining all candidate arrays
in memory. Loading a plan rechecks identity, age, current allowlisted areas and
exclusions before rebuilding actionable results. It does not execute cleanup.
Core tests cover metadata listing, valid rehydration, changed files, out-of-scope
files and age eligibility. A real saved plan was loaded read-only in the GUI:
46,893 candidates passed, four were skipped, and the browser returned to results.

Cleanup now presents a per-file result report and removes successfully handled
candidates from current scan counts/bytes. Core tests verify count updates and
unknown-path handling. All-success and partial-failure report layouts were
inspected in the isolated read-only UI checker, without cleaning real files.

Cleanup, restore and interruption reconciliation also hold a shared per-store
process lock. Concurrent windows/processes receive a busy error before mutation.
The lock uses a non-symlink regular file owned by the current user; its mere
presence does not mean an operation is active. The OS releases the descriptor
lock on process exit. Tests cover concurrent acquisition refusal, release and
reacquisition, blocked mutation, and recovery after subprocess abrupt exit.

## Execution engine status

`CleaningExecutor.swift` now provides per-file operation journals, root checks,
immediate snapshot revalidation, a native Trash adapter, and restoration that
refuses occupied destinations. State is written before filesystem mutation.
Prepared/restoring records can indicate interruption and must not be retried
blindly. Trash snapshots reject modified files on restoration.

Tests inject a temporary trash directory and never trash existing user files.
`bash scripts/test-native.sh --system-trash` additionally exercises the native
Trash adapter with a newly created disposable fixture and restores its content.
Native cleanup and restore source URLs are retained as Objective-C file
reference objects inside a small bridge (`NativeFileReference.h/.m`). The bridge
checks identity against an open file descriptor and avoids Swift URL bridging
before invoking Foundation. References live only for one operation and are never
persisted. Tests rename a selected file and place a replacement at its old path:
native movement and system Trash preserve the selected identity and leave the
replacement untouched. Restoration rechecks the selected Trash reference and the original parent,
then uses renameatx_np with RENAME_EXCL relative to an open destination directory.
Unlike the earlier experiment it does not open the Trash directory to move a file.
A changed destination parent is rejected. Source name replacement between the last
identity check and the syscall, in-place writes and physical power loss remain limits.
Process-interrupted moves and restores can be reconciled by identity.
When the destination was not journaled, recovery inspects only immediate Trash
children, caps inspection at 10,000 items, and requires a unique device/inode,
size, and modification-time match with an absent source. Known Trash snapshots
are revalidated before reuse. Ambiguous records remain blocked for manual
inspection; no automatic filesystem mutation happens during reconciliation.
These tests model process interruption, not power-loss durability.

The initial Swift-only file-reference experiment was reverted after a bridged
URL became path based. The retained Objective-C implementation replaces that
experiment and passes shared-bridge and native Trash tests. This is not a claim
of immunity to every concurrent filesystem mutation.

The core suite also starts five independent subprocesses. Each exits immediately
with a live SQLite connection/WAL at a specific mutation boundary. The parent
reopens the journal, reconciles the operation, and checks exact fixture content
and absence of stranded files. Covered boundaries are prepared intent, move
before destination logging, destination logging before completion, restore intent,
and restore completion before final logging. These are deterministic abrupt-exit
tests, not physical power-cut tests or SIGKILL stress tests.

## Core validation

```bash
bash scripts/test-native.sh
```

The tests use disposable temporary files. They cover allowlisted root discovery,
age filtering, symlink exclusion, snapshot serialization, changed/replaced files,
symlink replacement, redirected roots, cancellation, plan persistence,
reloading history, exclusive saves, and private file permissions.

Desktop directory enumeration runs synchronously on a utility work queue with a
lock-protected explicit cancellation token. A generation ID rejects stale scan
callbacks after a restart. Progress sends
only counters to the main queue; candidate arrays are transferred on completion.
Tests cancel an active 1,200-file scan after a progress callback and verify that
the partial result stops early while a full run retains every candidate.
Desktop checks verified two consecutive start/stop cycles after this scheduling
change. File review checks covered empty default selection, selected-byte totals,
clear selection, search, name sorting, and (historically) increasing the displayed batch from
300 to 600. Current builds use pages. No real files were cleaned during these UI checks. Individual OS filesystem calls still
cannot be forcibly cancelled mid-call.

## Remaining release work

1. Scanning and identity checks are now independent source modules, tested
   without launching the GUI. A package/project target structure is still pending.
2. File identity snapshots and SQLite operation journals are implemented;
   scan plans still use versioned JSON. Plan browsing and revalidation are implemented;
   continue corruption and migration coverage as schemas evolve.
3. Selected-item cleanup, native Trash, collision refusal and process-interruption
   reconciliation are implemented. Harden concurrent path replacement before
   treating this as a public stable release.
4. Continue inaccessible-directory, large-tree and concurrent-mutation testing.
   Existing tests cover symlink replacement, duplicate execution, restore
   conflicts, corrupt databases and five subprocess exit windows.
5. Application identity assets are integrated; continue accessibility verification, desktop UI tests,
   Intel builds if supported, and clean-machine installation tests.
6. Configure Developer ID signing, notarization, stapling, and release automation.

This remains a preview. Stable release still requires the remaining
recovery, concurrency, installation, accessibility, and signing checks.
