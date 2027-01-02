#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(uname -m)" = arm64
export MACOSX_DEPLOYMENT_TARGET=15.0
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
name="Folio-$version-arm64"
python3 -m venv build/release-env
. build/release-env/bin/activate
python -m pip install -r requirements.txt pyinstaller==6.14.2
python test_editor.py
python test_conversion.py
scratch=$(mktemp -d /private/tmp/FolioRelease.XXXXXXXX)
trap 'python -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$scratch"' EXIT
stage="$scratch/disk"
app="$stage/Folio.app"
res="$app/Contents/Resources"
mkdir -p "$res" "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
plutil -insert LSMinimumSystemVersion -string 15.0 "$app/Contents/Info.plist"
cp Folio.icns LICENSE RELEASE.md "$res/"
python -m PyInstaller -y --onedir --name engine --collect-all pymupdf --collect-data docx --collect-data pptx --collect-submodules fontTools.ttLib.tables --distpath "$res" --specpath build --workpath build/freeze edit.py
python - <<'PY' > "$res/ThirdParty.txt"
import sys,sysconfig,pathlib
from importlib.metadata import distribution
for name in ("python-docx","python-pptx","xlsxwriter","openpyxl","et-xmlfile","pillow","lxml","typing-extensions","defusedxml"):
    dist=distribution(name)
    print(name,dist.version,"https://pypi.org/project/"+name+"/"+dist.version+"/")
    for path in dist.files:
        if ".dist-info/" in str(path) and any(k in path.name.upper() for k in ("LICENSE","COPYING","NOTICE")):
            print(path.read_text())
fonttools=distribution("fonttools")
print("FontTools",fonttools.version,"https://github.com/fonttools/fonttools")
for path in fonttools.files:
    if ".dist-info/licenses/" in str(path): print(path.read_text())
print("CPython",sys.version,"https://www.python.org/downloads/source/")
print((pathlib.Path(sysconfig.get_path("stdlib"))/"LICENSE.txt").read_text())
print("PyMuPDF 1.25.5 and MuPDF by Artifex Software, AGPL v3. See LICENSE.")
print("https://pypi.org/project/PyMuPDF/1.25.5/#files")
import pymupdf
print("MuPDF source https://github.com/ArtifexSoftware/mupdf/tree/"+pymupdf.VersionFitz)
print("PyInstaller 6.14.2 bootloader and license exception https://github.com/pyinstaller/pyinstaller/tree/v6.14.2")
PY
# Compile from a neutral temporary path so DWARF never names a developer's home.
cp main.swift Diagnostics.swift Recovery.swift SupportTests.swift Glass.swift Inspector.swift Pages.swift Vectors.swift Convert.swift Markup.swift GlassTests.swift "$scratch/"
(
    cd "$scratch"
    export TMPDIR="$scratch/"
    swiftc -g -O -module-cache-path modules main.swift Diagnostics.swift Recovery.swift SupportTests.swift Glass.swift Inspector.swift Pages.swift Vectors.swift Convert.swift Markup.swift GlassTests.swift -o Folio
    mv Folio.dSYM Folio.app.dSYM
)
symbols="$scratch/Folio.app.dSYM"
bin="$app/Contents/MacOS/Folio"
cp "$scratch/Folio" "$bin"
strip -S "$bin"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
uuid=$(dwarfdump --uuid "$bin" | awk '{print $2}')
test -n "$uuid"
test "$uuid" = "$(dwarfdump --uuid "$symbols" | awk '{print $2}')"
dwarfdump --debug-line "$symbols" > "$scratch/lines.txt"
grep -q 'main.swift' "$scratch/lines.txt"
grep -q 'Recovery.swift' "$scratch/lines.txt"
echo "Verified app and dSYM UUID $uuid"
ditto -c -k --keepParent --norsrc --noextattr "$symbols" "build/$name.dSYM.zip"
"$bin" --test
if ! "$bin" --window-test > "$scratch/window.log" 2>&1; then
    cat "$scratch/window.log"
    exit 1
fi
cat "$scratch/window.log"
if grep -Fq "Drawing a PDFPage when its PDFDocument is nil" "$scratch/window.log"; then
    echo "PDFKit attempted to draw a detached page."
    exit 1
fi
"$bin" --support-test
ln -s /Applications "$stage/Applications"
cp RELEASE.md "$stage/"
dmg="build/$name.dmg"
hdiutil create -ov -volname Folio -srcfolder "$stage" -format UDZO -fs HFS+ "$dmg"
hdiutil verify "$dmg"
(cd build && shasum -a 256 "$name.dmg" "$name.dSYM.zip" > SHA256SUMS)
