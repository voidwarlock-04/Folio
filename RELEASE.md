## Install Folio

Requires an Apple Silicon Mac running macOS 15 or later. Download **Folio-0.1.1-arm64.dmg**, open it, drag Folio to Applications, then eject the disk image. Python and the PDF editing engine are included. No compiler or developer tools are required.

This preview is ad-hoc signed and has **no Apple Developer ID or notarization**. macOS may block the first launch. Check the download against SHA256SUMS before opening. Use a copy of your PDF while testing.

## Changes in 0.1.1

- After an interruption, recover unsaved changes as untitled copies when you next launch Folio. Recovery files contain document data and remain local until saved or discarded.
- **Help → Export Diagnostics** saves a JSON file with recent event times, error categories, numeric codes and system versions. It excludes documents, recovery files, paths and typed text.
- **Help → Report a Bug** opens a blank GitHub issue. Nothing is attached automatically. Review any file before posting it publicly.
- Developers can download the matching dSYM zip separately for crash analysis. You only need the DMG to install Folio.

Folio is distributed under AGPL-3.0-only. The source archive below includes the build scripts. See the bundled notices for third-party software.
