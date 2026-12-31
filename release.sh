#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(uname -m)" = arm64
export MACOSX_DEPLOYMENT_TARGET=15.0
python3 -m venv build/release-env
. build/release-env/bin/activate
python -m pip install -r requirements.txt pyinstaller==6.14.2
python test_editor.py
stage=$(mktemp -d)
app="$stage/Folio.app"
res="$app/Contents/Resources"
mkdir -p "$res" "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
plutil -insert CFBundleShortVersionString -string 0.1.0 "$app/Contents/Info.plist"
plutil -insert LSMinimumSystemVersion -string 15.0 "$app/Contents/Info.plist"
cp Folio.icns LICENSE RELEASE.md "$res/"
python -m PyInstaller -y --onedir --name engine --collect-all pymupdf --distpath "$res" --specpath build --workpath build/freeze edit.py
python - <<'PY' > "$res/ThirdParty.txt"
import sys,sysconfig,pathlib
print("CPython",sys.version,"https://www.python.org/downloads/source/")
print((pathlib.Path(sysconfig.get_path("stdlib"))/"LICENSE.txt").read_text())
print("PyMuPDF 1.25.5 and MuPDF by Artifex Software, AGPL v3. See LICENSE.")
print("https://pypi.org/project/PyMuPDF/1.25.5/#files")
import pymupdf
print("MuPDF source https://github.com/ArtifexSoftware/mupdf/tree/"+pymupdf.VersionFitz)
print("PyInstaller 6.14.2 bootloader and license exception https://github.com/pyinstaller/pyinstaller/tree/v6.14.2")
PY
swiftc -O main.swift -o "$app/Contents/MacOS/Folio"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/Folio" --test
"$app/Contents/MacOS/Folio" --window-test
ln -s /Applications "$stage/Applications"
cp RELEASE.md "$stage/"
dmg=build/Folio-0.1.0-arm64.dmg
hdiutil create -ov -volname Folio -srcfolder "$stage" -format UDZO -fs HFS+ "$dmg"
hdiutil verify "$dmg"
(cd build && shasum -a 256 Folio-0.1.0-arm64.dmg > SHA256SUMS)
