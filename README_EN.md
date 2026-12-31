# Safe Clean Mac — English quick start

[简体中文](README.md)

Safe Clean Mac is a local, open-source macOS cleanup utility. The native SwiftUI app scans known cache and log locations, shows individual candidates, and moves explicitly selected items to the system Trash only after preflight and confirmation. It does not promise that every cache is safe to remove or that logical file size equals reclaimable space.

## Install the current preview

**Version 0.7.0 Preview 1 (build 9)** — Apple Silicon, macOS 13 or later. Intel Macs have not been validated. Python and a local web service are not required for the desktop app.

1. Download the [DMG](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.7.0-preview.1/SafeCleanMac-0.7.0-preview-arm64.dmg) and its [SHA-256 file](https://github.com/linmumu0205/safe_clean_mac/releases/download/v0.7.0-preview.1/SafeCleanMac-0.7.0-preview-arm64.dmg.sha256) to the same folder.
2. In Terminal, change to that folder and verify the download:

   ```bash
   shasum -a 256 -c SafeCleanMac-0.7.0-preview-arm64.dmg.sha256
   ```

3. If the verification reports `OK`, open the DMG, drag Safe Clean Mac.app into Applications, eject the DMG, and open the app.

The preview is ad hoc signed and is not Developer ID signed or notarized by Apple. Do not disable Gatekeeper, remove quarantine attributes in bulk, or use `sudo` to force the app to run. If you prefer to inspect and build from the source, see the [native build guide](native/README.md). Before replacing an earlier version, quit all older instances, back up important data, and read the [upgrade and downgrade restrictions](UPGRADE.md).

## Safely try the workflow

1. Review the scan scope and exclude locations you do not want scanned.
2. Choose an age threshold (30, 60 or 90 days) and start a scan. Scanning does not move files. An interrupted or restricted scan is incomplete.
3. Inspect individual results and choose a small batch. Nothing is selected by default. Logs can contain useful troubleshooting evidence; derived data may need to be rebuilt. Some candidates have uncertain purpose.
4. Review the selection and preflight results, then explicitly confirm the move to Trash. The app does not permanently delete files or automatically empty Trash.
5. Review the operation results. If needed, use History and Recovery to review and confirm restoration; existing destination files are not overwritten.

Moving items into Trash does not immediately free disk space. Recovery depends on the operation records, Trash contents and permissions; it is not a substitute for backups. A possible error or interrupted batch needs review, not blind retry.

The app stores local paths and operation metadata on your Mac. Do not share or publish personal operation records. See the [Chinese desktop guide](README_DESKTOP.md) for detailed controls, [release notes](RELEASE_NOTES_V0.7.0.md) for changes, and [validation records](VALIDATION_V0.7.0.md) for tested scope and limitations.

## License

[MIT License](LICENSE).
