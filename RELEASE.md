## Install Folio

Requires an Apple Silicon Mac running macOS 15 or later. Download **Folio-0.2.1-arm64.dmg**, open it, drag Folio to Applications, then eject the disk image. Python and the PDF editing engine are included. No compiler or developer tools are required.

This preview is ad-hoc signed and has **no Apple Developer ID or notarization**. macOS may block the first launch. Check the download against SHA256SUMS before opening. Use a copy of your PDF while testing.

## Changes in 0.2.1

- Click the document name beside the Folio icon or choose **File → Rename…**. New documents prompt for a save location.
- Edit small selectable labels on large, rotated drawings. The text tool zooms to the label and supports angled text, condensed lettering and embedded symbol fonts with a usable character map.
- The active sheet is indexed locally in memory. Folio checks nearby glyphs when removing the original label. Tightly overlapping text can still be rejected. Scans, linework and text drawn as vector outlines cannot be rewritten with the text tool.
- Fixed stale PDFKit tile draws during page changes and corrected resize handle alignment when zoomed in.

## Included from 0.2.0

- A new Read, Edit and Organize workspace with native Liquid Glass on macOS 26+, a visual effect fallback on macOS 15 and a compact toolbar for small windows.
- Find, page navigation, zoom presets, document information and native sharing.
- Inline text creation and editing, typography controls, image placement and replacement, pen and highlighter.
- Multi-page drag reordering, rotation, insertion, extraction, deletion and undo.
- Recovery and privacy-preserving diagnostics from 0.1.1 remain available. Keep a copy of the original while testing complex layouts. Scanned text requires external OCR.
- A matching dSYM archive for developers is attached separately.

Folio is distributed under AGPL-3.0-only. The source archive below includes the build scripts. See the bundled notices for third-party software.
