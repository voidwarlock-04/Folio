# Folio

Folio is a macOS PDF editor. Click a paragraph to edit it in place, drag handles to resize images, or combine pages from different files. The interface uses Swift, AppKit and PDFKit. A local Python helper uses PyMuPDF to rewrite page content.

## Download

[Get the Apple Silicon disk image](https://github.com/voidwarlock-04/Folio/releases) for macOS 15 or later. Drag Folio to Applications. The preview includes its own Python runtime and is ad-hoc signed. Apple has not notarized it. See [release notes](RELEASE.md) for details.

## Development build

Tested on Apple Silicon with Swift 6.4 and the Python 3.9 interpreter provided by Apple’s Command Line Tools. Install the tools with `xcode-select --install` if needed. From the repository directory, run

```sh
sh build.sh --test
open build/Folio.app
```

Use an SDK for macOS 26 or newer. The build downloads the dependencies pinned in `requirements.txt` into the app bundle and signs the app locally. It requires an internet connection during installation. Keep the Command Line Tools installed because the app uses `/usr/bin/python3` at runtime. The app is not notarized.

## The workspace

Folio uses native Liquid Glass materials on macOS 26 and later. macOS 15 uses visual effects with the same layout. The system appearance and accessibility settings control the rendering. Use the buttons at the top or **⌘1**, **⌘2**, **⌘3** to switch modes.

- **Read** — Navigate with the page sidebar and its list menu. Open Find with **⌘F**. Click a zoom percentage for presets, or use the corner icon to fit the page. The info button shows document details. Share opens the macOS share picker.
- **Edit** — The T and photo tools edit existing content. Click an empty area to add text or a PNG/JPEG. Choose **Edit → Add Text** or **Add Image** for explicit insertion. Drag side handles to rewrap a paragraph or stretch an image, and corners to scale. Adjust fonts, size, color, alignment, and line spacing in the inspector. **⌘Return** applies the edit and **Escape** cancels. Use the pen for freehand ink and the highlighter on selectable text. The info button controls their color and the pen width.
- **Organize** — Use ⌘-click, Shift-click or ⌘A to select multiple pages. Drag the selection to reorder it or use Option and the left or right arrow key. Insert a PDF or blank page after the selection, rotate clockwise, extract a copy to a new PDF, or delete selected pages. A double-click returns to the chosen page in Read.

Click the filename beside the Folio icon, or use **File → Rename…**. Return confirms the new name and Escape cancels. Folio keeps the PDF extension and checks for an existing filename. A new document opens a save panel so you can choose its folder.

**⌘0** toggles the sidebar. **⌘I** toggles the inspector. At smaller window sizes controls adapt to the available space. Use the View menu for any toolbar items that move into the overflow menu.

## Create and export PDFs

Click the **Convert** arrows in the toolbar or choose **File → Create PDF from Files…**. Select one or more files. Folio opens a combined, unsaved PDF so the source files stay untouched. Review the order in Organize and save the PDF when ready.

- Built-in import reads DOCX, XLSX, PPTX, text from DOC and RTF, basic OpenDocument files, CSV, TSV, local HTML, plain text, Markdown source, common images including HEIC, SVG, PDF, XPS and supported e-books. Animated GIF and WebP import uses the first frame.
- The built-in Office reader reconstructs common paragraphs, tables, images and slide text. Complex themes, charts, linked resources, fonts, hidden content, formula results, fields and pagination can differ. HTML import skips scripts, styles and external resources. Review the converted file before sharing.
- With LibreOffice installed in Applications, choose its optional Office renderer for more complex layouts. Legacy XLS and PPT import requires LibreOffice. The renderer runs locally with a temporary copy and an isolated profile.
- For Pages, Numbers, Keynote or other printable documents, **File → Print to Folio Setup…** adds an optional shortcut in the current user's PDF Services folder. From the original app choose **Print → PDF → Open in Folio**, then use Save As. Use the same setup command to remove the shortcut. The Mac print dialog also offers Save as PDF.

Choose **File → Export PDF…** (⇧⌘E) to export the current PDF including applied edits. Enter page numbers such as `1–3, 7` or leave the field empty for all pages.

- Word and PowerPoint offer editable and page-image versions. Choose page images for exact visual placement. In editable mode Folio rebuilds text and common ruled tables in Word, or places text boxes over a rendered slide background in PowerPoint. Fonts and layout can change.
- Excel creates one worksheet per page. Excel and CSV look for ruled tables, then group nearby words when no table is detected. Check all rows, columns and figures. A PDF rarely contains source formulas, slide animations or document structure.
- Text exports include TXT, basic RTF, XML and an offline HTML viewer with expandable text. On pages without selectable text the optional Vision OCR runs locally. Review recognition results, especially dimensions. PowerPoint puts recognized scan text in speaker notes.
- Choose PNG, JPEG, WebP, BMP, TIFF or SVG for artwork. Multiple pages produce a ZIP. Raster images are limited to 40 megapixels per page. SVG uses outlined text. Some annotation appearances can differ by renderer.

Conversion uses a local helper. A single input and the combined data are limited to 480 MB. Cancel discards pending results. Protected or unsupported files can require printing from the source app. Save a copy of the original before editing.

## Shop drawings

Choose **Edit → T** in the workspace and click the center of a selectable label. Use the zoom percentage menu (up to 1000%) to separate close targets. On large sheets Folio prepares a text index for the current page in memory, zooms in on small labels, and keeps the edited area visible after Apply. Use **⌘9** to fit the sheet again. **Edit → Add Text** inserts a new label in the on-screen reading direction.

Folio handles right-angle page rotations, angled labels, compressed lettering and some custom CAD font encodings. Sheets with a side of at least 1200 points or more than 350 text runs use individual labels instead of automatically joining neighboring lines. When the inspector shows **Original PDF lettering**, Folio has matched a label to its font resource and text drawing commands. Keep its formatting and character count to preserve each original character position. The preview uses the actual vertical size and horizontal scale. Some plotters position each digit individually. For those labels, use the same number of characters. For longer single runs Folio uses the original font widths and measured tracking. Check for collisions when replacing narrow characters with wide ones.

The direct editing path supports mapped single-byte fonts, Identity-H fonts with usable Unicode maps and standard WinAnsi base fonts. An embedded subset can lack characters. Choose a face or explicitly allow substitution when prompted. Other edits may use reflow and estimated metrics. The editor checks for unintended text removal during reflow on dense sheets. Check the saved drawing at high zoom.

**Edit → Edit Linework** selects an independent path near the pointer. Drag a rectangle to select complete paths enclosed by the box. Drag the selection to move it, or drag one endpoint of a single straight line. Use the inspector for color, stroke weight or deletion. Apply with Return and cancel with Escape. The paths remain vector graphics. This edits plotted geometry in a PDF without changing an original CAD project or recalculating dimensions.

**Edit → Replace Outlined Text** lets you drag a box around one horizontal label. Check the blue preview carefully. All fully enclosed independent paths, including unrelated marks, are candidates for removal. Choose **Type Replacement**, type inline, choose the font and adjust the frame. Apply replaces the selected paths with searchable text. Original outlines have no reliable font name, character data or spacing information. The initial size is estimated from the outline height. Use Linework to move or recolor the original outlines without converting them to text.

These tools operate on independent painted paths in page content. They skip clipping paths and shared Form XObjects. Unsupported inline images or complex content can prevent selection. Scanned lettering needs OCR.

## Recovering unsaved work

Folio checkpoints page edits, annotations, applied text and image changes, pending inline text, linework changes, outlined replacements and completed resize gestures. If Folio exits unexpectedly, launch it again. Choose **Recover** for an untitled copy, **Later** to be reminded on the next launch, or **Discard** to delete that recovery copy. Save the recovered PDF under a new name. Folio never writes the recovery file over the original.

Recovery copies include real PDF content and pending text. They live under `~/Library/Application Support/Folio/Recovery` in owner-only directories, separate from diagnostics. These files are not encrypted by Folio. They are removed after a successful save, a normal document close, or confirmed discard. Save regularly. An interrupted write, disk failure or a crash before a checkpoint can still lose edits.

## Reporting a problem

**Help → Export Diagnostics** saves a local JSON report. It includes Folio and macOS versions, CPU architecture, UTC timestamps, event names, fixed error categories and numeric error codes. Folio keeps up to 400 events from the last 14 days in `~/Library/Logs/Folio/Events.json`, pruning when it records new events. It excludes document contents, names and paths, searches, raw errors, recovery copies and system crash reports. Nothing uploads automatically.

**Help → Report a Bug** opens [a new GitHub issue](https://github.com/voidwarlock-04/Folio/issues/new). Include what you expected, the steps to reproduce it, and what happened. Issues are public. Review your diagnostics before attaching them and avoid sharing sensitive PDFs.

## Limitations

Use Save As and check the result before replacing an original. Paragraph detection works best on left-aligned text with a consistent style. Mixed fonts, complex layouts and subset fonts can limit editing. Helvetica substitution is optional. Scans require external OCR. Encrypted PDFs are unsupported. Editing can invalidate digital signatures.

## Development

The build script exercises grid operations, image placement, text formatting, ink, highlighting, search, sharing preparation, PDF serialization and native window checks with `--test`, then runs `test_editor.py` and `test_conversion.py` on generated documents. Run in a logged-in macOS desktop session. The support test exits a child process without a normal close, restores synthetic documents in the parent, then checks retention, permissions and diagnostic exports. It uses an isolated temporary directory.

For a standalone Apple Silicon release, run `sh release.sh` with Python 3.12 and the macOS Command Line Tools. The build compares the signed executable UUID with the generated Swift dSYM and checks the line table before packaging. The release workflow keeps the matching disk image, dSYM zip and SHA256SUMS together. Increment the version in Info.plist and update RELEASE.md before releasing. To investigate a crash, unzip the symbols for that exact release and compare `dwarfdump --uuid Folio.app.dSYM` with the Folio image UUID in the macOS crash report. A different build of the same version can have a different UUID.

Build products live in `build/`. Keep test documents synthetic and exclude personal files from contributions.

## License

Folio is licensed under the [GNU Affero General Public License version 3 only](LICENSE) (AGPL-3.0-only). The build fetches [PyMuPDF 1.25.5](https://pypi.org/project/PyMuPDF/1.25.5/) from Artifex under its open-source AGPL license. See the [upstream source](https://github.com/pymupdf/PyMuPDF/tree/1.25.5).

The release includes [FontTools](https://github.com/fonttools/fonttools) for font collection support. Its license and notices are included in ThirdParty.txt in the app bundle.
