## Install Folio

Requires an Apple Silicon Mac running macOS 15 or later. Download **Folio-0.3.0-arm64.dmg**, open it, drag Folio to Applications, then eject the disk image. Python and the PDF editing engine are included. No compiler or developer tools are required.

This preview is ad-hoc signed and has **no Apple Developer ID or notarization**. macOS may block the first launch. Check the download against SHA256SUMS before opening. Use a copy of your PDF while testing.

## Changes in 0.3.0

- Use **File → Create PDF from Files…** to combine modern Office documents, text, spreadsheets, images, PDFs and other supported files. Built-in readers prioritize common content. Legacy XLS and PPT require a local LibreOffice installation. For printing from other apps, use **File → Print to Folio Setup…**.
- **File → Export PDF…** supports Word, Excel, PowerPoint, CSV, RTF, TXT, XML, offline HTML and image formats including SVG. Select individual pages or ranges. Multi-page image exports use ZIP.
- Word and PowerPoint let you choose editable text or page images. Optional on-device recognition reads scans. Check fonts, tables and numbers. PDF conversion cannot recover the complete source layout, spreadsheet formulas or slide animations.
- The text tool reuses the original font, size, scale and glyph positions for supported same-length drawing labels. Additional characters use measured tracking when possible. Missing glyphs or unsupported encodings can still require another font.
- Choose **Edit → Edit Linework** to select a path or drag around a group. Move, recolor or delete it, adjust stroke weight, or drag the endpoints of an independent straight line.
- Choose **Edit → Replace Outlined Text** and drag around one horizontal label. Review all highlighted paths before choosing **Type Replacement**. Select a font and type inline to replace those paths with searchable text. The original font information is lost when letters become outlines.
- Undo and local draft recovery cover both new tools. Use a copy of the PDF and check the result. Clipping paths, shared Form XObjects and scanned pixels are outside the vector tools’ scope.

## Included from 0.2.1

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
