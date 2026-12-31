# Folio

Folio is a macOS PDF editor. Click a paragraph to edit it in place, drag handles to resize images, or combine pages from different files. The interface uses Swift, AppKit and PDFKit. A local Python helper uses PyMuPDF to rewrite page content.

## Download

[Get the Apple Silicon disk image](https://github.com/voidwarlock-04/Folio/releases/tag/v0.1.0) for macOS 15 or later. Drag Folio to Applications. The preview includes its own Python runtime and is ad-hoc signed. Apple has not notarized it. See [release notes](RELEASE.md) for details.

## Development build

Tested on Apple Silicon with Swift 6.4 and the Python 3.9 interpreter provided by Apple’s Command Line Tools. Install the tools with `xcode-select --install` if needed. From the repository directory, run

```sh
sh build.sh --test
open build/Folio.app
```

The build downloads a pinned PyMuPDF wheel into the app bundle and signs the app locally. It requires an internet connection during installation. Keep the Command Line Tools installed because the app uses `/usr/bin/python3` at runtime. The app is not notarized.

## Editing

- Choose **Edit Text** and click horizontal text. Drag the side handles to wrap words or the corners to scale the type. Press **⌘Return** to apply or **Escape** to cancel.
- Choose **Edit Image** to resize, replace or delete an embedded bitmap. Use **Add Image** for PNG and JPEG files.
- Use **Select** to highlight text. Look under **More** for page commands in narrow windows.

## Limitations

Use Save As and check the result before replacing an original. Paragraph detection works best on left-aligned text with a consistent style. Mixed fonts, complex layouts and subset fonts can limit editing. Helvetica substitution is optional. Scans require external OCR. Encrypted PDFs are unsupported. Editing can invalidate digital signatures.

## Development

The build script runs PDF serialization and native window checks with `--test`, then runs `test_editor.py` on a generated PDF. Run in a logged-in macOS desktop session. Build products live in `build/`. Keep test documents synthetic and exclude personal files from contributions.

## License

Folio is licensed under the [GNU Affero General Public License version 3 only](LICENSE) (AGPL-3.0-only). The build fetches [PyMuPDF 1.25.5](https://pypi.org/project/PyMuPDF/1.25.5/) from Artifex under its open-source AGPL license. See the [upstream source](https://github.com/pymupdf/PyMuPDF/tree/1.25.5).
